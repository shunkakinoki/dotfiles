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

exec "$ROBOREV_BIN" daemon run --addr "$SERVER_ADDR"
