function _git_index_lock_wait --description "Wait for the Git index lock without deleting it"
  set -l max_wait 30
  if set -q argv[1]
    set max_wait $argv[1]
  end

  set -l lock (git rev-parse --git-path index.lock 2>/dev/null)
  if test -z "$lock"
    return 0
  end

  # Git can close the lock descriptor before renaming the file, so even an
  # empty holder list cannot prove a lock is abandoned.
  set -l waited 0
  while begin; test -e "$lock"; or test -L "$lock"; end; and test $waited -lt $max_wait
    sleep 1
    set waited (math $waited + 1)
  end
  if test -e "$lock"; or test -L "$lock"
    printf 'git: index lock %s did not clear in %s s; left untouched. Retry after other Git operations finish.\n' "$lock" "$max_wait" >&2
    return 1
  end
  return 0
end
