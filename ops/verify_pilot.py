"""Exercise the Oracle API and Chromium against disposable data."""
import json
import os
import sys
from concurrent.futures import ThreadPoolExecutor
from datetime import UTC, datetime
from statistics import quantiles
from subprocess import Popen, TimeoutExpired
from time import perf_counter, sleep

from fastapi import HTTPException
from fastapi.testclient import TestClient
from sqlalchemy import text

test_db = os.environ["JOBFLOW_TEST_DATABASE"]
if not test_db.startswith("jobflow_test_"):
    raise SystemExit("Use a disposable test database.")
os.environ["DATABASE_URL"] = os.environ["DATABASE_URL"].rsplit("/", 1)[0] + "/" + test_db

import auth
import main
import worker
from app import app
from database import SessionLocal, engine, init_db
from models import BackgroundOperation, Job, Profile, SourceSnapshot


def verify_test_token(token):
    if token not in {f"pilot-{number}" for number in range(1, 12)}:
        raise HTTPException(401, "Invalid test token.")
    return {"sub": token}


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
    with Popen([sys.executable, "worker.py"], env={**os.environ, "AI_SERVICE_URL": ""}) as process:
        try:
            with ThreadPoolExecutor(max_workers=len(actors)) as executor:
                ids = list(executor.map(submit, actors))
            accepted = perf_counter()
            while perf_counter() - accepted < 180:
                with SessionLocal() as db:
                    finished = db.query(BackgroundOperation).filter(BackgroundOperation.id.in_(ids)).all()
                    statuses = [operation.status for operation in finished]
                assert "failed" not in statuses, statuses
                if len(statuses) == len(ids) and all(status == "completed" for status in statuses):
                    break
                assert process.poll() is None, "Worker exited before the queue drained."
                sleep(1)
            else:
                raise AssertionError("The queue did not drain within 180 seconds.")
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
            if process.poll() is None:
                process.terminate()
                try:
                    process.wait(timeout=10)
                except TimeoutExpired:
                    process.kill()


def main_test():
    if not engine.url.database.startswith("jobflow_test_") or not str(main.DOCUMENTS_DIR).startswith("/tmp/jobflow_test_"):
        raise SystemExit("Use a disposable PostgreSQL database and documents directory.")
    init_db()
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
        scan_request = client.post("/api/v1/scan", headers=first, json={"sources": [source]})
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
            "ownership_and_pdf": "passed",
        }))
        if "--queue" in sys.argv[1:]:
            verify_queue(client, source, profile)


if __name__ == "__main__":
    main_test()
