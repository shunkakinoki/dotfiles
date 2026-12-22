#!/usr/bin/env bash
# shellcheck disable=SC2329

Describe 'home-manager/services/t3-connect/sweep-tmp.sh'
SCRIPT="$PWD/home-manager/services/t3-connect/sweep-tmp.sh"

setup() {
  TEMP_DIR=$(mktemp -d)
  ROOT="$TEMP_DIR/tmp"
  mkdir -p "$ROOT/effect-proxy-old" "$ROOT/stale-dir/nested" "$ROOT/fresh-inside/nested" "$ROOT/busy-cwd" "$ROOT/busy-fd" "$ROOT/busy-argv"
  touch "$ROOT/effect-proxy-old/socket" "$ROOT/stale-dir/nested/file" "$ROOT/stale-file" \
    "$ROOT/fresh-inside/nested/file" "$ROOT/fresh-file" "$ROOT/busy-fd/log"
  touch -d '3 days ago' "$ROOT/effect-proxy-old/socket" "$ROOT/effect-proxy-old" \
    "$ROOT/stale-dir/nested/file" "$ROOT/stale-dir/nested" "$ROOT/stale-dir" "$ROOT/stale-file" \
    "$ROOT/fresh-inside/nested" "$ROOT/fresh-inside" "$ROOT/busy-cwd" "$ROOT/busy-fd/log" \
    "$ROOT/busy-fd" "$ROOT/busy-argv"
}
cleanup() { rm -rf "$TEMP_DIR"; }
BeforeEach 'setup'
AfterEach 'cleanup'

sweep() {
  (cd "$ROOT/busy-cwd" && exec sleep 30) &
  HOLDERS=("$!")
  sleep 30 3>>"$ROOT/busy-fd/log" &
  HOLDERS+=("$!")
  bash -c 'exec -a "holder $1" sleep 30' _ "$ROOT/busy-argv/x" &
  HOLDERS+=("$!")
  sleep 0.5
  T3_TMP_DIR="$ROOT" bash "$SCRIPT"
  rc=$?
  # shellspec runs this in a subshell, so AfterEach cannot see the holders.
  kill "${HOLDERS[@]}" 2>/dev/null
  wait 2>/dev/null
  [ "$rc" -eq 0 ] && ls -1 "$ROOT"
}

It 'passes bash syntax check'
When run bash -n "$SCRIPT"
The status should be success
End

It 'removes only idle entries older than the cutoff'
When call sweep
The status should be success
The output should not include 'stale-dir'
The output should not include 'stale-file'
The output should include 'effect-proxy-old'
The output should include 'fresh-inside'
The output should include 'fresh-file'
The output should include 'busy-cwd'
The output should include 'busy-fd'
The output should include 'busy-argv'
End

It 'succeeds when the directory is missing'
When run env T3_TMP_DIR="$TEMP_DIR/missing" bash "$SCRIPT"
The status should be success
End

sweep_default_window() {
  rm -rf "$ROOT"
  mkdir -p "$ROOT/over-2h" "$ROOT/under-2h"
  touch "$ROOT/over-2h/file" "$ROOT/under-2h/file"
  touch -d '3 hours ago' "$ROOT/over-2h/file" "$ROOT/over-2h"
  touch -d '1 hour ago' "$ROOT/under-2h/file" "$ROOT/under-2h"
  T3_TMP_DIR="$ROOT" bash "$SCRIPT" || return 1
  ls -1 "$ROOT"
}

It 'defaults to a 120-minute cutoff'
When call sweep_default_window
The status should be success
The output should not include 'over-2h'
The output should include 'under-2h'
End

It 'schedules t3-tmp-sweep hourly in the Nix module'
When run bash -c "sed -n '/systemd.user.timers.t3-tmp-sweep =/,/^  };/p' '$PWD/home-manager/services/t3-connect/default.nix'"
The status should be success
The output should include 'OnCalendar = "hourly";'
End

sweep_pruned_subtrees() {
  local old=202001010000 d heavy
  rm -rf "$ROOT"
  mkdir -p \
    "$ROOT/stale-heavy/node_modules/pkg" \
    "$ROOT/stale-heavy/.git/objects/ab" \
    "$ROOT/active-git-head/.git/objects/ab" \
    "$ROOT/active-nm-dir/node_modules/pkg" \
    "$ROOT/target/src"
  touch \
    "$ROOT/stale-heavy/node_modules/pkg/recent.js" \
    "$ROOT/stale-heavy/.git/objects/ab/recent" \
    "$ROOT/stale-heavy/.git/HEAD" \
    "$ROOT/active-git-head/.git/HEAD" \
    "$ROOT/active-git-head/.git/objects/ab/obj" \
    "$ROOT/active-nm-dir/node_modules/pkg/index.js" \
    "$ROOT/target/src/main.rs"
  find "$ROOT" -exec touch -h -t "$old" {} +

  heavy="$ROOT/stale-heavy"
  touch "$heavy/node_modules/pkg/recent.js" "$heavy/.git/objects/ab/recent"
  for d in \
    "$heavy/node_modules/pkg" "$heavy/node_modules" \
    "$heavy/.git/objects/ab" "$heavy/.git/objects" "$heavy/.git" \
    "$heavy"; do
    touch -t "$old" "$d"
  done

  touch "$ROOT/active-git-head/.git/HEAD"
  touch -t "$old" "$ROOT/active-git-head/.git" "$ROOT/active-git-head"
  touch "$ROOT/active-nm-dir/node_modules"
  touch -t "$old" "$ROOT/active-nm-dir"
  touch "$ROOT/target/src/main.rs"
  touch -t "$old" "$ROOT/target/src" "$ROOT/target"

  T3_TMP_DIR="$ROOT" bash "$SCRIPT" || return 1
  find "$ROOT" -mindepth 1 -maxdepth 1 -exec basename {} \; | LC_ALL=C sort
}

It 'prunes heavy dependency and git object subtrees while keeping recent git metadata and source'
When call sweep_pruned_subtrees
The status should be success
The output should not include 'stale-heavy'
The output should include 'active-git-head'
The output should include 'active-nm-dir'
The output should include 'target'
End

running_as_root() { [ "$(id -u)" -eq 0 ]; }

sweep_read_only() {
  local ro="$TEMP_DIR/read-only" outside="$TEMP_DIR/outside" locked rc
  locked="$ro/stale-locked/batch/inner"
  mkdir -p "$locked" "$outside"
  touch "$locked/file" "$outside/keep"
  ln -s "$outside" "$locked/link"
  ln -s "$outside" "$ro/stale-link"
  find "$ro" -exec touch -h -d '3 days ago' {} +
  chmod 500 "$locked" "$ro/stale-locked/batch" "$outside"

  T3_TMP_DIR="$ro" bash "$SCRIPT"
  rc=$?
  echo "left: $(find "$ro" -mindepth 1 -maxdepth 1 -printf '%f ')"
  echo "outside: $(stat -c %a "$outside") $(ls -1 "$outside")"
  # AfterEach cannot delete the fixture while its directories are read-only.
  chmod -R u+w "$TEMP_DIR"
  return "$rc"
}

It 'removes a stale entry with read-only directories without touching symlink targets'
Skip if 'root ignores directory permissions' running_as_root
When call sweep_read_only
The status should be success
The line 1 of output should equal 'left: '
The line 2 of output should equal 'outside: 500 keep'
End
End
