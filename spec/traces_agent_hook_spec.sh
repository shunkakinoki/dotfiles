#!/usr/bin/env bash

Describe 'traces agent hook guard'
GUARD="$PWD/config/shared/hooks/traces-agent-hook.sh"

setup() {
  TEMP_ROOT="$(mktemp -d)"
  TEMP_BIN="$TEMP_ROOT/bin"
  HOOK_LOG="$TEMP_ROOT/hook.log"
  PS_TABLE="$TEMP_ROOT/ps.txt"
  export HOME="$TEMP_ROOT/home"
  mkdir -p "$TEMP_BIN" "$HOME"
  : >"$PS_TABLE"
  cat >"$TEMP_BIN/traces" <<'STUB'
#!/usr/bin/env bash
printf 'args:%s\n' "$*" >>"$TRACES_HOOK_TEST_LOG"
printf 'stdin:%s\n' "$(cat)" >>"$TRACES_HOOK_TEST_LOG"
STUB
  cat >"$TEMP_BIN/ps" <<'STUB'
#!/usr/bin/env bash
cat "$TRACES_HOOK_TEST_PS_TABLE"
STUB
  chmod +x "$TEMP_BIN/traces" "$TEMP_BIN/ps"
  export TRACES_HOOK_TEST_LOG="$HOOK_LOG"
  export TRACES_HOOK_TEST_PS_TABLE="$PS_TABLE"
  export PATH="$TEMP_BIN:$PATH"
}

cleanup() {
  if [ -n "${UPLOAD_PID:-}" ]; then
    kill -KILL "$UPLOAD_PID" 2>/dev/null || true
  fi
  if [ -n "${DETACHED_PID_FILE:-}" ] && [ -s "$DETACHED_PID_FILE" ]; then
    kill -KILL "$(cat "$DETACHED_PID_FILE")" 2>/dev/null || true
  fi
  if [ -n "${HUNG_PID_FILE:-}" ] && [ -s "$HUNG_PID_FILE" ]; then
    kill -KILL "$(cat "$HUNG_PID_FILE")" 2>/dev/null || true
  fi
  rm -rf "$TEMP_ROOT"
}

BeforeEach 'setup'
AfterEach 'cleanup'

start_fake_upload() {
  UPLOAD_PID="$(bash -c 'sleep 300 >/dev/null 2>&1 & printf "%s\n" "$!"')"
}

upload_row() {
  printf '%s %s /opt/traces/traces share --trace-id %s --source agent_hook --json\n' "$1" "$2" "$3" >>"$PS_TABLE"
}

run_guard() {
  printf '{"session_id":"%s"}' "$1" | "$GUARD" "$2" --agent claude-code
}

It 'passes session-start through with its payload'
When call run_guard trace-a session-start
The status should be success
The contents of file "$HOOK_LOG" should include 'args:hook agent session-start --agent claude-code'
The contents of file "$HOOK_LOG" should include 'stdin:{"session_id":"trace-a"}'
End

It 'uses the managed queue for final events and preserves the hook input'
mkdir -p "$HOME/.local/libexec"
cp "$TEMP_BIN/traces" "$HOME/.local/libexec/traces-agent-uploads"
When call run_guard trace-a session-end
The status should be success
The contents of file "$HOOK_LOG" should include 'args:enqueue session-end --agent claude-code'
The contents of file "$HOOK_LOG" should include 'stdin:{"session_id":"trace-a"}'
End

It 'keeps queue failures from failing an agent hook'
mkdir -p "$HOME/.local/libexec"
printf '#!/usr/bin/env bash\nexit 1\n' >"$HOME/.local/libexec/traces-agent-uploads"
chmod +x "$HOME/.local/libexec/traces-agent-uploads"
When call run_guard trace-a session-end
The status should be success
End

It 'runs the hook and its detached uploads at the lowest CPU priority'
cat >"$TEMP_BIN/traces" <<'STUB'
#!/usr/bin/env bash
printf 'nice:%s\n' "$(nice)" >>"$TRACES_HOOK_TEST_LOG"
STUB
When call run_guard trace-a agent-done
The status should be success
The contents of file "$HOOK_LOG" should include 'nice:19'
End

It 'recovers an admission lock left without an owner pid'
mkdir -p "$HOME/.local/state/traces-agent-hook/admission.lock"
touch -t 202001010000 "$HOME/.local/state/traces-agent-hook/admission.lock"
When call run_guard trace-a agent-done
The status should be success
The contents of file "$HOOK_LOG" should include 'args:hook agent agent-done --agent claude-code'
The path "$HOME/.local/state/traces-agent-hook/admission.lock" should not be exist
End

