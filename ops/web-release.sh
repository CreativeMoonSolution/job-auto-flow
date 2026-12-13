#!/usr/bin/env bash
set -euo pipefail

configuration=${1:?Provide the production Firebase web config JSON file}
configuration=$(realpath -- "$configuration")
cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.."
revision=$(git rev-parse HEAD)
[[ -z "$(git status --porcelain)" ]]
firebase_config=$(python3 - "$configuration" <<'PY'
import json
import sys
from pathlib import Path

config = json.loads(Path(sys.argv[1]).read_text())
keys = ("apiKey", "appId", "messagingSenderId", "projectId", "authDomain")
if not all(isinstance(config.get(key), str) and config[key] for key in keys) or ":web:" not in config["appId"]:
    sys.exit("Provide the Firebase configuration for a Web app.")
print(json.dumps({key: config[key] for key in keys}, separators=(",", ":")))
PY
)
mkdir -p web/releases
if [[ -e "web/releases/$revision" ]]; then
    printf 'A web artifact already exists for %s\n' "$revision" >&2
    exit 1
fi
(
    cd mobile
    "${FLUTTER_BIN:-flutter}" build web --release --no-web-resources-cdn \
        "--dart-define=FIREBASE_WEB_CONFIG=$firebase_config"
)
stage=$(mktemp -d web/releases/.build.XXXXXXXX)
chmod 0755 "$stage"
cp -a mobile/build/web/. "$stage/"
printf '%s\n' "$firebase_config" | python3 -c 'import json,sys; print(json.load(sys.stdin)["projectId"])' > "$stage/firebase-project"
mv -T "$stage" "web/releases/$revision"
