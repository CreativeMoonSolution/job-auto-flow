#!/usr/bin/env bash
set -euo pipefail

repo_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
source "$repo_dir/ops/oracle-connection.sh"
cd "$repo_dir"

tar -czf - Dockerfile .dockerignore requirements.txt requirements.production.txt alembic.ini migrations \
    sources.txt static templates ./*.py compose.oci.yaml compose.oci.web.yaml compose.oci.production.yaml \
    ops/Caddyfile ops/verify_pilot.py |
    "${oracle_ssh[@]}" 'mkdir -p -m 0700 "$HOME/job-auto-flow-staging"; tar -xzf - -C "$HOME/job-auto-flow-staging"'

"${oracle_ssh[@]}" 'bash -s' <<'REMOTE'
set -euo pipefail
umask 077
cd "$HOME/job-auto-flow-staging"
exec 9>.staging.lock
flock -n 9

cat > .compose-check.env <<'ENV'
COMPOSE_PROJECT_NAME=job-auto-flow-production-check
JOBFLOW_RELEASE_TAG=check
POSTGRES_PASSWORD=compose-check
AI_SERVICE_TOKEN=compose-check
FIREBASE_PROJECT_ID=compose-check
JOBFLOW_FIREBASE_ADMIN_FILE=/tmp/not-used.json
JOBFLOW_COLLECTOR_DATABASE_URL=postgresql://collector@db/jobflow
JOBFLOW_WEB_SITE=staging.example.invalid
JOBFLOW_S3_ENDPOINT=https://storage.example.invalid
AWS_REGION=test
JOBFLOW_DOCUMENT_BUCKET=documents-check
JOBFLOW_BACKUP_BUCKET=backup-check
AWS_ACCESS_KEY_ID=compose-check
AWS_SECRET_ACCESS_KEY=compose-check
JOBFLOW_BACKUP_ACCESS_KEY_ID=compose-check
JOBFLOW_BACKUP_SECRET_ACCESS_KEY=compose-check
ENV
sudo -n docker compose --env-file .compose-check.env -f compose.oci.yaml -f compose.oci.web.yaml -f compose.oci.production.yaml config --quiet
sudo -n docker run --rm --network none -v "$PWD/ops/Caddyfile:/etc/caddy/Caddyfile:ro" \
    caddy:2.11-alpine caddy validate --config /etc/caddy/Caddyfile

sudo -n docker build --target worker -t jobflow-staging-worker:check .
db="jobflow_test_$(date +%s)_$$"
password=$(openssl rand -hex 24)
runtime=$(mktemp .staging-env.XXXXXXXX)
db_command=(sudo -n docker exec job-auto-flow-pilot-db-1)
cleanup() {
    "${db_command[@]}" dropdb --if-exists -U jobflow "$db"
    "${db_command[@]}" dropuser --if-exists -U jobflow "$db"
    unlink "$runtime"
}
trap cleanup EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM
sudo -n docker exec -i job-auto-flow-pilot-db-1 psql -U jobflow -d postgres -v ON_ERROR_STOP=1 -q <<SQL
CREATE ROLE "$db" LOGIN PASSWORD '$password';
CREATE DATABASE "$db" OWNER "$db";
SQL
cat > "$runtime" <<ENV
JOB_RUNTIME=oci
JOBFLOW_TEST_DATABASE=$db
JOBFLOW_CATALOG_MODE=scheduled
JOB_DOCUMENTS_DIR=/tmp/$db
DATABASE_URL=postgresql://$db:$password@db:5432/$db
AI_MODEL_SCOPE=public_vacancies
AI_SERVICE_URL=
ENV

sudo -n docker run --rm --init --network job-auto-flow-pilot_default --env-file "$runtime" \
    --memory 512m --memory-swap 1g --shm-size 96m \
    -v "$PWD/ops/verify_pilot.py:/app/verify_pilot.py:ro" \
    jobflow-staging-worker:check python verify_pilot.py --queue
REMOTE
