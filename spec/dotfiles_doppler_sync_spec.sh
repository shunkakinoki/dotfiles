#shellcheck shell=sh

Describe 'dotfiles-prd Doppler sync'
SCRIPT="$SHELLSPEC_PROJECT_ROOT/home-manager/modules/dotfiles-prd/sync.sh"
PUSH_SCRIPT="$SHELLSPEC_PROJECT_ROOT/home-manager/modules/dotfiles-prd/push-filtered.sh"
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

Describe 'kyber filtered SSH push'
setup_push() {
  cat >"$TEMP_DIR/dotfiles/.env" <<'EOF'
SURPLUS_BULK_API_KEY="acct-1"
OBJECTSTORE_SECRET_KEY="r2-secret"
HERMES_GATEWAY_TOKEN="kyber-only"
OPENCLAW_GATEWAY_TOKEN="kyber-only"
CPA_MANAGER_ADMIN_KEY="kyber-only"
GH_FLEET_APP_2_PRIVATE_KEY_B64="kyber-only"
EOF
  chmod 600 "$TEMP_DIR/dotfiles/.env"

  cat >"$TEMP_DIR/bin/ssh" <<EOF
#!/usr/bin/env bash
set -euo pipefail
batch_mode=0
strict_host_key=0
forward_agent_no=0
while [ "\$#" -gt 0 ]; do
  case "\$1" in
  -o)
    case "\$2" in
    BatchMode=yes) batch_mode=1 ;;
    StrictHostKeyChecking=yes) strict_host_key=1 ;;
    ForwardAgent=no) forward_agent_no=1 ;;
    esac
    shift 2
    ;;
  --)
    shift
    break
    ;;
  -*)
    shift
    ;;
  *)
    break
    ;;
  esac
done
[ "\$batch_mode" -eq 1 ] || { echo "missing BatchMode=yes" >&2; exit 20; }
[ "\$strict_host_key" -eq 1 ] || { echo "missing StrictHostKeyChecking=yes" >&2; exit 21; }
[ "\$forward_agent_no" -eq 1 ] || { echo "missing ForwardAgent=no" >&2; exit 22; }
host="\$1"
cmd="\$2"
printf '%s\n' "\$host" >>"$TEMP_DIR/ssh-targets.log"
if [ "\${FAIL_HOST:-}" = "\$host" ]; then
  echo "ssh: connect to host \$host timed out" >&2
  exit 255
fi
remote_home="$TEMP_DIR/remote-\$host"
mkdir -p "\$remote_home"
cat >"$TEMP_DIR/bin/systemctl-\$host" <<'SYS'
#!/usr/bin/env bash
printf '%s\n' "\$*" >>"\$REMOTE_SYS_LOG"
SYS
chmod +x "$TEMP_DIR/bin/systemctl-\$host"
remote_shell="\${TEST_REMOTE_SHELL:-/bin/bash}"
if [ "\${TRUNCATE_HOST:-}" = "\$host" ]; then
  head -c 5 | HOME="\$remote_home" \
    SYSTEMCTL_BIN="$TEMP_DIR/bin/systemctl-\$host" \
    REMOTE_SYS_LOG="$TEMP_DIR/systemctl-\$host.log" \
    "\$remote_shell" -c "\$cmd"
else
  HOME="\$remote_home" \
    SYSTEMCTL_BIN="$TEMP_DIR/bin/systemctl-\$host" \
    REMOTE_SYS_LOG="$TEMP_DIR/systemctl-\$host.log" \
    "\$remote_shell" -c "\$cmd"
fi
EOF
  chmod +x "$TEMP_DIR/bin/ssh"
}

BeforeEach 'setup_push'

It 'pushes host-filtered .env atomically with 0600 permissions over non-interactive SSH and reloads cliproxyapi'
When run env \
  HOME="$TEMP_DIR" \
  DOTFILES_ENV_FILE="$TEMP_DIR/dotfiles/.env" \
  FILTER_HOST_ENV_SCRIPT="$FILTER" \
  SSH_BIN="$TEMP_DIR/bin/ssh" \
  bash "$PUSH_SCRIPT" beskar kamino1
