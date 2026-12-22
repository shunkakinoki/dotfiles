#!/usr/bin/env bash
# Removes stale entries from the T3 server's private TMPDIR. Agents inherit that
# TMPDIR, and nothing else cleans it.
set -uo pipefail

root="${T3_TMP_DIR:-$HOME/.t3/tmp}"
minutes="${T3_TMP_SWEEP_MINUTES:-120}"
[ -d "$root" ] || exit 0
status=0

# Heavy dependency, build-cache, and VCS object trees can hold hundreds of
# thousands of files. Test each directory's own mtime first so fresh installs
# or rebuilds still count as recent activity, then prune its subtree while
# continuing to inspect source files and git metadata (.git/HEAD, index, logs).
find_recent_entry() {
  local entry="$1" target="$1"
  if [ -d "$entry" ] && [ ! -L "$entry" ]; then
    target="$entry/."
  fi
  find "$target" \
    \( -newermt "-$minutes minutes" -print -quit \) \
    -o \( -type d \( \
    -name node_modules \
    -o -name .turbo \
    -o -name .next \
    -o -name .nuxt \
    -o -name .svelte-kit \
    -o -name .vite \
    -o -name .parcel-cache \
    -o -name .venv \
    -o -name venv \
    -o -name target \
    -o -name .cache \
    -o -name __pycache__ \
    -o -name .mypy_cache \
    -o -name .pytest_cache \
    -o -name .ruff_cache \
    -o -name .pnpm-store \
    -o -name .gradle \
    -o -name Pods \
    -o -name DerivedData \
    -o -path '*/.git/objects' \
    -o -path '*/.git/lfs/objects' \
    -o -path '*/.git/modules/*/objects' \
    \) -prune \) \
    2>/dev/null
}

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
  recent=$(find_recent_entry "$entry") || continue
  [ -n "$recent" ] && continue
  # Deleting needs owner access to every directory, which rm does not restore.
  # find does not follow symlinks here, so their targets keep their mode.
  find "$entry" -type d -user "$(id -u)" ! -perm -700 -exec chmod u+rwx {} \;
  rm -rf -- "$entry" || status=1
done < <(find "$root" -mindepth 1 -maxdepth 1 -print0)

exit "$status"
