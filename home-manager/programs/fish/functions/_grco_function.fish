function _grco_function --description "Hard reset default branch to remote state"
  # Determine the default branch (e.g., main or master) from origin/HEAD
  set -l default_branch (git symbolic-ref refs/remotes/origin/HEAD | sed 's@^refs/remotes/origin/@@')
  test -n "$default_branch"; or return 1

  # The reset hits whatever branch is checked out, so it must only run once the
  # default branch really is.
  git fetch origin $default_branch; or return
  git checkout $default_branch; or return
  git branch --set-upstream-to=origin/$default_branch $default_branch
  git reset --hard origin/$default_branch
end
