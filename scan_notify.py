"""Planlı skan: uyğun elanı Telegram-a yazır, e-poçtu özü göndərmir.

Düymə basılanda CV və məktub ayrıca təsdiqlənir.
"""

import os
from datetime import datetime
from pathlib import Path

from playwright.sync_api import sync_playwright

import catalog
import main
import models
import operations
import profiles
import state_sync
import telegram_bot
from database import SessionLocal


def _sources() -> list[str]:
    path = Path("sources.txt")
    if not path.exists():
        raise SystemExit("sources.txt tapılmadı.")
    catalog = [
        line.strip()
        for line in path.read_text(encoding="utf-8").splitlines()
        if line.strip() and not line.strip().startswith("#")
    ]
    chosen = os.getenv("SCAN_SOURCES", "").strip()
    if not chosen:
        return catalog
    wanted = {part.strip() for part in chosen.replace(",", "\n").splitlines() if part.strip()}
    selected = [url for url in catalog if url in wanted]
    if not selected:
        raise SystemExit("Seçilmiş mənbə tapılmadı.")
    print(f"Manual mənbə: {len(selected)} / {len(catalog)}")
    return selected


def _browser_kwargs() -> dict:
    launch_kwargs = {
        "headless": True,
        "args": ["--disable-blink-features=AutomationControlled", "--disable-http2"],
    }
    if os.path.exists("/usr/bin/chromium"):
        launch_kwargs["executable_path"] = "/usr/bin/chromium"
    return launch_kwargs


def _build_jobs(raw_jobs: list[dict], scores: dict, browser) -> list[dict]:
    final_jobs = []
    for idx, job in enumerate(raw_jobs):
        info = scores.get(idx, {})
        score = int(info.get("match_score", 0))
        company = (info.get("company") or job.get("company") or "Unknown").strip()
        title = (info.get("title") or job.get("title") or "Unknown").strip()
        llm_email = str(info.get("hr_email", "")).strip()
        hr_email = ""
        if main.is_valid_hr_email(llm_email):
            hr_email = llm_email
        elif job.get("found_emails"):
            hr_email = job["found_emails"][0]
        elif score >= main.MIN_SCORE:
            print(f"  E-poçt yoxlanılır: {company} — {title}")
            hr_email = main.find_hidden_email_on_page(browser, job["job_url"])
        final_jobs.append({
            "id": f"job_{idx}_{int(datetime.now().timestamp())}",
            "source": job["source"],
            "job_url": job["job_url"],
            "company": company,
            "title": title,
            "match_score": score,
            "selected": score >= main.MIN_SCORE,
            "hr_email": hr_email,
            "raw_text": job.get("raw_text") or "",
            "cv_ready": False,
            "pdf_path": "",
            "pdf_url": "",
            "email_subject": "",
            "cover_letter": "",
            "posted_at": job.get("posted_at", ""),
            "salary": job.get("salary") or "",
            "job_urls": job.get("job_urls") or [job["job_url"]],
            "profile_slug": profiles.active_slug(),
            "status": "Uyğundur (Seçilib)" if score >= main.MIN_SCORE else f"Aşağı bal (<{main.MIN_SCORE}%)",
        })
    final_jobs.sort(key=lambda item: item["match_score"], reverse=True)
    return final_jobs


def _profile_from_db(user_id: str) -> dict | None:
    db = SessionLocal()
    try:
        p = db.query(models.Profile).filter(models.Profile.user_id == user_id).first()
        if not p:
            return None
        return {
            "full_name": p.full_name or "",
            "headline": p.headline or "",
            "email": p.email or "",
            "phone": p.phone or "",
            "linkedin": p.linkedin or "",
            "github": p.github or "",
            "location": p.location or "",
            "years_experience": p.years_experience or 0,
            "core_skills": p.core_skills or [],
            "experience": p.experience or [],
            "education": p.education or [],
            "languages": p.languages or [],
        }
    finally:
        db.close()


def _seen_urls_from_db(user_id: str) -> set[str]:
    db = SessionLocal()
    try:
        rows = db.query(models.ScannedUrl).filter(models.ScannedUrl.user_id == user_id).all()
        return {r.url.rstrip("/") for r in rows}
    finally:
        db.close()


def _save_seen_urls_to_db(user_id: str, urls):
    db = SessionLocal()
    try:
        existing = {r.url for r in db.query(models.ScannedUrl).filter(models.ScannedUrl.user_id == user_id).all()}
        for url in urls:
            url = str(url).rstrip("/")
            if url and url not in existing:
                db.add(models.ScannedUrl(user_id=user_id, url=url))
                existing.add(url)
        db.commit()
    finally:
        db.close()


def _save_jobs_to_db(user_id: str, jobs: list[dict], *, shared=False, lease=None):
    db = SessionLocal()
    try:
        vacancy_ids = {}
        if shared:
            owner = db.get(models.User, user_id, with_for_update=True)
            if owner is None or owner.deletion_requested_at:
                return
            if not operations.owns_lease(db, lease):
                raise RuntimeError("Scan lease expired before publishing results.")
            vacancy_ids = catalog.upsert(db, jobs)
        existing = {
            (job.job_url or "").rstrip("/"): job
            for job in db.query(models.Job).filter(models.Job.user_id == user_id)
        }
        for result in jobs:
            url = (result.get("job_url") or "").rstrip("/")
            if not url:
                continue
            job = existing.get(url)
            if job is None:
                job = models.Job(user_id=user_id, job_url=result["job_url"])
                db.add(job)
                existing[url] = job
            if shared:
                job.vacancy_id = vacancy_ids[url]
            else:
                for field in catalog.PUBLIC_FIELDS:
                    setattr(job, field, result.get(field) or "")
            job.hr_email = result.get("hr_email") or ""
            job.match_score = int(result.get("match_score") or 0)
            job.selected = bool(result.get("selected"))
            if not job.cv_ready:
                job.status = result.get("status") or ""
        db.commit()
    finally:
        db.close()


