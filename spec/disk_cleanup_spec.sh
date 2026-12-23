#!/usr/bin/env bash
# shellcheck disable=SC2329

Describe 'disk-cleanup/cleanup.sh'
SCRIPT="$PWD/home-manager/services/disk-cleanup/cleanup.sh"

setup() {
  mock_bin_setup docker pgrep df
  CLEANUP_ROOT="$(mktemp -d)"
  export HOME="$CLEANUP_ROOT/home"
  export TMPDIR="$CLEANUP_ROOT/tmp" DISK_CLEANUP_VAR_TMP="$CLEANUP_ROOT/var"
  # Detached maintenance after a commit would race with backdating the tree.
  export GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=maintenance.auto GIT_CONFIG_VALUE_0=false
  unset npm_config_cache BUN_INSTALL_CACHE_DIR XDG_CONFIG_HOME XDG_CACHE_HOME XDG_STATE_HOME DISK_CLEANUP_BUN_CACHE_CAP_MB DISK_CLEANUP_BUN_CACHE_MAX_AGE_DAYS
  mkdir -p "$HOME/.npm/_npx/stale" "$HOME/.npm/_npx/fresh" "$HOME/.bun/install/cache/stale@1.0.0" "$TMPDIR/opencode/stale-tmp" "$DISK_CLEANUP_VAR_TMP/opencode/stale-var" "$HOME/.cache/turbo/stale" "$HOME/.cache/turbo/fresh" "$TMPDIR/turbo-cache-old" "$TMPDIR/turbo-cache-fresh" "$TMPDIR/ci-remote-base-debt-probe-old" "$TMPDIR/ci-remote-base-debt-probe-fresh" "$DISK_CLEANUP_VAR_TMP/turbo-cache-old" "$DISK_CLEANUP_VAR_TMP/turbo-cache-fresh" "$DISK_CLEANUP_VAR_TMP/ci-remote-base-debt-probe-old" "$DISK_CLEANUP_VAR_TMP/ci-remote-base-debt-probe-fresh"
  touch -t 202001010000 "$HOME/.npm/_npx/stale" "$HOME/.bun/install/cache/stale@1.0.0" "$TMPDIR/opencode/stale-tmp" "$DISK_CLEANUP_VAR_TMP/opencode/stale-var"
  touch -t 202001010000 "$HOME/.cache/turbo/stale" "$TMPDIR/turbo-cache-old" "$TMPDIR/ci-remote-base-debt-probe-old" "$DISK_CLEANUP_VAR_TMP/turbo-cache-old" "$DISK_CLEANUP_VAR_TMP/ci-remote-base-debt-probe-old"
  cat >"$MOCK_BIN/pgrep" <<'EOF'
#!/usr/bin/env bash
exit 1
EOF
  # The real inventory takes seconds per call on a busy Mac.
  printf '#!/usr/bin/env bash\nprintf "p123\\nn/unrelated\\n"\n' >"$MOCK_BIN/lsof"
  chmod +x "$MOCK_BIN/lsof"
}

cleanup() {
  local pid
  if [ -f "$CLEANUP_ROOT/holder.pid" ]; then
    read -r pid <"$CLEANUP_ROOT/holder.pid"
    kill "$pid" 2>/dev/null
  fi
  mock_bin_cleanup
  rm -rf "$CLEANUP_ROOT"
}

Before 'setup'
After 'cleanup'

run_cleanup() {
  bash "$SCRIPT" >/dev/null
  ls "$HOME/.npm/_npx" "$HOME/.bun/install/cache" "$TMPDIR/opencode" "$DISK_CLEANUP_VAR_TMP/opencode" "$HOME/.cache/turbo" "$TMPDIR"
  cat "$MOCK_LOG"
}

It 'removes stale cache entries, keeps bun cache hardlinks intact, and prunes only unused Docker state'
When call run_cleanup
The status should be success
The output should include 'fresh'
The output should include 'stale@1.0.0'
The output should not include 'stale-tmp'
The output should not include 'stale-var'
The output should include 'docker builder prune --force --filter until=24h'
The output should include 'docker image prune --all --force --filter until=168h'
The output should include 'docker container prune --force --filter until=24h'
The output should not include 'volume'
End

run_bun_cache_prune() {
  cat >"$MOCK_BIN/bun" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "bun $*" >>"$MOCK_LOG"
EOF
  chmod +x "$MOCK_BIN/bun"
  printf 'payload' >"$HOME/.bun/install/cache/stale@1.0.0/index.js"
  DISK_CLEANUP_BUN_CACHE_CAP_MB="${1:-0}" bash "$SCRIPT" >/dev/null
  [ -d "$HOME/.bun/install/cache/stale@1.0.0" ] || return 99
  cat "$MOCK_LOG"
}

It 'prunes the bun install cache via bun pm cache prune when size exceeds cap'
When call run_bun_cache_prune 0
The status should be success
The output should include 'bun pm cache prune --max-age 7'
End

It 'skips bun pm cache prune when the bun install cache is within cap'
When call run_bun_cache_prune 4096
The status should be success
The output should not include 'bun pm cache prune'
End

