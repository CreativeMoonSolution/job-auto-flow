from fastapi import HTTPException
from sqlalchemy import select
from sqlalchemy.orm import Session

from models import BackgroundOperation, User


def describe(operation: BackgroundOperation) -> dict:
    result = {"id": operation.id, "kind": operation.kind, "status": operation.status}
    if operation.kind == "scan":
        result["progress"] = operation.payload.get("progress") or {
            "total": len(operation.payload.get("input", {}).get("sources", [])),
            "processed": 0,
            "current_source": None,
        }
    return result


def enqueue(db: Session, user_id: str, kind: str, data: dict, profile: dict) -> BackgroundOperation:
    db.execute(select(User.id).where(User.id == user_id).with_for_update()).scalar_one()
    active = db.scalars(
        select(BackgroundOperation).where(
            BackgroundOperation.user_id == user_id,
            BackgroundOperation.kind == kind,
            BackgroundOperation.status.in_(("queued", "running")),
        )
    ).first()
    if active:
        if active.payload["input"] != data:
            raise HTTPException(409, "Bu tip iş artıq növbədədir və ya icra olunur.")
        return active

    payload = {"input": data, "profile": profile}
    if kind == "scan":
        payload["progress"] = {"total": len(data["sources"]), "processed": 0, "current_source": None}
    operation = BackgroundOperation(user_id=user_id, kind=kind, payload=payload)
    db.add(operation)
    db.commit()
    db.refresh(operation)
    return operation