def _run_multi_user(user_id: str):
    """Çox-istifadəçili rejim: profil DB-dən, nəticələr DB-yə yazılır."""
    profile = _profile_from_db(user_id)
    if not profile:
        raise SystemExit("Profil tapılmadı. Əvvəl mobil app-dən profili qeyd edin.")
    seen = _seen_urls_from_db(user_id)
    manual = bool(os.getenv("SCAN_SOURCES", "").strip())
    print(f"İstifadəçi: {user_id}. Əvvəlki elanlar: {len(seen)}")
    skip = set() if manual else seen

    with sync_playwright() as playwright:
        browser = playwright.chromium.launch(**_browser_kwargs())
        page = browser.new_page(
            user_agent="Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36"
        )
        try:
            raw_jobs = main.collect_source_jobs(page, profile, _sources(), skip, log=print)
            print(f"Yeni vakansiya: {len(raw_jobs)}. Qiymətləndirilir...")
            scores = main.score_jobs_batch(profile, raw_jobs)
            fresh = _build_jobs(raw_jobs, scores, browser)
        finally:
            page.close()
            browser.close()

    _save_jobs_to_db(user_id, fresh)
    for job in fresh:
        for url in (job.get("job_urls") or [job.get("job_url")]):
            seen.add(str(url).rstrip("/"))
    _save_seen_urls_to_db(user_id, seen)
    print(f"Skan bitdi. {len(fresh)} vakansiya DB-yə yazıldı.")


def run():
    user_id = (os.getenv("USER_ID") or "").strip()
    if user_id:
        _run_multi_user(user_id)
        return
    profiles.restore()
    if not profiles.profile_file().exists() and not profiles.cv_file().exists():
        raise SystemExit("Profil və ya CV tapılmadı.")
    if not state_sync.enabled():
        raise SystemExit("STATE_FERNET_KEY, GITHUB_REPOSITORY və GitHub tokeni lazımdır.")

    remote = state_sync.load()
    seen = {str(url).rstrip("/") for url in remote.get("seen_urls") or []}
    pending = list(remote.get("jobs") or [])
    # Saytdan verilən manual skan (seçilmiş mənbələr) nəticələri təzə hesablansın.
    manual = bool(os.getenv("SCAN_SOURCES", "").strip())
    print(f"Əvvəlki elanlar: {len(seen)}. Yenidən bildirilməyəcək.")

    profile = main.analyze_cv("cv.pdf")
    # Manual skanda köhnə dedup-u atlayıb seçilmiş mənbələri təzədən toplayırıq.
    skip = set() if manual else seen
    with sync_playwright() as playwright:
        browser = playwright.chromium.launch(**_browser_kwargs())
        page = browser.new_page(
            user_agent="Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36"
        )
        try:
            raw_jobs = main.collect_source_jobs(page, profile, _sources(), skip, log=print)
            print(f"Yeni vakansiya: {len(raw_jobs)}. Qiymətləndirilir...")
            scores = main.score_jobs_batch(profile, raw_jobs)
            fresh = _build_jobs(raw_jobs, scores, browser)
        finally:
            page.close()
            browser.close()

    sent = 0
    missed = []
    for job in fresh:
        urls = [str(url).rstrip("/") for url in (job.get("job_urls") or [job.get("job_url")]) if url]
        if not urls:
            continue
        previous = next((item for item in pending if main.same_vacancy(item, job)), None)
        if previous or any(url in seen for url in urls):
            if previous:
                main._absorb_vacancy(previous, job)
            seen.update(urls)
            continue
        if int(job.get("match_score") or 0) < main.MIN_SCORE:
            seen.update(urls)
            continue
        try:
            delivered = telegram_bot.notify_job(job)
        except Exception as exc:
            missed.append(f"{job.get('title', '')[:60]}: {exc}")
            continue
        if not delivered:
            missed.append(str(job.get("title") or "")[:60])
            continue
        pending.append(job)
        seen.update(urls)
        sent += 1
        if not manual:
            state_sync.save({"seen_urls": sorted(seen), "jobs": pending})

    # Sayt (manual) skanında nəticə bu skanın təzə siyahısıdır; planlı/Telegram skanında toplanmış siyahı saxlanır.
    display = fresh if manual else pending
    state_sync.save({"seen_urls": sorted(seen), "jobs": display})
    print(f"Skan bitdi. Telegram bildirişi: {sent}.")
    if missed:
        telegram_bot.report_failure("Skan bildirişi", "\n".join(missed[:8]))


def _main():
    try:
        run()
    except (SystemExit, Exception) as exc:
        detail = str(exc).strip() or exc.__class__.__name__
        if telegram_bot.report_failure("Skan", detail):
            Path("failure-reported").write_text("1", encoding="utf-8")
        raise


if __name__ == "__main__":
    _main()