It 'respects a fresh admission lock whose owner has not written its pid yet'
mkdir -p "$HOME/.local/state/traces-agent-hook/admission.lock"
When call run_guard trace-a agent-done
The status should be success
The file "$HOOK_LOG" should not be exist
End

It 'skips prompt-submitted while the same trace is already uploading'
upload_row 4242 04:59 trace-a
When call run_guard trace-a prompt-submitted
The status should be success
The file "$HOOK_LOG" should not be exist
End

It 'skips agent-done when the per-user upload cap is reached'
upload_row 4001 00:10 trace-b
upload_row 4002 00:20 trace-c
upload_row 4003 00:30 trace-d
upload_row 4004 00:40 trace-e
When call run_guard trace-a agent-done
The status should be success
The file "$HOOK_LOG" should not be exist
End

It 'runs agent-done when other traces are uploading under the cap'
upload_row 4001 00:10 trace-b
When call env TRACES_HOOK_MAX_INFLIGHT_UPLOADS=2 bash -c "printf '{\"session_id\":\"trace-a\"}' | '$GUARD' agent-done --agent claude-code"
The status should be success
The contents of file "$HOOK_LOG" should include 'args:hook agent agent-done --agent claude-code'
End

It 'terminates wedged uploads and does not count them toward the cap'
start_fake_upload
upload_row "$UPLOAD_PID" 1-02:03:04 trace-a
When call run_guard trace-a prompt-submitted
The status should be success
The contents of file "$HOOK_LOG" should include 'args:hook agent prompt-submitted --agent claude-code'
Assert sh -c "sleep 1; ! kill -0 $UPLOAD_PID 2>/dev/null"
End

It 'lets a session-end upload supersede the in-flight upload of the same trace'
start_fake_upload
upload_row "$UPLOAD_PID" 02:00 trace-a
When call run_guard trace-a session-end
The status should be success
The contents of file "$HOOK_LOG" should include 'args:hook agent session-end --agent claude-code'
Assert sh -c "sleep 1; ! kill -0 $UPLOAD_PID 2>/dev/null"
End

It 'skips session-end when the per-user upload cap is reached by another trace'
upload_row 4001 00:10 trace-b
When call run_guard trace-a session-end
The status should be success
The file "$HOOK_LOG" should not be exist
End

It 'runs session-end when other traces are uploading under the cap'
upload_row 4001 00:10 trace-b
When call env TRACES_HOOK_MAX_INFLIGHT_UPLOADS=2 bash -c "printf '{\"session_id\":\"trace-a\"}' | '$GUARD' session-end --agent claude-code"
The status should be success
The contents of file "$HOOK_LOG" should include 'args:hook agent session-end --agent claude-code'
End

It 'preserves the same-trace upload on session-end when other traces already fill the cap'
start_fake_upload
upload_row "$UPLOAD_PID" 02:00 trace-a
upload_row 4001 00:10 trace-b
When call run_guard trace-a session-end
The status should be success
The file "$HOOK_LOG" should not be exist
Assert sh -c "kill -0 $UPLOAD_PID 2>/dev/null"
End

It 'skips session-end replacement when the same-trace upload does not exit in time'
UPLOAD_PID="$(bash -c 'bash -c '\''trap "" TERM; exec sleep 300'\'' </dev/null >/dev/null 2>&1 & printf "%s\n" "$!"')"
sleep 0.1
upload_row "$UPLOAD_PID" 02:00 trace-a
When call run_guard trace-a session-end
The status should be success
The file "$HOOK_LOG" should not be exist
Assert sh -c "kill -0 $UPLOAD_PID 2>/dev/null"
End

It 'sends TERM at 300-309s and escalates to KILL at 310s+ for wedged uploads'
TERM_MARKER="$TEMP_ROOT/term.marker"
export TERM_MARKER
UPLOAD_PID="$(bash -c 'bash -c '\''trap "printf term\\n >>\"\$TERM_MARKER\"" TERM; while :; do sleep 2 & wait "$!" 2>/dev/null || true; done'\'' </dev/null >/dev/null 2>&1 & printf "%s\n" "$!"')"
sleep 0.1
upload_row "$UPLOAD_PID" 05:00 trace-a
run_two_step_reap() {
  run_guard trace-a prompt-submitted
  sleep 0.2
  grep -Fq 'term' "$TERM_MARKER" || return 1
  kill -0 "$UPLOAD_PID" 2>/dev/null || return 1
  : >"$PS_TABLE"
  upload_row "$UPLOAD_PID" 05:10 trace-a
  run_guard trace-a prompt-submitted
}
When call run_two_step_reap
The status should be success
The contents of file "$HOOK_LOG" should include 'args:hook agent prompt-submitted --agent claude-code'
Assert sh -c "for _ in 1 2 3 4 5; do kill -0 $UPLOAD_PID 2>/dev/null || exit 0; sleep 0.1; done; exit 1"
End

