#!/usr/bin/env bash
# shellcheck disable=SC2329
Describe 'home-manager/services/branch-archive/archive.sh'
SCRIPT="$PWD/home-manager/services/branch-archive/archive.sh"

setup() {
  TEST_ROOT=$(mktemp -d)
  REPO="$TEST_ROOT/repo"
  OWNER="$TEST_ROOT/home/ghq/github.com/org"
  COPY="$OWNER/repo.corrupt-20200101-000000"
  export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
  export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
  git init -q -b main "$REPO"
  GIT_COMMITTER_DATE='2020-01-01T00:00:00Z' git -C "$REPO" commit -q --allow-empty -m old
  OLD=$(git -C "$REPO" rev-parse HEAD)
  for name in agent/idle agent/checked-out; do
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

It 'keeps locked source and archive refs with their config and archives other idle branches'
run_ref_locked() {
  git -C "$REPO" branch agent/other "$OLD" || return 1
  git -C "$REPO" config branch.agent/other.remote origin || return 1
  git -C "$REPO" branch agent/busy "$OLD" || return 1
  mkdir -p "$REPO/.git/refs/archive/heads/agent/busy" || return 1
  echo foreign >"$REPO/.git/refs/archive/heads/agent/busy/$OLD.lock"
  : >"$REPO/.git/refs/heads/agent/idle.lock"
  bash "$SCRIPT" "$REPO" || return 1
  git -C "$REPO" for-each-ref --format='%(refname) %(objectname)' refs/heads refs/archive
  git -C "$REPO" config --get-regexp '^branch\.'
}
When call run_ref_locked
The status should be success
The stderr should eq ''
The output should include 'Kept locked ref refs/heads/agent/idle'
The output should include "Kept locked ref refs/archive/heads/agent/busy/$OLD"
The output should include "refs/heads/agent/idle $OLD"
The output should include "refs/heads/agent/busy $OLD"
The output should not include "refs/archive/heads/agent/idle/$OLD $OLD"
The output should not include "refs/archive/heads/agent/busy/$OLD $OLD"
The output should include 'branch.agent/idle.remote origin'
The output should include "Archived 1 branches in $REPO."
The output should not include 'refs/heads/agent/other'
The output should include "refs/archive/heads/agent/other/$OLD $OLD"
The output should not include 'branch.agent/other.remote origin'
The file "$REPO/.git/refs/heads/agent/idle.lock" should be empty file
The contents of file "$REPO/.git/refs/archive/heads/agent/busy/$OLD.lock" should eq 'foreign'
End

It 'defers only the repository whose packed-refs.new already exists'
run_packed_busy() {
  git clone -q "$REPO" "$TEST_ROOT/other" || return 1
  git -C "$TEST_ROOT/other" branch agent/idle "$OLD" || return 1
  git -C "$REPO" config branch.orphan.remote origin || return 1
  git -C "$REPO" pack-refs --all || return 1
  echo foreign >"$REPO/.git/packed-refs.new"
  bash "$SCRIPT" "$REPO" "$TEST_ROOT/other" || return 1
  git -C "$REPO" for-each-ref --format='%(refname) %(objectname)' refs/heads refs/archive
  git -C "$REPO" config --get-regexp '^branch\.'
  git -C "$TEST_ROOT/other" show-ref --verify --quiet "refs/archive/heads/agent/idle/$OLD"
}
When call run_packed_busy
The status should be success
The stderr should eq ''
The output should include "Deferring archive of $REPO"
The output should include 'packed-refs.new'
The output should include "refs/heads/agent/idle $OLD"
The output should not include 'refs/archive/'
The output should include 'branch.orphan.remote origin'
The output should include "Archived 1 branches in $TEST_ROOT/other."
The contents of file "$REPO/.git/packed-refs.new" should eq 'foreign'
End

Describe 'packed ref update errors'
Parameters
  'packed-refs.new' 'Permission denied' present
  'other/packed-refs.new' 'File exists' present
  'packed-refs.new' 'File exists: additional error' present
  'packed-refs.new' 'File exists' absent
End
It "reports $1 with $2 when packed-refs.new is $3"
run_packed_failure() {
  if [ "$3" = present ]; then
    echo foreign >"$REPO/.git/packed-refs.new"
  fi
  export DIAGNOSTIC="fatal: unable to create file $REPO/.git/$1: $2"
  git() {
    if [[ $* == *update-ref* ]]; then
      echo "$DIAGNOSTIC" >&2
      return 128
    fi
    command git "$@"
  }
  export -f git
  bash "$SCRIPT" "$REPO"
}
When call run_packed_failure "$1" "$2" "$3"
The status should be failure
The stderr should eq "fatal: unable to create file $REPO/.git/$1: $2"
The output should not include 'Deferring'
End
End

It 'reports an unexpected ref update failure even when a lock exists'
run_failed_update() {
  : >"$REPO/.git/refs/heads/agent/idle.lock"
  git() {
    case "$*" in
    *update-ref*)
      echo "fatal: cannot lock ref 'refs/heads/agent/idle': unexpected failure" >&2
      return 2
      ;;
    *) command git "$@" ;;
    esac
  }
  export -f git
  bash "$SCRIPT" "$REPO"
  rc=$?
  unset -f git
  return "$rc"
}
When call run_failed_update
The status should be failure
The stderr should include 'unexpected failure'
The output should not include 'Kept locked ref'
End

