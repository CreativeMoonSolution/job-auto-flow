"""Firebase Auth ilə JWT doğrulama + cari istifadəçi asılılığı.

Firebase ID tokeni Firebase-in açıq sertifikatları ilə yoxlanılır.
`aud` (audience) Firebase layihə identifikatoru olmalıdır.
"""

import os
from hashlib import sha256
from threading import local

from dotenv import load_dotenv
from fastapi import Depends, HTTPException, status
from fastapi.security import HTTPAuthorizationCredentials, HTTPBearer
from google.auth.transport import requests as google_requests
from google.oauth2 import id_token
from google.auth.exceptions import TransportError
import requests
from sqlalchemy.exc import IntegrityError
from sqlalchemy.orm import Session

import models
from operations import utcnow
from database import get_db

load_dotenv()

FIREBASE_PROJECT_ID = (os.getenv("FIREBASE_PROJECT_ID") or "").strip()

bearer_scheme = HTTPBearer(auto_error=False)
_transport = local()


def _google_request(url, method="GET", body=None, headers=None, **kwargs):
    if not hasattr(_transport, "request"):
        session = requests.Session()
        if os.getenv("JOB_RUNTIME") == "oci":
            from cachecontrol import CacheControl
            session = CacheControl(session)
        _transport.request = google_requests.Request(session=session)
    kwargs["timeout"] = 5
    return _transport.request(url, method=method, body=body, headers=headers, **kwargs)


def _verify_firebase_token(token: str) -> dict:
    if not FIREBASE_PROJECT_ID:
        raise HTTPException(
            status.HTTP_500_INTERNAL_SERVER_ERROR,
            "FIREBASE_PROJECT_ID təyin edilməyib",
        )
    if len(token) > 8192 or token.count(".") != 2:
        raise HTTPException(401, "Yanlış token")
    try:
        payload = id_token.verify_firebase_token(
            token, _google_request, FIREBASE_PROJECT_ID
        )
        if payload.get("iss") != f"https://securetoken.google.com/{FIREBASE_PROJECT_ID}":
            raise ValueError("Invalid Firebase issuer")
        if not isinstance(payload.get("sub"), str) or not 1 <= len(payload["sub"]) <= 128:
            raise ValueError("Invalid Firebase subject")
        return payload
    except TransportError:
        raise HTTPException(503, "Giriş xidməti müvəqqəti əlçatan deyil.") from None
    except (ValueError, TypeError):
        raise HTTPException(
            status.HTTP_401_UNAUTHORIZED, "Yanlış və ya müddəti bitmiş token"
        )


def _upsert_user(db: Session, payload: dict) -> models.User:
    uid = payload.get("sub")
    if not uid:
        raise HTTPException(status.HTTP_401_UNAUTHORIZED, "Token istifadəçisi yoxdur")
    user = db.query(models.User).filter(models.User.firebase_uid == uid).first()
    if not user:
        tombstone = db.get(models.DeletedAccount, sha256(uid.encode()).hexdigest())
        if tombstone and tombstone.expires_at > utcnow():
            raise HTTPException(403, "Hesab silinib.")
        user = models.User(
            firebase_uid=uid,
            email=payload.get("email"),
            name=payload.get("name"),
        )
        db.add(user)
        try:
            db.commit()
        except IntegrityError:
            db.rollback()
            user = db.query(models.User).filter(models.User.firebase_uid == uid).first()
            if user is None:
                raise
        else:
            db.refresh(user)
    return user


def verified_claims(credentials: HTTPAuthorizationCredentials = Depends(bearer_scheme)) -> dict:
    if credentials is None:
        raise HTTPException(status.HTTP_401_UNAUTHORIZED, "Giriş tələb olunur")
    return _verify_firebase_token(credentials.credentials)


def get_current_user(payload: dict = Depends(verified_claims), db: Session = Depends(get_db)) -> models.User:
    user = _upsert_user(db, payload)
    if user.deletion_requested_at:
        raise HTTPException(403, "Hesab silinmə mərhələsindədir.")
    return user
