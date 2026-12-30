#!/usr/bin/env bash
# shellcheck disable=SC2016,SC2329

Describe 'cliproxyapi-proxy-secrets-sync service'
setup_sync() {
  TEMP_DIR="$(mktemp -d)"
  mkdir -p "$TEMP_DIR/bin" "$TEMP_DIR/home/.config/doppler" "$TEMP_DIR/home/.config/agenix" "$TEMP_DIR/runtime"

  cat >"$TEMP_DIR/bin/doppler" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
printf '%s\n' "${DOPPLER_TOKEN:-}" >"${TEST_STATE_DIR}/seen-token"
printf '%s\n' "$*" >"${TEST_STATE_DIR}/seen-args"
if [ -n "${MOCK_DOPPLER_EMPTY:-}" ]; then
  exit 0
fi
printf '%s\n' "${MOCK_DOPPLER_PAYLOAD:-SURPLUS_API_KEY=surplus_default}"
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
    -e "s|@grep@|$(command -v grep)|g" \
    -e "s|@cmp@|$(command -v cmp)|g" \
    -e "s|@chmod@|$(command -v chmod)|g" \
    -e "s|@mkdir@|$(command -v mkdir)|g" \
    -e "s|@mv@|$(command -v mv)|g" \
    -e "s|@mktemp@|$(command -v mktemp)|g" \
    -e "s|@rm@|$(command -v rm)|g" \
    -e "s|@sed@|$(command -v sed)|g" \
    -e "s|@tr@|$(command -v tr)|g" \
    -e "s|@head@|$(command -v head)|g" \
    -e "s|@flock@|$TEMP_DIR/bin/flock|g" \
    "$PWD/home-manager/services/cliproxyapi/scripts/sync-proxy-secrets.sh" >"$TEMP_DIR/sync-proxy-secrets.sh"
  chmod +x "$TEMP_DIR/sync-proxy-secrets.sh"
}

cleanup_sync() {
  rm -rf "$TEMP_DIR"
}

Before 'setup_sync'
After 'cleanup_sync'

It 'filters only inference SURPLUS_*, BOUNDLESS_*, NVIDIA_API_KEY*, and BOT_ACCOUNT_*_NVIDIA_API_KEY* keys, writes 0600, and trims token file'
printf '  test-dotfiles-token-123  \n' >"$TEMP_DIR/home/.config/doppler/cliproxy-dotfiles-prd.token"
chmod 600 "$TEMP_DIR/home/.config/doppler/cliproxy-dotfiles-prd.token"

When run bash -c '
      umask 022
      unset DOPPLER_TOKEN
      HOME="'"$TEMP_DIR"'/home" \
      XDG_RUNTIME_DIR="'"$TEMP_DIR"'/runtime" \
      TEST_STATE_DIR="'"$TEMP_DIR"'" \
      MOCK_DOPPLER_PAYLOAD="$(printf "%s\n%s\n%s\n%s\n%s\n%s\n%s\n%s\n%s" \
        "UNRELATED_KEY=ignore_me" \
        "SURPLUS_BILLING_API_KEY=billing_ignore" \
        "SURPLUS_API_KEY=surplus_val_1" \
        "BOUNDLESS_API_KEY=test-boundless" \
        "NVIDIA_API_KEY=nvidia_val_1" \
        "NVIDIA_API_KEYS=nvidia_val_2,nvidia_val_3" \
        "BOT_ACCOUNT_1_NVIDIA_API_KEY=bot_nvidia_1" \
        "BOT_ACCOUNT_1_EMAIL=bot_email_ignored" \
        "OTHER_SECRET=also_ignored")" \
      bash "'"$TEMP_DIR"'/sync-proxy-secrets.sh"
      out="'"$TEMP_DIR"'/home/.config/cliproxyapi/proxy-secrets.env"
      mode=$(stat -c "%a" "$out" 2>/dev/null || stat -f "%Lp" "$out")
      printf "mode=%s token=%s args=%s\n" "$mode" "$(cat "'"$TEMP_DIR"'/seen-token")" "$(cat "'"$TEMP_DIR"'/seen-args")"
      cat "$out"
    '
The status should be success
The line 1 of output should equal 'mode=600 token=test-dotfiles-token-123 args=secrets download --project dotfiles --config prd --format env --no-file'
The line 2 of output should equal 'SURPLUS_API_KEY=surplus_val_1'
The line 3 of output should equal 'BOUNDLESS_API_KEY=test-boundless'
The line 4 of output should equal 'NVIDIA_API_KEY=nvidia_val_1'
The line 5 of output should equal 'NVIDIA_API_KEYS=nvidia_val_2,nvidia_val_3'
The line 6 of output should equal 'BOT_ACCOUNT_1_NVIDIA_API_KEY=bot_nvidia_1'
The lines of output should equal 6
End

