#!/usr/bin/env bash
# Move idle local branches out of refs/heads so T3 can still list them.
# T3 fails workspace preparation once `git branch --list` or `git config --list`
# exceeds 1,000,000 bytes, and agent lanes leave one branch plus its
# branch.<name>.* config section behind per task. Archived tips stay reachable;
# restore one with
#   git update-ref refs/heads/<name> refs/archive/heads/<name>/<sha>
set -uo pipefail

max_age_days="${BRANCH_ARCHIVE_AGE_DAYS:-3}"
cutoff=$(($(date +%s) - max_age_days * 86400))
status=0

archive_repo() {
  local repo="$1" name sha date worktree common transaction="" archived=()
  # Ref names cannot contain ':', and the path takes the remainder of the line.
  while IFS=: read -r sha date name worktree; do
    # A checked-out branch belongs to a live or paused task.
    [ -z "$worktree" ] || continue
    [ "$date" -lt "$cutoff" ] || continue
    case "$name" in main | master) continue ;; esac
    # Keying the archive by tip keeps an earlier branch of the same name.
    transaction+="update refs/archive/heads/$name/$sha $sha"$'\n'
    # The observed tip guards the delete, so a branch that moves mid-run is kept.
    transaction+="delete refs/heads/$name $sha"$'\n'
    archived+=("$name")
  done < <(git -C "$repo" for-each-ref refs/heads \
    --format='%(objectname):%(committerdate:unix):%(refname:strip=2):%(worktreepath)')
  if [ "${#archived[@]}" -gt 0 ]; then
    printf '%s' "$transaction" | git -C "$repo" update-ref --stdin || return 1
    echo "Archived ${#archived[@]} branches in $repo."
  fi
  drop_orphan_branch_config "$repo"
}

# Drops branch.<name> sections whose branch no longer exists, including those
# left by an earlier run that stopped between the ref update and this step.
# `git config --remove-section` rewrites the whole file per branch, which takes
# minutes for thousands of sections and holds the lock lanes need, so rewrite
# it once under Git's own lockfile. Dropped sections are appended verbatim to
# archived-branch-config so tracking state can be pasted back on restore.
drop_orphan_branch_config() {
  local repo="$1" common live rc
  common=$(git -C "$repo" rev-parse --path-format=absolute --git-common-dir) || return 1
  # A failed listing must not read as "no branches" and drop every section.
  live=$(git -C "$repo" for-each-ref refs/heads --format='%(refname:strip=2)') || return 1
  (set -C && : >"$common/config.lock") 2>/dev/null || return 1
  awk -v dropped="$common/archived-branch-config" '
    FNR == NR { live[$0] = 1; next }
    /^[ \t]*\[/ {
      drop = 0
      if ($0 ~ /^[ \t]*\[branch "[^"\\]*"\][ \t]*$/) {
        name = $0
        sub(/^[ \t]*\[branch "/, "", name)
        sub(/"\][ \t]*$/, "", name)
        drop = !(name in live)
        changed += drop
      }
    }
    drop { print >>dropped; next }
    { print }
    END { exit changed ? 0 : 3 }
  ' <(printf '%s\n' "$live") "$common/config" >"$common/config.lock"
  rc=$?
  if [ "$rc" -eq 0 ]; then
    mv -f "$common/config.lock" "$common/config" || return 1
  else
    rm -f "$common/config.lock"
    [ "$rc" -eq 3 ] || return 1
  fi
}

if [ "$#" -eq 0 ]; then
  set -- "$HOME"/ghq/*/*/* "$HOME/dotfiles"
fi
for repo in "$@"; do
  # Linked worktrees share their main checkout's refs.
  [ -d "$repo/.git" ] || continue
  archive_repo "$repo" || status=1
done
exit "$status"
