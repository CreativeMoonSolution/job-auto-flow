import logging
import os
import re
import time
from collections.abc import Callable, Sequence
from datetime import datetime, timedelta
from pathlib import Path
from tempfile import TemporaryDirectory
from threading import Event, Thread

from playwright.sync_api import sync_playwright
from requests import RequestException, post
from sqlalchemy import select, text, update

import main
import models
import operations
import document_store
import catalog
from database import SessionLocal, engine
from scan_notify import _save_jobs_to_db
from vacancy_skills import evidence, prioritize


log = logging.getLogger(__name__)
CATALOG_TTL = timedelta(hours=6)
CATALOG_NEVER_REFRESHED = datetime(1970, 1, 1)
READY_FILE = Path("/tmp/job-flow-worker-ready")
CATALOG_TERMS = [
    term.strip() for term in os.getenv(
        "JOB_CATALOG_TERMS", "Analitik,Proqramçı,Mühasib,Satış,Müştəri xidməti,Marketinq",
    ).split(",") if term.strip()
]


def _refresh_source(source: str) -> list[dict] | None:
    now = operations.utcnow()
    with SessionLocal.begin() as db:
        lock = db.scalar(text("SELECT pg_try_advisory_xact_lock(hashtextextended(:source, 7913))"),
                         {"source": source})
        if not lock:
            return None
        snapshot = db.get(models.SourceSnapshot, source)
        if snapshot and (
            snapshot.refreshed_at >= now - CATALOG_TTL
            or (snapshot.last_attempt_at and snapshot.last_attempt_at >= now - timedelta(minutes=10))
        ):
            return snapshot.vacancies
        try:
            with sync_playwright() as playwright:
                browser = playwright.chromium.launch(headless=True)
                try:
                    vacancies = main.collect_source_jobs(
                        browser.new_page(), {}, [source], catalog_keywords=CATALOG_TERMS,
                    )
                finally:
                    browser.close()
        except Exception:
            log.exception("Catalog refresh failed for %s", source)
            vacancies = []
        if snapshot is None:
            snapshot = models.SourceSnapshot(source=source, vacancies=[], refreshed_at=CATALOG_NEVER_REFRESHED)
            db.add(snapshot)
        snapshot.last_attempt_at = operations.utcnow()
        snapshot.refresh_failed = not bool(vacancies)
        if vacancies:
            catalog.upsert(db, vacancies)
            snapshot.vacancies = vacancies
            snapshot.refreshed_at = snapshot.last_attempt_at
        return snapshot.vacancies


