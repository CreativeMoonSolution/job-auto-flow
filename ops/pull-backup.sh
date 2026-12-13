#!/usr/bin/env bash
set -euo pipefail
umask 077

target=${1:?SSH target required}
identity=${2:?SSH identity required}
destination=${3:?local backup directory required}
ssh_args=(-F /dev/null -o BatchMode=yes -o ConnectTimeout=10
    -o IdentitiesOnly=yes -o StrictHostKeyChecking=yes -i "$identity" "$target")
mkdir -p -m 0700 -- "$destination"
exec 9>"$destination/.lock"
flock -n 9

latest=$(ssh "${ssh_args[@]}" 'sudo -n find /var/lib/job-auto-flow/backups -maxdepth 1 -type f -name "job-auto-flow-*.cms" -printf "%f\n" | sort | tail -n 1')
[[ "$latest" =~ ^job-auto-flow-[0-9]{8}T[0-9]{6}Z\.cms$ ]]
archive="$destination/$latest"
if [[ -s "$archive" ]]; then
    printf '%s\n' "$archive"
    exit 0
fi

partial="$archive.partial"
ssh "${ssh_args[@]}" "sudo -n cat /var/lib/job-auto-flow/backups/$latest" > "$partial"
test -s "$partial"
mv -T -- "$partial" "$archive"
printf '%s\n' "$archive"
