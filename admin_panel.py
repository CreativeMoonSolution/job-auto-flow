"""Private, read-only operations panel served independently of the application."""

import json
import os
from datetime import UTC, datetime
from pathlib import Path
from urllib.parse import urlsplit

from fastapi import Depends, FastAPI, HTTPException
from fastapi.responses import FileResponse, RedirectResponse

from auth import FIREBASE_PROJECT_ID, verified_claims

ASSETS = Path(__file__).with_name("static") / "admin"
STATUS = Path(os.getenv("JOBFLOW_ADMIN_STATUS", "/run/jobflow-status/status.json"))
CONFIG = Path(os.getenv("JOBFLOW_ADMIN_FIREBASE_CONFIG", "/run/jobflow-config/firebase.json"))
ADMIN_UIDS = frozenset(uid.strip() for uid in os.getenv("JOBFLOW_ADMIN_UIDS", "").split(",") if uid.strip())

app = FastAPI(docs_url=None, redoc_url=None, openapi_url=None)


def firebase_config():
    config = json.loads(CONFIG.read_text())
    keys = ("apiKey", "authDomain", "projectId", "appId", "messagingSenderId")
    if not all(isinstance(config.get(key), str) and config[key] for key in keys):
        raise ValueError("Invalid Firebase web configuration.")
    domain = urlsplit(f"https://{config['authDomain']}")
    if (config["projectId"] != FIREBASE_PROJECT_ID or ":web:" not in config["appId"]
            or domain.hostname != f"{FIREBASE_PROJECT_ID}.firebaseapp.com"
            or domain.netloc != domain.hostname or domain.path or domain.query or domain.fragment):
        raise ValueError("The panel requires the matching Firebase Web application and Auth domain.")
    return {key: config[key] for key in keys}


@app.middleware("http")
async def security_headers(request, call_next):
    response = await call_next(request)
    response.headers.update({
        "Cache-Control": "no-store",
        "X-Content-Type-Options": "nosniff",
        "Referrer-Policy": "no-referrer",
        "Cross-Origin-Opener-Policy": "same-origin-allow-popups",
        "Content-Security-Policy": (
            "default-src 'none'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'; "
            "script-src 'self' https://www.gstatic.com https://apis.google.com; style-src 'self'; "
            "connect-src 'self' https://*.googleapis.com https://www.gstatic.com; "
            "frame-src https://*.firebaseapp.com https://accounts.google.com;"
        ),
    })
    return response


def require_admin(claims: dict = Depends(verified_claims)):
    if claims.get("sub") not in ADMIN_UIDS or claims.get("email_verified") is not True:
        raise HTTPException(403, "Bu hesabın admin girişinə icazəsi yoxdur.")


@app.get("/healthz")
def health():
    if not ADMIN_UIDS:
        raise HTTPException(503, "Panel sazlanmayıb.")
    firebase_config()
    return {"ok": True}


@app.get("/")
def home():
    return RedirectResponse("/admin")


@app.get("/admin", response_class=FileResponse)
def index():
    return FileResponse(ASSETS / "index.html")


@app.get("/admin/panel.js", response_class=FileResponse)
def javascript():
    return FileResponse(ASSETS / "panel.js", media_type="text/javascript")


@app.get("/admin/panel.css", response_class=FileResponse)
def stylesheet():
    return FileResponse(ASSETS / "panel.css", media_type="text/css")


@app.get("/admin/api/config")
def public_config():
    return firebase_config()


@app.get("/admin/api/status", dependencies=[Depends(require_admin)])
def status():
    try:
        snapshot = json.loads(STATUS.read_text())
        age = (datetime.now(UTC) - datetime.fromisoformat(snapshot["generated_at"])).total_seconds()
    except (OSError, ValueError, TypeError, KeyError):
        raise HTTPException(503, "Sistem göstəriciləri hazırda əlçatan deyil.") from None
    return {**snapshot, "stale": age > 180 or age < -60}
