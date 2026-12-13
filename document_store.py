"""Private PDF storage with a local fallback for existing pilot documents."""
import os
from functools import lru_cache
from pathlib import Path
from urllib.parse import urlsplit

from fastapi.responses import FileResponse, StreamingResponse


def bucket():
    return os.getenv("JOBFLOW_DOCUMENT_BUCKET", "").strip()


@lru_cache(maxsize=1)
def client():
    import boto3
    from botocore.config import Config

    endpoint = os.getenv("JOBFLOW_S3_ENDPOINT", "")
    if endpoint and urlsplit(endpoint).scheme != "https":
        raise RuntimeError("Object storage endpoint must use HTTPS.")
    return boto3.client(
        "s3", endpoint_url=endpoint or None,
        config=Config(connect_timeout=5, read_timeout=20, s3={"addressing_style": "path"}),
    )


def publish(path: Path, documents: Path, user_id: str, job_id: str) -> str | None:
    if bucket():
        key = f"cv/{user_id}/{job_id}.pdf"
        with path.open("rb") as pdf:
            client().put_object(Bucket=bucket(), Key=key, Body=pdf, ContentType="application/pdf")
        return key
    path.replace(documents / f"{job_id}.pdf")
    return None


def serve(documents: Path, job_id: str, key: str | None):
    headers = {"Cache-Control": "private, no-store"}
    if key:
        from botocore.exceptions import ClientError

        if not bucket():
            raise RuntimeError("Document bucket is required for stored PDFs.")
        try:
            result = client().get_object(Bucket=bucket(), Key=key)
        except ClientError as error:
            if error.response["Error"]["Code"] in {"NoSuchKey", "404"}:
                return None
            raise
        body = result["Body"]

        def content():
            try:
                yield from body.iter_chunks()
            finally:
                body.close()

        headers["Content-Length"] = str(result["ContentLength"])
        return StreamingResponse(content(), media_type="application/pdf", headers=headers)
    document = documents / f"{job_id}.pdf"
    if document.is_file():
        return FileResponse(document, media_type="application/pdf", headers=headers)
    return None


def remove(documents: Path, job_id: str, key: str | None):
    if key:
        if not bucket():
            raise RuntimeError("Document bucket is required to delete stored PDFs.")
        client().delete_object(Bucket=bucket(), Key=key)
    (documents / f"{job_id}.pdf").unlink(missing_ok=True)
