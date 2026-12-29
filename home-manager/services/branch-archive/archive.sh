#!/usr/bin/env bash
# Move idle local branches out of refs/heads so T3 can still list them.
# T3 fails workspace preparation once `git branch --list` or `git config --list`
# exceeds 1,000,000 bytes, and agent lanes leave one branch plus its
# branch.<name>.* config section behind per task. Archived tips stay reachable;
# restore one with
#   git update-ref refs/heads/<name> refs/archive/heads/<name>/<sha>
set -uo pipefail

max_age_days="${BRANCH_ARCHIVE_AGE_DAYS:-3}"
lock_wait_seconds="${BRANCH_ARCHIVE_LOCK_WAIT_SECONDS:-60}"
cutoff=$(($(date +%s) - max_age_days * 86400))
status=0

# A partial clone answers a read of a missing commit by downloading history from
# its remote, and one lost commit fails a listing that prints commit dates.
export GIT_NO_LAZY_FETCH=1
export GIT_ALLOW_PROTOCOL=none

archive_repo() {
  local repo="$1" refs dates name sha date worktree updates=() missing=0
  local error i ref common
  refs=$(git -C "$repo" for-each-ref refs/heads \
    --format='%(objectname):%(refname:strip=2):%(worktreepath)') || return 1
  if [ -n "$refs" ]; then
    dates=$(printf '%s\n' "$refs" | cut -d: -f1 | sort -u |
      git -C "$repo" rev-list --missing=allow-any --ignore-missing --no-walk \
        --no-commit-header --format='%H:%ct' --stdin) || return 1
    # Ref names cannot contain ':', and the path takes the remainder of the line.
    while IFS=: read -r sha date name worktree; do
      [ -n "$sha" ] || continue
      if [ -z "$date" ]; then
        missing=$((missing + 1))
        continue
      fi
      # A checked-out branch belongs to a live or paused task.
      [ -z "$worktree" ] || continue
      [ "$date" -lt "$cutoff" ] || continue
      case "$name" in main | master) continue ;; esac
      # Keying the archive by tip keeps an earlier branch of the same name.
      # The observed tip guards the delete, so a branch that moves mid-run is kept.
      updates+=("update refs/archive/heads/$name/$sha $sha"$'\n'"delete refs/heads/$name $sha")
    done < <(awk '
      FNR == NR { split($0, at, ":"); date[at[1]] = at[2]; next }
      { sha = $0; sub(/:.*/, "", sha); print sha ":" date[sha] substr($0, length(sha) + 1) }
    ' <(printf '%s\n' "$dates") <(printf '%s\n' "$refs"))
  fi
  if [ "$missing" -gt 0 ]; then
    echo "Kept $missing branches in $repo whose commit is missing."
  fi
  # A lock aborts the entire transaction. Retry without both operations for
  # that branch, keeping the other deletes guarded by their original tips.
  while [ "${#updates[@]}" -gt 0 ]; do
    if error=$(printf '%s\n' "${updates[@]}" | LC_ALL=C git -C "$repo" update-ref --stdin 2>&1); then
      [ -z "$error" ] || printf '%s\n' "$error" >&2
      echo "Archived ${#updates[@]} branches in $repo."
      break
    fi
    # Every packed deletion needs the same temporary file, so retrying a
    # smaller transaction cannot help. Leave the file to its owner.
    if [[ $error == "fatal: unable to create file "*"/packed-refs.new: File exists" ]] &&
      common=$(git -C "$repo" rev-parse --path-format=absolute --git-common-dir) &&
      [[ $error == "fatal: unable to create file $common/packed-refs.new: File exists" &&
        -f $common/packed-refs.new && ! -L $common/packed-refs.new ]]; then
      echo "Deferring archive of $repo because packed-refs.new exists; retrying next run."
      return 0
    fi
    ref=${error#"fatal: cannot lock ref '"}
    ref=${ref%%"':"*}
    if [[ $error == "fatal: cannot lock ref '$ref': Unable to create '"*"/$ref.lock': File exists."* ]]; then
      for i in "${!updates[@]}"; do
        case "${updates[i]}" in
        "update $ref "* | *$'\n'"delete $ref "*)
          echo "Kept locked ref $ref in $repo; retrying next run."
          unset 'updates[i]'
          continue 2
          ;;
        esac
      done
    fi
    printf '%s\n' "$error" >&2
    return 1
  done
  drop_orphan_branch_config "$repo"
}

# Drops branch.<name> sections whose branch no longer exists, including those
# left by an earlier run that stopped between the ref update and this step.
# `git config --remove-section` rewrites the whole file per branch, which takes
# minutes for thousands of sections and holds the lock lanes need, so rewrite
# it once under Git's own lockfile. Dropped sections are appended verbatim to
# archived-branch-config so tracking state can be pasted back on restore.
drop_orphan_branch_config() {
  local repo="$1" common live rc tries=0
  common=$(git -C "$repo" rev-parse --path-format=absolute --git-common-dir) || return 1
  # Lanes deleting branches in bulk take and release this lock once per branch.
  until (set -C && : >"$common/config.lock") 2>/dev/null; do
    if [ "$((tries += 1))" -ge "$lock_wait_seconds" ]; then
      echo "Config of $repo stayed locked; retrying next run."
      return 0
    fi
    sleep 1
  done
  held_lock="$common/config.lock"
  # Listed under the lock so a branch created meanwhile cannot lose its section.
  # A failed listing must not read as "no branches" and drop every section.
  if ! live=$(git -C "$repo" for-each-ref refs/heads --format='%(refname:strip=2)'); then
    rm -f "$common/config.lock"
    held_lock=""
    return 1
  fi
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
  if [ "$rc" -ne 0 ] || ! mv -f "$common/config.lock" "$common/config"; then
    [ "$rc" -ne 0 ] || rc=1
    rm -f "$common/config.lock"
  fi
  held_lock=""
  [ "$rc" -eq 0 ] || [ "$rc" -eq 3 ]
}

held_lock=""
# A leftover config.lock blocks every `git config` write in the repo.
trap '[ -z "$held_lock" ] || rm -f "$held_lock"' EXIT
trap 'exit 1' INT TERM

auto_discovery=0
if [ "$#" -eq 0 ]; then
  auto_discovery=1
  set -- "$HOME"/ghq/*/*/* "$HOME/dotfiles"
fi
for repo in "$@"; do
  # Leave recovery copies alone unless an operator names one explicitly.
  if [ "$auto_discovery" -eq 1 ] && [[ ${repo##*/} =~ \.corrupt-[0-9]{8}-[0-9]{6}$ ]]; then
    continue
  fi
  # Linked worktrees share their main checkout's refs.
  [ -d "$repo/.git" ] || continue
  # Git always writes HEAD, so without one this is debris such as a stray lock,
  # not a repository. -L keeps a symbolic-link HEAD whose branch is unborn.
  if [ ! -e "$repo/.git/HEAD" ] && [ ! -L "$repo/.git/HEAD" ]; then
    echo "Skipping $repo: .git has no HEAD."
    continue
  fi
  archive_repo "$repo" || status=1
done
exit "$status"