# Runs one pass per argument, each naming what to change before that pass. A
# number is a marker age in hours, negative for the past.
run_bun_cache_passes() {
  local step marker="$HOME/.local/state/disk-cleanup/bun-cache-check"
  cat >>"$MOCK_BIN/bun" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "bun $*" >>"$MOCK_LOG"
exit "${BUN_STATUS:-0}"
EOF
  cat >>"$MOCK_BIN/du" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "du $*" >>"$MOCK_LOG"
[ -z "${DU_KILLS_CLEANER:-}" ] || kill -KILL "$CLEANER_PID"
[ -z "${DU_FAILS:-}" ] || exit 1
printf '8388608\t%s\n' "$2"
EOF
  chmod +x "$MOCK_BIN/bun" "$MOCK_BIN/du"
  for step in "$@"; do
    case "$step" in
    keep) ;;
    cache-gone) mv "$HOME/.bun" "$HOME/.bun-gone" ;;
    cache-back) mv "$HOME/.bun-gone" "$HOME/.bun" ;;
    corrupt) printf 'not a time\n' >>"$marker" ;;
    *) python3 -c 'import os, sys, time; t = time.time() + 3600 * float(sys.argv[2]); os.utime(sys.argv[1], (t, t))' "$marker" "$step" ;;
    esac
    # shellcheck disable=SC2016
    { bash -c 'export CLEANER_PID=$$; exec bash "$1"' _ "$SCRIPT"; } >/dev/null 2>&1
    printf 'exit=%s ' "$?"
  done
  printf 'scans=%s prunes=%s\n' "$(grep -c '^du ' "$MOCK_LOG")" "$(grep -c '^bun pm cache prune --max-age 7$' "$MOCK_LOG")"
}

It 'checks an over-cap bun cache once across consecutive passes'
When call run_bun_cache_passes keep keep keep
The output should equal 'exit=0 exit=0 exit=0 scans=1 prunes=1'
End

It 'checks the bun cache again only after six hours'
When call run_bun_cache_passes keep -5 -7 keep
The output should equal 'exit=0 exit=0 exit=0 exit=0 scans=2 prunes=2'
End

It 'ignores a future-dated bun cache marker once and then replaces it'
When call run_bun_cache_passes keep 48 keep
The output should equal 'exit=0 exit=0 exit=0 scans=2 prunes=2'
End

It 'does not depend on the contents of the bun cache marker'
When call run_bun_cache_passes keep corrupt -7
The output should equal 'exit=0 exit=0 exit=0 scans=2 prunes=2'
End

It 'reports a failed bun cache prune and retries it after six hours'
export BUN_STATUS=1
When call run_bun_cache_passes keep keep -7
The output should equal 'exit=1 exit=0 exit=1 scans=2 prunes=2'
End

It 'does not prune after a failed bun cache scan and retries it after six hours'
export DU_FAILS=1
When call run_bun_cache_passes keep keep -7
The output should equal 'exit=0 exit=0 exit=0 scans=2 prunes=0'
End

It 'retries an interrupted bun cache scan after six hours'
export DU_KILLS_CLEANER=1
When call run_bun_cache_passes keep keep -7
The output should equal 'exit=137 exit=0 exit=137 scans=2 prunes=0'
End

It 'still prunes an over-cap bun cache when the marker cannot be written'
mkdir -p "$HOME/.local"
touch "$HOME/.local/state"
When call run_bun_cache_passes keep
The output should equal 'exit=1 scans=1 prunes=1'
End

It 'checks a bun cache that appears after a pass without one'
When call run_bun_cache_passes cache-gone cache-back
The output should equal 'exit=0 exit=0 scans=1 prunes=1'
End

seed_retention_windows() {
  mkdir -p "$TMPDIR/queue-head-idle"
  python3 - "$HOME/.npm/_npx/stale" "$TMPDIR/queue-head-idle" <<'PY'
import os
import sys
import time

for path, hours in zip(sys.argv[1:], [26, 2]):
    stamp = time.time() - hours * 3600
    os.utime(path, (stamp, stamp))
PY
  bash "$SCRIPT" >/dev/null
  [ ! -e "$HOME/.npm/_npx/stale" ] && [ ! -e "$TMPDIR/queue-head-idle" ]
}

It 'reclaims caches after one day and idle scratch trees after one hour'
When call seed_retention_windows
The status should be success
End

It 'prunes stale Turbo caches and remote base-debt probes while keeping recent entries'
When call run_cleanup
The status should be success
The output should include 'fresh'
The output should include 'turbo-cache-fresh'
The output should include 'ci-remote-base-debt-probe-fresh'
The output should not include 'turbo-cache-old'
The output should not include 'ci-remote-base-debt-probe-old'
The path "$HOME/.cache/turbo/stale" should not be exist
The path "$TMPDIR/turbo-cache-old" should not be exist
The path "$TMPDIR/ci-remote-base-debt-probe-old" should not be exist
The path "$DISK_CLEANUP_VAR_TMP/turbo-cache-old" should not be exist
The path "$DISK_CLEANUP_VAR_TMP/ci-remote-base-debt-probe-old" should not be exist
The path "$TMPDIR/turbo-cache-fresh" should be exist
The path "$TMPDIR/ci-remote-base-debt-probe-fresh" should be exist
The path "$DISK_CLEANUP_VAR_TMP/turbo-cache-fresh" should be exist
The path "$DISK_CLEANUP_VAR_TMP/ci-remote-base-debt-probe-fresh" should be exist
End

It 'keeps uncommitted CI probe checkouts in Git custody'
repo="$DISK_CLEANUP_VAR_TMP/ci-remote-base-debt-probe-repo"
git init -q "$repo"
git -C "$repo" -c commit.gpgSign=false -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
touch "$repo/uncommitted"
find "$repo" -exec touch -h -t 202001010000 {} +
When run bash "$SCRIPT" >/dev/null
The status should be success
The path "$repo" should be exist
End

