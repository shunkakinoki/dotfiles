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
End
