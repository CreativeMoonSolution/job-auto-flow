import hashlib
import json
import os
from datetime import UTC, datetime, timedelta
from uuid import uuid4

from fastapi import HTTPException
from sqlalchemy import and_, or_, select
from sqlalchemy.dialects.postgresql import insert
from sqlalchemy.orm import Session

from models import BackgroundOperation, RequestQuota, User

MAX_ATTEMPTS = 4
LEASE_DURATION = timedelta(seconds=90)


def utcnow():
    return datetime.now(UTC).replace(tzinfo=None)


def consume_quota(db: Session, user_id: str, action: str):
    default = {"scan": 10, "cv": 10, "cv_import": 10}[action]
    limit = max(1, int(os.getenv(f"JOBFLOW_{action.upper()}_HOURLY_LIMIT", default)))
    window = utcnow().replace(minute=0, second=0, microsecond=0)
    quota = insert(RequestQuota).values(user_id=user_id, action=action, window_start=window, count=1)
    accepted = db.scalar(quota.on_conflict_do_update(
        index_elements=[RequestQuota.user_id, RequestQuota.action, RequestQuota.window_start],
        set_={"count": RequestQuota.count + 1}, where=RequestQuota.count < limit,
    ).returning(RequestQuota.count))
    if accepted is None:
        retry_after = max(1, int((window + timedelta(hours=1) - utcnow()).total_seconds()) + 1)
        raise HTTPException(429, "Bu saat üçün sorğu limiti dolub.", headers={"Retry-After": str(retry_after)})


def describe(operation: BackgroundOperation) -> dict:
    result = {"id": operation.id, "kind": operation.kind, "status": operation.status}
    if operation.kind == "scan":
        result["progress"] = operation.payload.get("progress") or {
            "total": len(operation.payload.get("input", {}).get("sources", [])),
            "processed": 0,
            "current_source": None,
        }
    return result


def enqueue(db: Session, user_id: str, kind: str, data: dict, profile: dict, key: str | None = None) -> BackgroundOperation:
    user = db.scalars(select(User).where(User.id == user_id).with_for_update()).one_or_none()
    if not user or user.deletion_requested_at:
        raise HTTPException(403, "Hesab silinmə mərhələsindədir.")
    request_hash = hashlib.sha256(json.dumps(data, sort_keys=True).encode()).hexdigest()
    if key:
        previous = db.scalar(select(BackgroundOperation).where(
            BackgroundOperation.user_id == user_id, BackgroundOperation.kind == kind,
            BackgroundOperation.idempotency_key == key,
        ))
        if previous:
            if previous.request_hash != request_hash:
                raise HTTPException(409, "Bu sorğu açarı fərqli məlumat üçün istifadə edilib.")
            return previous
    active = db.scalars(
        select(BackgroundOperation).where(
            BackgroundOperation.user_id == user_id,
            BackgroundOperation.kind == kind,
            BackgroundOperation.status.in_(("queued", "running")),
        )
    ).first()
    if active:
        if active.payload["input"] != data or (key and active.idempotency_key not in (None, key)):
            raise HTTPException(409, "Bu tip iş artıq növbədədir və ya icra olunur.")
        if key and not active.idempotency_key:
            active.idempotency_key = key
            active.request_hash = request_hash
            db.commit()
        return active

    consume_quota(db, user_id, kind)
    payload = {"input": data, "profile": profile}
    if kind == "scan":
        payload["progress"] = {"total": len(data["sources"]), "processed": 0, "current_source": None}
    operation = BackgroundOperation(user_id=user_id, kind=kind, payload=payload,
                                    idempotency_key=key, request_hash=request_hash)
    db.add(operation)
    db.commit()
    db.refresh(operation)
    return operation


def claim(db: Session, kinds: tuple[str, ...], now: datetime):
    eligible = or_(
        and_(BackgroundOperation.status == "queued", or_(
            BackgroundOperation.available_at.is_(None), BackgroundOperation.available_at <= now,
        )),
        and_(BackgroundOperation.status == "running", or_(
            BackgroundOperation.lease_until.is_(None), BackgroundOperation.lease_until <= now,
        )),
    )
    for operation in db.scalars(select(BackgroundOperation).where(
        BackgroundOperation.kind.in_(kinds), eligible,
    ).order_by(BackgroundOperation.created_at, BackgroundOperation.id).limit(10).with_for_update(skip_locked=True)):
        if operation.attempts >= MAX_ATTEMPTS:
            finish(operation, "failed")
            continue
        operation.status = "running"
        operation.attempts += 1
        operation.lease_until = now + LEASE_DURATION
        operation.lease_token = uuid4().hex
        return operation
    return None


def owns_lease(db: Session, lease: tuple[str, str] | None) -> bool:
    if lease is None:
        return True
    operation_id, token = lease
    return db.scalar(select(BackgroundOperation.id).where(
        BackgroundOperation.id == operation_id,
        BackgroundOperation.lease_token == token,
        BackgroundOperation.lease_until > utcnow(),
    ).with_for_update()) is not None


def finish(operation: BackgroundOperation, status: str):
    operation.status = status
    operation.lease_until = None
    operation.lease_token = None
    operation.available_at = None
    progress = operation.payload.get("progress")
    operation.payload = {"progress": {**progress, "current_source": None}} if progress else {}


def retry(operation: BackgroundOperation):
    if operation.attempts >= MAX_ATTEMPTS:
        finish(operation, "failed")
        return
    operation.status = "queued"
    operation.lease_token = None
    operation.lease_until = None
    operation.available_at = utcnow() + timedelta(seconds=10 * 2 ** (operation.attempts - 1))