native_reclaimer() {
  printf '#!/usr/bin/env bash\nprintf "Linux\\n"\n' >"$MOCK_BIN/uname"
  chmod +x "$MOCK_BIN/uname"
  mkdir -p "$HOME/.config/disk-cleanup"
  cat >"$HOME/.config/disk-cleanup/reclaim" <<'EOF'
#!/usr/bin/env bash
echo native-reclaimer
exit "${NATIVE_RECLAIMER_STATUS:-0}"
EOF
  chmod +x "$HOME/.config/disk-cleanup/reclaim"
  NATIVE_RECLAIMER_STATUS="${1:-0}" bash "$SCRIPT"
  result=$?
  [ -d "$HOME/.bun/install/cache/stale@1.0.0" ] || return 99
  cat "$MOCK_LOG"
  return "$result"
}

It 'delegates managed Linux storage to its native owner without standalone pruning'
When call native_reclaimer
The status should be success
The output should include 'native-reclaimer'
The output should not include 'docker'
End

It 'propagates native cleanup failures without falling back to standalone pruning'
When call native_reclaimer 7
The status should equal 7
The output should include 'native-reclaimer'
The output should not include 'docker'
End

keep_in_use() {
  cat >"$MOCK_BIN/pgrep" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF
  bash "$SCRIPT" >/dev/null
  ls "$HOME/.npm/_npx"
}

seed_agent_data() {
  local data="$HOME/.local/share" old=202001010000
  mkdir -p "$data/opencode" "$data/atuin.bak-1" "$data/atuin" \
    "$HOME/.codex/sessions/2020/01" "$HOME/.codex/sessions/2026/11" "$TMPDIR/opencode/stale"
  touch "$data/opencode/opencode-v2.db" "$data/opencode/opencode-pass-new.db" \
    "$HOME/.codex/sessions/2026/11/new.jsonl"
  touch -t "$old" "$data/opencode/opencode-stable.db" "$data/opencode/opencode-stable.db-wal" \
    "$data/opencode/opencode-pass-old.db" "$data/atuin.bak-1" "$data/atuin" \
    "$HOME/.codex/sessions/2020/01/old.jsonl" "$TMPDIR/opencode/stale"
  bash "$SCRIPT" >/dev/null
  find "$HOME/.local/share" "$HOME/.codex" "$TMPDIR" -mindepth 1 | sort
}

It 'preserves agent history regardless of age and prunes stale scratch data'
unset XDG_DATA_HOME
When call seed_agent_data
The status should be success
The output should include 'opencode-v2.db'
The output should include 'opencode-pass-new.db'
The output should include 'new.jsonl'
The output should include "$HOME/.local/share/atuin"
The output should include 'opencode-stable'
The output should include 'opencode-pass-old'
The output should include 'old.jsonl'
The output should include 'sessions/2020'
The output should include 'atuin.bak'
The output should not include 'stale'
End

seed_scratch() {
  local tmp="$TMPDIR" var="$DISK_CLEANUP_VAR_TMP" old=202001010000
  mkdir -p "$tmp/stack-merge-tooling/olddir" "$tmp/stack-merge-tooling/busy" \
    "$var/ci-ship-reference-old" "$var/merged-tree-old" "$var/merged-tree-busy" "$var/unrelated-old"
  touch "$tmp/stack-merge-tooling/busy/live" "$var/merged-tree-busy/live" "$tmp/stack-merge-tooling/orphan.ready"
  touch -t "$old" "$tmp/stack-merge-tooling/olddir" "$tmp/stack-merge-tooling/olddir.ready" \
    "$tmp/stack-merge-tooling/orphan.lock" "$tmp/stack-merge-tooling/busy" \
    "$tmp/stack-merge-tooling/busy.ready" "$var/ci-ship-reference-old" "$var/merged-tree-old" \
    "$var/merged-tree-busy" "$var/unrelated-old"
  bash "$SCRIPT" >/dev/null
  find "$tmp/stack-merge-tooling" "$var" -mindepth 1 -maxdepth 1 | sort
}

It 'prunes stale scratch trees and keeps busy ones and their markers'
When call seed_scratch
The status should be success
The output should include 'stack-merge-tooling/busy'
The output should include 'busy.ready'
The output should include 'merged-tree-busy'
The output should include 'unrelated-old'
The output should not include 'olddir'
The output should not include 'orphan.lock'
The output should not include 'orphan.ready'
The output should not include 'ci-ship-reference-old'
The output should not include 'merged-tree-old'
End

# Prints the PID of a process that has exited and been reaped.
dead_pid() {
  true &
  wait "$!"
  echo "$!"
}

seed_stale_ci_runs() {
  local run
  for run in "$@"; do
    mkdir -p "$TMPDIR/tmp.$run"
    touch "$TMPDIR/tmp.$run/candidate.patch" "$TMPDIR/tmp.$run/main.patch"
    dead_pid >"$TMPDIR/tmp.$run/owner.pid"
    find "$TMPDIR/tmp.$run" -exec touch -h -t 202001010000 {} +
  done
}

prune_ci_runs() {
  DISK_CLEANUP_CI_RUN_HOURS=3 bash "$SCRIPT" >/dev/null || return
  find "$TMPDIR/" -mindepth 1 -maxdepth 1 -name 'tmp.*' -exec basename {} \; | LC_ALL=C sort | paste -sd ' ' -
}

