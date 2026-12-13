#!/usr/bin/env bash
set -euo pipefail
umask 077

archive_dir=${1:?backup directory required}
recipient=${2:?recipient certificate required}
compose=(docker compose --env-file .env.oci -f compose.oci.yaml -f compose.oci.micro.yaml)
mkdir -p -m 0700 -- "$archive_dir"
exec 9>"$archive_dir/.lock"
flock -n 9

staging=$(mktemp -d "$archive_dir/.backup.XXXXXXXX")
trap 'find "$staging" -maxdepth 1 -type f -delete; rmdir "$staging"' EXIT
stamp=$(date -u +%Y%m%dT%H%M%SZ)
destination="$archive_dir/job-auto-flow-$stamp.cms"

"${compose[@]}" exec -T db pg_dump --no-owner --no-acl -U jobflow -d jobflow -Fc > "$staging/database.dump"
"${compose[@]}" exec -T api sh -eu -c '
    cd /app/documents
    find . -maxdepth 1 -type f -name "*.pdf" -print0 | tar --null --files-from=- -cf -
' > "$staging/documents.tar"
tar -C "$staging" -cf - database.dump documents.tar |
    openssl cms -encrypt -binary -aes-256-gcm -outform DER -stream -recip "$recipient" \
        -out "$staging/backup.cms"
mv -T -- "$staging/backup.cms" "$destination"
printf '%s\n' "$destination"