It 'escalates stale uploads to delayed SIGKILL even when no later hook arrives'
UPLOAD_PID="$(bash -c 'bash -c '\''trap "" TERM; exec sleep 300'\'' </dev/null >/dev/null 2>&1 & printf "%s\n" "$!"')"
sleep 0.1
upload_row "$UPLOAD_PID" 05:00 trace-a
When call env TRACES_HOOK_STALE_KILL_GRACE_SECONDS=1 bash -c "printf '{\"session_id\":\"trace-a\"}' | '$GUARD' prompt-submitted --agent claude-code"
The status should be success
The contents of file "$HOOK_LOG" should include 'args:hook agent prompt-submitted --agent claude-code'
Assert sh -c "for _ in 1 2 3 4 5 6 7 8 9 10; do kill -0 $UPLOAD_PID 2>/dev/null || exit 0; sleep 0.2; done; exit 1"
End

It 'skips delayed SIGKILL when the pid no longer matches a traces upload'
UPLOAD_PID="$(bash -c 'bash -c '\''trap "" TERM; exec sleep 300'\'' </dev/null >/dev/null 2>&1 & printf "%s\n" "$!"')"
sleep 0.1
upload_row "$UPLOAD_PID" 05:00 trace-a
run_with_pid_reuse() {
  env TRACES_HOOK_STALE_KILL_GRACE_SECONDS=1 bash -c "printf '{\"session_id\":\"trace-a\"}' | '$GUARD' prompt-submitted --agent claude-code"
  printf '%s 00:01 /usr/bin/unrelated-process\n' "$UPLOAD_PID" >"$PS_TABLE"
  sleep 1.4
}
When call run_with_pid_reuse
The status should be success
Assert sh -c "kill -0 $UPLOAD_PID 2>/dev/null"
End

It 'wraps hook execution with bounded timeout when timeout is available'
cat >"$TEMP_BIN/timeout" <<'STUB'
#!/usr/bin/env bash
printf 'timeout_args:%s\n' "$*" >>"$TRACES_HOOK_TEST_LOG"
shift 3
exec "$@"
STUB
chmod +x "$TEMP_BIN/timeout"
When call run_guard trace-a session-end
The status should be success
The contents of file "$HOOK_LOG" should include 'timeout_args:-k 10s 180s '
The contents of file "$HOOK_LOG" should include 'nice -n 19 traces hook agent session-end --agent claude-code'
The contents of file "$HOOK_LOG" should include 'args:hook agent session-end --agent claude-code'
End

It 'wraps hook execution with ionice -c 3 when ionice is available on Linux'
cat >"$TEMP_BIN/uname" <<'STUB'
#!/usr/bin/env bash
printf 'Linux\n'
STUB
cat >"$TEMP_BIN/ionice" <<'STUB'
#!/usr/bin/env bash
printf 'ionice_args:%s\n' "$*" >>"$TRACES_HOOK_TEST_LOG"
shift 2
exec "$@"
STUB
chmod +x "$TEMP_BIN/uname" "$TEMP_BIN/ionice"
When call run_guard trace-a agent-done
The status should be success
The contents of file "$HOOK_LOG" should include 'ionice_args:-c 3 nice -n 19 traces hook agent agent-done --agent claude-code'
The contents of file "$HOOK_LOG" should include 'args:hook agent agent-done --agent claude-code'
End

It 'fails closed when ps exits non-zero'
cat >"$TEMP_BIN/ps" <<'STUB'
#!/usr/bin/env bash
exit 127
STUB
chmod +x "$TEMP_BIN/ps"
When call run_guard trace-a agent-done
The status should be success
The file "$HOOK_LOG" should not be exist
The path "$HOME/.local/state/traces-agent-hook/admission.lock" should not be exist
End

It 'fails closed when ps is missing from PATH'
NO_PS_BIN="$TEMP_ROOT/no-ps-bin"
mkdir -p "$NO_PS_BIN"
ln -s "$TEMP_BIN/traces" "$NO_PS_BIN/traces"
for tool in awk bash cat dirname id jq mkdir nice rm rmdir sleep uname; do
  tool_path="$(command -v "$tool" 2>/dev/null || true)"
  [ -n "$tool_path" ] && ln -s "$tool_path" "$NO_PS_BIN/$tool"
