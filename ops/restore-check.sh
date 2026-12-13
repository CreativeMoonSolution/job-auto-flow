#!/usr/bin/env bash
set -euo pipefail
umask 077
archive=${1:?Encrypted backup archive required}
certificate=${2:?Decryption certificate required}
private_key=${3:?Decryption private key required}
repo_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
source "$repo_dir/ops/oracle-connection.sh"

directory=$(mktemp -d)
cleanup() {
    find "$directory" -maxdepth 1 -type f -delete
    rmdir "$directory"
}
trap cleanup EXIT

openssl cms -decrypt -binary -inform DER -in "$archive" -recip "$certificate" -inkey "$private_key" -out "$directory/backup.tar"
tar -xOf "$directory/backup.tar" database.dump > "$directory/database.dump"
tar -xOf "$directory/backup.tar" documents.tar > "$directory/documents.tar"
python3 - "$directory/documents.tar" "$directory/documents.ids" <<'PY'
import re
import sys
import tarfile
from pathlib import Path

with tarfile.open(sys.argv[1]) as tar:
    documents = tar.getmembers()
    ids = set()
    for document in documents:
        if not document.isfile() or not re.fullmatch(r"(?:\./)?[A-Za-z0-9_-]+\.pdf", document.name):
            raise SystemExit("Backup contains an invalid document entry.")
        stream = tar.extractfile(document)
        if not stream or stream.read(5) != b"%PDF-":
            raise SystemExit("Backup contains an invalid PDF.")
        job_id = Path(document.name).stem
        if job_id in ids:
            raise SystemExit("Backup contains duplicate PDF entries.")
        ids.add(job_id)
    Path(sys.argv[2]).write_text("".join(f"{job_id}\n" for job_id in sorted(ids)))
    print(f"Validated {len(documents)} PDF documents in encrypted backup.")
PY
"${oracle_ssh[@]}" 'set -euo pipefail
    restore_db="jobflow_restore_$(date +%s)_$$"
    db_container=job-auto-flow-pilot-db-1
    sudo -n docker exec "$db_container" createdb -U jobflow "$restore_db"
    trap '\''sudo -n docker exec "$db_container" dropdb -U jobflow "$restore_db"'\'' EXIT
    sudo -n docker exec -i "$db_container" pg_restore -U jobflow -d "$restore_db" --no-owner --no-acl --exit-on-error
    sudo -n docker exec -i "$db_container" psql -X -v ON_ERROR_STOP=1 -U jobflow -d "$restore_db" -At <<'\''SQL'\''
SELECT count(*) FROM jobs;
SELECT id FROM jobs WHERE cv_ready AND COALESCE(length(pdf_b64), 0) = 0 ORDER BY id;
SQL
' < "$directory/database.dump" > "$directory/restored-jobs"
python3 - "$directory/restored-jobs" "$directory/documents.ids" <<'PY'
import sys
from pathlib import Path

job_count, *required = Path(sys.argv[1]).read_text().splitlines()
archived = set(Path(sys.argv[2]).read_text().splitlines())
if missing := set(required) - archived:
    raise SystemExit(f"Backup omits {len(missing)} PDFs required by restored job records.")
print(f"Restored {int(job_count)} job records and verified {len(required)} external PDF references.")
PY
