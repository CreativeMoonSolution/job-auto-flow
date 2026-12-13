"""Verify that only the configured Firebase identity can read the panel snapshot."""

import json
import os
import sys
from datetime import UTC, datetime, timedelta
from pathlib import Path
from tempfile import TemporaryDirectory
from types import SimpleNamespace
from unittest.mock import patch

from cryptography.hazmat.primitives import serialization
from cryptography.hazmat.primitives.asymmetric import rsa
from fastapi.testclient import TestClient
from google.auth import crypt, jwt

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
os.environ["FIREBASE_PROJECT_ID"] = "admin-test-project"
os.environ["JOBFLOW_ADMIN_UIDS"] = "admin-test-user"

import admin_panel
import auth


def signed_test():
    key = rsa.generate_private_key(public_exponent=65537, key_size=2048)
    signer = crypt.RSASigner.from_string(key.private_bytes(
        serialization.Encoding.PEM, serialization.PrivateFormat.PKCS8, serialization.NoEncryption(),
    ), key_id="synthetic-key")
    public_key = key.public_key().public_bytes(serialization.Encoding.PEM, serialization.PublicFormat.SubjectPublicKeyInfo)
    now = datetime.now(UTC)
    claims = {"sub": "admin-test-user", "email_verified": True, "aud": "admin-test-project",
              "iss": "https://securetoken.google.com/admin-test-project", "iat": int(now.timestamp()),
              "exp": int((now + timedelta(minutes=5)).timestamp())}

    def bearer(**changes):
        return {"Authorization": "Bearer " + jwt.encode(signer, {**claims, **changes}).decode()}

    certs = SimpleNamespace(status=200, data=json.dumps({"synthetic-key": public_key.decode()}).encode())
    endpoint = "/admin/api/status"
    with TemporaryDirectory() as directory, patch.object(auth, "_google_request", return_value=certs), \
            patch.object(admin_panel, "STATUS", Path(directory) / "status.json"), TestClient(admin_panel.app) as client:
        assert client.get("/admin").status_code == 200
        assert client.get(endpoint).status_code == 401
        assert client.get(endpoint, headers=bearer(sub="ordinary-user")).status_code == 403
        assert client.get(endpoint, headers=bearer(email_verified=False)).status_code == 403
        assert client.get(endpoint, headers=bearer(iss="https://securetoken.google.com/other")).status_code == 401
        assert client.get(endpoint, headers=bearer()).status_code == 503
        admin_panel.STATUS.write_text(json.dumps({"generated_at": now.isoformat(), "queue": []}))
        response = client.get(endpoint, headers=bearer())
        assert response.status_code == 200 and response.json()["stale"] is False
        assert response.headers["cache-control"] == "no-store"
        assert client.post(endpoint, headers=bearer()).status_code == 405
        admin_panel.STATUS.write_text(json.dumps({"generated_at": (now - timedelta(minutes=5)).isoformat()}))
        assert client.get(endpoint, headers=bearer()).json()["stale"] is True


if __name__ == "__main__":
    signed_test()
    print("Admin authorization and read-only status checks passed.")