done
When call env PATH="$NO_PS_BIN" TRACES_HOOK_SYSTEM_PATH="" bash -c "printf '{\"session_id\":\"trace-a\"}' | '$GUARD' agent-done --agent claude-code"
The status should be success
The file "$HOOK_LOG" should not be exist
End

It 'passes -ww to ps so narrow COLUMNS cannot truncate upload command lines'
cat >"$TEMP_BIN/ps" <<'STUB'
#!/usr/bin/env bash
has_ww=0
for arg in "$@"; do
  [ "$arg" = "-ww" ] && has_ww=1
done
if [ "$has_ww" -eq 1 ]; then
  cat "$TRACES_HOOK_TEST_PS_TABLE"
else
  cut -c "1-${COLUMNS:-80}" "$TRACES_HOOK_TEST_PS_TABLE"
fi
STUB
chmod +x "$TEMP_BIN/ps"
printf '4242 00:30 /nix/store/00000000000000000000000000000000-traces/bin/traces share --trace-id trace-b --source agent_hook --json\n' >"$PS_TABLE"
When call env COLUMNS=40 bash -c "printf '{\"session_id\":\"trace-a\"}' | '$GUARD' agent-done --agent claude-code"
The status should be success
The file "$HOOK_LOG" should not be exist
End

It 'appends /run/current-system/sw/bin, /usr/bin, and /bin to PATH when missing'
MIN_BIN="$TEMP_ROOT/min-bin"
mkdir -p "$MIN_BIN"
ln -s "$(command -v bash)" "$MIN_BIN/bash"
cat >"$MIN_BIN/traces" <<'STUB'
#!/usr/bin/env bash
printf 'path:%s\n' "$PATH" >>"$TRACES_HOOK_TEST_LOG"
STUB
chmod +x "$MIN_BIN/traces"
When call env PATH="$MIN_BIN" bash -c "printf '{\"session_id\":\"trace-a\"}' | '$GUARD' session-start --agent claude-code"
The status should be success
The contents of file "$HOOK_LOG" should include ':/run/current-system/sw/bin'
The contents of file "$HOOK_LOG" should include ':/usr/bin'
The contents of file "$HOOK_LOG" should include ':/bin'
End

It 'honors TRACES_UPLOAD_TIMEOUT_S and terminates a hung hook invocation'
HUNG_PID_FILE="$TEMP_ROOT/hung.pid"
COMPLETED_MARKER="$TEMP_ROOT/hung.completed"
export HUNG_PID_FILE COMPLETED_MARKER
cat >"$TEMP_BIN/traces" <<'STUB'
#!/usr/bin/env bash
sleep 30 &
printf '%s\n' "$!" >"$HUNG_PID_FILE"
wait
printf 'completed\n' >"$COMPLETED_MARKER"
STUB
chmod +x "$TEMP_BIN/traces"
When call env TRACES_UPLOAD_TIMEOUT_S=1 bash -c "printf '{\"session_id\":\"trace-a\"}' | '$GUARD' session-end --agent claude-code"
The status should be success
The file "$COMPLETED_MARKER" should not be exist
Assert sh -c "test -s '$HUNG_PID_FILE' && ! kill -0 \"\$(cat '$HUNG_PID_FILE')\" 2>/dev/null"
End

It 'bounds detached traces share uploads spawned by traces hook agent'
DETACHED_PID_FILE="$TEMP_ROOT/detached.pid"
export DETACHED_PID_FILE
cat >"$TEMP_BIN/traces" <<'STUB'
#!/usr/bin/env bash
detached_pid="$(bash -c 'trap "" TERM; exec sleep 300' </dev/null >/dev/null 2>&1 & printf '%s\n' "$!")"
printf '%s\n' "$detached_pid" >"$DETACHED_PID_FILE"
printf '%s 00:00 /opt/traces/traces share --trace-id trace-a --source agent_hook --json\n' "$detached_pid" >>"$TRACES_HOOK_TEST_PS_TABLE"
STUB
chmod +x "$TEMP_BIN/traces"
When call env TRACES_UPLOAD_TIMEOUT_S=1 TRACES_HOOK_STALE_KILL_GRACE_SECONDS=1 bash -c "printf '{\"session_id\":\"trace-a\"}' | '$GUARD' session-end --agent claude-code"
The status should be success
Assert sh -c "test -s '$DETACHED_PID_FILE'"
Assert sh -c "pid=\$(cat '$DETACHED_PID_FILE'); for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15; do kill -0 \"\$pid\" 2>/dev/null || exit 0; sleep 0.2; done; exit 1"
End

