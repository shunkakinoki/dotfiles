function _gco_function --description "Switch to the default branch and fast-forward from origin"
  set -l remote_head (git symbolic-ref --quiet refs/remotes/origin/HEAD)
  set -l default_branch (string replace --filter 'refs/remotes/origin/' '' -- "$remote_head")
  if test -z "$default_branch"
    echo "gco: origin/HEAD does not identify a default branch" >&2
    return 1
  end

  # A repo-local GitHub credential helper can disappear during checkout in a
  # partial clone before Git lazy-fetches the updated blobs.
  set -l cred_args
  if command -q gh; and string match -qr '\S' -- (git config --local --get-all credential.https://github.com.helper 2>/dev/null)
    set cred_args -c credential.https://github.com.helper= -c credential.https://github.com.helper='!gh auth git-credential'
  end

  # Pin the freshly fetched target before touching any local work. A
  # diverged default branch is not a fast-forward, even with a clean index.
  git $cred_args fetch origin "refs/heads/$default_branch:$remote_head"; or return
  set -l target (git rev-parse --verify "$remote_head^{commit}"); or return
  set -l local_tip (git rev-parse --verify "refs/heads/$default_branch^{commit}" 2>/dev/null)
  if test -n "$local_tip"; and not git merge-base --is-ancestor "$local_tip" "$target"
    echo "gco: $default_branch cannot fast-forward to origin/$default_branch; local commits left untouched" >&2
    return 1
  end

  set -l current_branch (git symbolic-ref --quiet --short HEAD)
  if test -z "$current_branch"
    set -l detached_tip (git rev-parse --verify 'HEAD^{commit}'); or return
    # Do not rely on the HEAD reflog or stale remote-tracking refs to save
    # detached work. An ancestor of the freshly fetched default is safe.
    if not git merge-base --is-ancestor "$detached_tip" "$target"
      set -l retaining_ref (git for-each-ref --count=1 --contains="$detached_tip" --format='%(refname)' refs/heads/ refs/tags/); or return
      if test -z "$retaining_ref"
        echo "gco: detached commit $detached_tip is not reachable from a local branch, tag, or origin/$default_branch. Create a branch to keep it before retrying." >&2
        return 1
      end
    end
  end
  if test "$current_branch" = "$default_branch"; and test "$local_tip" = "$target"
    return 0
  end

  _git_index_lock_wait 30; or return 1

  # Check Git's actual diffs rather than porcelain status or index stat
  # flags. Stash tracked work only; an untracked conflict still blocks Git.
  git diff --no-ext-diff --quiet --ignore-submodules=all
  set -l worktree_diff $status
  git diff --cached --no-ext-diff --quiet --ignore-submodules=all
  set -l index_diff $status
  if test "$worktree_diff" -gt 1; or test "$index_diff" -gt 1
    echo "gco: could not check local changes; no stash or checkout attempted" >&2
    return 1
  end
  if test "$worktree_diff" -eq 1; or test "$index_diff" -eq 1
    set -l from "$current_branch"
    if test -z "$from"
      set from 'detached HEAD'
    end
    git $cred_args stash push -m "gco: $from before fast-forward to origin/$default_branch"; or return
  end

  if test "$current_branch" != "$default_branch"
    _gco_git_index_retry $cred_args checkout "$default_branch" --; or return
  end

  set -l upstream (git rev-parse --abbrev-ref --symbolic-full-name '@{upstream}' 2>/dev/null)
  if test "$upstream" != "origin/$default_branch"
    git branch --set-upstream-to="origin/$default_branch" "$default_branch"; or return
  end
  _gco_git_index_retry $cred_args merge --ff-only --no-autostash "$target"
end

function _gco_git_index_retry --description "Retry one Git index-lock collision"
  set -l diagnostic (mktemp)
  if test -z "$diagnostic"
    git $argv
    return
  end

  git $argv 2>"$diagnostic"
  set -l result $status
  cat "$diagnostic" >&2
  set -l retry 0
  if test $result -ne 0; and grep -Eq '^(fatal|error): Unable to create .*/index\.lock.*File exists' "$diagnostic"
    set retry 1
  end
  rm -f -- "$diagnostic"

  if test $retry -eq 1
    _git_index_lock_wait 30; or return $result
    git $argv
    return
  end
  return $result
end