It 'skips a .git directory that holds only a leftover lock'
run_lock_only() {
  mkdir -p "$TEST_ROOT/stray/.git"
  touch "$TEST_ROOT/stray/.git/config.lock"
  bash "$SCRIPT" "$TEST_ROOT/stray" "$REPO"
}
When call run_lock_only
The status should be success
The output should include "Skipping $TEST_ROOT/stray"
The output should include "Archived 1 branches in $REPO."
The path "$TEST_ROOT/stray/.git/config.lock" should be exist
End

It 'fails on a real repository Git cannot read but still archives the others'
run_unreadable() {
  git init -q "$TEST_ROOT/unreadable"
  git -C "$TEST_ROOT/unreadable" config core.repositoryformatversion 99
  bash "$SCRIPT" "$TEST_ROOT/unreadable" "$REPO"
}
When call run_unreadable
The status should be failure
The stderr should include 'found 99'
The output should not include 'Skipping'
The output should include "Archived 1 branches in $REPO."
End

damage_repo() {
  git init -q -b main "$1" || return 1
  git -C "$1" commit -q --allow-empty -m damaged || return 1
  damaged=$(git -C "$1" rev-parse HEAD) || return 1
  object="$1/.git/objects/${damaged:0:2}/${damaged:2}"
  rm -f "$object" && : >"$object"
}

It 'archives the active checkout and ignores its timestamped recovery copy during discovery'
run_auto_discovery() {
  damage_repo "$COPY" || return 1
  ln -s "$REPO" "$OWNER/repo" || return 1
  HOME="$TEST_ROOT/home" bash "$SCRIPT" || return 1
  git -C "$REPO" show-ref --verify --quiet "refs/archive/heads/agent/idle/$OLD"
}
When call run_auto_discovery
The status should be success
The stderr should eq ''
The output should include "Archived 1 branches in $OWNER/repo."
End

It 'reports corruption in an explicitly supplied timestamped copy'
run_manual_quarantine() {
  damage_repo "$COPY" || return 1
  bash "$SCRIPT" "$COPY"
}
When call run_manual_quarantine
The status should be failure
The stderr should include 'is corrupt'
End

It 'reports corruption in discovered repositories with similar names'
run_similar_names() {
  damage_repo "$OWNER/repo.corrupt-20200101-00000" || return 1
  ln -s "$REPO" "$COPY-tools" || return 1
  HOME="$TEST_ROOT/home" bash "$SCRIPT"
}
When call run_similar_names
The status should be failure
The stderr should include 'is corrupt'
The output should include "Archived 1 branches in $COPY-tools."
End