def _collector():
    from scan_notify import _sources

    interval = int(os.getenv("JOBFLOW_CATALOG_POLL_SECONDS", "60"))
    for_ready = Event()
    def monitor():
        deadline = time.monotonic() + 600
        while not for_ready.wait(15):
            if time.monotonic() > deadline:
                os._exit(1)
            READY_FILE.touch()

    while True:
        READY_FILE.touch()
        for source in _sources():
            for_ready.clear()
            pulse = Thread(target=monitor, daemon=True)
            pulse.start()
            try:
                _refresh_source(source)
            finally:
                for_ready.set()
                pulse.join()
            READY_FILE.touch()
        for _ in range(max(1, interval // 10)):
            time.sleep(10)
            READY_FILE.touch()


def _shared_catalog(sources: list[str], on_progress: Callable[[int, str | None], None]) -> list[dict]:
    scheduled = os.getenv("JOBFLOW_CATALOG_MODE") == "scheduled"
    threshold = operations.utcnow() - CATALOG_TTL
    with SessionLocal() as db:
        query = select(models.SourceSnapshot).where(models.SourceSnapshot.source.in_(sources))
        if scheduled:
            query = query.where(models.SourceSnapshot.refreshed_at > CATALOG_NEVER_REFRESHED)
        else:
            query = query.where(models.SourceSnapshot.refreshed_at >= threshold)
        cached = {row.source: row.vacancies for row in db.scalars(query)}

    missing = [source for source in sources if source not in cached]
    on_progress(len(cached), None)
    if scheduled and missing:
        raise RuntimeError("The collector has not refreshed the selected sources yet.")
    for processed, source in enumerate(missing, start=len(cached)):
        on_progress(processed, source)
        vacancies = _refresh_source(source)
        if vacancies is None:
            raise RuntimeError("The selected source is being refreshed by another worker.")
        cached[source] = vacancies
    on_progress(len(cached), None)

    result = []
    for source in sources:
        for vacancy in cached[source]:
            published = main.posted_date(vacancy.get("posted_at", ""))
            if published and main.is_recent_vacancy(published):
                result.append(vacancy.copy())
    return main.merge_same_vacancies(result)


def _rank(profile: dict, vacancy: dict) -> int:
    roles = [profile["headline"], *(item.get("role", "") for item in profile["experience"])]
    role_words = {word for role in roles for word in re.findall(r"[a-z0-9]{3,}", main.fold_text(role or ""))}
    title = set(re.findall(r"[a-z0-9]{3,}", main.fold_text(vacancy["title"])))
    body = main.fold_text(f"{vacancy['title']} {vacancy.get('raw_text', '')}")
    skills = {main.fold_text(skill) for skill in profile["core_skills"] if skill.strip()}
    matched = sum(bool(re.search(rf"(?<!\w){re.escape(skill)}(?!\w)", body)) for skill in skills)
    role_score = 60 * min(1, len(role_words & title) / max(1, min(len(role_words), 4)))
    skill_score = 40 * min(1, matched / max(1, min(len(skills), 5)))
    return round(role_score + skill_score)


def _scan(operation_id: str, user_id: str, data: dict, profile: dict, lease=None) -> None:
    sources = data["sources"]

    def update_progress(processed: int, current_source: str | None) -> None:
        with SessionLocal.begin() as db:
            if not operations.owns_lease(db, lease):
                raise RuntimeError("Scan lease expired during source refresh.")
            operation = db.get(models.BackgroundOperation, operation_id)
            if operation is not None:
                operation.payload = {
                    **operation.payload,
                    "progress": {"total": len(sources), "processed": processed, "current_source": current_source},
                }

    ranked = []
    for vacancy in _shared_catalog(sources, update_progress):
        score = _rank(profile, vacancy)
        selected = score >= main.MIN_SCORE
        ranked.append({
            **vacancy,
            "match_score": score,
            "selected": selected,
            "hr_email": next((email for email in vacancy.get("found_emails", []) if main.is_valid_hr_email(email)), ""),
            "status": "Uyğundur (Seçilib)" if selected else f"Aşağı bal (<{main.MIN_SCORE}%)",
        })
    _save_jobs_to_db(user_id, ranked, shared=True, lease=lease)


def _vacancy_skill_order(job: dict) -> list[str]:
    matches = evidence(job["title"], job["raw_text"])
    local_order = [item["skill"] for item in matches]
    service_url = os.getenv("AI_SERVICE_URL", "").rstrip("/")
    service_token = os.getenv("AI_SERVICE_TOKEN", "")
    if not matches or not service_url or not service_token:
        return local_order
    try:
        response = post(
            f"{service_url}/internal/vacancy-skills",
            headers={"Authorization": f"Bearer {service_token}"},
            json={"skills": matches}, timeout=(3, 25),
        )
        response.raise_for_status()
        order = response.json()["skills"]
        if not isinstance(order, list) or any(skill not in local_order for skill in order):
            return local_order
        log.info("AI prioritized skills for vacancy %s", job["id"])
        return order
    except (RequestException, ValueError, KeyError, TypeError):
        return local_order


def _template_cv(profile: dict, job: dict, skill_order: Sequence[str] = ()) -> dict:
    title = job["title"] or "Vakansiya"
    company = job["company"] or ""
    greeting = f"Hörmətli {company} komandası," if company and company != "Unknown" else "Hörmətli işə qəbul komandası,"
    profile_skills = prioritize(profile["core_skills"], skill_order)
    skills = ", ".join(profile_skills[:8])
    experience = f"Bacarıqlarım arasında {skills} var. " if skills else ""
    return {
        "tailored_summary": profile["headline"],
        "highlighted_skills": profile_skills,
        "email_subject": f"Müraciət — {title}",
        "cover_letter": (
            f"{greeting}\n\n{title} vakansiyasına müraciət edirəm. "
            f"{experience}Təcrübəmlə əlavə edilmiş CV-də tanış ola bilərsiniz.\n\n"
            f"Hörmətlə,\n{profile['full_name']}"
        ),
    }


def _generate_cv(user_id: str, data: dict, profile: dict, lease=None) -> None:
    with SessionLocal() as db:
        jobs = db.scalars(select(models.Job).where(
            models.Job.user_id == user_id, models.Job.id.in_(data["job_ids"]),
        )).all()
        inputs = [
            {"id": job.id, "title": vacancy.title or "", "company": vacancy.company or "",
             "raw_text": vacancy.raw_text or ""}
            for job in jobs
            for vacancy in [job.vacancy or job]
        ]
    if len(inputs) != len(data["job_ids"]):
        raise ValueError("A requested vacancy no longer exists.")

    main.DOCUMENTS_DIR.mkdir(parents=True, exist_ok=True)
    with sync_playwright() as playwright, TemporaryDirectory(dir=main.DOCUMENTS_DIR) as temporary:
        browser = playwright.chromium.launch(headless=True)
        for vacancy in inputs:
            output = Path(temporary) / f"{vacancy['id']}.pdf"
            if os.getenv("AI_MODEL_SCOPE") == "public_vacancies":
                tailored = _template_cv(profile, vacancy, _vacancy_skill_order(vacancy))
                main.render_tailored_pdf(browser, profile, tailored, output)
            else:
                try:
                    tailored = main.tailor_single_job(profile, vacancy)
                    if not isinstance(tailored, dict) or not str(tailored.get("cover_letter") or "").strip():
                        raise ValueError("Incomplete CV generation.")
                    main.render_tailored_pdf(browser, profile, tailored, output)
                except (main.AIUnavailable, ValueError, TypeError, AttributeError):
                    tailored = _template_cv(profile, vacancy)
                    main.render_tailored_pdf(browser, profile, tailored, output)
            with SessionLocal.begin() as db:
                owner = db.get(models.User, user_id, with_for_update=True)
                if owner is None or owner.deletion_requested_at:
                    raise ValueError("The applicant account is pending deletion.")
                if not operations.owns_lease(db, lease):
                    raise RuntimeError("CV lease expired before publishing the PDF.")
                job = db.get(models.Job, vacancy["id"])
                if job is None or job.user_id != user_id:
                    raise ValueError("A requested vacancy no longer exists.")
                job.document_key = document_store.publish(output, main.DOCUMENTS_DIR, user_id, job.id)
                job.pdf_b64 = None
                job.pdf_url = f"/api/v1/jobs/{job.id}/pdf"
                job.cv_ready = True
                job.email_subject = tailored.get("email_subject") or f"Müraciət — {vacancy['title']}"
                job.cover_letter = tailored.get("cover_letter") or ""
                job.status = "CV Ready"
        browser.close()


def _heartbeat(operation_id: str, token: str, done: Event, duration: int):
    deadline = time.monotonic() + duration
    while not done.wait(15):
        if time.monotonic() >= deadline:
            log.error("Operation %s exceeded its execution deadline", operation_id)
            os._exit(1)  # Stop the active browser and let another process reclaim the lease.
        now = operations.utcnow()
        try:
            with SessionLocal.begin() as db:
                renewed = db.execute(update(models.BackgroundOperation).where(
                    models.BackgroundOperation.id == operation_id,
                    models.BackgroundOperation.lease_token == token,
                    models.BackgroundOperation.lease_until > now,
                ).values(lease_until=now + operations.LEASE_DURATION)).rowcount
            if renewed and not done.is_set():
                READY_FILE.touch()
                continue
            if done.is_set():
                return
        except Exception:
            log.exception("Unable to renew worker lease for %s", operation_id)
        if not done.is_set():
            os._exit(1)


def _run_worker(kinds=("scan", "cv")):
    while True:
        with SessionLocal.begin() as db:
            operation = operations.claim(db, kinds, operations.utcnow())
            if operation is not None:
                operation_id, user_id, kind, payload, token = (
                    operation.id, operation.user_id, operation.kind, operation.payload, operation.lease_token,
                )
        READY_FILE.touch()
        if operation is None:
            time.sleep(2)
            continue

        done = Event()
        duration = int(os.getenv("JOBFLOW_SCAN_TIMEOUT" if kind == "scan" else "JOBFLOW_CV_TIMEOUT",
                                 "900" if kind == "scan" else "300"))
        heartbeat = Thread(target=_heartbeat, args=(operation_id, token, done, duration), daemon=True)
        heartbeat.start()
        failed = False
        try:
            if kind == "scan":
                _scan(operation_id, user_id, payload["input"], payload["profile"], (operation_id, token))
            elif kind == "cv":
                _generate_cv(user_id, payload["input"], payload["profile"], (operation_id, token))
            elif kind == "delete_account":
                from account_lifecycle import delete_account
                delete_account(user_id)
        except Exception:
            log.exception("Operation %s failed on this attempt", operation_id)
            failed = True
        finally:
            done.set()
        with SessionLocal.begin() as db:
            current = db.scalar(select(models.BackgroundOperation).where(
                models.BackgroundOperation.id == operation_id,
                models.BackgroundOperation.lease_token == token,
            ).with_for_update())
            if current:
                if failed:
                    operations.retry(current)
                else:
                    operations.finish(current, "completed")


if __name__ == "__main__":
    logging.basicConfig(level=logging.INFO)
    READY_FILE.unlink(missing_ok=True)
    if engine.dialect.name != "postgresql":
        raise RuntimeError("The OCI worker requires PostgreSQL.")
    if os.getenv("JOBFLOW_WORKER_MODE") == "collector":
        _collector()
        raise SystemExit(0)
    kinds = tuple(os.getenv("JOBFLOW_WORKER_KINDS", "scan,cv,delete_account").split(","))
    if not set(kinds) <= {"scan", "cv", "delete_account"}:
        raise RuntimeError("Unknown worker job kind.")
    _run_worker(kinds)
