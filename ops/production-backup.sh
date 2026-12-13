#!/usr/bin/env bash
set -euo pipefail
umask 077
destination=${1:?Local staging directory for encrypted archives required}
certificate=${2:?Backup recipient certificate required}
retain_days=${JOBFLOW_LOCAL_BACKUP_DAYS:-14}
[[ "$retain_days" =~ ^[1-9][0-9]*$ ]]
cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.."
export COMPOSE_PROJECT_NAME=job-auto-flow-production
export JOBFLOW_RELEASE_TAG
JOBFLOW_RELEASE_TAG=$(cat .secrets/live-revision)
compose=(docker compose --env-file "${JOBFLOW_PRODUCTION_ENV:-.env.production}" -f compose.oci.yaml -f compose.oci.web.yaml -f compose.oci.production.yaml)

mkdir -p -m 0700 -- "$destination"
exec 9>"$destination/.lock"
flock -n 9
stage=$(mktemp -d "$destination/.backup.XXXXXXXX")
trap 'find "$stage" -maxdepth 1 -type f -delete; rmdir "$stage"' EXIT
archive=job-auto-flow-$(date -u +%Y%m%dT%H%M%SZ).cms

coproc EXPORTER { "${compose[@]}" exec -T db psql -X -qAt -v ON_ERROR_STOP=1 -U jobflow -d jobflow; }
exporter_pid=$EXPORTER_PID
printf '%s\n' 'BEGIN ISOLATION LEVEL REPEATABLE READ READ ONLY;' 'SELECT pg_export_snapshot();' >&"${EXPORTER[1]}"
IFS= read -r snapshot <&"${EXPORTER[0]}"
[[ "$snapshot" =~ ^[[:xdigit:]]+-[[:xdigit:]]+-[0-9]+$ ]]
"${compose[@]}" exec -T db pg_dump --snapshot="$snapshot" --no-owner --no-acl -U jobflow -d jobflow -Fc > "$stage/database.dump"
"${compose[@]}" exec -T -e "JOBFLOW_BACKUP_SNAPSHOT=$snapshot" api python - < ops/archive-documents.py > "$stage/documents.tar"
printf '%s\n' 'COMMIT;' '\q' >&"${EXPORTER[1]}"
wait "$exporter_pid"
tar -C "$stage" -cf - database.dump documents.tar |
    openssl cms -encrypt -binary -aes-256-gcm -outform DER -stream -recip "$certificate" -out "$stage/$archive"
mv -T "$stage/$archive" "$destination/$archive"

"${compose[@]}" run --rm --no-deps -T backup-uploader python -c '
import os, sys
import document_store
bucket = os.environ["JOBFLOW_BACKUP_BUCKET"]
key = "backups/" + sys.argv[1]
document_store.client().upload_fileobj(sys.stdin.buffer, bucket, key)
document_store.client().head_object(Bucket=bucket, Key=key)
' "$archive" < "$destination/$archive"
touch "$destination/$archive.uploaded"
while IFS= read -r -d '' receipt; do
    previous=${receipt%.uploaded}
    if [[ -f "$previous" ]]; then
        unlink "$previous"
    fi
    unlink "$receipt"
done < <(find "$destination" -maxdepth 1 -type f -name 'job-auto-flow-*.cms.uploaded' -mtime "+$retain_days" -print0)