It 'reads DOPPLER_TOKEN from agenix dotfiles-prd.env when token file is absent'
printf 'DOPPLER_TOKEN="test-agenix-token-456"\n' >"$TEMP_DIR/home/.config/agenix/dotfiles-prd.env"
chmod 600 "$TEMP_DIR/home/.config/agenix/dotfiles-prd.env"

When run bash -c '
      unset DOPPLER_TOKEN
      HOME="'"$TEMP_DIR"'/home" \
      XDG_RUNTIME_DIR="'"$TEMP_DIR"'/runtime" \
      TEST_STATE_DIR="'"$TEMP_DIR"'" \
      MOCK_DOPPLER_PAYLOAD="SURPLUS_BULK_API_KEY=bulk_val" \
      bash "'"$TEMP_DIR"'/sync-proxy-secrets.sh"
      printf "token=%s content=%s\n" \
        "$(cat "'"$TEMP_DIR"'/seen-token")" \
        "$(cat "'"$TEMP_DIR"'/home/.config/cliproxyapi/proxy-secrets.env")"
    '
The status should be success
The output should equal 'token=test-agenix-token-456 content=SURPLUS_BULK_API_KEY=bulk_val'
End

It 'ignores ambient DOPPLER_TOKEN and agenix agents-prd.env so agents/prd tokens never break or feed sync'
printf 'DOPPLER_TOKEN="agents-token-must-be-ignored"\n' >"$TEMP_DIR/home/.config/agenix/agents-prd.env"
chmod 600 "$TEMP_DIR/home/.config/agenix/agents-prd.env"

When run bash -c '
      DOPPLER_TOKEN="ambient-agents-token" \
      HOME="'"$TEMP_DIR"'/home" \
      XDG_RUNTIME_DIR="'"$TEMP_DIR"'/runtime" \
      TEST_STATE_DIR="'"$TEMP_DIR"'" \
      bash "'"$TEMP_DIR"'/sync-proxy-secrets.sh"
      [ ! -e "'"$TEMP_DIR"'/seen-token" ] && [ ! -e "'"$TEMP_DIR"'/home/.config/cliproxyapi/proxy-secrets.env" ] && echo "ignored"
    '
The status should be success
The output should equal 'ignored'
End

It 'prefers CLIPROXY_DOPPLER_TOKEN over token files and ignores ambient DOPPLER_TOKEN'
printf 'file-token-ignored\n' >"$TEMP_DIR/home/.config/doppler/cliproxy-dotfiles-prd.token"

When run bash -c '
      DOPPLER_TOKEN="ambient-agents-token" \
      CLIPROXY_DOPPLER_TOKEN="env-token-789" \
      HOME="'"$TEMP_DIR"'/home" \
      XDG_RUNTIME_DIR="'"$TEMP_DIR"'/runtime" \
      TEST_STATE_DIR="'"$TEMP_DIR"'" \
      MOCK_DOPPLER_PAYLOAD="BOUNDLESS_API_KEY=env_val" \
      bash "'"$TEMP_DIR"'/sync-proxy-secrets.sh"
      cat "'"$TEMP_DIR"'/seen-token"
    '
The status should be success
The output should equal 'env-token-789'
End

It 'does not touch proxy-secrets.env when filtered content is unchanged'
mkdir -p "$TEMP_DIR/home/.config/cliproxyapi"
printf 'test-dotfiles-token-123\n' >"$TEMP_DIR/home/.config/doppler/cliproxy-dotfiles-prd.token"
printf 'SURPLUS_API_KEY=same_val\n' >"$TEMP_DIR/home/.config/cliproxyapi/proxy-secrets.env"
chmod 600 "$TEMP_DIR/home/.config/cliproxyapi/proxy-secrets.env"

When run bash -c '
      unset DOPPLER_TOKEN
      out="'"$TEMP_DIR"'/home/.config/cliproxyapi/proxy-secrets.env"
      before=$(stat -c "%i:%Y" "$out" 2>/dev/null || stat -f "%i:%m" "$out")
      HOME="'"$TEMP_DIR"'/home" \
      XDG_RUNTIME_DIR="'"$TEMP_DIR"'/runtime" \
      TEST_STATE_DIR="'"$TEMP_DIR"'" \
      MOCK_DOPPLER_PAYLOAD="$(printf "%s\n%s" "UNRELATED=changed" "SURPLUS_API_KEY=same_val")" \
      bash "'"$TEMP_DIR"'/sync-proxy-secrets.sh"
      after=$(stat -c "%i:%Y" "$out" 2>/dev/null || stat -f "%i:%m" "$out")
      [ "$before" = "$after" ] && echo "untouched"
    '
