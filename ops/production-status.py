"""Return a non-PII status snapshot and fail on configured alert thresholds."""
import json
import os
import sys

from sqlalchemy import func, select

from database import SessionLocal
from models import BackgroundOperation, SourceSnapshot
from operations import utcnow
from scan_notify import _sources


def main():
    with SessionLocal() as db:
        grouped = db.execute(select(
            BackgroundOperation.kind, BackgroundOperation.status,
            func.count(), func.min(BackgroundOperation.created_at),
        ).group_by(BackgroundOperation.kind, BackgroundOperation.status)).all()
        sources = db.execute(select(
            SourceSnapshot.source, SourceSnapshot.refreshed_at, SourceSnapshot.refresh_failed,
        )).all()
    now = utcnow()
    queue = [{
        "kind": kind, "status": status, "count": count,
        "oldest_age_seconds": max(0, int((now - oldest).total_seconds())),
    } for kind, status, count, oldest in grouped]
    freshness = [{"source": source, "age_seconds": max(0, int((now - updated).total_seconds())),
                  "refresh_failed": failed} for source, updated, failed in sources]
    threshold = int(os.getenv("JOBFLOW_MAX_QUEUE_WAIT", "300"))
    alerts = [
        f"{item['kind']} queue exceeds {threshold}s"
        for item in queue if item["status"] == "queued" and item["oldest_age_seconds"] > threshold
    ]
    alerts += [
        f"{item['source']} has stale or failed refresh"
        for item in freshness if item["refresh_failed"] or item["age_seconds"] > 28800
    ]
    alerts += [f"{source} has no catalog snapshot" for source in sorted(set(_sources()) - {row.source for row in sources})]
    if any(item["kind"] == "delete_account" and item["status"] == "failed" for item in queue):
        alerts.append("An account deletion requires attention")
    print(json.dumps({"queue": queue, "sources": freshness, "alerts": alerts}, ensure_ascii=False))
    return bool(alerts)


if __name__ == "__main__":
    sys.exit(main())
