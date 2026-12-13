#!/usr/bin/env bash
set -euo pipefail

if (( $# > 1 )); then
    printf 'İstifadə: %s [firebase-web-config.json]\n' "$0" >&2
    exit 2
fi
repo_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
flutter=${FLUTTER_BIN:-$HOME/flutter-3.50.0/bin/flutter}
source "$repo_dir/ops/oracle-connection.sh"

build_args=(build web --no-web-resources-cdn)
if (( $# )); then
    firebase_config=$(python3 - "$1" "$repo_dir/mobile/android/app/google-services.json" <<'PY'
import json
import sys
from pathlib import Path

config = json.loads(Path(sys.argv[1]).read_text())
android = json.loads(Path(sys.argv[2]).read_text())
keys = ("apiKey", "appId", "messagingSenderId", "projectId", "authDomain")
if not all(isinstance(config.get(key), str) and config[key] for key in keys) or ":web:" not in config["appId"]:
    sys.exit("Firebase Web tətbiqinin firebaseConfig JSON-u lazımdır.")
if config["projectId"] != android["project_info"]["project_id"]:
    sys.exit("Android və veb eyni Firebase layihəsindən istifadə etməlidir.")
print(json.dumps({key: config[key] for key in keys}, separators=(",", ":")))
PY
    )
    build_args+=("--dart-define=FIREBASE_WEB_CONFIG=$firebase_config")
fi

cd "$repo_dir/mobile"
"$flutter" "${build_args[@]}"
cd "$repo_dir"
tar -czf - compose.oci.web.yaml ops/Caddyfile |
    "${oracle_ssh[@]}" 'cd "$HOME/job-auto-flow-pilot" && tar -xzf -'

tar -czf - -C mobile/build web |
    "${oracle_ssh[@]}" 'set -eu
        cd "$HOME/job-auto-flow-pilot"
        stage=$(mktemp -d .web-build.XXXXXXXX)
        tar -xzf - -C "$stage"
        test -s "$stage/web/index.html"
        mkdir -p web
        mv "$stage/web" "web/${stage#.}"
        rmdir "$stage"
        ln -s "${stage#.}" "web/$stage"
        mv -Tf "web/$stage" web/current
    '

"${oracle_ssh[@]}" 'set -eu
    cd "$HOME/job-auto-flow-pilot"
    sudo -n docker compose --env-file .env.oci -f compose.oci.yaml -f compose.oci.micro.yaml \
        -f compose.oci.web.yaml up -d --no-deps --force-recreate --wait web
    web_port=$(sudo -n docker port job-auto-flow-pilot-web-1 80/tcp | cut -d: -f2)
    curl --retry 8 --retry-delay 2 --max-time 5 --fail --silent --show-error \
        "http://127.0.0.1:$web_port/healthz"
    printf "\n"
'
