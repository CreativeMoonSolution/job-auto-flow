FROM python:3.12-slim-bookworm AS runtime
WORKDIR /app
ENV PYTHONDONTWRITEBYTECODE=1 PYTHONUNBUFFERED=1
RUN groupadd --gid 10001 jobflow && useradd --uid 10001 --gid jobflow --create-home jobflow

FROM runtime AS ai
RUN pip install --no-cache-dir fastapi uvicorn openai
COPY ai_service.py vacancy_skills.py ./
USER jobflow
CMD ["uvicorn", "ai_service:app", "--host", "0.0.0.0", "--port", "8000"]

FROM runtime AS backend
COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt \
    && mkdir output documents \
    && chown jobflow:jobflow output documents

FROM scratch AS source
COPY *.py sources.txt /app/
COPY static /app/static
COPY templates /app/templates

FROM backend AS api
COPY --from=source /app/ ./
USER jobflow
CMD ["uvicorn", "app:app", "--host", "0.0.0.0", "--port", "8000"]

FROM backend AS worker
ENV PLAYWRIGHT_BROWSERS_PATH=/opt/playwright
RUN apt-get update \
    && apt-get install -y --no-install-recommends libatomic1 \
    && playwright install --with-deps --only-shell chromium \
    && rm -rf /var/lib/apt/lists/*
COPY --from=source /app/ ./
USER jobflow
CMD ["python", "worker.py"]
