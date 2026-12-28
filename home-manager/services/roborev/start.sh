#!/usr/bin/env bash
set -euo pipefail

ROBOREV_BIN="$1"
SERVER_ADDR="$2"
ENV_FILE="${HOME}/dotfiles/.env"

if [ -f "$ENV_FILE" ]; then
  set -a
  # shellcheck source=/dev/null
  . "$ENV_FILE"
  set +a
fi

# Prune dead locked roborev-ci-* worktree metadata whose checkout directory no
# longer exists on disk. `git worktree prune` skips locked entries, letting
# hundreds of dead metadata dirs slow down `git fetch` and `git worktree add`.
shopt -s nullglob
for wt_meta in "${HOME}/ghq/github.com"/*/*/.git/worktrees/roborev-ci-*; do
  [ -d "$wt_meta" ] || continue
  gitdir_file="${wt_meta}/gitdir"
  if [ ! -f "$gitdir_file" ]; then
    rm -rf "$wt_meta"
    continue
  fi
  target=$(tr -d '\r\n' <"$gitdir_file")
  if [ -z "$target" ] || [ ! -e "$target" ]; then
    rm -rf "$wt_meta"
  fi
done
shopt -u nullglob

# Keep SQLite in WAL mode so high-concurrency workers and read-only health
# probes do not serialize on journal locks.
REVIEWS_DB="${HOME}/.roborev/reviews.db"
if [ -f "$REVIEWS_DB" ] && command -v sqlite3 >/dev/null 2>&1; then
  sqlite3 "$REVIEWS_DB" 'PRAGMA busy_timeout=5000; PRAGMA journal_mode=WAL; PRAGMA synchronous=NORMAL;' >/dev/null 2>&1 || true
fi

# Reclaim the daemon port from any CLI-autostarted orphan roborev daemon so
# launchd/systemd does not crash-loop on "daemon already running". Match the
# generic daemon command rather than "$ROBOREV_BIN" because CLI autostart may
# resolve symlinks to a different binary path.
if command -v pkill >/dev/null 2>&1 && pkill -TERM -f '[r]oborev daemon run' 2>/dev/null; then
  for _ in 1 2 3 4 5; do
    pgrep -f '[r]oborev daemon run' >/dev/null 2>&1 || break
    sleep 0.2
  done
  pkill -KILL -f '[r]oborev daemon run' 2>/dev/null || true
fi

exec "$ROBOREV_BIN" daemon run --addr "$SERVER_ADDR"
