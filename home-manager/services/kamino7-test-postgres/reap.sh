#!/usr/bin/env bash
# Drop orphaned etest_* scratch databases with zero active sessions older than 2 hours.
set -euo pipefail

CONTAINER_NAME="${KAMINO7_TEST_POSTGRES_CONTAINER:-kamino7-test-postgres}"
MAX_AGE="${KAMINO7_TEST_POSTGRES_REAP_AGE:-2 hours}"

CONTAINERS="$(docker ps --format '{{.Names}}')"
grep -qx "$CONTAINER_NAME" <<<"$CONTAINERS" || {
  status=$?
  if (( status == 1 )); then
    exit 0
  fi
  exit "$status"
}

DBS="$(
  docker exec "$CONTAINER_NAME" psql -U postgres -Atc "
    SELECT d.datname
    FROM pg_database d
    WHERE d.datname LIKE 'etest_%'
      AND NOT EXISTS (
        SELECT 1 FROM pg_stat_activity a
        WHERE a.datname = d.datname AND a.pid <> pg_backend_pid()
      )
      AND (pg_stat_file('base/' || d.oid || '/PG_VERSION', true)).modification < now() - interval '${MAX_AGE}';
  "
)"

status=0
for db in $DBS; do
  if [[ $db =~ ^etest_[a-zA-Z0-9_]+$ ]]; then
    docker exec "$CONTAINER_NAME" psql -U postgres -c "DROP DATABASE IF EXISTS \"$db\" WITH (FORCE);" >/dev/null || status=$?
  fi
done
exit "$status"