The status should be success
The file "$TEMP_DIR/remote-beskar/dotfiles/.env" should be exist
The value "$(file_mode "$TEMP_DIR/remote-beskar/dotfiles/.env")" should eq '600'
The contents of file "$TEMP_DIR/remote-beskar/dotfiles/.env" should include 'SURPLUS_BULK_API_KEY="acct-1"'
The contents of file "$TEMP_DIR/remote-beskar/dotfiles/.env" should include 'OBJECTSTORE_SECRET_KEY="r2-secret"'
The contents of file "$TEMP_DIR/remote-beskar/dotfiles/.env" should not include 'HERMES_GATEWAY_TOKEN'
The contents of file "$TEMP_DIR/remote-beskar/dotfiles/.env" should not include 'OPENCLAW_GATEWAY_TOKEN'
The contents of file "$TEMP_DIR/remote-beskar/dotfiles/.env" should not include 'CPA_MANAGER_ADMIN_KEY'
The contents of file "$TEMP_DIR/remote-beskar/dotfiles/.env" should not include 'GH_FLEET_APP_2_PRIVATE_KEY_B64'
The contents of file "$TEMP_DIR/systemctl-beskar.log" should eq '--user try-reload-or-restart cliproxyapi.service'
The file "$TEMP_DIR/remote-kamino1/dotfiles/.env" should be exist
The value "$(file_mode "$TEMP_DIR/remote-kamino1/dotfiles/.env")" should eq '600'
The contents of file "$TEMP_DIR/remote-kamino1/dotfiles/.env" should include 'SURPLUS_BULK_API_KEY="acct-1"'
The contents of file "$TEMP_DIR/remote-kamino1/dotfiles/.env" should not include 'OBJECTSTORE_SECRET_KEY'
The contents of file "$TEMP_DIR/remote-kamino1/dotfiles/.env" should not include 'HERMES_GATEWAY_TOKEN'
The contents of file "$TEMP_DIR/remote-kamino1/dotfiles/.env" should not include 'GH_FLEET_APP_2_PRIVATE_KEY_B64'
The contents of file "$TEMP_DIR/systemctl-kamino1.log" should eq '--user try-reload-or-restart cliproxyapi.service'
End

It 'leaves unchanged remote .env inode intact, tightens mode to 0600, and skips reload'
mkdir -p "$TEMP_DIR/remote-kamino1/dotfiles"
printf 'SURPLUS_BULK_API_KEY="acct-1"\n' >"$TEMP_DIR/remote-kamino1/dotfiles/.env"
chmod 644 "$TEMP_DIR/remote-kamino1/dotfiles/.env"
before_inode="$(file_inode "$TEMP_DIR/remote-kamino1/dotfiles/.env")"

When run env \
  HOME="$TEMP_DIR" \
  DOTFILES_ENV_FILE="$TEMP_DIR/dotfiles/.env" \
  FILTER_HOST_ENV_SCRIPT="$FILTER" \
  SSH_BIN="$TEMP_DIR/bin/ssh" \
  bash "$PUSH_SCRIPT" kamino1
The status should be success
The value "$(file_inode "$TEMP_DIR/remote-kamino1/dotfiles/.env")" should eq "$before_inode"
The value "$(file_mode "$TEMP_DIR/remote-kamino1/dotfiles/.env")" should eq '600'
The file "$TEMP_DIR/systemctl-kamino1.log" should not be exist
End

It 'works when the remote login shell is fish'
Skip if 'fish is not installed' [ ! -x "$(command -v fish 2>/dev/null || echo /nonexistent)" ]
fish_bin="$(command -v fish)"
When run env \
  HOME="$TEMP_DIR" \
  DOTFILES_ENV_FILE="$TEMP_DIR/dotfiles/.env" \
  FILTER_HOST_ENV_SCRIPT="$FILTER" \
  SSH_BIN="$TEMP_DIR/bin/ssh" \
  TEST_REMOTE_SHELL="$fish_bin" \
  bash "$PUSH_SCRIPT" kamino2
The status should be success
The file "$TEMP_DIR/remote-kamino2/dotfiles/.env" should be exist
The value "$(file_mode "$TEMP_DIR/remote-kamino2/dotfiles/.env")" should eq '600'
The contents of file "$TEMP_DIR/remote-kamino2/dotfiles/.env" should include 'SURPLUS_BULK_API_KEY="acct-1"'
The contents of file "$TEMP_DIR/remote-kamino2/dotfiles/.env" should not include 'OBJECTSTORE_SECRET_KEY'
End

It 'never pushes to personal workstations matic or galactica'
When run env \
  HOME="$TEMP_DIR" \
  DOTFILES_ENV_FILE="$TEMP_DIR/dotfiles/.env" \
  FILTER_HOST_ENV_SCRIPT="$FILTER" \
  SSH_BIN="$TEMP_DIR/bin/ssh" \
  bash "$PUSH_SCRIPT" matic galactica matic.tail950b36.ts.net kamino1
