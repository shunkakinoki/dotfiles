#!/usr/bin/env bash
# shellcheck disable=SC2329,SC2016

Describe 'freellmapi service'
SCRIPT="$PWD/home-manager/services/freellmapi/scripts/start.sh"

setup() {
  TEMP_HOME=$(mktemp -d)
  mkdir -p "$TEMP_HOME/bin" "$TEMP_HOME/dotfiles" "$TEMP_HOME/.freellmapi"
  cat >"$TEMP_HOME/bin/docker" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$HOME/docker.log"
if [ "${1:-}" = "inspect" ]; then
  exit 1
fi
exit 0
EOF
  chmod +x "$TEMP_HOME/bin/docker"
}

cleanup() {
  rm -rf "$TEMP_HOME"
}

Before 'setup'
After 'cleanup'

It 'exits cleanly without invoking docker when FREELLMAPI_ENCRYPTION_KEY is unset in auto mode'
When run env HOME="$TEMP_HOME" PATH="$TEMP_HOME/bin:$PATH" bash "$SCRIPT"
The status should be success
The output should include 'skipping'
The path "$TEMP_HOME/docker.log" should not be exist
End

It 'fails fast when FREELLMAPI_ENABLED=true without FREELLMAPI_ENCRYPTION_KEY'
When run env HOME="$TEMP_HOME" PATH="$TEMP_HOME/bin:$PATH" FREELLMAPI_ENABLED=true bash "$SCRIPT"
The status should be failure
The stderr should include 'FREELLMAPI_ENCRYPTION_KEY'
End

It 'rejects out-of-range FREELLMAPI_PORT values'
When run env HOME="$TEMP_HOME" PATH="$TEMP_HOME/bin:$PATH" FREELLMAPI_ENCRYPTION_KEY="test-encryption-key" FREELLMAPI_PORT=65536 bash "$SCRIPT"
The status should be failure
The stderr should include 'between 1 and 65535'
End

It 'binds strictly to 127.0.0.1, mounts /app/server/data, grants entrypoint caps, and mounts optional config.json read-only'
cat >"$TEMP_HOME/.freellmapi/config.json" <<'JSON'
{"routing":{"strategy":"balanced"}}
JSON
When run env HOME="$TEMP_HOME" PATH="$TEMP_HOME/bin:$PATH" FREELLMAPI_ENCRYPTION_KEY="test-encryption-key" FREELLMAPI_PORT=3009 bash "$SCRIPT"
The status should be success
The contents of file "$TEMP_HOME/docker.log" should include '-p 127.0.0.1:3009:3001'
The contents of file "$TEMP_HOME/docker.log" should include "-v $TEMP_HOME/.freellmapi/data:/app/server/data"
The contents of file "$TEMP_HOME/docker.log" should include '--cap-add=SETUID --cap-add=SETGID'
The contents of file "$TEMP_HOME/docker.log" should include "-v $TEMP_HOME/.freellmapi/config.json:/app/freellmapi.config.json:ro"
The contents of file "$TEMP_HOME/docker.log" should include 'FREEAPI_CONFIG_PATH=/app/freellmapi.config.json'
The contents of file "$TEMP_HOME/docker.log" should include 'ghcr.io/tashfeenahmed/freellmapi:latest@sha256:'
End
End
