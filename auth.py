"""Firebase Auth ilə JWT doğrulama + cari istifadəçi asılılığı.

Firebase ID tokeni Firebase-in açıq sertifikatları ilə yoxlanılır.
`aud` (audience) Firebase layihə identifikatoru olmalıdır.
"""

import os

from dotenv import load_dotenv
from fastapi import Depends, HTTPException, status
from fastapi.security import HTTPAuthorizationCredentials, HTTPBearer
from google.auth.transport import requests as google_requests
from google.oauth2 import id_token
from sqlalchemy.exc import IntegrityError
from sqlalchemy.orm import Session

import models
from database import get_db

load_dotenv()

FIREBASE_PROJECT_ID = (os.getenv("FIREBASE_PROJECT_ID") or "").strip()

bearer_scheme = HTTPBearer(auto_error=False)


def _verify_firebase_token(token: str) -> dict:
    if not FIREBASE_PROJECT_ID:
        raise HTTPException(
            status.HTTP_500_INTERNAL_SERVER_ERROR,
            "FIREBASE_PROJECT_ID təyin edilməyib",
        )
    try:
        payload = id_token.verify_firebase_token(
            token, google_requests.Request(), FIREBASE_PROJECT_ID
        )
        if payload.get("iss") != f"https://securetoken.google.com/{FIREBASE_PROJECT_ID}":
            raise ValueError("Invalid Firebase issuer")
        if not isinstance(payload.get("sub"), str) or not 1 <= len(payload["sub"]) <= 128:
            raise ValueError("Invalid Firebase subject")
        return payload
    except Exception:
        raise HTTPException(
            status.HTTP_401_UNAUTHORIZED, "Yanlış və ya müddəti bitmiş token"
        )


def _upsert_user(db: Session, payload: dict) -> models.User:
    uid = payload.get("sub")
    if not uid:
        raise HTTPException(status.HTTP_401_UNAUTHORIZED, "Token istifadəçisi yoxdur")
    user = db.query(models.User).filter(models.User.firebase_uid == uid).first()
    if not user:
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


def get_current_user(
    credentials: HTTPAuthorizationCredentials = Depends(bearer_scheme),
    db: Session = Depends(get_db),
) -> models.User:
    """Endpoint-lər üçün istifadə et: `user: User = Depends(get_current_user)`."""
    if credentials is None:
        raise HTTPException(status.HTTP_401_UNAUTHORIZED, "Giriş tələb olunur")
    payload = _verify_firebase_token(credentials.credentials)
    return _upsert_user(db, payload)