It 'archives around a branch whose commit a partial clone lacks without fetching it'
run_partial() {
  git clone -q --bare "$REPO" "$TEST_ROOT/origin.git"
  git -C "$TEST_ROOT/origin.git" config uploadpack.allowFilter true
  git -C "$TEST_ROOT/origin.git" config uploadpack.allowAnySHA1InWant true
  git clone -q --filter=blob:none "file://$TEST_ROOT/origin.git" "$TEST_ROOT/partial"
  missing=$(GIT_COMMITTER_DATE='2020-01-02T00:00:00Z' git -C "$TEST_ROOT/origin.git" \
    commit-tree 'main^{tree}' -p main -m missing)
  git -C "$TEST_ROOT/partial" branch agent/idle "$OLD"
  git -C "$TEST_ROOT/partial" config branch.agent/idle.remote origin
  GIT_ALTERNATE_OBJECT_DIRECTORIES="$TEST_ROOT/origin.git/objects" \
    git -C "$TEST_ROOT/partial" update-ref refs/heads/agent/gone "$missing"
  git -C "$TEST_ROOT/partial" config branch.agent/gone.remote origin
  bash "$SCRIPT" "$TEST_ROOT/partial" || return 1
  git -C "$TEST_ROOT/partial" for-each-ref --format='ref %(refname)' refs/heads refs/archive
  git -C "$TEST_ROOT/partial" config --get-regexp '^branch\.'
  GIT_NO_LAZY_FETCH=1 GIT_ALLOW_PROTOCOL=none \
    git -C "$TEST_ROOT/partial" cat-file -e "$missing" 2>/dev/null || echo 'still absent'
}
When call run_partial
The status should be success
The stderr should eq ''
The output should include "ref refs/archive/heads/agent/idle/$OLD"
The output should not include 'ref refs/heads/agent/idle'
The output should not include 'branch.agent/idle.remote origin'
The output should include 'ref refs/heads/agent/gone'
The output should include 'branch.agent/gone.remote origin'
The output should include 'Kept 1 branches'
The output should include 'still absent'
End

It 'archives remaining idle branches when a branch commit is missing everywhere'
run_lost_object() {
  git clone -q --bare "$REPO" "$TEST_ROOT/origin.git"
  git -C "$TEST_ROOT/origin.git" config uploadpack.allowFilter true
  git -C "$TEST_ROOT/origin.git" config uploadpack.allowAnySHA1InWant true
  git clone -q --filter=blob:none "file://$TEST_ROOT/origin.git" "$TEST_ROOT/partial"
  git clone -q "$REPO" "$TEST_ROOT/scratch"
  GIT_COMMITTER_DATE='2020-01-02T00:00:00Z' git -C "$TEST_ROOT/scratch" commit -q --allow-empty -m lost
  lost=$(git -C "$TEST_ROOT/scratch" rev-parse HEAD)
  git -C "$TEST_ROOT/partial" branch agent/idle "$OLD"
  GIT_ALTERNATE_OBJECT_DIRECTORIES="$TEST_ROOT/scratch/.git/objects" \
    git -C "$TEST_ROOT/partial" update-ref refs/heads/agent/broken "$lost"
  rm -rf "$TEST_ROOT/scratch"
  bash "$SCRIPT" "$TEST_ROOT/partial" || return 1
  GIT_NO_LAZY_FETCH=1 GIT_ALLOW_PROTOCOL=none \
    git -C "$TEST_ROOT/partial" for-each-ref --format='ref %(refname)' refs/heads refs/archive
}
When call run_lost_object
The status should be success
The stderr should eq ''
The output should include "ref refs/archive/heads/agent/idle/$OLD"
The output should not include 'ref refs/heads/agent/idle'
The output should include 'ref refs/heads/agent/broken'
The output should include 'Kept 1 branches'
End

It 'fails when the branches of a repository cannot be listed'
run_unlistable() {
  git() {
    case "$*" in *objectname*) return 128 ;; *) command git "$@" ;; esac
  }
  export -f git
  bash "$SCRIPT" "$REPO"
  rc=$?
  unset -f git
  return "$rc"
}
When call run_unlistable
The status should be failure
End

It 'succeeds on a repository with no local branches yet'
run_unborn() {
  git init -q -b main "$TEST_ROOT/unborn"
  bash "$SCRIPT" "$TEST_ROOT/unborn"
}
When call run_unborn
The status should be success
The stderr should eq ''
End

It 'leaves linked worktrees to their main checkout'
run_linked() {
  before=$(cat "$TEST_ROOT/wt/.git")
  bash "$SCRIPT" "$TEST_ROOT/wt" || return 1
  git -C "$REPO" for-each-ref --format='after-worktree %(refname)' refs/heads/agent/idle
  bash "$SCRIPT" "$TEST_ROOT/wt" "$REPO" || return 1
  git -C "$REPO" for-each-ref --format='archive %(refname)' refs/archive
  [ "$before" = "$(cat "$TEST_ROOT/wt/.git")" ] && git -C "$TEST_ROOT/wt" branch --show-current
}
When call run_linked
The status should be success
The output should not include 'Skipping'
The output should include 'after-worktree refs/heads/agent/idle'
The output should include "archive refs/archive/heads/agent/idle/$OLD"
The output should include 'agent/checked-out'
End
End
