#!/usr/bin/env bash
# shellcheck disable=SC2016,SC2329

Describe 'config/opencode/service-env.sh'
SCRIPT="$PWD/config/opencode/service-env.sh"

setup_env() {
  TEMP_DIR="$(mktemp -d)"
  mkdir -p "$TEMP_DIR/dotfiles" "$TEMP_DIR/bin"
}

cleanup_env() {
  rm -rf "$TEMP_DIR"
}

Before 'setup_env'
After 'cleanup_env'

It 'seeds OPENCODE_DB and provider keys from dotfiles/.env with 0600 permissions'
cat >"$TEMP_DIR/dotfiles/.env" <<'EOF'
# comment
CLIPROXY_API_KEY="dummy-cliproxy-key"
export OPENCODE_API_KEY='dummy-opencode-key'
OLLAMA_API_KEY=dummy-ollama-key
XAI_API_KEY=dummy-xai-key
EOF
When run env -i HOME="$TEMP_DIR" PATH="$PATH" OPENCODE_SERVICE_NO_RESTART=1 bash -euo pipefail -c "
  umask 022
  bash '$SCRIPT'
  svc='$TEMP_DIR/.config/opencode/service.json'
  mode=\$(stat -c '%a' \"\$svc\" 2>/dev/null || stat -f '%Lp' \"\$svc\")
  printf 'mode=%s\n' \"\$mode\"
  jq -e '.env == {OPENCODE_DB: \"opencode-v2.db\", OPENCODE_DISABLE_CLAUDE_CODE: \"1\", CLIPROXY_API_KEY: \"dummy-cliproxy-key\", OPENCODE_API_KEY: \"dummy-opencode-key\", OLLAMA_API_KEY: \"dummy-ollama-key\", XAI_API_KEY: \"dummy-xai-key\"}' \"\$svc\" >/dev/null
  echo ok
"
The status should be success
The output should include 'mode=600'
The output should include 'ok'
End

It 'falls back to the first comma-separated entry of OPENCODE_API_KEYS'
cat >"$TEMP_DIR/dotfiles/.env" <<'EOF'
CLIPROXY_API_KEY=dummy-cliproxy-key
OPENCODE_API_KEYS="first-opencode-key, second-opencode-key"
EOF
When run env -i HOME="$TEMP_DIR" PATH="$PATH" OPENCODE_SERVICE_NO_RESTART=1 bash -euo pipefail -c "
  bash '$SCRIPT'
  jq -e '.env.OPENCODE_API_KEY == \"first-opencode-key\"' '$TEMP_DIR/.config/opencode/service.json' >/dev/null
  echo ok
"
The status should be success
The output should equal 'ok'
End

It 'prefers rotated keys in dotfiles/.env over stale inherited shell env'
cat >"$TEMP_DIR/dotfiles/.env" <<'EOF'
CLIPROXY_API_KEY=rotated-cliproxy-key
EOF
When run env -i HOME="$TEMP_DIR" PATH="$PATH" CLIPROXY_API_KEY=stale-shell-key OPENCODE_SERVICE_NO_RESTART=1 bash -euo pipefail -c "
  bash '$SCRIPT'
  jq -e '.env.CLIPROXY_API_KEY == \"rotated-cliproxy-key\"' '$TEMP_DIR/.config/opencode/service.json' >/dev/null
  echo ok
"
The status should be success
The output should equal 'ok'
End

It 'preserves existing password and keys when .env is missing'
mkdir -p "$TEMP_DIR/.config/opencode"
cat >"$TEMP_DIR/.config/opencode/service.json" <<'EOF'
{
  "password": "keep-this-service-password",
  "env": {
    "CLIPROXY_API_KEY": "existing-cliproxy-key",
    "CUSTOM_FLAG": "keep-me"
  }
}
EOF
When run env -i HOME="$TEMP_DIR" PATH="$PATH" OPENCODE_SERVICE_NO_RESTART=1 bash -euo pipefail -c "
  bash '$SCRIPT'
  jq -e '.password == \"keep-this-service-password\" and .env.OPENCODE_DB == \"opencode-v2.db\" and .env.OPENCODE_DISABLE_CLAUDE_CODE == \"1\" and .env.CLIPROXY_API_KEY == \"existing-cliproxy-key\" and .env.CUSTOM_FLAG == \"keep-me\"' '$TEMP_DIR/.config/opencode/service.json' >/dev/null
  echo ok
"
The status should be success
The output should equal 'ok'
End

It 'restarts a running opencode service only when service.json changes'
cat >"$TEMP_DIR/dotfiles/.env" <<'EOF'
CLIPROXY_API_KEY=dummy-cliproxy-key
EOF
cat >"$TEMP_DIR/bin/opencode" <<EOF
#!/usr/bin/env bash
printf '%s\n' "\$*" >>"$TEMP_DIR/opencode.log"
if [ "\$1" = "service" ] && [ "\$2" = "status" ]; then
  echo "http://127.0.0.1:49374"
  exit 0
fi
exit 0
EOF
chmod +x "$TEMP_DIR/bin/opencode"
When run env -i HOME="$TEMP_DIR" PATH="$TEMP_DIR/bin:$PATH" OPENCODE_BIN="$TEMP_DIR/bin/opencode" bash -euo pipefail -c "
  bash '$SCRIPT'
  bash '$SCRIPT'
  grep -c '^service restart$' '$TEMP_DIR/opencode.log'
"
The status should be success
The output should equal '1'
End

It 'retries a pending service restart after a status timeout or restart failure'
cat >"$TEMP_DIR/dotfiles/.env" <<'EOF'
CLIPROXY_API_KEY=dummy-cliproxy-key
EOF
cat >"$TEMP_DIR/bin/opencode" <<EOF
#!/usr/bin/env bash
printf '%s\n' "\$*" >>"$TEMP_DIR/opencode.log"
if [ "\$1" = "service" ] && [ "\$2" = "status" ]; then
  if [ ! -f "$TEMP_DIR/status-passed" ]; then
    : >"$TEMP_DIR/status-passed"
    exit 124
  fi
  echo "http://127.0.0.1:49374"
  exit 0
fi
if [ "\$1" = "service" ] && [ "\$2" = "restart" ]; then
  if [ ! -f "$TEMP_DIR/restart-failed-once" ]; then
    : >"$TEMP_DIR/restart-failed-once"
    exit 1
  fi
  exit 0
fi
exit 0
EOF
chmod +x "$TEMP_DIR/bin/opencode"
When run env -i HOME="$TEMP_DIR" PATH="$TEMP_DIR/bin:$PATH" OPENCODE_BIN="$TEMP_DIR/bin/opencode" bash -euo pipefail -c "
  bash '$SCRIPT' 2>/dev/null
  bash '$SCRIPT' 2>/dev/null
  bash '$SCRIPT'
  bash '$SCRIPT'
  grep -c '^service restart$' '$TEMP_DIR/opencode.log'
  [ ! -e '$TEMP_DIR/.config/opencode/.service-restart-pending' ]
"
The status should be success
The output should equal '2'
End

It 'does not start a stopped opencode service, even with a restart pending'
cat >"$TEMP_DIR/bin/opencode" <<EOF
#!/usr/bin/env bash
printf '%s\n' "\$*" >>"$TEMP_DIR/opencode.log"
if [ "\$1" = "service" ] && [ "\$2" = "status" ]; then
  echo "stopped"
fi
exit 0
EOF
chmod +x "$TEMP_DIR/bin/opencode"
When run env -i HOME="$TEMP_DIR" PATH="$TEMP_DIR/bin:$PATH" OPENCODE_BIN="$TEMP_DIR/bin/opencode" bash -euo pipefail -c "
  marker='$TEMP_DIR/.config/opencode/.service-restart-pending'
  bash '$SCRIPT'
  [ ! -e \"\$marker\" ] && echo 'marker cleared after change'
  : >\"\$marker\"
  bash '$SCRIPT'
  [ ! -e \"\$marker\" ] && echo 'leftover marker cleared'
  cat '$TEMP_DIR/opencode.log'
"
The status should be success
The line 1 of output should equal 'marker cleared after change'
The line 2 of output should equal 'leftover marker cleared'
The line 3 of output should equal 'service status'
The line 4 of output should equal 'service status'
The lines of output should equal 4
End

It 'leaves malformed service.json untouched and warns to stderr'
mkdir -p "$TEMP_DIR/.config/opencode"
printf '{not-json\n' >"$TEMP_DIR/.config/opencode/service.json"
When run env -i HOME="$TEMP_DIR" PATH="$PATH" bash "$SCRIPT"
The status should be success
The stderr should include 'malformed'
The contents of file "$TEMP_DIR/.config/opencode/service.json" should equal '{not-json'
End
End