The status should be success
The stderr should include 'refusing to push to personal workstation matic'
The stderr should include 'refusing to push to personal workstation galactica'
The contents of file "$TEMP_DIR/ssh-targets.log" should eq 'kamino1'
The file "$TEMP_DIR/remote-matic/dotfiles/.env" should not be exist
The file "$TEMP_DIR/remote-galactica/dotfiles/.env" should not be exist
End

It 'continues converging other hosts and exits 0 when one worker is unreachable'
When run env \
  HOME="$TEMP_DIR" \
  DOTFILES_ENV_FILE="$TEMP_DIR/dotfiles/.env" \
  FILTER_HOST_ENV_SCRIPT="$FILTER" \
  SSH_BIN="$TEMP_DIR/bin/ssh" \
  FAIL_HOST="kamino2" \
  bash "$PUSH_SCRIPT" kamino1 kamino2 kamino3
The status should be success
The stderr should include 'warning: failed to push filtered env to kamino2'
The file "$TEMP_DIR/remote-kamino1/dotfiles/.env" should be exist
The file "$TEMP_DIR/remote-kamino2/dotfiles/.env" should not be exist
The file "$TEMP_DIR/remote-kamino3/dotfiles/.env" should be exist
End

It 'rejects truncated SSH payloads via SHA256 check and keeps existing remote .env intact'
mkdir -p "$TEMP_DIR/remote-kamino4/dotfiles"
printf 'SURPLUS_BULK_API_KEY="keep-existing"\n' >"$TEMP_DIR/remote-kamino4/dotfiles/.env"
chmod 600 "$TEMP_DIR/remote-kamino4/dotfiles/.env"

When run env \
  HOME="$TEMP_DIR" \
  DOTFILES_ENV_FILE="$TEMP_DIR/dotfiles/.env" \
  FILTER_HOST_ENV_SCRIPT="$FILTER" \
  SSH_BIN="$TEMP_DIR/bin/ssh" \
  TRUNCATE_HOST="kamino4" \
  DOTFILES_PUSH_STRICT=1 \
  bash "$PUSH_SCRIPT" kamino4
The status should be failure
The stderr should include 'warning: failed to push filtered env to kamino4'
The contents of file "$TEMP_DIR/remote-kamino4/dotfiles/.env" should eq 'SURPLUS_BULK_API_KEY="keep-existing"'
The file "$TEMP_DIR/systemctl-kamino4.log" should not be exist
End

It 'fails when source .env is missing or invalid'
: >"$TEMP_DIR/dotfiles/.env"
When run env \
  HOME="$TEMP_DIR" \
  DOTFILES_ENV_FILE="$TEMP_DIR/dotfiles/.env" \
  FILTER_HOST_ENV_SCRIPT="$FILTER" \
  SSH_BIN="$TEMP_DIR/bin/ssh" \
  bash "$PUSH_SCRIPT" kamino1
The status should be failure
The stderr should include 'missing or invalid source env file'
The file "$TEMP_DIR/ssh-targets.log" should not be exist
End

It 'enforces server-side least privilege in secrets.nix, agenix keys, and kyber-only push wiring'
# shellcheck disable=SC2016
When run env ROOT="$SHELLSPEC_PROJECT_ROOT" bash -c '
      set -euo pipefail
      secrets_nix="$ROOT/named-hosts/dotfiles-prd/secrets.nix"
      keys_dir="$ROOT/named-hosts/dotfiles-prd/keys"
      module_nix="$ROOT/home-manager/modules/dotfiles-prd/default.nix"
      grep -Fq "\"kyber\"" "$secrets_nix"
      grep -Fq "\"matic\"" "$secrets_nix"
      ! grep -Eq "\"(beskar|kamino[0-9]*)\"" "$secrets_nix"
      [ -f "$keys_dir/kyber.age" ]
      [ -f "$keys_dir/matic.age" ]
      for forbidden in beskar kamino1 kamino2 kamino3 kamino4 kamino5 kamino6; do
        [ ! -e "$keys_dir/${forbidden}.age" ] || { echo "unexpected worker key: ${forbidden}.age"; exit 1; }
      done
      grep -Fq "lib.optionalAttrs host.isKyber" "$module_nix"
      grep -Fq "ExecStartPost" "$module_nix"
      echo ok
    '
The status should be success
The output should eq 'ok'
End
End
End
