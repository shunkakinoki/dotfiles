#!/usr/bin/env bash
# Removes stale entries from the T3 server's private TMPDIR. Agents inherit that
# TMPDIR, and nothing else cleans it.
set -uo pipefail

root="${T3_TMP_DIR:-$HOME/.t3/tmp}"
minutes="${T3_TMP_SWEEP_MINUTES:-1440}"
[ -d "$root" ] || exit 0
status=0

# Open files, working directories, and command lines that name an entry keep
# it. Processes exit during the scan, so find's status cannot gate the sweep.
in_use=$(
  find /proc/[0-9]*/cwd /proc/[0-9]*/fd -maxdepth 1 -lname "$root/*" -printf '%l\n' 2>/dev/null
  pgrep -af -- "$root/"
)

while IFS= read -r -d '' entry; do
  case "${entry##*/}" in
  # The server's process launcher listens here; losing it breaks every spawn.
  effect-proxy-*) continue ;;
  esac
  if [ -n "$in_use" ] && grep -qF -- "$entry" <<<"$in_use"; then
    continue
  fi
  # A tool can keep writing inside a directory whose own mtime stays old.
  # A scan that fails partway cannot prove the tree is idle, so keep it.
  recent=$(find "$entry" -newermt "-$minutes minutes" -print -quit 2>/dev/null) || continue
  [ -n "$recent" ] && continue
  rm -rf -- "$entry" || status=1
done < <(find "$root" -mindepth 1 -maxdepth 1 -print0)

exit "$status"
