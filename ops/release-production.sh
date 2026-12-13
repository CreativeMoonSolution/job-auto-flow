#!/usr/bin/env bash
set -euo pipefail

cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.."
source_file=${JOBFLOW_PRODUCTION_ENV:-.env.production}
[[ -s "$source_file" ]]
revision=${2:-$(git rev-parse HEAD)}
[[ "$revision" =~ ^[a-f0-9]{40}$ ]]
export JOBFLOW_RELEASE_TAG="$revision"
export COMPOSE_PROJECT_NAME=job-auto-flow-production
compose=(docker compose --env-file "$source_file" -f compose.oci.yaml -f compose.oci.web.yaml -f compose.oci.production.yaml)
services=(ai api worker worker-cv collector web)
install -d -m 0700 .secrets
exec 9>.secrets/release.lock
flock 9
"${compose[@]}" config --quiet
"${compose[@]}" config --format json | python3 -c '
import json, re, sys
site = json.load(sys.stdin)["services"]["web"]["environment"]["JOBFLOW_WEB_SITE"]
if not re.fullmatch(r"(?:https://)?[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)+", site):
    sys.exit("Production requires a public DNS hostname and HTTPS.")
'
[[ -s "web/releases/$revision/index.html" ]]
"${compose[@]}" config --format json | python3 -c '
import json, pathlib, sys
project = json.load(sys.stdin)["services"]["api"]["environment"]["FIREBASE_PROJECT_ID"]
if pathlib.Path(sys.argv[1]).read_text().strip() != project:
    sys.exit("The web artifact and API must use the same Firebase project.")
' "web/releases/$revision/firebase-project"

record_release() {
    local previous pending
    previous=$(cat .secrets/live-revision 2>/dev/null || true)
    if [[ -n "$previous" && "$previous" != "$revision" ]]; then
        printf '%s\n' "$previous" > .secrets/previous-revision
    fi
    pending="web/.current-$revision-$$"
    ln -s "releases/$revision" "$pending"
    mv -Tf "$pending" web/current
    printf '%s\n' "$revision" > .secrets/live-revision.new
    mv -Tf .secrets/live-revision.new .secrets/live-revision
}

case ${1:-} in
    deploy)
        [[ "$revision" == "$(git rev-parse HEAD)" && -z "$(git status --porcelain)" ]]
        "${compose[@]}" build api ai worker
        "${compose[@]}" up -d --no-build --wait db
        "${compose[@]}" run --rm --no-deps -T api alembic upgrade head
        "${compose[@]}" exec -T db psql -U jobflow -d jobflow -v ON_ERROR_STOP=1 <<'SQL'
GRANT CONNECT ON DATABASE jobflow TO jobflow_collector;
GRANT USAGE ON SCHEMA public TO jobflow_collector;
GRANT SELECT, INSERT, UPDATE ON vacancies, source_snapshots TO jobflow_collector;
SQL
        "${compose[@]}" up -d --no-build --wait --wait-timeout 240 "${services[@]}"
        record_release
        ;;
    rollback)
        [[ $# == 2 ]]
        docker image inspect "${COMPOSE_PROJECT_NAME}-api:$revision" >/dev/null
        docker image inspect "${COMPOSE_PROJECT_NAME}-worker:$revision" >/dev/null
        docker image inspect "${COMPOSE_PROJECT_NAME}-ai:$revision" >/dev/null
        "${compose[@]}" run --rm --no-deps -T api python -c 'from database import verify_schema; verify_schema()'
        "${compose[@]}" up -d --no-build --wait --wait-timeout 240 "${services[@]}"
        record_release
        ;;
    *)
        printf 'Usage: %s deploy | rollback <commit>\n' "$0" >&2
        exit 2
        ;;
esac