seed_ci_run_state() {
  local old=202001010000 run two_hours_ago
  two_hours_ago=$(date -d '2 hours ago' +%Y%m%d%H%M 2>/dev/null || date -v-2H +%Y%m%d%H%M)
  mkdir -p "$TMPDIR/tmp.halfGone01.reaping.42" "$TMPDIR/tmp.unrelated1" "$TMPDIR/tmp.patchOnly1"
  touch "$TMPDIR/tmp.halfGone01.reaping.42/extra.paths" "$TMPDIR/tmp.unrelated1/notes" \
    "$TMPDIR/tmp.patchOnly1/candidate.patch"
  for run in idleRun001 busyRun001 recentRun1; do
    mkdir -p "$TMPDIR/tmp.$run/tmp"
    touch "$TMPDIR/tmp.$run/candidate.patch" "$TMPDIR/tmp.$run/main.patch"
    dead_pid >"$TMPDIR/tmp.$run/owner.pid"
  done
  find "$TMPDIR" -mindepth 1 -path "$TMPDIR/tmp.*" -exec touch -h -t "$old" {} +
  touch -t "$two_hours_ago" "$TMPDIR/tmp.recentRun1"
  touch "$TMPDIR/tmp.busyRun001/tmp/live"
  touch -t "$old" "$TMPDIR/tmp.busyRun001/tmp" "$TMPDIR/tmp.busyRun001"
  prune_ci_runs
}

It 'prunes abandoned CI run state and keeps active runs and unrelated mktemp directories'
When call seed_ci_run_state
The status should be success
The output should equal 'tmp.busyRun001 tmp.patchOnly1 tmp.recentRun1 tmp.unrelated1'
End

# Replaces the owner file of a stale run without making the run look recent.
set_owner() {
  printf '%b' "$2" >"$TMPDIR/tmp.$1/owner.pid"
  touch -t 202001010000 "$TMPDIR/tmp.$1/owner.pid"
}

seed_ci_run_owners() {
  seed_stale_ci_runs deadOwner1 liveOwner1 initOwner1 deadReap01.reaping.1 liveReap01.reaping.2
  set_owner liveOwner1 "$$\n"
  # Signalling PID 1 is refused unless the specs run as root.
  set_owner initOwner1 '1\n'
  set_owner liveReap01.reaping.2 "$$\n"
  prune_ci_runs
}

It 'removes CI run state only once its recorded owner is gone'
When call seed_ci_run_owners
The status should be success
The output should equal 'tmp.initOwner1 tmp.liveOwner1 tmp.liveReap01.reaping.2'
End

seed_unproven_owners() {
  local dead
  dead=$(dead_pid)
  seed_stale_ci_runs missing001 empty00001 word000001 negative01 twoPids001 plainRun01
  rm -f "$TMPDIR/tmp.missing001/owner.pid"
  touch -t 202001010000 "$TMPDIR/tmp.missing001"
  set_owner empty00001 ''
  set_owner word000001 "pid $dead\n"
  set_owner negative01 "-$dead\n"
  set_owner twoPids001 "$dead\n$dead\n"
  prune_ci_runs
}

It 'keeps CI run state whose owner file is missing or malformed'
When call seed_unproven_owners
The status should be success
The output should equal 'tmp.empty00001 tmp.missing001 tmp.negative01 tmp.twoPids001 tmp.word000001'
End

seed_late_owner() {
  seed_stale_ci_runs lateOwner1 plainRun01
  # The argument check runs after the first owner check.
  cat >"$MOCK_BIN/pgrep" <<EOF
#!/usr/bin/env bash
case "\$*" in
*lateOwner1)
  echo $$ >"$TMPDIR/tmp.lateOwner1/owner.pid"
  touch -t 202001010000 "$TMPDIR/tmp.lateOwner1/owner.pid"
  ;;
esac
exit 1
EOF
  prune_ci_runs
}

It 'checks the CI run owner again right before deleting'
When call seed_late_owner
The status should be success
The output should equal 'tmp.lateOwner1'
End

seed_nested_checkouts() {
  mkdir -p "$TMPDIR/tmp.nestedDir1/a/checkout/.git" "$TMPDIR/tmp.nestedFile/checkout"
  touch "$TMPDIR/tmp.nestedFile/checkout/.git"
  seed_stale_ci_runs nestedDir1 nestedFile plainRun01
  prune_ci_runs
}

It 'keeps CI run state with a Git checkout below its root'
When call seed_nested_checkouts
The status should be success
The output should equal 'tmp.nestedDir1 tmp.nestedFile'
End

seed_interrupted_delete() {
  seed_stale_ci_runs plainRun01
  cat >"$MOCK_BIN/rm" <<'EOF'
#!/usr/bin/env bash
for path; do :; done
case "$path" in */tmp.plainRun01*) unlink "$path/main.patch" ;; esac
exit 1
EOF
  chmod +x "$MOCK_BIN/rm"
  bash "$SCRIPT" >/dev/null && return 1
  unlink "$MOCK_BIN/rm"
  compgen -G "$TMPDIR/tmp.plainRun01.reaping.*" >/dev/null || return 1
  find "$TMPDIR/" -mindepth 1 -path '*/tmp.*' -exec touch -h -t 202001010000 {} +
  prune_ci_runs
}

It 'finishes an interrupted delete of CI run state on a later pass'
When call seed_interrupted_delete
The status should be success
The output should equal ''
End

unpublished_commit() {
  git -C "$1" -c user.name=t -c user.email=t@t commit-tree -p HEAD -m local 'HEAD^{tree}'
}

