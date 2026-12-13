#!/usr/bin/env bash
set -euo pipefail

source "$(dirname -- "${BASH_SOURCE[0]}")/oracle-connection.sh"
local_port=${1:-18088}
[[ "$local_port" =~ ^[1-9][0-9]{0,4}$ && "$local_port" -le 65535 ]]
printf 'Admin panel: http://localhost:%s/admin\n' "$local_port"
exec "${oracle_ssh[@]:0:${#oracle_ssh[@]}-1}" -o ExitOnForwardFailure=yes -N \
    -L "127.0.0.1:$local_port:127.0.0.1:8088" "$JOBFLOW_SSH_TARGET"
