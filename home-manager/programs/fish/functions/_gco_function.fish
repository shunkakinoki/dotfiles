function _gco_function --description "Checkout default branch and pull latest changes"
  set -l default_branch (git symbolic-ref refs/remotes/origin/HEAD | sed 's@^refs/remotes/origin/@@')
  _git_index_lock_wait 30; or return 1
  if not git checkout $default_branch
    # A background scan (IDE, prompt, watcher) can grab index.lock between the
    # wait above and the checkout, so retry once after that writer releases it.
    set -l lock (git rev-parse --git-path index.lock 2>/dev/null)
    test -n "$lock"; and test -e "$lock"; or return 1
    _git_index_lock_wait 30; or return 1
    git checkout $default_branch; or return 1
  end
  git branch --set-upstream-to=origin/$default_branch $default_branch && git pull
end
