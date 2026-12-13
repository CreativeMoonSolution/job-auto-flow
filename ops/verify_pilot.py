"""Exercise the Oracle API and Chromium against disposable data."""
import json
import os
import sys
from concurrent.futures import ThreadPoolExecutor
from contextlib import ExitStack
from datetime import UTC, datetime
from statistics import quantiles
from subprocess import Popen, TimeoutExpired
from time import perf_counter, sleep
from unittest.mock import patch

from fastapi import HTTPException
from fastapi.testclient import TestClient
from sqlalchemy import text

test_db = os.environ["JOBFLOW_TEST_DATABASE"]
if not test_db.startswith("jobflow_test_"):
    raise SystemExit("Use a disposable test database.")
os.environ["DATABASE_URL"] = os.environ["DATABASE_URL"].rsplit("/", 1)[0] + "/" + test_db

import auth
import account_lifecycle
import main
import worker
from app import app
from database import SessionLocal, engine, migrate_db
from models import BackgroundOperation, Job, Profile, SourceSnapshot, User


def verify_test_token(token):
    if token not in {f"pilot-{number}" for number in range(1, 13)}:
        raise HTTPException(401, "Invalid test token.")
    return {"sub": token, "auth_time": int(datetime.now(UTC).timestamp())}


def request_sample(client, headers, index):
    started = perf_counter()
    endpoint = "/api/v1/profile" if index % 2 else "/api/v1/jobs"
    response = client.get(endpoint, headers=headers)
    assert response.status_code == 200, response.status_code
    return (perf_counter() - started) * 1000


def verify_queue(client, source, profile):
    actors = [f"pilot-{number}" for number in range(3, 12)]
    with SessionLocal.begin() as db:
        for user_id in actors:
            db.add(Profile(user_id=user_id, **profile))
        cv_jobs = {
            user_id: Job(user_id=user_id, title="Məlumat analitiki", company="Pilot", raw_text="SQL")
            for user_id in actors[:3]
        }
        db.add_all(cv_jobs.values())
        db.flush()
        cv_ids = {user_id: job.id for user_id, job in cv_jobs.items()}

    def submit(user_id):
        headers = {"Authorization": f"Bearer {user_id}"}
        if job_id := cv_ids.get(user_id):
            response = client.post("/api/v1/jobs/generate-cv", headers=headers, json={"job_ids": [job_id]})
        else:
            response = client.post("/api/v1/scan", headers=headers, json={"sources": [source]})
        assert response.status_code == 200, response.status_code
        return response.json()["operation_id"]

    started = perf_counter()
    with ExitStack() as stack:
        processes = [stack.enter_context(Popen([sys.executable, "worker.py"], env={
            **os.environ, "AI_SERVICE_URL": "", "JOBFLOW_WORKER_KINDS": kind,
        })) for kind in ("scan", "scan", "cv")]
        try:
            with ThreadPoolExecutor(max_workers=len(actors)) as executor:
                ids = list(executor.map(submit, actors))
            accepted = perf_counter()
            while perf_counter() - accepted < 360:
                with SessionLocal() as db:
                    finished = db.query(BackgroundOperation).filter(BackgroundOperation.id.in_(ids)).all()
                    statuses = [operation.status for operation in finished]
                assert "failed" not in statuses, statuses
                if len(statuses) == len(ids) and all(status == "completed" for status in statuses):
                    break
                assert all(process.poll() is None for process in processes), "A worker exited before the queue drained."
                sleep(1)
            else:
                raise AssertionError("The queue did not drain within 360 seconds.")
            for user_id, job_id in cv_ids.items():
                pdf = client.get(f"/api/v1/jobs/{job_id}/pdf", headers={"Authorization": f"Bearer {user_id}"})
                assert pdf.status_code == 200 and pdf.content.startswith(b"%PDF-")
            print(json.dumps({
                "concurrent_scans": len(actors) - len(cv_ids),
                "concurrent_cv_requests": len(cv_ids),
                "all_accepted_seconds": round(accepted - started, 1),
                "queue_drained_seconds": round(perf_counter() - started, 1),
            }), flush=True)
        finally:
            for process in processes:
                if process.poll() is None:
                    process.terminate()
                    try:
                        process.wait(timeout=10)
                    except TimeoutExpired:
                        process.kill()


