#!/usr/bin/env bash
set -euo pipefail

repo_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
source "$repo_dir/ops/oracle-connection.sh"

remote_script=$(cat <<'PY'
import json
import os
import re
import sys
import tempfile
from pathlib import Path

path = Path.home() / 'job-auto-flow-pilot/.env.oci'
new = json.load(sys.stdin)
keys = {'AI_MODEL_NAME', 'AI_MODEL_BASE_URL', 'AI_MODEL_API_KEY', 'AI_MODEL_SCOPE'}
if new.keys() != keys or new['AI_MODEL_SCOPE'] != 'public_vacancies':
    raise SystemExit('Invalid Gemini configuration.')
if not re.fullmatch(r'[A-Za-z0-9_.-]+', new['AI_MODEL_NAME']):
    raise SystemExit('Invalid Gemini model name.')
if not re.fullmatch(r'[A-Za-z0-9_.-]+', new['AI_MODEL_API_KEY']):
    raise SystemExit('Invalid Gemini API key.')
if new['AI_MODEL_BASE_URL'].rstrip('/') != 'https://generativelanguage.googleapis.com/v1beta/openai':
    raise SystemExit('Unexpected Gemini endpoint.')
retained = [
    line for line in path.read_text().splitlines()
    if line.partition('=')[0].strip() not in keys
]
with tempfile.NamedTemporaryFile(mode='w', dir=path.parent, prefix='.env.oci.', delete=False) as temp:
    try:
        temp.write('\n'.join([*retained, *(f'{key}={value}' for key, value in new.items())]) + '\n')
        temp.flush()
        os.fsync(temp.fileno())
        os.replace(temp.name, path)
    finally:
        Path(temp.name).unlink(missing_ok=True)
print('Gemini configuration staged with public vacancy scope.')
PY
)
printf -v remote 'umask 077 && cd "$HOME/job-auto-flow-pilot" && flock .deploy.lock python3 -c %q' "$remote_script"
"${JOBFLOW_PYTHON:-$repo_dir/.venv/bin/python}" - "$repo_dir/.env" <<'PY' | "${oracle_ssh[@]}" "$remote"
import json
import sys
from dotenv import dotenv_values

legacy = dotenv_values(sys.argv[1])
json.dump({
    "AI_MODEL_NAME": legacy.get("LLM_MODEL_NAME") or "",
    "AI_MODEL_BASE_URL": legacy.get("LLM_BASE_URL") or "",
    "AI_MODEL_API_KEY": legacy.get("LLM_API_KEY") or "",
    "AI_MODEL_SCOPE": "public_vacancies",
}, sys.stdout)
PY
