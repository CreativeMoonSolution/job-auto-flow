"""Stream the PDFs referenced by the current database into a tar archive."""
import base64
import io
import os
import sys
import tarfile
from uuid import UUID

from sqlalchemy import select, text

import document_store
import main
from database import SessionLocal
from models import Job


def write_archive():
    with SessionLocal() as session, tarfile.open(fileobj=sys.stdout.buffer, mode="w|") as archive:
        if snapshot := os.environ.get("JOBFLOW_BACKUP_SNAPSHOT"):
            session.execute(text("SET TRANSACTION ISOLATION LEVEL REPEATABLE READ, READ ONLY"))
            session.execute(text("SET TRANSACTION SNAPSHOT :snapshot"), {"snapshot": snapshot})
        jobs = session.execute(select(Job.id, Job.document_key, Job.pdf_b64).where(
            Job.cv_ready.is_(True),
        )).yield_per(20)
        for job_id, key, inline_pdf in jobs:
            if str(UUID(job_id)) != job_id:
                raise RuntimeError("A document has an invalid job identifier.")
            local_pdf = main.DOCUMENTS_DIR / f"{job_id}.pdf"
            if key:
                result = document_store.client().get_object(Bucket=document_store.bucket(), Key=key)
                try:
                    metadata = tarfile.TarInfo(f"{job_id}.pdf")
                    metadata.size = result["ContentLength"]
                    archive.addfile(metadata, result["Body"])
                finally:
                    result["Body"].close()
            elif local_pdf.is_file():
                archive.add(local_pdf, arcname=f"{job_id}.pdf", recursive=False)
            elif inline_pdf:
                content = base64.b64decode(inline_pdf, validate=True)
                metadata = tarfile.TarInfo(f"{job_id}.pdf")
                metadata.size = len(content)
                archive.addfile(metadata, io.BytesIO(content))
            else:
                raise RuntimeError("A ready CV has no stored PDF.")


if __name__ == "__main__":
    write_archive()
