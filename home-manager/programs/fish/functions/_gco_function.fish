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

  set -l current_branch (git symbolic-ref --quiet --short HEAD)
  if test "$current_branch" != "$default_branch"
    _git_index_lock_wait 30; or return 1
    git $cred_args checkout "$default_branch" --; or return
  end

  _git_index_lock_wait 30; or return 1
  git branch --set-upstream-to="origin/$default_branch" "$default_branch"; or return
  git $cred_args pull --ff-only origin "$default_branch"
end
