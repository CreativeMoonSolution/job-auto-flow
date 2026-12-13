#!/usr/bin/env bash
set -euo pipefail
cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.."
export COMPOSE_PROJECT_NAME=job-auto-flow-production
export JOBFLOW_RELEASE_TAG
JOBFLOW_RELEASE_TAG=$(cat .secrets/live-revision)
compose=(docker compose --profile production-workers --env-file "${JOBFLOW_PRODUCTION_ENV:-.env.production}" -f compose.oci.yaml -f compose.oci.web.yaml -f compose.oci.production.yaml)

for service in db api ai worker worker-cv collector; do
    container=$("${compose[@]}" ps -q "$service")
    if [[ -z "$container" || "$(docker inspect --format '{{.State.Health.Status}}' "$container")" != healthy ]]; then
        printf 'Unhealthy or missing service: %s\n' "$service" >&2
        exit 1
    fi
done

"${compose[@]}" exec -T api python - < ops/production-status.py

backup_directory=${JOBFLOW_BACKUP_DIRECTORY:-/var/lib/job-auto-flow/production-backups}
if ! find "$backup_directory" -maxdepth 1 -type f -name '*.uploaded' -mmin -1500 -print -quit | read -r _; then
    printf 'No confirmed off-host backup in the last 25 hours.\n' >&2
    exit 1
fi
