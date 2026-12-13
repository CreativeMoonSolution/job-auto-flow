import hashlib

from sqlalchemy import select
from sqlalchemy.dialects.postgresql import insert

from models import Vacancy

PUBLIC_FIELDS = ("source", "title", "company", "raw_text", "posted_at", "salary")


def upsert(db, vacancies):
    rows = {}
    for item in vacancies:
        url = (item.get("job_url") or "").rstrip("/")
        if url:
            rows[url] = {
                "id": hashlib.md5(url.encode(), usedforsecurity=False).hexdigest(),
                "url": url, **{field: item.get(field) or "" for field in PUBLIC_FIELDS},
            }
    if not rows:
        return {}
    statement = insert(Vacancy).values([rows[url] for url in sorted(rows)])
    db.execute(statement.on_conflict_do_update(index_elements=[Vacancy.url], set_={
        field: getattr(statement.excluded, field) for field in PUBLIC_FIELDS
    }))
    return dict(db.execute(select(Vacancy.url, Vacancy.id).where(Vacancy.url.in_(rows))).all())
