#!/usr/bin/env bash
# shellcheck disable=SC2329,SC2016

Describe 'pushover.sh'
SCRIPT="$PWD/config/claude/hooks/pushover.sh"

Describe 'credential handling'
setup() {
  mock_bin_setup curl

  # Unset credentials to ensure clean test environment
  unset PUSHOVER_API_TOKEN
  unset PUSHOVER_USER_KEY
}
cleanup() {
  mock_bin_cleanup
}
Before 'setup'
After 'cleanup'

It 'exits 0 when no credentials are set'
# Use fake HOME so script cannot find credentials
When run bash -c 'echo "{}" | env HOME=/nonexistent bash '"$SCRIPT"
The status should be success
The output should eq ''
End
End

Describe 'credential handling via HOME/dotfiles/.env'
setup() {
  mock_bin_setup curl
  cat >"$MOCK_BIN/curl" <<'MOCK'
#!/usr/bin/env bash
printf 'argv: %s\n' "$*" >>"$MOCK_LOG"
while [ $# -gt 0 ]; do
  if [ "$1" = "--config" ] && [ $# -ge 2 ]; then
    printf 'config: %s\n' "$(cat "$2")" >>"$MOCK_LOG"
    shift 2
  else
    shift
  fi
done
MOCK
  chmod +x "$MOCK_BIN/curl"
  TEMP_HOME=$(mktemp -d)
  mkdir -p "$TEMP_HOME/dotfiles"

  unset PUSHOVER_API_TOKEN
  unset PUSHOVER_USER_KEY
}
cleanup() {
  rm -rf "$TEMP_HOME"
  mock_bin_cleanup
}
Before 'setup'
After 'cleanup'

It 'sources .env when credentials are missing without exposing secrets in curl argv'
cat >"$TEMP_HOME/dotfiles/.env" <<'ENV'
PUSHOVER_API_TOKEN=from_env_token
PUSHOVER_USER_KEY=from_env_user
ENV
When run bash -c 'echo "{\"message\": \"Claude is waiting for your input\"}" | env HOME="'"$TEMP_HOME"'" bash '"$SCRIPT"'; cat "$MOCK_LOG"'
The status should be success
The output should include 'config: form-string = "token=from_env_token"'
The output should include 'form-string = "user=from_env_user"'
The output should not include 'argv:.*from_env_token'
The output should not include 'argv:.*from_env_user'
End

It 'does not call curl when .env is incomplete'
cat >"$TEMP_HOME/dotfiles/.env" <<'ENV'
PUSHOVER_API_TOKEN=from_env_token
ENV
When run bash -c 'echo "{\"message\": \"Claude is waiting for your input\"}" | env HOME="'"$TEMP_HOME"'" bash '"$SCRIPT"'; cat "$MOCK_LOG"'
The status should be success
The output should eq ''
End
End

Describe 'Notification hook'
setup() {
  mock_bin_setup curl

  # Set test credentials
  export PUSHOVER_API_TOKEN="test_token"
  export PUSHOVER_USER_KEY="test_user"

  TRANSCRIPT=$(mktemp)
}
cleanup() {
  rm -f "$TRANSCRIPT"
  mock_bin_cleanup
}
Before 'setup'
After 'cleanup'

It 'skips login notification'
When run bash -c 'echo "{\"message\": \"Claude Code login successful\"}" | bash '"$SCRIPT"'; cat "$MOCK_LOG"'
The status should be success
The output should eq ''
End

It 'processes waiting notification'
When run bash -c 'echo "{\"message\": \"Claude is waiting for your input\", \"cwd\": \"/tmp\"}" | bash '"$SCRIPT"'; cat "$MOCK_LOG"'
The status should be success
The output should include 'priority=1'
The output should include 'Waiting'
End

It 'processes permission notification at high priority'
When run bash -c 'echo "{\"message\": \"Claude needs your permission to use Bash\", \"cwd\": \"/tmp\"}" | bash '"$SCRIPT"'; cat "$MOCK_LOG"'
The status should be success
The output should include 'priority=1'
The output should include 'Permission required'
End

It 'includes transcript stats when transcript_path is present'
cat >"$TRANSCRIPT" <<'JSON'
{"type":"user","message":{"content":[{"type":"text","text":"Fix tests"}]}}
{"cwd":"/tmp/project"}
{"type":"tool_use","tool_use":{"name":"Bash","input":{"command":"echo ok"}}}
{"type":"tool_use","tool_use":{"name":"Write","input":{"file_path":"spec/foo_spec.sh"}}}
JSON
When run bash -c 'echo "{\"message\": \"Claude is waiting for your input\", \"transcript_path\": \"'"$TRANSCRIPT"'\"}" | bash '"$SCRIPT"'; cat "$MOCK_LOG"'
The status should be success
The output should include 'tools,'
The output should include 'files'
End

It 'prefers environment variables over HOME/dotfiles/.env'
cat >"$MOCK_BIN/curl" <<'MOCK'
#!/usr/bin/env bash
printf 'argv: %s\n' "$*" >>"$MOCK_LOG"
while [ $# -gt 0 ]; do
  if [ "$1" = "--config" ] && [ $# -ge 2 ]; then
    printf 'config: %s\n' "$(cat "$2")" >>"$MOCK_LOG"
    shift 2
  else
    shift
  fi
done
MOCK
chmod +x "$MOCK_BIN/curl"
cat >"$TRANSCRIPT" <<'JSON'
{"type":"user","message":{"content":[{"type":"text","text":"Do not source"}]}}
JSON
TEMP_HOME=$(mktemp -d)
mkdir -p "$TEMP_HOME/dotfiles"
cat >"$TEMP_HOME/dotfiles/.env" <<'ENV'
PUSHOVER_API_TOKEN=bad_token
PUSHOVER_USER_KEY=bad_user
ENV
When run bash -c 'echo "{\"message\": \"Claude is waiting for your input\", \"transcript_path\": \"'"$TRANSCRIPT"'\"}" | env HOME="'"$TEMP_HOME"'" PUSHOVER_API_TOKEN="test_token" PUSHOVER_USER_KEY="test_user" bash '"$SCRIPT"'; rm -rf "'"$TEMP_HOME"'"; cat "$MOCK_LOG"'
The status should be success
The output should include 'form-string = "token=test_token"'
The output should include 'form-string = "user=test_user"'
The output should not include 'bad_token'
End
End

Describe 'Stop hook'
setup() {
  mock_bin_setup curl

  export PUSHOVER_API_TOKEN="test_token"
  export PUSHOVER_USER_KEY="test_user"

  TRANSCRIPT=$(mktemp)
}
cleanup() {
  rm -f "$TRANSCRIPT"
  mock_bin_cleanup
}
Before 'setup'
After 'cleanup'

It 'notifies plan ready for approval (plan mode + ExitPlanMode + no files)'
cat >"$TRANSCRIPT" <<'JSON'
{"type":"user","message":{"content":[{"type":"text","text":"Do the thing"}]}}
{"cwd":"/tmp/project"}
{"type":"assistant","message":{"content":[{"type":"tool_use","name":"ExitPlanMode"}]}}
JSON
When run bash -c 'echo "{\"hook_event_name\": \"Stop\", \"transcript_path\": \"'"$TRANSCRIPT"'\", \"permission_mode\": \"plan\"}" | bash '"$SCRIPT"'; cat "$MOCK_LOG"'
The status should be success
The output should include 'Plan ready for approval'
The output should include 'priority=1'
End

It 'notifies work completed when files were modified'
cat >"$TRANSCRIPT" <<'JSON'
{"type":"user","message":{"content":[{"type":"text","text":"Update config"}]}}
{"cwd":"/tmp/project"}
{"type":"tool_use","tool_use":{"name":"Write","input":{"file_path":"config/foo"}}}
{"type":"assistant","message":{"content":[{"type":"tool_use","name":"Bash"}]}}
JSON
When run bash -c 'echo "{\"hook_event_name\": \"Stop\", \"transcript_path\": \"'"$TRANSCRIPT"'\", \"permission_mode\": \"plan\"}" | bash '"$SCRIPT"'; cat "$MOCK_LOG"'
The status should be success
The output should include 'Work completed'
The output should include 'priority=0'
End
End
End