It 'falls back cleanly when timeout and gtimeout are unavailable'
NO_TIMEOUT_BIN="$TEMP_ROOT/no-timeout-bin"
mkdir -p "$NO_TIMEOUT_BIN"
ln -s "$TEMP_BIN/traces" "$NO_TIMEOUT_BIN/traces"
ln -s "$(command -v bash)" "$NO_TIMEOUT_BIN/bash"
ln -s "$(command -v cat)" "$NO_TIMEOUT_BIN/cat"
ln -s "$(command -v dirname)" "$NO_TIMEOUT_BIN/dirname"
ln -s "$(command -v nice)" "$NO_TIMEOUT_BIN/nice"
When call env PATH="$NO_TIMEOUT_BIN" TRACES_HOOK_SYSTEM_PATH="" bash -c "printf '{\"session_id\":\"trace-a\"}' | '$GUARD' session-start --agent claude-code"
The status should be success
The contents of file "$HOOK_LOG" should include 'args:hook agent session-start --agent claude-code'
End

It 'honors the configured cap and stale age'
upload_row 4001 00:10 trace-b
upload_row 4002 00:20 trace-c
When call env TRACES_HOOK_MAX_INFLIGHT_UPLOADS=2 bash -c "printf '{\"session_id\":\"trace-a\"}' | '$GUARD' prompt-submitted --agent codex"
The status should be success
The file "$HOOK_LOG" should not be exist
End

It 'runs the binary named by TRACES_BIN when traces is off PATH'
mv "$TEMP_BIN/traces" "$TEMP_BIN/traces-resolved"
When call env PATH="$TEMP_BIN:/usr/bin:/bin" TRACES_BIN="$TEMP_BIN/traces-resolved" bash -c "printf '{\"session_id\":\"trace-a\"}' | '$GUARD' agent-done --agent hermes"
The status should be success
The contents of file "$HOOK_LOG" should include 'args:hook agent agent-done --agent hermes'
End

It 'exits successfully when traces is not installed'
rm -f "$TEMP_BIN/traces"
When call env PATH="$TEMP_BIN:/usr/bin:/bin" bash -c "printf '{}' | '$GUARD' session-start --agent codex"
The status should be success
The file "$HOOK_LOG" should not be exist
End

It 'routes every agent traces hook through the guard'
When run bash -c "
  for config in \
    config/claude/settings.json \
    config/codex/hooks.json \
    config/cursor/hooks.json \
    config/grok/plugin/hooks/hooks.json \
    config/fx/hooks.json \
    config/copilot/config.json; do
    for event in session-start prompt-submitted agent-done session-end; do
      jq -r '.. | objects | .command? // empty' \"\$config\" | grep -Fq \"\\\$HOME/dotfiles/config/shared/hooks/traces-agent-hook.sh \$event --agent \" || { echo \"missing \$event in \$config\"; exit 1; }
    done
  done
  jq -r '.. | objects | .command? // empty' config/antigravity/hooks.json | grep -Fq '\$HOME/dotfiles/config/shared/hooks/traces-agent-hook.sh agent-done --agent antigravity' || { echo 'missing antigravity'; exit 1; }
  for adapter in \
    config/pi/traces-hooks.ts \
    config/openclaw/hooks/traces/handler.js.tpl \
    generated/hooks/traces/openclaw/handler.js \
    config/hermes/plugins/traces/__init__.py.tpl \
    generated/hooks/traces/hermes/__init__.py; do
    grep -Fq 'dotfiles/config/shared/hooks/traces-agent-hook.sh' \"\$adapter\" || { echo \"missing guard in \$adapter\"; exit 1; }
    if grep -Eq '\"hook\", \"agent\"' \"\$adapter\"; then
      echo \"unguarded traces hook in \$adapter\"; exit 1
    fi
  done
  for config in config/claude/settings.json config/codex/hooks.json config/cursor/hooks.json config/grok/plugin/hooks/hooks.json config/fx/hooks.json config/copilot/config.json config/antigravity/hooks.json; do
    if jq -r '.. | objects | .command? // empty' \"\$config\" | grep -Eq '(^|&& |; )traces hook agent'; then
      echo \"unguarded traces hook in \$config\"; exit 1
    fi
  done
"
The status should be success
End

It 'keeps the traces installer marker so hook install stays idempotent'
When run bash -c "jq -r '.. | objects | .command? // empty' config/claude/settings.json | grep -F 'traces-agent-hook.sh' | grep -vFq '# traces hook agent' && exit 1 || exit 0"
The status should be success
End

It 'sets no hard IO caps on the upload slice'
When run grep -E 'IO(Read|Write)(Bandwidth|IOPS)Max' "$PWD/home-manager/services/traces-agent-uploads/default.nix"
The status should eq 1
End
End
