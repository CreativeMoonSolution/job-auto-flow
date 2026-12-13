"""Export a single legacy profile and merge it into an existing Oracle account."""
import argparse
import base64
import json
import subprocess
import sys
from pathlib import Path
from urllib.parse import urlsplit

from cryptography.fernet import Fernet
from dotenv import dotenv_values

PROFILE_FIELDS = (
    "full_name", "headline", "email", "phone", "linkedin", "github", "location",
    "years_experience", "core_skills", "experience", "education", "languages",
)
JOB_FIELDS = (
    "source", "company", "title", "match_score", "selected", "hr_email",
    "email_subject", "cover_letter", "status", "posted_at", "raw_text", "salary",
)


def load_json(path):
    return json.loads(path.read_text(encoding="utf-8")) if path.is_file() else {}


def export(root, slug):
    profiles = root / "profiles"
    if not slug:
        files = list(profiles.glob("profile_*.json"))
        if len(files) != 1:
            raise SystemExit("Specify the legacy profile explicitly.")
        slug = files[0].stem.removeprefix("profile_")
    if not slug or Path(slug).name != slug or slug in {".", ".."}:
        raise SystemExit("Invalid profile name.")
    local = load_json(profiles / f"profile_{slug}.json")
    if not local:
        raise SystemExit("Legacy profile is missing.")
    local_jobs = load_json(profiles / f"state_{slug}.json").get("jobs", [])
    key = dotenv_values(root / ".env").get("STATE_FERNET_KEY")
    remote = {}
    if key:
        encrypted = subprocess.check_output(
            ["git", "show", "origin/job-state:state.json.enc"], cwd=root,
        )
        remote = json.loads(Fernet(key.encode()).decrypt(encrypted.strip()))
    person = remote.get("library", {}).get("people", {}).get(slug, {})
    combined_profile = {**person.get("profile", {}), **local}
    jobs = {}
    streams = (
        [job for job in remote.get("jobs", []) if job.get("profile_slug") == slug],
        person.get("state", {}).get("jobs", []),
        local_jobs,
    )
    for stream in streams:
        for job in stream:
            if job.get("profile_slug") not in (None, "", slug):
                continue
            url = (job.get("job_url") or "").strip().rstrip("/")
            parsed = urlsplit(url)
            if parsed.scheme not in {"http", "https"} or not parsed.hostname:
                continue
            values = {key: job[key] for key in (*JOB_FIELDS, "pdf_b64") if job.get(key) not in ("", None)}
            jobs[url] = {**jobs.get(url, {}), **values, "job_url": url}
    json.dump({
        "profile": {key: combined_profile[key] for key in PROFILE_FIELDS if key in combined_profile},
        "jobs": list(jobs.values()),
    }, sys.stdout, ensure_ascii=False)


def import_bundle(apply):
    from sqlalchemy import func, select

    from app import ProfileUpsert
    from database import SessionLocal, engine
    from models import Job, Profile, User

    if engine.dialect.name != "postgresql":
        raise SystemExit("Migration requires the Oracle PostgreSQL database.")
    bundle = json.load(sys.stdin)
    cleaned = ProfileUpsert.model_validate(bundle["profile"]).model_dump(include=set(PROFILE_FIELDS))
    address = cleaned["email"].strip().lower()
    with SessionLocal() as db:
        accounts = db.scalars(select(User).where(
            func.lower(func.trim(User.email)) == address,
        ).with_for_update()).all() if address else []
        if len(accounts) != 1:
            raise SystemExit("A unique destination account could not be verified.")
        account = accounts[0]
        profile = db.scalars(select(Profile).where(Profile.user_id == account.id)).one_or_none()
        if profile is None:
            profile = Profile(user_id=account.id)
            db.add(profile)
        updated_fields = 0
        for field, value in cleaned.items():
            if value and not getattr(profile, field):
                setattr(profile, field, value)
                updated_fields += 1

        current_urls = {
            url.rstrip("/") for url in db.scalars(select(Job.job_url).where(Job.user_id == account.id))
            if url
        }
        imported = 0
        retained = 0
        for item in bundle["jobs"]:
            url = item["job_url"]
            if url in current_urls:
                retained += 1
                continue
            fields = {field: item[field] for field in JOB_FIELDS if field in item}
            job = Job(user_id=account.id, job_url=url, **fields)
            if encoded := item.get("pdf_b64"):
                pdf = base64.b64decode(encoded, validate=True)
                if pdf.startswith(b"%PDF-"):
                    job.pdf_b64 = encoded
                    job.cv_ready = True
            db.add(job)
            current_urls.add(url)
            imported += 1
        if apply:
            db.commit()
        else:
            db.rollback()
        print(json.dumps({
            "committed": apply,
            "profile_fields_filled": updated_fields,
            "jobs_added": imported,
            "existing_jobs_kept": retained,
            "destination_matched_legacy_email": account.email.strip().lower() == address if account.email else False,
        }))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="mode", required=True)
    exporter = commands.add_parser("export")
    exporter.add_argument("--root", type=Path, default=Path.cwd())
    exporter.add_argument("--slug")
    importer = commands.add_parser("import")
    importer.add_argument("--apply", action="store_true")
    args = parser.parse_args()
    if args.mode == "export":
        export(args.root, args.slug)
    else:
        import_bundle(args.apply)


if __name__ == "__main__":
    main()
