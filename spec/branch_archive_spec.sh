#!/usr/bin/env bash
# shellcheck disable=SC2329
Describe 'home-manager/services/branch-archive/archive.sh'
SCRIPT="$PWD/home-manager/services/branch-archive/archive.sh"

setup() {
  TEST_ROOT=$(mktemp -d)
  REPO="$TEST_ROOT/repo"
  export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
  export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
  git init -q -b main "$REPO"
  GIT_COMMITTER_DATE='2020-01-01T00:00:00Z' git -C "$REPO" commit -q --allow-empty -m old
  OLD=$(git -C "$REPO" rev-parse HEAD)
  for name in agent/idle agent/checked-out survey-kept/idle; do
    git -C "$REPO" branch "$name" "$OLD"
    git -C "$REPO" config "branch.$name.remote" origin
  done
  git -C "$REPO" worktree add -q "$TEST_ROOT/wt" agent/checked-out
  git -C "$REPO" commit -q --allow-empty -m fresh
  git -C "$REPO" branch agent/fresh
}

cleanup() {
  rm -rf "$TEST_ROOT"
}

Before 'setup'
After 'cleanup'

run_archive() {
  bash "$SCRIPT" "$REPO" >/dev/null
  git -C "$REPO" branch --format='head %(refname:short)'
  git -C "$REPO" for-each-ref --format='archive %(refname)' refs/archive
  git -C "$REPO" config --get-regexp '^branch\.'
  sed 's/^/saved /' "$REPO/.git/archived-branch-config"
}

It 'archives idle unchecked-out branches with their config and keeps live ones'
When call run_archive
The status should be success
The output should not include 'head agent/idle'
The output should include "archive refs/archive/heads/agent/idle/$OLD"
The output should not include 'branch.agent/idle.remote origin'
The output should include 'saved [branch "agent/idle"]'
The output should include 'saved 	remote = origin'
The output should not include 'saved branch.agent/checked-out'
The output should include 'head agent/checked-out'
The output should include 'branch.agent/checked-out.remote origin'
The output should include 'head agent/fresh'
The output should include 'head main'
The output should include 'head survey-kept/idle'
The output should include 'branch.survey-kept/idle.remote origin'
End

It 'is idempotent once a branch is archived'
run_twice() {
  bash "$SCRIPT" "$REPO" >/dev/null && run_archive
}
When call run_twice
The status should be success
The output should include "archive refs/archive/heads/agent/idle/$OLD"
The output should include 'head agent/checked-out'
End

It 'leaves a config lock held by another git process alone'
run_locked() {
  echo foreign >"$REPO/.git/config.lock"
  BRANCH_ARCHIVE_LOCK_WAIT_SECONDS=1 bash "$SCRIPT" "$REPO"
  cat "$REPO/.git/config.lock"
  git -C "$REPO" for-each-ref --format='archive %(refname)' refs/archive
  git -C "$REPO" config --get-regexp '^branch\.'
}
When call run_locked
The status should be success
The output should include 'stayed locked'
The output should include 'foreign'
The output should include "archive refs/archive/heads/agent/idle/$OLD"
The output should include 'branch.agent/idle.remote origin'
End
End
