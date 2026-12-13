"""Write the small, non-personal status snapshot used by the private panel."""

import json
import os
from datetime import UTC, datetime
from pathlib import Path
from subprocess import SubprocessError, run
from tempfile import NamedTemporaryFile

ROOT = Path("/var/lib/job-auto-flow/admin-status")
PROJECT = os.getenv("JOBFLOW_ADMIN_PROJECT", "job-auto-flow-pilot")
PRODUCTION = PROJECT == "job-auto-flow-production"
BACKUPS = Path("/var/lib/job-auto-flow") / ("production-backups" if PRODUCTION else "backups")
SERVICES = ("web", "api", "db", "worker", "ai") + (("collector", "worker-cv") if PRODUCTION else ())


def service_status():
    fields = "{{.Name}} {{.State.Status}} {{if .State.Health}}{{.State.Health.Status}}{{else}}none{{end}}"
    result = run(["docker", "inspect", "--format", fields,
                  *(f"{PROJECT}-{service}-1" for service in SERVICES)],
                 capture_output=True, text=True, timeout=8)
    containers = dict((name.lstrip("/"), (state, health))
                      for name, state, health in (line.split() for line in result.stdout.splitlines()))
    services = []
    for service in SERVICES:
        state, health = containers.get(f"{PROJECT}-{service}-1", ("missing", "none"))
        services.append({"name": service, "state": state, "health": health})
    return services


def database_status():
    refresh_failed = "refresh_failed" if PRODUCTION else "null::boolean"
    query = f"""
        BEGIN READ ONLY;
        SET LOCAL statement_timeout = '4s';
        SELECT json_build_object(
            'queue', COALESCE((SELECT json_agg(summary ORDER BY kind, status) FROM (
                SELECT kind, status, count(*) AS count,
                    min(created_at) AT TIME ZONE 'UTC' AS oldest_at
                FROM public.background_operations GROUP BY kind, status
            ) summary), '[]'::json),
            'sources', COALESCE((SELECT json_agg(summary ORDER BY source) FROM (
                SELECT source, refreshed_at AT TIME ZONE 'UTC' AS refreshed_at,
                    {refresh_failed} AS refresh_failed FROM public.source_snapshots
            ) summary), '[]'::json)
        );
        COMMIT;
    """
    result = run(["docker", "exec", f"{PROJECT}-db-1", "psql", "-XqAt", "-U", "jobflow", "-d", "jobflow",
                  "-v", "ON_ERROR_STOP=1", "-c", query], capture_output=True, text=True, check=True, timeout=8)
    return json.loads(result.stdout)


def backup_status(now):
    pattern = "job-auto-flow-*.cms.uploaded" if PRODUCTION else "job-auto-flow-*.cms"
    stamp = max((path.stat().st_mtime for path in BACKUPS.glob(pattern) if path.is_file()), default=None)
    return {
        "mode": "offsite" if PRODUCTION else "vm_encrypted",
        "latest_at": datetime.fromtimestamp(stamp, UTC).isoformat() if stamp is not None else None,
        "stale": stamp is None or now.timestamp() - stamp > 25 * 3600,
    }


def main():
    now = datetime.now(UTC)
    snapshot = {"generated_at": now.isoformat(), "environment": "production" if PRODUCTION else "pilot"}
    try:
        snapshot["services"] = service_status()
    except (OSError, ValueError, SubprocessError):
        snapshot["services"] = None
    try:
        snapshot.update(database_status())
    except (OSError, ValueError, SubprocessError):
        snapshot.update(queue=None, sources=None)
    try:
        snapshot["backup"] = backup_status(now)
    except OSError:
        snapshot["backup"] = None
    with NamedTemporaryFile("w", dir=ROOT, delete=False) as temporary:
        name = temporary.name
        try:
            json.dump(snapshot, temporary, ensure_ascii=False)
            temporary.flush()
            os.fchmod(temporary.fileno(), 0o644)
            os.replace(name, ROOT / "status.json")
        finally:
            Path(name).unlink(missing_ok=True)


if __name__ == "__main__":
    main()