seed_ci_run_checkouts() {
  local run repo
  git init -q --bare "$CLEANUP_ROOT/origin.git"
  for run in dirtyRun01 unpushed01 branchRun1 stashRun01 pushedRun1; do
    repo="$TMPDIR/tmp.$run"
    git init -q "$repo"
    printf 'candidate.patch\nmain.patch\nowner.pid\n' >"$repo/.git/info/exclude"
    git -C "$repo" -c commit.gpgSign=false -c user.name=t -c user.email=t@t commit -q --allow-empty -m "$run"
    git -C "$repo" remote add origin "$CLEANUP_ROOT/origin.git"
    [ "$run" = unpushed01 ] || git -C "$repo" push -q origin "HEAD:refs/heads/$run"
  done
  touch "$TMPDIR/tmp.dirtyRun01/uncommitted"
  repo="$TMPDIR/tmp.branchRun1"
  git -C "$repo" update-ref refs/heads/local "$(unpublished_commit "$repo")"
  repo="$TMPDIR/tmp.stashRun01"
  git -C "$repo" update-ref refs/stash "$(unpublished_commit "$repo")"
  seed_stale_ci_runs dirtyRun01 unpushed01 branchRun1 stashRun01 pushedRun1 plainRun01
  prune_ci_runs
}

It 'keeps CI run checkouts with uncommitted or unpushed work'
When call seed_ci_run_checkouts
The status should be success
The output should equal 'tmp.branchRun1 tmp.dirtyRun01 tmp.stashRun01 tmp.unpushed01'
End

seed_linked_probes() {
  local repo="$CLEANUP_ROOT/repo" probe="$TMPDIR/ci-remote-base-debt-probe"
  git init -q "$repo"
  git -C "$repo" -c commit.gpgSign=false -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
  git -C "$repo" update-ref refs/remotes/origin/main HEAD
  git -C "$repo" update-ref refs/heads/local "$(unpublished_commit "$repo")"
  git -C "$repo" worktree add -q --detach "$probe-pushed" origin/main
  git -C "$repo" worktree add -q --detach "$probe-unpushed" local
  find "$probe-pushed" "$probe-unpushed" "$repo/.git/worktrees" -exec touch -h -t 202001010000 {} +
  bash "$SCRIPT" >/dev/null || return
  find "$TMPDIR" -mindepth 1 -maxdepth 1 -name '*pushed' -exec basename {} \;
}

It 'judges a linked probe worktree by its own HEAD, not by other branches'
When call seed_linked_probes
The status should be success
The output should equal 'ci-remote-base-debt-probe-unpushed'
End

# The holder signals readiness itself, once its working directory is in place.
hold_cwd() {
  local ready="$CLEANUP_ROOT/ready" tries=0
  (cd "$1" && exec python3 -c 'import sys, time
open(sys.argv[1], "w").close()
time.sleep(900)' "$ready") >/dev/null 2>&1 &
  echo "$!" >"$CLEANUP_ROOT/holder.pid"
  while [ ! -e "$ready" ]; do
    tries=$((tries + 1))
    [ "$tries" -le 100 ] || return 1
    sleep 0.1
  done
}

# Without a real /proc, the same link is searched in a stand-in directory.
seed_glob_cwd() {
  local run='glob[1]*?\x' dir proc="$CLEANUP_ROOT/proc" pid
  mkdir -p "$TMPDIR/tmp.$run/$1"
  seed_stale_ci_runs "$run" plainRun01
  hold_cwd "$TMPDIR/tmp.$run/$1" || return
  if [ ! -e /proc/self/cwd ]; then
    read -r pid <"$CLEANUP_ROOT/holder.pid"
    dir=$(cd -P "$TMPDIR/tmp.$run/$1" && pwd -P)
    mkdir -p "$proc/$pid"
    ln -s "$dir" "$proc/$pid/cwd"
    cat >"$MOCK_BIN/find" <<EOF
#!/usr/bin/env bash
[ "\$1" != /proc ] || set -- "$proc" "\${@:2}"
exec "$(command -v find)" "\$@"
EOF
    printf '#!/usr/bin/env bash\necho Linux\n' >"$MOCK_BIN/uname"
    chmod +x "$MOCK_BIN/find" "$MOCK_BIN/uname"
  fi
  prune_ci_runs
}

It 'keeps a live CI run whose path has glob characters'
When call seed_glob_cwd .
The status should be success
The output should equal 'tmp.glob[1]*?\x'
End

It 'keeps a CI run with glob characters and a process in a subdirectory'
When call seed_glob_cwd sub
The status should be success
The output should equal 'tmp.glob[1]*?\x'
End

seed_symlinked_tmpdir() {
  mv "$TMPDIR" "$CLEANUP_ROOT/real-tmp"
  ln -s "$CLEANUP_ROOT/real-tmp" "$TMPDIR"
  mkdir -p "$CLEANUP_ROOT/outside"
  touch "$CLEANUP_ROOT/outside/candidate.patch" "$CLEANUP_ROOT/outside/main.patch"
  ln -s "$CLEANUP_ROOT/outside" "$TMPDIR/tmp.linkEntry1"
  touch -h -t 202001010000 "$TMPDIR/tmp.linkEntry1"
  seed_stale_ci_runs cwdRun0001 realArgv01 aliasArgv1 plainRun01
  cat >"$MOCK_BIN/pgrep" <<'EOF'
#!/usr/bin/env bash
case "$*" in
*/real-tmp/tmp\\.realArgv01 | */tmp/tmp\\.aliasArgv1) exit 0 ;;
esac
exit 1
EOF
  hold_cwd "$TMPDIR/tmp.cwdRun0001" || return
  # Ask the real lsof, but only about the holder: a full inventory is slow.
  printf '#!/usr/bin/env bash\nexec "%s" "$@" -p %s\n' "$(type -aP lsof | sed -n 2p)" "$(cat "$CLEANUP_ROOT/holder.pid")" >"$MOCK_BIN/lsof"
  # As on macOS; without the slash, find does not descend into a symlink.
  export TMPDIR="$TMPDIR/"
  prune_ci_runs
}

