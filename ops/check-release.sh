#!/usr/bin/env bash
set -euo pipefail

cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.."
git diff --check
for script in ops/*.sh; do bash -n "$script"; done
python3 -m py_compile ./*.py migrations/env.py migrations/versions/*.py ops/*.py
cd mobile
"${FLUTTER_BIN:-flutter}" analyze
"${FLUTTER_BIN:-flutter}" test
