import logging
import os
import re
import time
from collections.abc import Callable, Sequence
from datetime import datetime, timedelta
from pathlib import Path
from tempfile import TemporaryDirectory

from playwright.sync_api import sync_playwright
from requests import RequestException, post
from sqlalchemy import select, text

import main
import models
from database import SessionLocal, engine
from scan_notify import _save_jobs_to_db
from vacancy_skills import evidence, prioritize


log = logging.getLogger(__name__)
CATALOG_TTL = timedelta(hours=6)
READY_FILE = Path("/tmp/job-flow-worker-ready")
MAX_RESTART_ATTEMPTS = 3
CATALOG_TERMS = [
    term.strip() for term in os.getenv(
        "JOB_CATALOG_TERMS", "Analitik,Proqramçı,Mühasib,Satış,Müştəri xidməti,Marketinq",
    ).split(",") if term.strip()
]


def _shared_catalog(sources: list[str], on_progress: Callable[[int, str | None], None]) -> list[dict]:
    threshold = datetime.utcnow() - CATALOG_TTL
    with SessionLocal() as db:
        cached = {
            row.source: row.vacancies for row in db.scalars(
                select(models.SourceSnapshot).where(
                    models.SourceSnapshot.source.in_(sources),
                    models.SourceSnapshot.refreshed_at >= threshold,
                )
            )
        }
    missing = [source for source in sources if source not in cached]
    on_progress(len(cached), None)
    if missing:
        with sync_playwright() as playwright, SessionLocal() as db:
            browser = playwright.chromium.launch(headless=True)
            page = browser.new_page()
            for processed, source in enumerate(missing, start=len(cached)):
                on_progress(processed, source)
                vacancies = main.collect_source_jobs(
                    page, {}, [source], catalog_keywords=CATALOG_TERMS,
                )
                snapshot = db.get(models.SourceSnapshot, source)
                if snapshot is None:
                    snapshot = models.SourceSnapshot(source=source)
                    db.add(snapshot)
                # An empty collection can also mean the portal was temporarily unavailable.
                snapshot.vacancies = vacancies or snapshot.vacancies or []
                snapshot.refreshed_at = datetime.utcnow()
                cached[source] = snapshot.vacancies
                db.commit()
            browser.close()
        on_progress(len(sources), None)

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


def _scan(operation_id: str, user_id: str, data: dict, profile: dict) -> None:
    sources = data["sources"]

    def update_progress(processed: int, current_source: str | None) -> None:
        with SessionLocal.begin() as db:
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
    _save_jobs_to_db(user_id, ranked)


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


def _generate_cv(user_id: str, data: dict, profile: dict) -> None:
    with SessionLocal() as db:
        jobs = db.scalars(select(models.Job).where(
            models.Job.user_id == user_id, models.Job.id.in_(data["job_ids"]),
        )).all()
        inputs = [
            {"id": job.id, "title": job.title or "", "company": job.company or "", "raw_text": job.raw_text or ""}
            for job in jobs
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
                job = db.get(models.Job, vacancy["id"])
                if job is None or job.user_id != user_id:
                    raise ValueError("A requested vacancy no longer exists.")
                output.replace(main.DOCUMENTS_DIR / output.name)
                job.pdf_b64 = None
                job.pdf_url = f"/api/v1/jobs/{job.id}/pdf"
                job.cv_ready = True
                job.email_subject = tailored.get("email_subject") or f"Müraciət — {job.title}"
                job.cover_letter = tailored.get("cover_letter") or ""
                job.status = "CV Ready"
        browser.close()


def _run_worker():
    with SessionLocal.begin() as db:
        interrupted = db.scalars(select(models.BackgroundOperation).where(
            models.BackgroundOperation.status == "running",
        ))
        for operation in interrupted:
            if operation.payload.get("attempts", 1) < MAX_RESTART_ATTEMPTS:
                operation.status = "queued"
            else:
                _finish(operation, "failed")
    READY_FILE.touch()

    while True:
        with SessionLocal.begin() as db:
            operation = db.scalars(
                select(models.BackgroundOperation)
                .where(models.BackgroundOperation.status == "queued")
                .order_by(models.BackgroundOperation.created_at)
                .limit(1)
            ).first()
            if operation:
                operation.status = "running"
                operation.payload = {
                    **operation.payload,
                    "attempts": operation.payload.get("attempts", 0) + 1,
                }
                operation_id, user_id, kind, payload = (
                    operation.id, operation.user_id, operation.kind, operation.payload,
                )
        if operation is None:
            time.sleep(2)
            continue

        status = "completed"
        try:
            if kind == "scan":
                _scan(operation_id, user_id, payload["input"], payload["profile"])
            elif kind == "cv":
                _generate_cv(user_id, payload["input"], payload["profile"])
            else:
                raise ValueError(f"Unsupported operation kind: {kind}")
        except Exception:
            log.exception("Operation %s failed", operation_id)
            status = "failed"
        with SessionLocal.begin() as db:
            operation = db.get(models.BackgroundOperation, operation_id)
            if operation:
                _finish(operation, status)


def _finish(operation, status):
    operation.status = status
    progress = operation.payload.get("progress")
    operation.payload = {"progress": {**progress, "current_source": None}} if progress else {}


if __name__ == "__main__":
    logging.basicConfig(level=logging.INFO)
    READY_FILE.unlink(missing_ok=True)
    if engine.dialect.name != "postgresql":
        raise RuntimeError("The OCI worker requires PostgreSQL.")
    # Hold one session-level lock while processing jobs so a second worker cannot claim them.
    with engine.connect() as connection:
        locked = connection.scalar(text("SELECT pg_try_advisory_lock(614115270243)"))
        connection.commit()
        if not locked:
            raise RuntimeError("The OCI worker is already running.")
        _run_worker()