It 'keeps live CI runs when TMPDIR is a symlink'
When call seed_symlinked_tmpdir
The status should be success
The output should equal 'tmp.aliasArgv1 tmp.cwdRun0001 tmp.linkEntry1 tmp.realArgv01'
The path "$CLEANUP_ROOT/outside/main.patch" should be exist
End

seed_worktrees() {
  local repo="$CLEANUP_ROOT/repo" trees="$HOME/$1"
  git init -q --bare "$CLEANUP_ROOT/origin.git"
  git init -q "$repo"
  git -C "$repo" -c commit.gpgSign=false -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
  git -C "$repo" remote add origin "$CLEANUP_ROOT/origin.git"
  git -C "$repo" push -q origin HEAD:main
  git -C "$repo" fetch -q origin
  mkdir -p "$trees"
  git -C "$repo" worktree add -q --detach "$trees/pushed" origin/main
  git -C "$repo" worktree add -q --detach "$trees/untracked" origin/main
  git -C "$repo" worktree add -q --detach "$trees/unpushed" origin/main
  git -C "$repo" worktree add -q --detach "$trees/secret" origin/main
  git -C "$repo" worktree add -q --detach "$trees/ignored" origin/main
  touch "$trees/untracked/new.txt"
  mkdir -p "$trees/secret/app" "$trees/ignored/dist" "$trees/pushed/dist"
  printf '.env*\ndist/\n' >"$repo/.git/info/exclude"
  touch "$trees/secret/app/.env.local" "$trees/ignored/dist/out.js" "$trees/pushed/dist/out.js"
  git -C "$trees/unpushed" -c commit.gpgSign=false -c user.name=t -c user.email=t@t commit -q --allow-empty -m local
  find "$trees" -exec touch -h -t 202001010000 {} +
  bash "$SCRIPT" >/dev/null
  find "$trees" -mindepth 1 -maxdepth 1 -exec basename {} \; | LC_ALL=C sort | paste -sd " " -
  git -C "$repo" worktree list
}

It 'prunes idle pushed codex worktrees and keeps ones with local work'
When call seed_worktrees .codex/worktrees
The status should be success
The line 1 of output should equal 'secret unpushed untracked'
The output should not match pattern '*worktrees/pushed *'
End

It 'prunes idle pushed dotfiles agent worktrees and keeps ones with local work'
When call seed_worktrees dotfiles/.claude/worktrees
The status should be success
The line 1 of output should equal 'secret unpushed untracked'
The output should not match pattern '*worktrees/pushed *'
End

It 'prunes idle pushed t3 worktrees and keeps ones with local work'
When call seed_worktrees .t3/worktrees/repo
The status should be success
The line 1 of output should equal 'secret unpushed untracked'
The output should not match pattern '*worktrees/repo/pushed *'
End

It 'judges nested codex checkouts individually and keeps their parent'
When call seed_worktrees .codex/worktrees/task
The status should be success
The line 1 of output should equal 'secret unpushed untracked'
The output should not match pattern '*worktrees/task/pushed *'
End

# Makes git exit 128 for one subcommand pattern, as a corrupt repository would.
break_git() {
  local real_git
  real_git="$(command -v git)"
  cat >"$MOCK_BIN/git" <<EOF
#!/usr/bin/env bash
case " \$* " in $1) exit 128 ;; esac
exec "$real_git" "\$@"
EOF
  chmod +x "$MOCK_BIN/git"
}

keep_when_pushed_check_errors() {
  break_git '*" rev-list "*'
  seed_worktrees .codex/worktrees
}

It 'keeps every worktree when the pushed check errors'
When call keep_when_pushed_check_errors
The status should be success
The line 1 of output should equal 'ignored pushed secret unpushed untracked'
The output should include 'worktrees/pushed '
End

judge_when_batch_query_errors() {
  break_git '*" rev-list --all "*'
  seed_worktrees .codex/worktrees
}

It 'still judges each worktree when the per-repository query errors'
When call judge_when_batch_query_errors
The status should be success
The line 1 of output should equal 'secret unpushed untracked'
The output should not match pattern '*worktrees/pushed *'
End

seed_parent_without_git() {
  local repo="$HOME/dotfiles" parent="$HOME/dotfiles/.worktrees/parent"
  git init -q "$repo"
  git -C "$repo" -c commit.gpgSign=false -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
  git -C "$repo" update-ref refs/remotes/origin/main HEAD
  printf '.worktrees/\n' >"$repo/.git/info/exclude"
  git -C "$repo" worktree add -q --detach "$parent/child" HEAD
  git -C "$parent/child" -c commit.gpgSign=false -c user.name=t -c user.email=t@t commit -q --allow-empty -m local
  find "$repo" -exec touch -h -t 202001010000 {} +
  bash "$SCRIPT" >/dev/null
  [ -d "$parent/child" ]
}

It 'keeps a parent directory without .git inside a clean repository'
When call seed_parent_without_git
The status should be success
End

It 'keeps an npx cache entry that a running process references'
When call keep_in_use
The status should be success
The output should include 'stale'
End

macos_cwd() {
  printf '#!/usr/bin/env bash\nprintf "Darwin\\n"\n' >"$MOCK_BIN/uname"
  cat >"$MOCK_BIN/lsof" <<'EOF'
#!/usr/bin/env bash
printf 'p123\nn%s/.npm/_npx/stale/child\n' "$HOME"
EOF
  chmod +x "$MOCK_BIN/uname" "$MOCK_BIN/lsof"
  bash "$SCRIPT" >/dev/null
  ls "$HOME/.npm/_npx" "$TMPDIR/opencode"
}