The status should be success
The output should equal 'untouched'
End

It 'atomically replaces proxy-secrets.env when a proxy key changes'
mkdir -p "$TEMP_DIR/home/.config/cliproxyapi"
printf 'test-dotfiles-token-123\n' >"$TEMP_DIR/home/.config/doppler/cliproxy-dotfiles-prd.token"
printf 'SURPLUS_API_KEY=old_val\n' >"$TEMP_DIR/home/.config/cliproxyapi/proxy-secrets.env"
chmod 600 "$TEMP_DIR/home/.config/cliproxyapi/proxy-secrets.env"

When run bash -c '
      unset DOPPLER_TOKEN
      HOME="'"$TEMP_DIR"'/home" \
      XDG_RUNTIME_DIR="'"$TEMP_DIR"'/runtime" \
      TEST_STATE_DIR="'"$TEMP_DIR"'" \
      MOCK_DOPPLER_PAYLOAD="SURPLUS_API_KEY=rotated_val" \
      bash "'"$TEMP_DIR"'/sync-proxy-secrets.sh"
      cat "'"$TEMP_DIR"'/home/.config/cliproxyapi/proxy-secrets.env"
    '
The status should be success
The output should equal 'SURPLUS_API_KEY=rotated_val'
End

It 'exits cleanly without invoking doppler when no token is available'
When run bash -c '
      unset DOPPLER_TOKEN
      HOME="'"$TEMP_DIR"'/home" \
      XDG_RUNTIME_DIR="'"$TEMP_DIR"'/runtime" \
      TEST_STATE_DIR="'"$TEMP_DIR"'" \
      bash "'"$TEMP_DIR"'/sync-proxy-secrets.sh"
      [ ! -e "'"$TEMP_DIR"'/seen-token" ] && [ ! -e "'"$TEMP_DIR"'/home/.config/cliproxyapi/proxy-secrets.env" ] && echo "noop"
    '
The status should be success
The output should equal 'noop'
End

It 'exits cleanly without invoking doppler when another sync holds the lock'
printf 'test-dotfiles-token-123\n' >"$TEMP_DIR/home/.config/doppler/cliproxy-dotfiles-prd.token"

When run bash -c '
      unset DOPPLER_TOKEN
      HOME="'"$TEMP_DIR"'/home" \
      XDG_RUNTIME_DIR="'"$TEMP_DIR"'/runtime" \
      TEST_STATE_DIR="'"$TEMP_DIR"'" \
      MOCK_FLOCK_BUSY=1 \
      bash "'"$TEMP_DIR"'/sync-proxy-secrets.sh"
      [ ! -e "'"$TEMP_DIR"'/seen-token" ] && echo "skipped"
    '
The status should be success
The output should equal 'skipped'
End

It 'preserves existing proxy-secrets.env and fails if doppler returns an empty payload'
mkdir -p "$TEMP_DIR/home/.config/cliproxyapi"
printf 'test-dotfiles-token-123\n' >"$TEMP_DIR/home/.config/doppler/cliproxy-dotfiles-prd.token"
printf 'SURPLUS_API_KEY=keep_me\n' >"$TEMP_DIR/home/.config/cliproxyapi/proxy-secrets.env"
chmod 600 "$TEMP_DIR/home/.config/cliproxyapi/proxy-secrets.env"

When run bash -c '
      set +e
      unset DOPPLER_TOKEN
      HOME="'"$TEMP_DIR"'/home" \
      XDG_RUNTIME_DIR="'"$TEMP_DIR"'/runtime" \
      TEST_STATE_DIR="'"$TEMP_DIR"'" \
      MOCK_DOPPLER_EMPTY=1 \
      bash "'"$TEMP_DIR"'/sync-proxy-secrets.sh" 2>/dev/null
      rc=$?
      printf "rc=%s content=%s\n" "$rc" "$(cat "'"$TEMP_DIR"'/home/.config/cliproxyapi/proxy-secrets.env")"
    '
The status should be success
The output should equal 'rc=1 content=SURPLUS_API_KEY=keep_me'
End
End
