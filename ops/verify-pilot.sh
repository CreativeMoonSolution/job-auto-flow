#!/usr/bin/env bash
set -euo pipefail

compose=(sudo -n docker compose --env-file .env.oci -f compose.oci.yaml -f compose.oci.micro.yaml)
db="jobflow_test_$(date +%s)_$$"
"${compose[@]}" exec -T db createdb -U jobflow "$db"
trap '"${compose[@]}" exec -T db dropdb -U jobflow "$db"' EXIT

"${compose[@]}" run --rm --no-deps -T \
    -e "JOBFLOW_TEST_DATABASE=$db" -e "JOB_DOCUMENTS_DIR=/tmp/$db" \
    -e AI_SERVICE_URL= \
    -v "$PWD/ops/verify_pilot.py:/app/verify_pilot.py:ro" \
    worker python verify_pilot.py "$@"
