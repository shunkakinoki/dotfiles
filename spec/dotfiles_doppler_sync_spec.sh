#!/usr/bin/env bash
# shellcheck disable=SC2016,SC2329

Describe 'dotfiles-doppler-sync service'
setup_sync() {
  TEMP_DIR="$(mktemp -d)"
  mkdir -p "$TEMP_DIR/bin" "$TEMP_DIR/home/.config/doppler" "$TEMP_DIR/home/dotfiles/scripts" "$TEMP_DIR/runtime"
  cp -f "$PWD/scripts/filter-host-env.sh" "$TEMP_DIR/home/dotfiles/scripts/filter-host-env.sh"

  cat >"$TEMP_DIR/bin/doppler" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
printf '%s\n' "${DOPPLER_TOKEN:-}" >"${TEST_STATE_DIR}/seen-token"
printf '%s\n' "$*" >"${TEST_STATE_DIR}/seen-args"
if [ -n "${MOCK_DOPPLER_EMPTY:-}" ]; then
  exit 0
fi
printf '%s\n' "${MOCK_DOPPLER_PAYLOAD:-API_KEY=secret_value_never_print}"
EOF
  chmod +x "$TEMP_DIR/bin/doppler"

  cat >"$TEMP_DIR/bin/flock" <<'EOF'
#!/usr/bin/env bash
if [ -n "${MOCK_FLOCK_BUSY:-}" ]; then
  exit 1
fi
exit 0
EOF
  chmod +x "$TEMP_DIR/bin/flock"

  sed \
    -e "s|@doppler@|$TEMP_DIR/bin/doppler|g" \
    -e "s|@bash@|$(command -v bash)|g" \
    -e "s|@cmp@|$(command -v cmp)|g" \
    -e "s|@chmod@|$(command -v chmod)|g" \
    -e "s|@env@|$(command -v env)|g" \
    -e "s|@mv@|$(command -v mv)|g" \
    -e "s|@mktemp@|$(command -v mktemp)|g" \
    -e "s|@rm@|$(command -v rm)|g" \
    -e "s|@tr@|$(command -v tr)|g" \
    -e "s|@uname@|$(command -v uname)|g" \
    -e "s|@flock@|$TEMP_DIR/bin/flock|g" \
    "$PWD/home-manager/services/dotfiles-doppler-sync/sync.sh" >"$TEMP_DIR/sync.sh"
  chmod +x "$TEMP_DIR/sync.sh"
}

cleanup_sync() {
  rm -rf "$TEMP_DIR"
}

Before 'setup_sync'
After 'cleanup_sync'

It 'writes .env with 0600 permissions, trims the token, and never logs secrets'
printf '  test-service-token-123  \n' >"$TEMP_DIR/home/.config/doppler/dotfiles-prd.token"
chmod 600 "$TEMP_DIR/home/.config/doppler/dotfiles-prd.token"

When run bash -c '
      umask 022
      HOME="'"$TEMP_DIR"'/home" \
      XDG_RUNTIME_DIR="'"$TEMP_DIR"'/runtime" \
      TEST_STATE_DIR="'"$TEMP_DIR"'" \
      HOST="example-host" \
      MOCK_DOPPLER_PAYLOAD="API_KEY=super_secret_value" \
      bash "'"$TEMP_DIR"'/sync.sh"
      mode=$(stat -c "%a" "'"$TEMP_DIR"'/home/dotfiles/.env" 2>/dev/null || stat -f "%Lp" "'"$TEMP_DIR"'/home/dotfiles/.env")
      printf "mode=%s token=%s content=%s\n" \
        "$mode" \
        "$(cat "'"$TEMP_DIR"'/seen-token")" \
        "$(cat "'"$TEMP_DIR"'/home/dotfiles/.env")"
    '
The status should be success
The output should equal 'mode=600 token=test-service-token-123 content=API_KEY=super_secret_value'
End

It 'does not touch .env when downloaded content is identical'
printf 'test-service-token-123\n' >"$TEMP_DIR/home/.config/doppler/dotfiles-prd.token"
printf 'API_KEY=unchanged_secret\n' >"$TEMP_DIR/home/dotfiles/.env"
chmod 600 "$TEMP_DIR/home/dotfiles/.env"

