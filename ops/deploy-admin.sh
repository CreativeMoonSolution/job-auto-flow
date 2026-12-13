#!/usr/bin/env bash
set -euo pipefail

repo_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
source "$repo_dir/ops/oracle-connection.sh"
config=${1:-${XDG_CONFIG_HOME:-$HOME/.config}/job-auto-flow/firebase-web-config.json}
admin_uid=${JOBFLOW_ADMIN_UID:-}
[[ -z "$admin_uid" || "$admin_uid" =~ ^[A-Za-z0-9_-]{1,128}$ ]]
project=$(python3 - "$config" <<'PY'
import json
import re
import sys
from pathlib import Path

config = json.loads(Path(sys.argv[1]).read_text())
keys = ("projectId", "authDomain", "apiKey", "appId", "messagingSenderId")
if not all(isinstance(config.get(key), str) and config[key] for key in keys):
    sys.exit("Complete Firebase Web configuration is required.")
if (not re.fullmatch(r"[a-z][a-z0-9-]{4,28}[a-z0-9]", config["projectId"])
        or config["authDomain"] != f"{config['projectId']}.firebaseapp.com"
        or ":web:" not in config["appId"]):
    sys.exit("The Firebase Web application and default Auth domain must match.")
print(config["projectId"])
PY
)
cd "$repo_dir"
tar -czf - Dockerfile .dockerignore requirements.txt requirements.production.txt alembic.ini migrations \
    sources.txt static templates ./*.py compose.oci.admin.yaml ops/admin-host-status.py \
    ops/systemd/job-auto-flow-admin-status.{service,timer} |
    "${oracle_ssh[@]}" 'mkdir -p -m 0700 "$HOME/job-auto-flow-admin" && tar -xzf - -C "$HOME/job-auto-flow-admin"'
"${oracle_ssh[@]}" 'umask 077; cat > "$HOME/job-auto-flow-admin/firebase.json"' < "$config"

"${oracle_ssh[@]}" "bash -s -- '$project' '$admin_uid'" <<'REMOTE'
set -euo pipefail
umask 077
cd "$HOME/job-auto-flow-admin"
exec 9>.deploy.lock
flock -n 9

project=$1
uid=$2
pilot_project=$(sudo -n docker exec job-auto-flow-pilot-api-1 printenv FIREBASE_PROJECT_ID)
[[ "$project" == "$pilot_project" ]]
sudo -n install -d -m 0755 /etc/job-auto-flow/admin /usr/local/lib/job-auto-flow /var/lib/job-auto-flow/admin-status
env_file=/etc/job-auto-flow/admin/admin.env
if [[ -n "$uid" ]] || ! sudo -n test -s "$env_file"; then
    if [[ -z "$uid" ]]; then
        uid=$(sudo -n docker exec job-auto-flow-pilot-db-1 psql -XqAt -v ON_ERROR_STOP=1 -U jobflow -d jobflow -c '
            SELECT firebase_uid FROM users
            WHERE email IS NOT NULL AND firebase_uid IS NOT NULL
              AND EXISTS (SELECT 1 FROM profiles WHERE profiles.user_id = users.id);
        ')
    fi
    if [[ ! "$uid" =~ ^[A-Za-z0-9_-]{1,128}$ ]]; then
        printf 'Set JOBFLOW_ADMIN_UID to the intended Firebase account UID.\n' >&2
        exit 1
    fi
    new_env=$(mktemp .admin.XXXXXXXX)
    printf 'FIREBASE_PROJECT_ID=%s\nJOBFLOW_ADMIN_UIDS=%s\n' "$project" "$uid" > "$new_env"
    sudo -n install -m 0600 "$new_env" "$env_file"
    unlink "$new_env"
fi

sudo -n docker build --target admin -t job-auto-flow-admin:pilot .
sudo -n install -m 0644 firebase.json /etc/job-auto-flow/admin/firebase.json
sudo -n install -m 0644 ops/admin-host-status.py /usr/local/lib/job-auto-flow/admin-host-status.py
sudo -n install -m 0644 ops/systemd/job-auto-flow-admin-status.{service,timer} /etc/systemd/system/
sudo -n systemctl daemon-reload
sudo -n systemctl start job-auto-flow-admin-status.service
sudo -n systemctl enable --now job-auto-flow-admin-status.timer
sudo -n docker compose -p job-auto-flow-admin -f compose.oci.admin.yaml --env-file "$env_file" up -d --no-build --wait --wait-timeout 90

origin=http://127.0.0.1:8088
curl -fsS --max-time 5 "$origin/healthz"
test "$(curl -sS --max-time 5 -o /dev/null -w '%{http_code}' "$origin/admin/api/status")" = 401
test "$(curl -sS --max-time 5 -o /dev/null -w '%{http_code}' -H 'Authorization: Bearer invalid' "$origin/admin/api/status")" = 401
# A three-part invalid token exercises the real Google certificate request and cache.
test "$(curl -sS --max-time 10 -o /dev/null -w '%{http_code}' -H 'Authorization: Bearer eyJhbGciOiJSUzI1NiJ9.e30.AA' "$origin/admin/api/status")" = 401
curl -fsS --max-time 5 "$origin/admin" > /dev/null
printf '\nPrivate admin service verified.\n'
REMOTE
