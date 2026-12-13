#!/usr/bin/env bash
set -euo pipefail

: "${JOBFLOW_ANDROID_APPLICATION_ID:?Set the final Android application ID}"
: "${JOBFLOW_API_ORIGIN:?Set the HTTPS API origin}"
: "${JOBFLOW_ANDROID_KEYSTORE:?Set the Android upload keystore path}"
: "${JOBFLOW_ANDROID_STORE_PASSWORD:?Set the Android keystore password}"
: "${JOBFLOW_ANDROID_KEY_ALIAS:?Set the Android upload key alias}"
: "${JOBFLOW_ANDROID_KEY_PASSWORD:?Set the Android upload key password}"

[[ "$JOBFLOW_API_ORIGIN" =~ ^https://[^/?#@]+$ ]]
[[ "$JOBFLOW_ANDROID_APPLICATION_ID" =~ ^[a-z][a-z0-9_]*(\.[a-z][a-z0-9_]*)+$ ]]
[[ "$JOBFLOW_ANDROID_APPLICATION_ID" != com.example.* && -s "$JOBFLOW_ANDROID_KEYSTORE" ]]

cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../mobile"
python3 - "$JOBFLOW_ANDROID_APPLICATION_ID" <<'PY'
import json
import sys
from pathlib import Path

config = json.loads(Path("android/app/google-services.json").read_text())
clients = config["client"]
if not any(row["client_info"]["android_client_info"]["package_name"] == sys.argv[1] for row in clients):
    raise SystemExit("Android Firebase config does not match the production package ID.")
PY
export ORG_GRADLE_PROJECT_jobflowApplicationId="$JOBFLOW_ANDROID_APPLICATION_ID"
"${FLUTTER_BIN:-flutter}" build appbundle --release "--dart-define=API_BASE_URL=$JOBFLOW_API_ORIGIN"