When run bash -c '
      before=$(stat -c "%i:%Y" "'"$TEMP_DIR"'/home/dotfiles/.env" 2>/dev/null || stat -f "%i:%m" "'"$TEMP_DIR"'/home/dotfiles/.env")
      HOME="'"$TEMP_DIR"'/home" \
      XDG_RUNTIME_DIR="'"$TEMP_DIR"'/runtime" \
      TEST_STATE_DIR="'"$TEMP_DIR"'" \
      HOST="example-host" \
      MOCK_DOPPLER_PAYLOAD="API_KEY=unchanged_secret" \
      bash "'"$TEMP_DIR"'/sync.sh"
      after=$(stat -c "%i:%Y" "'"$TEMP_DIR"'/home/dotfiles/.env" 2>/dev/null || stat -f "%i:%m" "'"$TEMP_DIR"'/home/dotfiles/.env")
      [ "$before" = "$after" ] && echo "untouched"
    '
The status should be success
The output should equal 'untouched'
End

It 'atomically replaces .env when downloaded content changes'
printf 'test-service-token-123\n' >"$TEMP_DIR/home/.config/doppler/dotfiles-prd.token"
printf 'API_KEY=old_secret\n' >"$TEMP_DIR/home/dotfiles/.env"
chmod 600 "$TEMP_DIR/home/dotfiles/.env"

When run bash -c '
      HOME="'"$TEMP_DIR"'/home" \
      XDG_RUNTIME_DIR="'"$TEMP_DIR"'/runtime" \
      TEST_STATE_DIR="'"$TEMP_DIR"'" \
      HOST="example-host" \
      MOCK_DOPPLER_PAYLOAD="API_KEY=new_secret" \
      bash "'"$TEMP_DIR"'/sync.sh"
      cat "'"$TEMP_DIR"'/home/dotfiles/.env"
    '
The status should be success
The output should equal 'API_KEY=new_secret'
End

It 'exits cleanly without invoking doppler when the token file is absent'
When run bash -c '
      HOME="'"$TEMP_DIR"'/home" \
      XDG_RUNTIME_DIR="'"$TEMP_DIR"'/runtime" \
      TEST_STATE_DIR="'"$TEMP_DIR"'" \
      bash "'"$TEMP_DIR"'/sync.sh"
      [ ! -e "'"$TEMP_DIR"'/seen-token" ] && [ ! -e "'"$TEMP_DIR"'/home/dotfiles/.env" ] && echo "noop"
    '
The status should be success
The output should equal 'noop'
End

It 'exits cleanly without invoking doppler when another sync holds the lock'
printf 'test-service-token-123\n' >"$TEMP_DIR/home/.config/doppler/dotfiles-prd.token"

When run bash -c '
      HOME="'"$TEMP_DIR"'/home" \
      XDG_RUNTIME_DIR="'"$TEMP_DIR"'/runtime" \
      TEST_STATE_DIR="'"$TEMP_DIR"'" \
      MOCK_FLOCK_BUSY=1 \
      bash "'"$TEMP_DIR"'/sync.sh"
      [ ! -e "'"$TEMP_DIR"'/seen-token" ] && echo "skipped"
    '
The status should be success
The output should equal 'skipped'
End

It 'preserves existing .env and fails if doppler returns an empty payload'
printf 'test-service-token-123\n' >"$TEMP_DIR/home/.config/doppler/dotfiles-prd.token"
printf 'API_KEY=keep_me\n' >"$TEMP_DIR/home/dotfiles/.env"
chmod 600 "$TEMP_DIR/home/dotfiles/.env"

When run bash -c '
      set +e
      HOME="'"$TEMP_DIR"'/home" \
      XDG_RUNTIME_DIR="'"$TEMP_DIR"'/runtime" \
      TEST_STATE_DIR="'"$TEMP_DIR"'" \
      MOCK_DOPPLER_EMPTY=1 \
      bash "'"$TEMP_DIR"'/sync.sh" 2>/dev/null
      rc=$?
      printf "rc=%s content=%s\n" "$rc" "$(cat "'"$TEMP_DIR"'/home/dotfiles/.env")"
    '
The status should be success
The output should equal 'rc=1 content=API_KEY=keep_me'
End
End