It 'keeps a cache used as a process cwd on macOS while removing idle caches'
When call macos_cwd
The status should be success
The output should include 'stale'
The output should not include 'stale-tmp'
End

macos_later_cwd() {
  printf '#!/usr/bin/env bash\nprintf "Darwin\\n"\n' >"$MOCK_BIN/uname"
  cat >"$MOCK_BIN/lsof" <<'EOF'
#!/usr/bin/env bash
if [ -f "$MOCK_BIN/cwd-probed" ]; then
  printf 'p123\nn%s/opencode/stale-tmp/child\n' "$TMPDIR"
else
  touch "$MOCK_BIN/cwd-probed"
  printf 'p123\nn/unrelated\n'
fi
EOF
  chmod +x "$MOCK_BIN/uname" "$MOCK_BIN/lsof"
  bash "$SCRIPT" >/dev/null
  [ ! -e "$HOME/.npm/_npx/stale" ] || return 1
  ls "$TMPDIR/opencode"
}

It 'refreshes macOS cwd evidence when a process enters a later cache'
When call macos_later_cwd
The status should be success
The output should include 'stale-tmp'
End

macos_unknown_cwd() {
  printf '#!/usr/bin/env bash\nprintf "Darwin\\n"\n' >"$MOCK_BIN/uname"
  printf '#!/usr/bin/env bash\nexit 1\n' >"$MOCK_BIN/lsof"
  chmod +x "$MOCK_BIN/uname" "$MOCK_BIN/lsof"
  bash "$SCRIPT" >/dev/null
  result=$?
  ls "$HOME/.npm/_npx" "$TMPDIR/opencode"
  return "$result"
}

It 'keeps caches when the macOS process cwd inventory is unavailable'
When call macos_unknown_cwd
The status should equal 1
The output should include 'stale-tmp'
End

