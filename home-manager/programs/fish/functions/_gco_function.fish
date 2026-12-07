function _gco_function --description "Checkout default branch and pull latest changes"
  set -l default_branch (git symbolic-ref refs/remotes/origin/HEAD | sed 's@^refs/remotes/origin/@@')
  # A repo-local GitHub credential helper (e.g. a Bun script importing from the
  # working tree) can crash mid-checkout on a partial clone when Git deletes
  # removed files before lazy-fetching updated blobs. Bypass it with `gh` when
  # available so interactive `gco` never stalls on a broken local helper.
  set -l cred_args
  if command -q gh; and string match -qr '\S' -- (git config --local --get-all credential.https://github.com.helper 2>/dev/null)
    set cred_args -c credential.https://github.com.helper= -c credential.https://github.com.helper='!gh auth git-credential'
  end
  _git_index_lock_wait 30; or return 1
  if not git $cred_args checkout $default_branch
    # A background scan (IDE, prompt, watcher) can grab index.lock between the
    # wait above and the checkout, so retry once after that writer releases it.
    set -l lock (git rev-parse --git-path index.lock 2>/dev/null)
    test -n "$lock"; and test -e "$lock"; or return 1
    _git_index_lock_wait 30; or return 1
    git $cred_args checkout $default_branch; or return 1
  end
  git branch --set-upstream-to=origin/$default_branch $default_branch && git $cred_args pull
end
