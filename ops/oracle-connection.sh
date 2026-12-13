connection_file=${JOBFLOW_CONNECTION_FILE:-${XDG_CONFIG_HOME:-$HOME/.config}/job-auto-flow/oracle.env}
if [[ -z "${JOBFLOW_SSH_TARGET:-}" && -r "$connection_file" ]]; then
    source "$connection_file"
fi

: "${JOBFLOW_SSH_TARGET:?Set JOBFLOW_SSH_TARGET in your environment or Oracle connection file}"
oracle_ssh=(ssh -F /dev/null -o BatchMode=yes -o ConnectTimeout=10
    -o IdentitiesOnly=yes -o StrictHostKeyChecking=yes
    -o ServerAliveInterval=30 -o ServerAliveCountMax=3
    -i "${JOBFLOW_SSH_KEY:-$HOME/.ssh/job-auto-flow-oci}" "$JOBFLOW_SSH_TARGET")