def main_test():
    if not engine.url.database.startswith("jobflow_test_") or not str(main.DOCUMENTS_DIR).startswith("/tmp/jobflow_test_"):
        raise SystemExit("Use a disposable PostgreSQL database and documents directory.")
    migrate_db("0001_pilot")
    with engine.begin() as connection:
        connection.execute(text("INSERT INTO users (id, firebase_uid) VALUES ('legacy-fixture', 'legacy-fixture')"))
        connection.execute(text("""
            INSERT INTO jobs (id, user_id, title, job_url, match_score)
            VALUES ('legacy-job', 'legacy-fixture', 'Legacy job', 'https://example.invalid/legacy/', 87)
        """))
    migrate_db()
    with SessionLocal() as db:
        existing = db.get(Job, "legacy-job")
        assert existing.match_score == 87 and existing.vacancy.title == "Legacy job"
    source = "https://busy.az/vacancies"
    now = datetime.now(UTC).replace(tzinfo=None)
    with SessionLocal.begin() as db:
        db.execute(text("""
            INSERT INTO users (id, firebase_uid)
            SELECT 'pilot-' || n, 'pilot-' || n FROM generate_series(1, 10000) AS n
        """))
        db.add(SourceSnapshot(
            source=source,
            vacancies=[{
                "job_url": "https://example.invalid/listing/1",
                "title": "Məlumat analitiki",
                "company": "Pilot",
                "raw_text": "SQL ilə məlumat təhlili",
                "source": source,
                "posted_at": main.format_az_date(now.date()),
            }],
            refreshed_at=now,
        ))
    auth._verify_firebase_token = verify_test_token
    first = {"Authorization": "Bearer pilot-1"}
    other = {"Authorization": "Bearer pilot-2"}
    profile = {"full_name": "Pilot Namizəd", "headline": "Məlumat analitiki", "core_skills": ["SQL"]}

    with TestClient(app) as client:
        assert client.get("/api/v1/profile").status_code == 401
        assert client.get("/output/pilot.pdf").status_code == 404
        assert client.put("/api/v1/profile", json=profile, headers=first).status_code == 200
        assert client.get("/api/v1/profile", headers=other).json()["profile"] is None
        scan_headers = {**first, "Idempotency-Key": "staging-scan-1"}
        scan_request = client.post("/api/v1/scan", headers=scan_headers, json={"sources": [source]})
        assert scan_request.status_code == 200, scan_request.text
        operation_id = scan_request.json()["operation_id"]
        duplicate = client.post("/api/v1/scan", headers=first, json={"sources": [source]})
        assert duplicate.json()["operation_id"] == operation_id
        operation_url = f"/api/v1/operations/{operation_id}"
        assert client.get(operation_url, headers=other).status_code == 404

        worker._scan(operation_id, "pilot-1", {"sources": [source]}, {
            **profile, "experience": [],
        })
        with SessionLocal.begin() as db:
            db.get(BackgroundOperation, operation_id).status = "completed"
        repeated = client.post("/api/v1/scan", headers=scan_headers, json={"sources": [source]})
        assert repeated.json()["operation_id"] == operation_id
        result = client.get("/api/v1/jobs", headers=first).json()["jobs"]
        assert len(result) == 1 and result[0]["match_score"] > 0, result
        assert client.get("/api/v1/jobs", headers=other).json()["jobs"] == []
        job_id = result[0]["id"]
        saved = client.get("/api/v1/profile", headers=first).json()["profile"]
        worker._generate_cv("pilot-1", {"job_ids": [job_id]}, saved)
        pdf_url = f"/api/v1/jobs/{job_id}/pdf"
        pdf = client.get(pdf_url, headers=first)
        assert pdf.status_code == 200 and pdf.content.startswith(b"%PDF-")
        assert client.get(pdf_url, headers=other).status_code == 404

        with SessionLocal.begin() as db:
            db.add_all([
                Job(user_id="pilot-1", title="Lower scored fixture", match_score=5),
                Job(user_id="pilot-1", title="Unscored fixture"),
            ])
        page = client.get("/api/v1/jobs?limit=1", headers=first).json()
        assert page["jobs"][0]["id"] == job_id and page["next_cursor"] == job_id
        following = client.get(f"/api/v1/jobs?limit=2&cursor={job_id}", headers=first).json()
        assert [job["match_score"] for job in following["jobs"]] == [5, 0]
        assert following["next_cursor"] is None
        assert client.get(f"/api/v1/jobs?cursor={job_id}", headers=other).status_code == 404
        with patch.dict(os.environ, {"JOBFLOW_SCAN_HOURLY_LIMIT": "1"}):
            exhausted = client.post("/api/v1/scan", headers=first, json={"sources": [source]})
        assert exhausted.status_code == 429 and int(exhausted.headers["retry-after"]) > 0

        deletion_user = {"Authorization": "Bearer pilot-12"}
        assert client.put("/api/v1/profile", json=profile, headers=deletion_user).status_code == 200
        with patch.object(account_lifecycle, "enabled", return_value=True):
            assert client.delete("/api/v1/account", headers=deletion_user).status_code == 202
        assert client.get("/api/v1/profile", headers=deletion_user).status_code == 403
        with patch.object(account_lifecycle, "_delete_identity") as firebase:
            account_lifecycle.delete_account("pilot-12")
            firebase.assert_called_once_with("pilot-12")
        with SessionLocal() as db:
            assert db.get(User, "pilot-12") is None
        assert client.get("/api/v1/profile", headers=deletion_user).status_code == 403

        started = perf_counter()
        with ThreadPoolExecutor(max_workers=20) as executor:
            timings = list(executor.map(
                lambda index: request_sample(client, first if index % 2 else other, index),
                range(200),
            ))
        elapsed = perf_counter() - started
        print(json.dumps({
            "accounts": 10000,
            "requests": len(timings),
            "concurrency": 20,
            "p95_ms": round(quantiles(timings, n=100)[94]),
            "requests_per_second": round(len(timings) / elapsed, 1),
            "ownership_pagination_quota_deletion_and_pdf": "passed",
        }))
        if "--queue" in sys.argv[1:]:
            verify_queue(client, source, profile)


if __name__ == "__main__":
    main_test()
