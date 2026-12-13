#!/usr/bin/env bash
set -euo pipefail

worker_mode=${1:-api}
if [[ "$worker_mode" != api && "$worker_mode" != --with-worker ]]; then
    printf 'İstifadə: %s [--with-worker]\n' "$0" >&2
    exit 2
fi

repo_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
source "$repo_dir/ops/oracle-connection.sh"

cd "$repo_dir"
firebase_project_id=$(
    python3 -c 'import json, sys; print(json.load(sys.stdin)["project_info"]["project_id"])' \
        < mobile/android/app/google-services.json
)
if [[ ! "$firebase_project_id" =~ ^[a-z][a-z0-9-]{4,28}[a-z0-9]$ ]]; then
    printf 'Android konfiqurasiyasındakı Firebase layihə ID-si etibarsızdır.\n' >&2
    exit 1
fi

printf 'Tətbiq faylları VM-ə köçürülür.\n'
tar -czf - Dockerfile .dockerignore requirements.txt requirements.production.txt alembic.ini migrations \
    compose.oci.yaml compose.oci.micro.yaml sources.txt static templates ./*.py ops/verify-pilot.sh ops/verify_pilot.py |
    "${oracle_ssh[@]}" 'mkdir -p -m 0700 "$HOME/job-auto-flow-pilot" && umask 022 && tar -xzf - -C "$HOME/job-auto-flow-pilot"'

"${oracle_ssh[@]}" "bash -s -- $firebase_project_id $worker_mode" <<'REMOTE'
set -euo pipefail
umask 077

cd "$HOME/job-auto-flow-pilot"
exec 9>.deploy.lock
flock 9

if [[ -z "$(swapon --noheadings --show=NAME)" ]]; then
    printf 'VM-də 2 GiB swap aktiv edilir.\n'
    swap_file=/var/lib/job-auto-flow/swapfile
    sudo -n install -d -m 0700 /var/lib/job-auto-flow
    if ! sudo -n test -s "$swap_file"; then
        sudo -n install -m 0600 /dev/null "$swap_file"
        sudo -n fallocate -l 2G "$swap_file"
        sudo -n mkswap "$swap_file"
    fi
    sudo -n swapon "$swap_file"
fi
swap_file=/var/lib/job-auto-flow/swapfile
if sudo -n test -s "$swap_file" && ! grep -q -F "$swap_file" /etc/fstab; then
    printf '%s none swap sw,nofail 0 0\n' "$swap_file" | sudo -n tee -a /etc/fstab >/dev/null
fi

if ! sudo -n docker compose version >/dev/null 2>&1; then
    printf 'Docker və Compose quraşdırılır.\n'
    sudo -n apt-get -o Acquire::Retries=3 update
    sudo -n env DEBIAN_FRONTEND=noninteractive apt-get -o Acquire::Retries=3 \
        install -y docker.io docker-buildx docker-compose-v2
fi
sudo -n systemctl enable --now docker

if [[ ! -e .env.oci ]]; then
    postgres_password=$(openssl rand -hex 32)
    ai_service_token=$(openssl rand -hex 32)
    temporary_env=$(mktemp .env.oci.XXXXXX)
    trap 'rm -f -- "$temporary_env"' EXIT
    {
        printf 'POSTGRES_PASSWORD=%s\n' "$postgres_password"
        printf 'AI_SERVICE_TOKEN=%s\n' "$ai_service_token"
        printf 'FIREBASE_PROJECT_ID=%s\n' "$1"
    } > "$temporary_env"
    mv -- "$temporary_env" .env.oci
    trap - EXIT
fi

compose=(sudo -n docker compose --parallel 1 --env-file .env.oci -f compose.oci.yaml -f compose.oci.micro.yaml)
if [[ -f compose.oci.web.yaml ]]; then
    compose+=(-f compose.oci.web.yaml)
fi

printf 'API və AI servisi imicləri hazırlanır.\n'
"${compose[@]}" build api ai
if [[ "$2" == --with-worker ]]; then
    printf 'Chromium ilə skan worker-i hazırlanır.\n'
    "${compose[@]}" build worker
fi
"${compose[@]}" up -d --no-build --wait --wait-timeout 240 db ai
"${compose[@]}" run --rm --no-deps -T api alembic upgrade head
if ! "${compose[@]}" up -d --no-deps --no-build --wait --wait-timeout 240 api; then
    "${compose[@]}" ps -a db api || true
    "${compose[@]}" logs --no-color --tail 80 api || true
    exit 1
fi

if [[ "$2" == --with-worker ]]; then
    if ! "${compose[@]}" up -d --no-deps --no-build --wait --wait-timeout 240 worker; then
        "${compose[@]}" ps -a worker || true
        "${compose[@]}" logs --no-color --tail 80 worker || true
        exit 1
    fi
fi
"${compose[@]}" ps
printf 'API və PostgreSQL bağlantısının yoxlanışı\n'
python3 -c 'from urllib.request import urlopen; print(urlopen("http://127.0.0.1:8000/healthz", timeout=15).read().decode())'
REMOTE
