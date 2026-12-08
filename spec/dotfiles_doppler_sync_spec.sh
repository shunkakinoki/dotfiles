#shellcheck shell=sh

Describe 'dotfiles-prd Doppler sync'
SCRIPT="$SHELLSPEC_PROJECT_ROOT/home-manager/modules/dotfiles-prd/sync.sh"
FILTER="$SHELLSPEC_PROJECT_ROOT/scripts/filter-host-env.sh"

file_inode() {
  stat -c '%i' "$1" 2>/dev/null || stat -f '%i' "$1"
}

file_mode() {
  stat -c '%a' "$1" 2>/dev/null || stat -f '%Lp' "$1"
}

setup() {
  TEMP_DIR="$(mktemp -d)"
  mkdir -p "$TEMP_DIR/bin" "$TEMP_DIR/agenix" "$TEMP_DIR/dotfiles"
  printf 'DOPPLER_TOKEN=dp.st.prd.fixture\n' >"$TEMP_DIR/agenix/dotfiles-prd.env"
  chmod 600 "$TEMP_DIR/agenix/dotfiles-prd.env"
  cat >"$TEMP_DIR/bin/systemctl" <<EOF
#!/usr/bin/env bash
printf '%s\n' "\$*" >>"$TEMP_DIR/systemctl.log"
EOF
  chmod +x "$TEMP_DIR/bin/systemctl"
}

cleanup() {
  rm -rf "$TEMP_DIR"
}

BeforeEach 'setup'
AfterEach 'cleanup'

It 'syncs filtered secrets atomically with 0600 permissions and reloads cliproxyapi'
cat >"$TEMP_DIR/bin/doppler" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
[ "${DOPPLER_TOKEN:-}" = "dp.st.prd.fixture" ] || exit 1
[ -n "${DOPPLER_CONFIG_DIR:-}" ] && [ -d "$DOPPLER_CONFIG_DIR" ] || exit 2
cat <<'ENV'
SURPLUS_BULK_API_KEY="acct-1"
SURPLUS_BULK_API_KEY_2="acct-2"
OPENCLAW_GATEWAY_TOKEN="strip-on-beskar"
ENV
EOF
chmod +x "$TEMP_DIR/bin/doppler"

When run env DOPPLER_TOKEN="dp.st.prd.ambient-agents-token" \
  HOME="$TEMP_DIR" \
  DOTFILES_PRD_ENV_FILE="$TEMP_DIR/agenix/dotfiles-prd.env" \
  DOTFILES_ENV_FILE="$TEMP_DIR/dotfiles/.env" \
  FILTER_HOST_ENV_SCRIPT="$FILTER" \
  DOPPLER_BIN="$TEMP_DIR/bin/doppler" \
  SYSTEMCTL_BIN="$TEMP_DIR/bin/systemctl" \
  bash "$SCRIPT" beskar
The status should be success
The file "$TEMP_DIR/dotfiles/.env" should be exist
The value "$(file_mode "$TEMP_DIR/dotfiles/.env")" should eq '600'
The contents of file "$TEMP_DIR/dotfiles/.env" should include 'SURPLUS_BULK_API_KEY="acct-1"'
The contents of file "$TEMP_DIR/dotfiles/.env" should include 'SURPLUS_BULK_API_KEY_2="acct-2"'
The contents of file "$TEMP_DIR/dotfiles/.env" should not include 'OPENCLAW_GATEWAY_TOKEN'
The contents of file "$TEMP_DIR/systemctl.log" should eq '--user try-reload-or-restart cliproxyapi.service'
End

It 'leaves unchanged .env inode intact, tightens loose permissions to 0600, and skips reload'
cat >"$TEMP_DIR/bin/doppler" <<'EOF'
#!/usr/bin/env bash
printf 'SURPLUS_BULK_API_KEY="acct-1"\n'
EOF
chmod +x "$TEMP_DIR/bin/doppler"
printf 'SURPLUS_BULK_API_KEY="acct-1"\n' >"$TEMP_DIR/dotfiles/.env"
chmod 644 "$TEMP_DIR/dotfiles/.env"
before_inode="$(file_inode "$TEMP_DIR/dotfiles/.env")"

When run env -u DOPPLER_TOKEN \
  HOME="$TEMP_DIR" \
  DOTFILES_PRD_ENV_FILE="$TEMP_DIR/agenix/dotfiles-prd.env" \
  DOTFILES_ENV_FILE="$TEMP_DIR/dotfiles/.env" \
  FILTER_HOST_ENV_SCRIPT="$FILTER" \
  DOPPLER_BIN="$TEMP_DIR/bin/doppler" \
  SYSTEMCTL_BIN="$TEMP_DIR/bin/systemctl" \
  bash "$SCRIPT" kyber
The status should be success
The value "$(file_inode "$TEMP_DIR/dotfiles/.env")" should eq "$before_inode"
The value "$(file_mode "$TEMP_DIR/dotfiles/.env")" should eq '600'
The file "$TEMP_DIR/systemctl.log" should not be exist
End

It 'refuses to overwrite existing .env when Doppler returns empty output'
cat >"$TEMP_DIR/bin/doppler" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF
chmod +x "$TEMP_DIR/bin/doppler"
printf 'SURPLUS_BULK_API_KEY="keep-me"\n' >"$TEMP_DIR/dotfiles/.env"
chmod 600 "$TEMP_DIR/dotfiles/.env"

When run env DOPPLER_TOKEN="dp.st.prd.ambient-agents-token" \
  HOME="$TEMP_DIR" \
  DOTFILES_PRD_ENV_FILE="$TEMP_DIR/agenix/dotfiles-prd.env" \
  DOTFILES_ENV_FILE="$TEMP_DIR/dotfiles/.env" \
  FILTER_HOST_ENV_SCRIPT="$FILTER" \
  DOPPLER_BIN="$TEMP_DIR/bin/doppler" \
  SYSTEMCTL_BIN="$TEMP_DIR/bin/systemctl" \
  bash "$SCRIPT" beskar
The status should be failure
The stderr should include 'refused empty or invalid Doppler payload'
The contents of file "$TEMP_DIR/dotfiles/.env" should eq 'SURPLUS_BULK_API_KEY="keep-me"'
The file "$TEMP_DIR/systemctl.log" should not be exist
End
End
