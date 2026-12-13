"""Durable self-service deletion, operated by the account worker."""
import hashlib
import os
from datetime import timedelta
from pathlib import Path

import google.auth
from google.auth.transport.requests import AuthorizedSession
from sqlalchemy import delete, select

import document_store
import main
import models
import operations
from database import SessionLocal


def subject_hash(uid: str) -> str:
    return hashlib.sha256(uid.encode()).hexdigest()


def enabled() -> bool:
    credential_file = os.getenv("GOOGLE_APPLICATION_CREDENTIALS", "")
    return bool(os.getenv("FIREBASE_PROJECT_ID") and (
        os.getenv("JOBFLOW_ACCOUNT_DELETION") == "enabled"
        or (credential_file and Path(credential_file).is_file())
    ))


def _delete_identity(uid: str):
    project = os.environ["FIREBASE_PROJECT_ID"]
    credentials, _ = google.auth.default(scopes=["https://www.googleapis.com/auth/identitytoolkit"])
    with AuthorizedSession(credentials) as session:
        result = session.post(
            "https://identitytoolkit.googleapis.com/v1/accounts:delete",
            json={"localId": uid, "targetProjectId": project}, timeout=(5, 20),
        )
    if not result.ok:
        if result.status_code in (400, 404) and result.json().get("error", {}).get("message") == "USER_NOT_FOUND":
            return
        raise RuntimeError(f"Firebase deletion failed with HTTP {result.status_code}.")


def delete_account(user_id: str):
    with SessionLocal() as db:
        user = db.get(models.User, user_id)
        if user is None:
            return
        if not user.deletion_requested_at:
            raise RuntimeError("Account deletion was not requested.")
        uid = user.firebase_uid
        documents = db.execute(select(models.Job.id, models.Job.document_key)
                               .where(models.Job.user_id == user_id)).all()
    _delete_identity(uid)
    for job_id, key in documents:
        document_store.remove(main.DOCUMENTS_DIR, job_id, key)
    with SessionLocal.begin() as db:
        user = db.get(models.User, user_id, with_for_update=True)
        if user is None:
            return
        db.merge(models.DeletedAccount(subject_hash=subject_hash(uid),
                                       expires_at=operations.utcnow() + timedelta(hours=2)))
        db.execute(delete(models.Application).where(models.Application.user_id == user_id))
        db.execute(delete(models.ScannedUrl).where(models.ScannedUrl.user_id == user_id))
        db.delete(user)