seed_pruned_recency() {
  local repo="$CLEANUP_ROOT/repo" trees="$HOME/.codex/worktrees" old=202001010000
  local d heavy
  git init -q --bare "$CLEANUP_ROOT/origin.git"
  git init -q "$repo"
  mkdir -p "$repo/src"
  touch "$repo/src/app.ts" "$repo/src/lib.rs"
  git -C "$repo" add src/app.ts src/lib.rs
  git -C "$repo" -c commit.gpgSign=false -c user.name=t -c user.email=t@t commit -q -m init
  git -C "$repo" remote add origin "$CLEANUP_ROOT/origin.git"
  git -C "$repo" push -q origin HEAD:main
  git -C "$repo" fetch -q origin
  printf 'node_modules/\n.turbo/\n.next/\n.venv/\ntarget/\n' >"$repo/.git/info/exclude"
  mkdir -p "$trees"

  # Scratch checkouts testing recent source, git metadata, pruned-dir mtime, and pruned subtrees.
  mkdir -p \
    "$TMPDIR/pr-followthrough-recent-src/src" \
    "$TMPDIR/pr-followthrough-recent-git-head/.git/objects/ab" \
    "$TMPDIR/pr-followthrough-recent-git-log/.git/logs" \
    "$TMPDIR/pr-followthrough-recent-nm-dir/node_modules/pkg" \
    "$TMPDIR/pr-followthrough-heavy-idle/node_modules/pkg" \
    "$TMPDIR/pr-followthrough-heavy-idle/.turbo/cache" \
    "$TMPDIR/pr-followthrough-heavy-idle/.next/cache" \
    "$TMPDIR/pr-followthrough-heavy-idle/.venv/lib" \
    "$TMPDIR/pr-followthrough-heavy-idle/target/debug" \
    "$TMPDIR/pr-followthrough-heavy-idle/.git/objects/ab"
  touch \
    "$TMPDIR/pr-followthrough-recent-src/src/index.ts" \
    "$TMPDIR/pr-followthrough-recent-git-head/.git/HEAD" \
    "$TMPDIR/pr-followthrough-recent-git-head/.git/objects/ab/obj" \
    "$TMPDIR/pr-followthrough-recent-git-log/.git/logs/HEAD" \
    "$TMPDIR/pr-followthrough-recent-nm-dir/node_modules/pkg/index.js" \
    "$TMPDIR/pr-followthrough-heavy-idle/.git/HEAD" \
    "$TMPDIR/pr-followthrough-heavy-idle/node_modules/pkg/recent.js" \
    "$TMPDIR/pr-followthrough-heavy-idle/.turbo/cache/recent" \
    "$TMPDIR/pr-followthrough-heavy-idle/.next/cache/recent" \
    "$TMPDIR/pr-followthrough-heavy-idle/.venv/lib/recent.py" \
    "$TMPDIR/pr-followthrough-heavy-idle/target/debug/recent" \
    "$TMPDIR/pr-followthrough-heavy-idle/.git/objects/ab/recent"
  find "$TMPDIR" -exec touch -h -t "$old" {} +

  # Mark only the expected active paths recent, keeping their parent directories old.
  touch "$TMPDIR/pr-followthrough-recent-src/src/index.ts"
  touch -t "$old" "$TMPDIR/pr-followthrough-recent-src/src" "$TMPDIR/pr-followthrough-recent-src"
  touch "$TMPDIR/pr-followthrough-recent-git-head/.git/HEAD"
  touch -t "$old" "$TMPDIR/pr-followthrough-recent-git-head/.git" "$TMPDIR/pr-followthrough-recent-git-head"
  touch "$TMPDIR/pr-followthrough-recent-git-log/.git/logs/HEAD"
  touch -t "$old" "$TMPDIR/pr-followthrough-recent-git-log/.git/logs" "$TMPDIR/pr-followthrough-recent-git-log/.git" "$TMPDIR/pr-followthrough-recent-git-log"
  touch "$TMPDIR/pr-followthrough-recent-nm-dir/node_modules"
  touch -t "$old" "$TMPDIR/pr-followthrough-recent-nm-dir"

  # Make deep files inside pruned directories recent while keeping the pruned
  # directories themselves old; only pruned traversal allows removal.
  heavy="$TMPDIR/pr-followthrough-heavy-idle"
  touch \
    "$heavy/node_modules/pkg/recent.js" \
    "$heavy/.turbo/cache/recent" \
    "$heavy/.next/cache/recent" \
    "$heavy/.venv/lib/recent.py" \
    "$heavy/target/debug/recent" \
    "$heavy/.git/objects/ab/recent"
  for d in \
    "$heavy/node_modules/pkg" "$heavy/node_modules" \
    "$heavy/.turbo/cache" "$heavy/.turbo" \
    "$heavy/.next/cache" "$heavy/.next" \
    "$heavy/.venv/lib" "$heavy/.venv" \
    "$heavy/target/debug" "$heavy/target" \
    "$heavy/.git/objects/ab" "$heavy/.git/objects" "$heavy/.git" \
    "$heavy"; do
    touch -t "$old" "$d"
  done

  # Clean pushed worktrees: active tracked source, root named "target", and idle heavy tree.
  git -C "$repo" worktree add -q --detach "$trees/active-src" origin/main
  git -C "$repo" worktree add -q --detach "$trees/target" origin/main
  git -C "$repo" worktree add -q --detach "$trees/heavy-idle" origin/main
  mkdir -p \
    "$trees/heavy-idle/node_modules/pkg" \
    "$trees/heavy-idle/.turbo/cache" \
    "$trees/heavy-idle/.next/cache" \
    "$trees/heavy-idle/.venv/lib" \
    "$trees/heavy-idle/target/debug"
  touch \
    "$trees/heavy-idle/node_modules/pkg/recent.js" \
    "$trees/heavy-idle/.turbo/cache/recent" \
    "$trees/heavy-idle/.next/cache/recent" \
    "$trees/heavy-idle/.venv/lib/recent.py" \
    "$trees/heavy-idle/target/debug/recent"
  find "$trees" -exec touch -h -t "$old" {} +

  # Touch tracked files (status stays clean) so only the recency scan keeps them.
  touch "$trees/active-src/src/app.ts"
  touch -t "$old" "$trees/active-src/src" "$trees/active-src"
  touch "$trees/target/src/lib.rs"
  touch -t "$old" "$trees/target/src" "$trees/target"

  heavy="$trees/heavy-idle"
  touch \
    "$heavy/node_modules/pkg/recent.js" \
    "$heavy/.turbo/cache/recent" \
    "$heavy/.next/cache/recent" \
    "$heavy/.venv/lib/recent.py" \
    "$heavy/target/debug/recent"
  for d in \
    "$heavy/node_modules/pkg" "$heavy/node_modules" \
    "$heavy/.turbo/cache" "$heavy/.turbo" \
    "$heavy/.next/cache" "$heavy/.next" \
    "$heavy/.venv/lib" "$heavy/.venv" \
    "$heavy/target/debug" "$heavy/target" \
    "$heavy"; do
    touch -t "$old" "$d"
  done

  bash "$SCRIPT" >/dev/null
  printf 'tmp:%s\n' "$(find "$TMPDIR" -mindepth 1 -maxdepth 1 -name 'pr-followthrough-*' -exec basename {} \; | LC_ALL=C sort | paste -sd ' ' -)"
  printf 'trees:%s\n' "$(find "$trees" -mindepth 1 -maxdepth 1 -exec basename {} \; | LC_ALL=C sort | paste -sd ' ' -)"
  git -C "$repo" worktree list
}

It 'prunes heavy dependency, build, and git object trees while keeping recent source and git metadata'
When call seed_pruned_recency
The status should be success
The line 1 of output should equal 'tmp:pr-followthrough-recent-git-head pr-followthrough-recent-git-log pr-followthrough-recent-nm-dir pr-followthrough-recent-src'
The line 2 of output should equal 'trees:active-src target'
The output should not match pattern '*worktrees/heavy-idle *'
End
End

Describe 'home-manager/services/disk-cleanup/default.nix'
MODULE="$PWD/home-manager/services/disk-cleanup/default.nix"

It 'schedules Linux disk-cleanup with idle I/O and Nice 19 without best-effort priority'
When run bash -c "sed -n '/systemd\.user\.services\.disk-cleanup =/,/^  };/p' '$MODULE' | sed -n '/^    Service = {/,/^    };/p'"
The status should be success
The output should include 'Nice = 19;'
The output should include 'IOSchedulingClass = "idle";'
The output should not include 'IOSchedulingPriority'
The output should not include 'best-effort'
End

It 'runs the Linux disk-cleanup timer every 15 minutes'
When run bash -c "sed -n '/systemd\.user\.timers\.disk-cleanup =/,/^  };/p' '$MODULE' | sed -n '/^    Timer = {/,/^    };/p'"
The status should be success
The output should include 'OnCalendar = "*:0/15";'
The output should not include 'OnCalendar = "*:0/5";'
End
End
