#!/usr/bin/env bash
Describe 'named-hosts/kamino/activate.sh'
SCRIPT="$PWD/named-hosts/kamino/activate.sh"

setup() {
  # A host BASH_ENV can put real tools ahead of the stubs, which would run the
  # real T3 installer against the live service.
  unset BASH_ENV
  TEST_ROOT=$(mktemp -d)
  export T3CODE_HOME="$TEST_ROOT/default-t3"
  mkdir -p "$TEST_ROOT/bin"
  cat >"$TEST_ROOT/bin/id" <<'EOF'
#!/usr/bin/env bash
[ "${1:-}" = -u ] && printf '%s\n' "${MOCK_UID:-0}" || /usr/bin/id "$@"
EOF
  cat >"$TEST_ROOT/bin/cat" <<'EOF'
#!/usr/bin/env bash
if [ "${1:-}" = /proc/1/comm ]; then printf '%s\n' "${MOCK_INIT:-systemd}"; else /bin/cat "$@"; fi
EOF
  cat >"$TEST_ROOT/bin/ssh-keygen" <<'EOF'
#!/usr/bin/env bash
[ "${MOCK_KEYGEN_FAIL:-0}" = 1 ] && exit 1
exit 0
EOF
  for name in hostnamectl loginctl systemctl journalctl resolvectl tailscale mkdir chmod touch chown; do
    if [ "$name" = mkdir ] || [ "$name" = chmod ] || [ "$name" = touch ]; then
      tool_path=$(command -v "$name")
      cat >"$TEST_ROOT/bin/$name" <<EOF
#!/usr/bin/env bash
printf '%s %s\\n' '$name' "\$*" >>"\$COMMAND_LOG"
exec $tool_path "\$@"
EOF
    else
      cat >"$TEST_ROOT/bin/$name" <<EOF
#!/usr/bin/env bash
printf '%s %s\\n' '$name' "\$*" >>"\$COMMAND_LOG"
exit 0
EOF
    fi
  done
  cat >"$TEST_ROOT/bin/t3" <<'EOF'
#!/usr/bin/env bash
printf 't3 %s\n' "$*" >>"$COMMAND_LOG"
if [ "$1 $2" = "service install" ] && [ "${T3_INSTALL_EXIT:-0}" != 0 ]; then
  exit "$T3_INSTALL_EXIT"
fi
if [ "$1 $2" = "connect link" ] && [ "${T3_LINK_EXIT:-0}" != 0 ]; then
  exit "$T3_LINK_EXIT"
fi
exit 0
EOF
  cat >"$TEST_ROOT/bin/npx" <<'EOF'
#!/usr/bin/env bash
printf 'npx %s\n' "$*" >>"$COMMAND_LOG"
case "$*" in
  *"service install"*)
    if [ "${T3_INSTALL_EXIT:-0}" != 0 ]; then exit "$T3_INSTALL_EXIT"; fi
    ;;
  *"service update"*) exit "${T3_UPDATE_EXIT:-0}" ;;
esac
exit 0
EOF
  printf '/bin/fish\n' >"$TEST_ROOT/root-shell"
  cat >"$TEST_ROOT/bin/getent" <<EOF
#!/usr/bin/env bash
[ "\$*" = 'passwd root' ] && printf 'root:x:0:0:root:/root:%s\\n' "\$(/bin/cat '$TEST_ROOT/root-shell')"
EOF
  cat >"$TEST_ROOT/bin/chsh" <<EOF
#!/usr/bin/env bash
printf 'chsh %s\\n' "\$*" >>"\$COMMAND_LOG"
printf '%s\\n' "\$2" >'$TEST_ROOT/root-shell'
EOF
  chmod +x "$TEST_ROOT/bin"/*
  printf '#!/bin/sh\n' >"$TEST_ROOT/bash"
  chmod +x "$TEST_ROOT/bash"
  printf 'kamino100\n' >"$TEST_ROOT/identity"
  printf 'ssh-ed25519 AAAAexample\n' >"$TEST_ROOT/client.pub"
}
cleanup() { rm -rf "$TEST_ROOT"; }
Before setup
After cleanup

run_phase() {
  PATH="$TEST_ROOT/bin:/usr/bin:/bin" COMMAND_LOG="$TEST_ROOT/commands" bash "$SCRIPT" "$@"
}

It 'checks identity without writing'
When run run_phase check kamino100 "$TEST_ROOT/identity"
The status should be success
The path "$TEST_ROOT/commands" should not be exist
End

It 'disables hourly trim and retains an idle weekly opportunity'
printf '#!/bin/sh\nfstrim /\n' >"$TEST_ROOT/fstrim"
chmod +x "$TEST_ROOT/fstrim"
When run run_phase trim-schedule "$TEST_ROOT/fstrim" "$TEST_ROOT/service/worker-idle.conf" "$TEST_ROOT/timer/worker-weekly.conf" /nix/store/fixture/trim-idle.sh
The status should be success
The output should equal ''
The path "$TEST_ROOT/fstrim" should not be executable
The contents of file "$TEST_ROOT/service/worker-idle.conf" should include 'IOSchedulingClass=idle'
The contents of file "$TEST_ROOT/service/worker-idle.conf" should include 'ExecCondition=/bin/bash /nix/store/fixture/trim-idle.sh'
The contents of file "$TEST_ROOT/timer/worker-weekly.conf" should include 'OnCalendar=weekly'
The contents of file "$TEST_ROOT/timer/worker-weekly.conf" should include 'RandomizedDelaySec=6h'
The contents of file "$TEST_ROOT/timer/worker-weekly.conf" should include 'FixedRandomDelay=true'
The contents of file "$TEST_ROOT/timer/worker-weekly.conf" should include 'Persistent=false'
The contents of file "$TEST_ROOT/commands" should include 'systemctl restart fstrim.timer'
End

It 'preserves the scheduled deadline on repeated activation'
run_phase trim-schedule "$TEST_ROOT/fstrim" "$TEST_ROOT/service/worker-idle.conf" "$TEST_ROOT/timer/worker-weekly.conf" /nix/store/fixture/trim-idle.sh
: >"$TEST_ROOT/commands"
When run run_phase trim-schedule "$TEST_ROOT/fstrim" "$TEST_ROOT/service/worker-idle.conf" "$TEST_ROOT/timer/worker-weekly.conf" /nix/store/fixture/trim-idle.sh
The status should be success
The output should equal ''
The contents of file "$TEST_ROOT/commands" should include 'systemctl start fstrim.timer'
The contents of file "$TEST_ROOT/commands" should not include 'systemctl restart fstrim.timer'
The contents of file "$TEST_ROOT/commands" should not include 'systemctl daemon-reload'
End

It 'runs trim only when the measured disk is idle'
printf 'some avg10=0.00 avg60=0.50 avg300=4.00 total=100\n' >"$TEST_ROOT/io.pressure"
When run bash "$PWD/named-hosts/kamino/trim-idle.sh" "$TEST_ROOT/io.pressure"
The status should be success
The output should equal ''
End

It 'skips trim during disk pressure'
printf 'some avg10=0.00 avg60=1.00 avg300=4.00 total=100\n' >"$TEST_ROOT/io.pressure"
When run bash "$PWD/named-hosts/kamino/trim-idle.sh" "$TEST_ROOT/io.pressure"
The status should be failure
The output should equal ''
End

It 'skips trim when disk pressure is unknown'
printf 'malformed\n' >"$TEST_ROOT/io.pressure"
When run bash "$PWD/named-hosts/kamino/trim-idle.sh" "$TEST_ROOT/io.pressure"
The status should be failure
The output should equal ''
End

It 'skips trim when disk pressure is unavailable'
When run bash "$PWD/named-hosts/kamino/trim-idle.sh" "$TEST_ROOT/missing-pressure"
The status should be failure
The output should equal ''
The error should include 'missing-pressure'
End

It 'rejects a non-root install'
When run env MOCK_UID=1000 PATH="$TEST_ROOT/bin:/usr/bin:/bin" COMMAND_LOG="$TEST_ROOT/commands" bash "$SCRIPT" check kamino100 "$TEST_ROOT/identity"
The status should be failure
The error should include 'requires root'
End

It 'rejects a renamed or non-systemd install'
When run bash -c "printf 'kamino1\\n' > '$TEST_ROOT/identity'; MOCK_INIT=systemd MOCK_UID=0 PATH='$TEST_ROOT/bin:/usr/bin:/bin' COMMAND_LOG='$TEST_ROOT/commands' bash '$SCRIPT' check kamino100 '$TEST_ROOT/identity'"
The status should be failure
The error should include 'Refusing to rename'
End

It 'runs user manager commands in order'
When run run_phase user-manager kamino100
The status should be success
The contents of file "$TEST_ROOT/commands" should equal $'hostnamectl set-hostname kamino100\nloginctl enable-linger root\nsystemctl start user@0.service'
End

It 'starts the Herdr server after reloading user units'
When run run_phase start-herdr "$TEST_ROOT/bin/systemctl" enabled
The status should be success
The contents of file "$TEST_ROOT/commands" should equal $'systemctl --user daemon-reload\nsystemctl --user enable --now herdr-server.service\nsystemctl --user list-unit-files --type=timer --state=enabled --no-legend'
End

It 'stops, disables and clears every agent unit on CI boxes'
cat >"$TEST_ROOT/bin/systemctl" <<'EOF'
#!/usr/bin/env bash
printf 'systemctl %s\n' "$*" >>"$COMMAND_LOG"
case "$*" in
  *'list-unit-files --type=timer --state=enabled --no-legend')
    printf 'ci-box-warm.timer enabled enabled\n'
    ;;
  *'is-active'*) exit 3 ;;
esac
EOF
chmod +x "$TEST_ROOT/bin/systemctl"
When run run_phase start-herdr "$TEST_ROOT/bin/systemctl" disabled
The status should be success
The contents of file "$TEST_ROOT/commands" should include 'systemctl --user is-active --quiet -- herdr-server.service'
The contents of file "$TEST_ROOT/commands" should not include 'enable --now'
The contents of file "$TEST_ROOT/commands" should include 'systemctl --user stop -- herdr-server.service'
The contents of file "$TEST_ROOT/commands" should include 'systemctl --user disable -- herdr-server.service'
The contents of file "$TEST_ROOT/commands" should include 'systemctl --user stop -- t3-connect.timer'
The contents of file "$TEST_ROOT/commands" should include 'systemctl --user disable -- t3-connect.timer'
The contents of file "$TEST_ROOT/commands" should include 'systemctl --user reset-failed -- t3-connect.service'
The contents of file "$TEST_ROOT/commands" should include 'systemctl --user stop -- t3code.service'
The line 1 of contents of file "$TEST_ROOT/commands" should equal 'systemctl --user daemon-reload'
The contents of file "$TEST_ROOT/commands" should include 'systemctl --user start -- ci-box-warm.timer'
End

It 'fails CI-box activation when an agent unit survives the stop'
cat >"$TEST_ROOT/bin/systemctl" <<'EOF'
#!/usr/bin/env bash
printf 'systemctl %s\n' "$*" >>"$COMMAND_LOG"
case "$*" in
  *'is-active --quiet -- herdr-server.service') exit 0 ;;
  *'is-active'*) exit 3 ;;
esac
EOF
chmod +x "$TEST_ROOT/bin/systemctl"
When run run_phase start-herdr "$TEST_ROOT/bin/systemctl" disabled
The status should equal 1
The error should include 'still active after stop: herdr-server.service'
End

It 'starts every enabled user timer after reloading user units'
cat >"$TEST_ROOT/bin/systemctl" <<'EOF'
#!/usr/bin/env bash
printf 'systemctl %s\n' "$*" >>"$COMMAND_LOG"
case "$*" in
  *'list-unit-files --type=timer --state=enabled --no-legend')
    printf 'disk-cleanup.timer enabled enabled\ndotfiles-updater.timer enabled enabled\n'
    printf 'timer-listing-warning\n' >&2
    ;;
esac
EOF
chmod +x "$TEST_ROOT/bin/systemctl"
When run run_phase start-herdr "$TEST_ROOT/bin/systemctl" enabled
The status should be success
The contents of file "$TEST_ROOT/commands" should equal $'systemctl --user daemon-reload\nsystemctl --user enable --now herdr-server.service\nsystemctl --user list-unit-files --type=timer --state=enabled --no-legend\nsystemctl --user start -- disk-cleanup.timer\nsystemctl --user start -- dotfiles-updater.timer'
End

It 'runs an explicit timer helper path even when activate.sh is copied standalone'
mkdir -p "$TEST_ROOT/standalone"
cp -f "$SCRIPT" "$TEST_ROOT/standalone/activate.sh"
cat >"$TEST_ROOT/bin/systemctl" <<'EOF'
#!/usr/bin/env bash
printf 'systemctl %s\n' "$*" >>"$COMMAND_LOG"
case "$*" in
  *'list-unit-files --type=timer --state=enabled --no-legend')
    printf 'dotfiles-updater.timer enabled enabled\n'
    ;;
esac
EOF
chmod +x "$TEST_ROOT/bin/systemctl"
When run env PATH="$TEST_ROOT/bin:/usr/bin:/bin" COMMAND_LOG="$TEST_ROOT/commands" bash "$TEST_ROOT/standalone/activate.sh" start-herdr "$TEST_ROOT/bin/systemctl" enabled "$PWD/home-manager/services/disk-cleanup/start-enabled-user-timers.sh"
The status should be success
The contents of file "$TEST_ROOT/commands" should include 'systemctl --user start -- dotfiles-updater.timer'
End

It 'keeps starting remaining user timers when one start fails'
cat >"$TEST_ROOT/bin/systemctl" <<'EOF'
#!/usr/bin/env bash
printf 'systemctl %s\n' "$*" >>"$COMMAND_LOG"
case "$*" in
  *'list-unit-files --type=timer --state=enabled --no-legend')
    printf 'disk-cleanup.timer enabled enabled\ndotfiles-updater.timer enabled enabled\n'
    ;;
  *'start -- disk-cleanup.timer')
    exit 1
    ;;
esac
EOF
chmod +x "$TEST_ROOT/bin/systemctl"
When run run_phase start-herdr "$TEST_ROOT/bin/systemctl" enabled
The status should be success
The error should include 'Warning: could not start disk-cleanup.timer'
The error should not include 'timer-listing-warning'
The contents of file "$TEST_ROOT/commands" should equal $'systemctl --user daemon-reload\nsystemctl --user enable --now herdr-server.service\nsystemctl --user list-unit-files --type=timer --state=enabled --no-legend\nsystemctl --user start -- disk-cleanup.timer\nsystemctl --user start -- dotfiles-updater.timer'
End

It 'lists bash and makes it the root login shell when root is on fish'
printf '/bin/sh\n/bin/fish\n%s\n' "$TEST_ROOT/bash-language-server" >"$TEST_ROOT/shells"
When run run_phase login-shell "$TEST_ROOT/bash" "$TEST_ROOT/shells"
The status should be success
The line 1 of output should equal "Added $TEST_ROOT/bash to $TEST_ROOT/shells."
The line 2 of output should equal "Set root's login shell to $TEST_ROOT/bash."
The contents of file "$TEST_ROOT/shells" should equal "$(printf '/bin/sh\n/bin/fish\n%s\n%s' "$TEST_ROOT/bash-language-server" "$TEST_ROOT/bash")"
The contents of file "$TEST_ROOT/commands" should equal "chsh -s $TEST_ROOT/bash root"
End

It 'changes only the login shell when bash is already listed'
printf '/bin/fish\n%s\n' "$TEST_ROOT/bash" >"$TEST_ROOT/shells"
When run run_phase login-shell "$TEST_ROOT/bash" "$TEST_ROOT/shells"
The status should be success
The output should equal "Set root's login shell to $TEST_ROOT/bash."
The contents of file "$TEST_ROOT/shells" should equal "$(printf '/bin/fish\n%s' "$TEST_ROOT/bash")"
The contents of file "$TEST_ROOT/commands" should equal "chsh -s $TEST_ROOT/bash root"
End

It 'makes no changes once bash is listed and is the root login shell'
printf '/bin/fish\n%s\n' "$TEST_ROOT/bash" >"$TEST_ROOT/shells"
printf '%s\n' "$TEST_ROOT/bash" >"$TEST_ROOT/root-shell"
When run run_phase login-shell "$TEST_ROOT/bash" "$TEST_ROOT/shells"
The status should be success
The output should be blank
The contents of file "$TEST_ROOT/shells" should equal "$(printf '/bin/fish\n%s' "$TEST_ROOT/bash")"
The path "$TEST_ROOT/commands" should not be exist
End

It 'refuses a missing bash without changing the login shell'
printf '/bin/fish\n' >"$TEST_ROOT/shells"
When run run_phase login-shell "$TEST_ROOT/missing-bash" "$TEST_ROOT/shells"
The status should be failure
The error should include "Refusing to change root's login shell: $TEST_ROOT/missing-bash"
The contents of file "$TEST_ROOT/shells" should equal '/bin/fish'
The path "$TEST_ROOT/commands" should not be exist
End

It 'refuses a non-executable bash without changing the login shell'
printf '/bin/fish\n' >"$TEST_ROOT/shells"
: >"$TEST_ROOT/plain-bash"
When run run_phase login-shell "$TEST_ROOT/plain-bash" "$TEST_ROOT/shells"
The status should be failure
The error should include "Refusing to change root's login shell: $TEST_ROOT/plain-bash"
The contents of file "$TEST_ROOT/shells" should equal '/bin/fish'
The path "$TEST_ROOT/commands" should not be exist
End

Describe 'tailscale phase'
mock_tailscale_state() {
  cat >"$TEST_ROOT/bin/tailscale" <<EOF
#!/usr/bin/env bash
printf 'tailscale %s\\n' "\$*" >>"\$COMMAND_LOG"
[ "\$1" = status ] && printf '{\\n  "Version": "1.104.4",\\n  "BackendState": "$1"\\n}\\n'
exit 0
EOF
}

Parameters
NeedsLogin up
NoState up
Running set
Starting set
Stopped set
End

It "runs tailscale $2 when the backend is $1"
mock_tailscale_state "$1"
When run run_phase tailscale kamino100 "$TEST_ROOT/bin/tailscale" --hostname=kamino100 --accept-dns=true --ssh=true
The status should be success
The output should include 'Tailscale enrollment'
The contents of file "$TEST_ROOT/commands" should include "tailscale $2 --hostname=kamino100 --accept-dns=true --ssh=true"
End
End

It 'skips the link without starting a device flow when T3 Connect is not authorized'
When run env T3CODE_HOME="$TEST_ROOT/fresh-t3" PATH="$TEST_ROOT/bin:/usr/bin:/bin" COMMAND_LOG="$TEST_ROOT/commands" bash "$SCRIPT" t3-connect "$TEST_ROOT/bin/t3"
The status should be success
The stderr should include 'T3 Connect not authorized; skipping link. Run t3 connect link --headless --publish-only'
The stderr should include 'bootstrapping with t3@nightly'
The contents of file "$TEST_ROOT/commands" should include 't3@nightly service install'
The contents of file "$TEST_ROOT/commands" should include 'systemctl --user restart t3code.service'
The contents of file "$TEST_ROOT/commands" should not include 't3 connect link'
End

It 'keeps a current launcher running while waiting for authorization'
mkdir -p "$T3CODE_HOME/runtime"
printf '{"protocol":3}\n' >"$T3CODE_HOME/runtime/service-state.json"
When run run_phase t3-connect "$TEST_ROOT/bin/t3"
The status should be success
The stderr should include 'T3 Connect not authorized'
The contents of file "$TEST_ROOT/commands" should include 'systemctl --user enable --now t3code.service'
The contents of file "$TEST_ROOT/commands" should not include 'restart t3code.service'
End

It 'fails the activation when an authorized link fails'
mkdir -p "$TEST_ROOT/t3/runtime" "$TEST_ROOT/t3/userdata/secrets"
printf '{\n  "protocol": 3\n}\n' >"$TEST_ROOT/t3/runtime/service-state.json"
: >"$TEST_ROOT/t3/userdata/secrets/cloud-cli-oauth-token.bin"
When run env T3_LINK_EXIT=1 T3CODE_HOME="$TEST_ROOT/t3" PATH="$TEST_ROOT/bin:/usr/bin:/bin" COMMAND_LOG="$TEST_ROOT/commands" bash "$SCRIPT" t3-connect "$TEST_ROOT/bin/t3"
The status should be failure
The output should not include 'link requested'
The contents of file "$TEST_ROOT/commands" should include 't3 connect link --publish-only'
End

It 'provisions a publish-only T3 Connect link for workers'
mkdir -p "$TEST_ROOT/t3/runtime" "$TEST_ROOT/t3/userdata/secrets"
printf '{\n  "protocol": 3\n}\n' >"$TEST_ROOT/t3/runtime/service-state.json"
: >"$TEST_ROOT/t3/userdata/secrets/cloud-cli-oauth-token.bin"
When run env T3CODE_HOME="$TEST_ROOT/t3" PATH="$TEST_ROOT/bin:/usr/bin:/bin" COMMAND_LOG="$TEST_ROOT/commands" bash "$SCRIPT" t3-connect "$TEST_ROOT/bin/t3" publish-only
The status should be success
The output should include 'T3 Connect publish-only link requested.'
The contents of file "$TEST_ROOT/commands" should include 't3 connect link'
The contents of file "$TEST_ROOT/commands" should include '--publish-only'
End

It 'removes T3 Connect from Crabbox-only hosts'
mkdir -p "$TEST_ROOT/t3/runtime" "$TEST_ROOT/t3/userdata/secrets"
printf '{\n  "protocol": 3\n}\n' >"$TEST_ROOT/t3/runtime/service-state.json"
: >"$TEST_ROOT/t3/userdata/secrets/cloud-cli-oauth-token.bin"
When run env T3CODE_HOME="$TEST_ROOT/t3" PATH="$TEST_ROOT/bin:/usr/bin:/bin" COMMAND_LOG="$TEST_ROOT/commands" bash "$SCRIPT" t3-connect "$TEST_ROOT/bin/t3" disabled
The status should be success
The output should include 'T3 Connect disabled and service removed.'
The contents of file "$TEST_ROOT/commands" should include 't3 connect logout'
The contents of file "$TEST_ROOT/commands" should include 't3 service uninstall'
The contents of file "$TEST_ROOT/commands" should not include 't3 connect link'
End

It 'rejects an unknown T3 Connect mode'
When run env T3CODE_HOME="$TEST_ROOT/t3" PATH="$TEST_ROOT/bin:/usr/bin:/bin" COMMAND_LOG="$TEST_ROOT/commands" bash "$SCRIPT" t3-connect "$TEST_ROOT/bin/t3" bogus
The status should be failure
The stderr should include 'Unknown T3 Connect mode: bogus'
End

It 'leaves a protocol-3 launcher alone so the desktop client owns upgrades'
mkdir -p "$TEST_ROOT/t3/runtime" "$TEST_ROOT/t3/userdata/secrets"
printf '{\n  "protocol": 3,\n  "activeVersion": "0.0.43-nightly.20260920.2031"\n}\n' >"$TEST_ROOT/t3/runtime/service-state.json"
: >"$TEST_ROOT/t3/userdata/secrets/cloud-cli-oauth-token.bin"
When run env T3CODE_HOME="$TEST_ROOT/t3" PATH="$TEST_ROOT/bin:/usr/bin:/bin" COMMAND_LOG="$TEST_ROOT/commands" bash "$SCRIPT" t3-connect "$TEST_ROOT/bin/t3"
The status should be success
The output should include 'T3 Connect publish-only link requested.'
The contents of file "$TEST_ROOT/commands" should not include 'service install'
The contents of file "$TEST_ROOT/commands" should not include 'service update'
The contents of file "$TEST_ROOT/commands" should include 't3 connect link --publish-only'
The contents of file "$TEST_ROOT/commands" should include 'systemctl --user enable --now t3code.service'
The contents of file "$TEST_ROOT/commands" should not include 'restart t3code.service'
End

It 'leaves a launcher newer than protocol 3 alone'
mkdir -p "$TEST_ROOT/t3/runtime" "$TEST_ROOT/t3/userdata/secrets"
printf '{\n  "protocol": 4,\n  "activeVersion": "0.0.43-nightly.20260920.2031"\n}\n' >"$TEST_ROOT/t3/runtime/service-state.json"
: >"$TEST_ROOT/t3/userdata/secrets/cloud-cli-oauth-token.bin"
When run env T3CODE_HOME="$TEST_ROOT/t3" PATH="$TEST_ROOT/bin:/usr/bin:/bin" COMMAND_LOG="$TEST_ROOT/commands" bash "$SCRIPT" t3-connect "$TEST_ROOT/bin/t3"
The status should be success
The output should include 'T3 Connect publish-only link requested.'
The contents of file "$TEST_ROOT/commands" should not include 'service install'
The contents of file "$TEST_ROOT/commands" should not include 'service update'
The contents of file "$TEST_ROOT/commands" should include 't3 connect link --publish-only'
The contents of file "$TEST_ROOT/commands" should include 'systemctl --user enable --now t3code.service'
The contents of file "$TEST_ROOT/commands" should not include 'restart t3code.service'
End

It 'bootstraps a protocol-3 launcher over a stale protocol-2 state'
mkdir -p "$TEST_ROOT/t3/runtime"
printf '{\n  "protocol": 2,\n  "activeVersion": "0.0.42"\n}\n' >"$TEST_ROOT/t3/runtime/service-state.json"
When run env T3CODE_HOME="$TEST_ROOT/t3" PATH="$TEST_ROOT/bin:/usr/bin:/bin" COMMAND_LOG="$TEST_ROOT/commands" bash "$SCRIPT" t3-connect "$TEST_ROOT/bin/t3"
The status should be success
The contents of file "$TEST_ROOT/commands" should include 't3@nightly service install'
The stderr should include 'bootstrapping with t3@nightly'
The stderr should include 'T3 Connect not authorized; skipping link.'
End

It 'falls back to the nightly service update path when install fails'
When run env T3_INSTALL_EXIT=1 PATH="$TEST_ROOT/bin:/usr/bin:/bin" COMMAND_LOG="$TEST_ROOT/commands" bash "$SCRIPT" t3-connect "$TEST_ROOT/bin/t3"
The status should be success
The contents of file "$TEST_ROOT/commands" should include 't3@nightly service install'
The contents of file "$TEST_ROOT/commands" should include 't3@nightly service update'
The contents of file "$TEST_ROOT/commands" should include 'systemctl --user restart t3code.service'
The stderr should include 'bootstrapping with t3@nightly'
The stderr should include 'T3 Connect not authorized; skipping link.'
End

It 'does not interrupt a running service when both bootstrap commands fail'
export T3_INSTALL_EXIT=1 T3_UPDATE_EXIT=1
When run run_phase t3-connect "$TEST_ROOT/bin/t3"
The status should be success
The stderr should include 'could not install the T3 background service'
The contents of file "$TEST_ROOT/commands" should include 'systemctl --user enable --now t3code.service'
The contents of file "$TEST_ROOT/commands" should not include 'restart t3code.service'
End

It 'links without the device flow when a credential already exists'
mkdir -p "$TEST_ROOT/t3/userdata/secrets"
: >"$TEST_ROOT/t3/userdata/secrets/cloud-cli-oauth-token.bin"
When run env T3CODE_HOME="$TEST_ROOT/t3" PATH="$TEST_ROOT/bin:/usr/bin:/bin" COMMAND_LOG="$TEST_ROOT/commands" bash "$SCRIPT" t3-connect "$TEST_ROOT/bin/t3"
The status should be success
The output should include 'T3 Connect publish-only link requested.'
The contents of file "$TEST_ROOT/commands" should include 't3 connect link --publish-only'
The contents of file "$TEST_ROOT/commands" should not include '--headless'
The contents of file "$TEST_ROOT/commands" should include 'systemctl --user restart t3code.service'
The stderr should include 'bootstrapping with t3@nightly'
End

It 'skips T3 Connect provisioning when t3 is not installed'
When run run_phase t3-connect "$TEST_ROOT/missing-t3"
The status should be success
The error should include 'skipping T3 Connect'
The path "$TEST_ROOT/commands" should not be exist
End

browser_deps_setup() {
  printf 'ID=ubuntu\nVERSION_ID="24.04"\n' >"$TEST_ROOT/os-release"
  cat >"$TEST_ROOT/bin/dpkg-query" <<'EOF'
#!/usr/bin/env bash
case " ${MOCK_MISSING:-} " in
  *" ${!#} "*) exit 1 ;;
esac
printf installed
EOF
  cat >"$TEST_ROOT/bin/apt-get" <<'EOF'
#!/usr/bin/env bash
printf 'apt-get %s\n' "$*" >>"$COMMAND_LOG"
exit "${MOCK_APT_EXIT:-0}"
EOF
  chmod +x "$TEST_ROOT/bin/dpkg-query" "$TEST_ROOT/bin/apt-get"
}

It 'installs only the missing Chromium runtime libraries'
browser_deps_setup
When run env MOCK_MISSING='libatk1.0-0t64 libgbm1' PATH="$TEST_ROOT/bin:/usr/bin:/bin" COMMAND_LOG="$TEST_ROOT/commands" bash "$SCRIPT" browser-deps "$TEST_ROOT/os-release"
The status should be success
The output should equal 'Installed Chromium runtime libraries: libatk1.0-0t64 libgbm1'
The contents of file "$TEST_ROOT/commands" should equal $'apt-get -o DPkg::Lock::Timeout=300 update -qq\napt-get -o DPkg::Lock::Timeout=300 install -y -qq --no-install-recommends libatk1.0-0t64 libgbm1'
End

It 'skips apt when every Chromium runtime library is installed'
browser_deps_setup
When run run_phase browser-deps "$TEST_ROOT/os-release"
The status should be success
The output should be blank
The path "$TEST_ROOT/commands" should not be exist
End

It 'warns without failing activation when apt fails'
browser_deps_setup
When run env MOCK_MISSING=libnss3 MOCK_APT_EXIT=100 PATH="$TEST_ROOT/bin:/usr/bin:/bin" COMMAND_LOG="$TEST_ROOT/commands" bash "$SCRIPT" browser-deps "$TEST_ROOT/os-release"
The status should be success
The error should equal 'Warning: could not install Chromium runtime libraries: libnss3'
End

It 'skips Chromium runtime libraries on other releases'
browser_deps_setup
printf 'ID=ubuntu\nVERSION_ID="22.04"\n' >"$TEST_ROOT/os-release"
When run env MOCK_MISSING=libnss3 PATH="$TEST_ROOT/bin:/usr/bin:/bin" COMMAND_LOG="$TEST_ROOT/commands" bash "$SCRIPT" browser-deps "$TEST_ROOT/os-release"
The status should be success
The error should include 'not ubuntu-22.04; skipping'
The path "$TEST_ROOT/commands" should not be exist
End

root_nodiscard_setup() {
  printf 'LABEL=cloudimg-rootfs\t/\t ext4\tdiscard,commit=30,errors=remount-ro\t0 1\nLABEL=UEFI\t/boot/efi\tvfat\tumask=0077,discard\t0 1\n' >"$TEST_ROOT/fstab"
  cat >"$TEST_ROOT/bin/findmnt" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "${MOCK_ROOT_OPTIONS:-rw,relatime,discard,errors=remount-ro,commit=30}"
EOF
  cat >"$TEST_ROOT/bin/mount" <<'EOF'
#!/usr/bin/env bash
printf 'mount %s\n' "$*" >>"$COMMAND_LOG"
EOF
  chmod +x "$TEST_ROOT/bin/findmnt" "$TEST_ROOT/bin/mount"
}

It 'switches only the root filesystem to nodiscard and remounts it'
root_nodiscard_setup
When run run_phase root-nodiscard "$TEST_ROOT/fstab"
The status should be success
The output should include 'Remounted the root filesystem with nodiscard.'
The contents of file "$TEST_ROOT/fstab" should equal $'LABEL=cloudimg-rootfs\t/\t ext4\tnodiscard,commit=30,errors=remount-ro\t0 1\nLABEL=UEFI\t/boot/efi\tvfat\tumask=0077,discard\t0 1'
The contents of file "$TEST_ROOT/commands" should equal 'mount -o remount,nodiscard /'
End

It 'leaves an already nodiscard root untouched'
root_nodiscard_setup
printf 'LABEL=cloudimg-rootfs / ext4 nodiscard,errors=remount-ro 0 1\n' >"$TEST_ROOT/fstab"
When run env MOCK_ROOT_OPTIONS=rw,relatime,errors=remount-ro PATH="$TEST_ROOT/bin:/usr/bin:/bin" COMMAND_LOG="$TEST_ROOT/commands" bash "$SCRIPT" root-nodiscard "$TEST_ROOT/fstab"
The status should be success
The output should be blank
The contents of file "$TEST_ROOT/fstab" should equal 'LABEL=cloudimg-rootfs / ext4 nodiscard,errors=remount-ro 0 1'
The path "$TEST_ROOT/commands" should not be exist
End

vm_compaction_setup() {
  printf 'always defer defer+madvise [madvise] never\n' >"$TEST_ROOT/defrag"
  cat >"$TEST_ROOT/bin/sysctl" <<'EOF'
#!/usr/bin/env bash
printf 'sysctl %s\n' "$*" >>"$COMMAND_LOG"
EOF
  chmod +x "$TEST_ROOT/bin/sysctl"
}

It 'persists and applies the compaction settings and THP defrag'
vm_compaction_setup
When run run_phase vm-compaction "$TEST_ROOT/sysctl.conf" "$TEST_ROOT/tmpfiles.conf" "$TEST_ROOT/defrag"
The status should be success
The output should include 'Set THP defrag to never.'
The contents of file "$TEST_ROOT/sysctl.conf" should equal $'vm.compaction_proactiveness = 0\nvm.watermark_boost_factor = 0'
The contents of file "$TEST_ROOT/tmpfiles.conf" should equal "w $TEST_ROOT/defrag - - - - never"
The contents of file "$TEST_ROOT/defrag" should equal 'never'
The contents of file "$TEST_ROOT/commands" should equal "sysctl -q -p $TEST_ROOT/sysctl.conf"
End

It 'leaves already-applied compaction settings untouched'
vm_compaction_setup
printf 'vm.compaction_proactiveness = 0\nvm.watermark_boost_factor = 0\n' >"$TEST_ROOT/sysctl.conf"
printf 'w %s - - - - never\n' "$TEST_ROOT/defrag" >"$TEST_ROOT/tmpfiles.conf"
printf 'always defer defer+madvise madvise [never]\n' >"$TEST_ROOT/defrag"
When run run_phase vm-compaction "$TEST_ROOT/sysctl.conf" "$TEST_ROOT/tmpfiles.conf" "$TEST_ROOT/defrag"
The status should be success
The output should be blank
The contents of file "$TEST_ROOT/defrag" should equal 'always defer defer+madvise madvise [never]'
End

sshd_setup() {
  cat >"$TEST_ROOT/bin/sshd" <<'EOF'
#!/usr/bin/env bash
printf 'sshd %s\n' "$*" >>"$COMMAND_LOG"
[ "${MOCK_SSHD_FAIL:-0}" = 1 ] && exit 1
exit 0
EOF
  chmod +x "$TEST_ROOT/bin/sshd"
}

It 'writes the key-only sshd drop-in and reloads ssh'
sshd_setup
When run run_phase sshd-key-only "$TEST_ROOT/10-kamino-key-only.conf"
The status should be success
The output should include "Wrote $TEST_ROOT/10-kamino-key-only.conf."
The contents of file "$TEST_ROOT/10-kamino-key-only.conf" should equal $'PasswordAuthentication no\nKbdInteractiveAuthentication no\nPermitEmptyPasswords no\nPermitRootLogin prohibit-password\nPubkeyAuthentication yes\nAuthenticationMethods publickey\nMaxAuthTries 3\nMaxStartups 64:30:128\nX11Forwarding no\nAllowAgentForwarding no\nPermitTunnel no\nLoginGraceTime 30\nClientAliveInterval 300\nClientAliveCountMax 2\nKexAlgorithms sntrup761x25519-sha512@openssh.com,curve25519-sha256,curve25519-sha256@libssh.org\nCiphers chacha20-poly1305@openssh.com,aes256-gcm@openssh.com,aes128-gcm@openssh.com\nMACs hmac-sha2-512-etm@openssh.com,hmac-sha2-256-etm@openssh.com,umac-128-etm@openssh.com'
The contents of file "$TEST_ROOT/commands" should include $'sshd -t\nsystemctl reload ssh'
End

It 'removes the drop-in when sshd rejects the config'
sshd_setup
export MOCK_SSHD_FAIL=1
When run run_phase sshd-key-only "$TEST_ROOT/10-kamino-key-only.conf"
The status should be failure
The output should include 'Wrote'
The error should include 'sshd -t rejected'
The path "$TEST_ROOT/10-kamino-key-only.conf" should not be exist
End

It 'rejects an unknown activation phase'
When run run_phase unknown
The status should be failure
The error should include 'Unknown Kamino activation phase'
End

It 'writes the journald limits drop-in, restarts journald, and vacuums'
When run run_phase journald-limits "$TEST_ROOT/journald.conf.d/10-kamino-limits.conf"
The status should be success
The output should include "Wrote $TEST_ROOT/journald.conf.d/10-kamino-limits.conf."
The contents of file "$TEST_ROOT/journald.conf.d/10-kamino-limits.conf" should include 'SystemMaxUse=500M'
The contents of file "$TEST_ROOT/journald.conf.d/10-kamino-limits.conf" should include 'MaxRetentionSec=7day'
The contents of file "$TEST_ROOT/commands" should include 'systemctl try-restart systemd-journald.service'
The contents of file "$TEST_ROOT/commands" should include 'journalctl --rotate --vacuum-size=500M'
End

It 'leaves an already-configured journald drop-in untouched'
run_phase journald-limits "$TEST_ROOT/journald.conf.d/10-kamino-limits.conf" >/dev/null
: >"$TEST_ROOT/commands"
When run run_phase journald-limits "$TEST_ROOT/journald.conf.d/10-kamino-limits.conf"
The status should be success
The output should be blank
The contents of file "$TEST_ROOT/commands" should not include 'systemctl try-restart systemd-journald.service'
The contents of file "$TEST_ROOT/commands" should not include 'journalctl --rotate --vacuum-size=500M'
End

It 'replaces provider resolvers on generated links with public resolvers'
mkdir -p "$TEST_ROOT/run-network"
printf '[Match]\nName=eth0\n\n[Network]\nDNS=195.179.224.53\n' >"$TEST_ROOT/run-network/10-netplan-eth0.network"
printf '[Match]\nName=eth1\n\n[Network]\nAddress=10.0.0.2/24\n' >"$TEST_ROOT/run-network/10-netplan-eth1.network"
When run run_phase public-dns "$TEST_ROOT/run-network" "$TEST_ROOT/etc-network"
The status should be success
The output should include "Wrote $TEST_ROOT/etc-network/10-netplan-eth0.network.d/60-kamino-public-dns.conf."
The contents of file "$TEST_ROOT/etc-network/10-netplan-eth0.network.d/60-kamino-public-dns.conf" should include 'DNS=1.1.1.1 8.8.8.8 1.0.0.1 8.8.4.4'
The path "$TEST_ROOT/etc-network/10-netplan-eth1.network.d" should not be exist
The contents of file "$TEST_ROOT/commands" should include 'resolvectl dns eth0 1.1.1.1 8.8.8.8 1.0.0.1 8.8.4.4'
The contents of file "$TEST_ROOT/commands" should not include 'resolvectl dns eth1'
End

It 'rewrites nothing when the public resolver drop-in is current'
mkdir -p "$TEST_ROOT/run-network"
printf '[Match]\nName=eth0\n\n[Network]\nDNS=195.179.224.53\n' >"$TEST_ROOT/run-network/10-netplan-eth0.network"
run_phase public-dns "$TEST_ROOT/run-network" "$TEST_ROOT/etc-network" >/dev/null
When run run_phase public-dns "$TEST_ROOT/run-network" "$TEST_ROOT/etc-network"
The status should be success
The output should be blank
End

Describe 'named-hosts/kamino/nix-gc.sh'
NIX_GC_SCRIPT="$PWD/named-hosts/kamino/nix-gc.sh"

It 'prunes stale t3-rollout gcroots and orphaned nix build dirs, preserves fresh ones, runs bounded nix-collect-garbage, and optimises the store'
mkdir -p \
  "$TEST_ROOT/state/t3-rollout/stale-run" \
  "$TEST_ROOT/state/t3-rollout/fresh-run" \
  "$TEST_ROOT/state/t3-browser-rollout/stale-browser-run" \
  "$TEST_ROOT/store-target" \
  "$TEST_ROOT/builds/nix-stale-1/locked" \
  "$TEST_ROOT/builds/nix-fresh-1" \
  "$TEST_ROOT/builds/nix-active-child" \
  "$TEST_ROOT/builds/keep-other"
ln -s "$TEST_ROOT/store-target" "$TEST_ROOT/state/t3-rollout/stale-run/gcroot-1"
ln -s "$TEST_ROOT/store-target" "$TEST_ROOT/state/t3-rollout/fresh-run/gcroot-1"
ln -s "$TEST_ROOT/store-target" "$TEST_ROOT/state/t3-rollout/stale-link"
ln -s "$TEST_ROOT/store-target" "$TEST_ROOT/state/t3-browser-rollout/stale-browser-run/deployment"
touch -h -t 202501010000 "$TEST_ROOT/state/t3-rollout/stale-run/gcroot-1" "$TEST_ROOT/state/t3-rollout/stale-link" "$TEST_ROOT/state/t3-browser-rollout/stale-browser-run/deployment"
touch -t 202501010000 "$TEST_ROOT/state/t3-rollout/stale-run" "$TEST_ROOT/state/t3-rollout/fresh-run" "$TEST_ROOT/state/t3-browser-rollout/stale-browser-run"
touch "$TEST_ROOT/builds/nix-stale-1/locked/file"
touch -t 202501010000 "$TEST_ROOT/builds/nix-stale-1/locked/file" "$TEST_ROOT/builds/nix-stale-1/locked" "$TEST_ROOT/builds/nix-stale-1"
chmod 555 "$TEST_ROOT/builds/nix-stale-1/locked"
chmod 444 "$TEST_ROOT/builds/nix-stale-1/locked/file"
touch "$TEST_ROOT/builds/nix-active-child/recent-file"
touch -t 202501010000 "$TEST_ROOT/builds/nix-active-child" "$TEST_ROOT/builds/keep-other"
cat >"$TEST_ROOT/bin/nix-collect-garbage" <<'EOF'
#!/usr/bin/env bash
printf 'nix-collect-garbage %s\n' "$*" >>"$COMMAND_LOG"
EOF
cat >"$TEST_ROOT/bin/nix-store" <<'EOF'
#!/usr/bin/env bash
printf 'nix-store %s\n' "$*" >>"$COMMAND_LOG"
EOF
chmod +x "$TEST_ROOT/bin/nix-collect-garbage" "$TEST_ROOT/bin/nix-store"
When run env XDG_STATE_HOME="$TEST_ROOT/state" KAMINO_NIX_GC_BUILDS_DIR="$TEST_ROOT/builds" PATH="$TEST_ROOT/bin:/usr/bin:/bin" COMMAND_LOG="$TEST_ROOT/commands" bash "$NIX_GC_SCRIPT"
The status should be success
The path "$TEST_ROOT/state/t3-rollout/stale-run" should not be exist
The path "$TEST_ROOT/state/t3-rollout/stale-link" should not be exist
The path "$TEST_ROOT/state/t3-browser-rollout/stale-browser-run" should not be exist
The path "$TEST_ROOT/state/t3-rollout/fresh-run" should be exist
The path "$TEST_ROOT/store-target" should be exist
The path "$TEST_ROOT/builds/nix-stale-1" should not be exist
The path "$TEST_ROOT/builds/nix-fresh-1" should be exist
The path "$TEST_ROOT/builds/nix-active-child" should be exist
The path "$TEST_ROOT/builds/keep-other" should be exist
The contents of file "$TEST_ROOT/commands" should equal "$(printf 'chmod -R u+rwX -- %s/builds/nix-stale-1\nnix-collect-garbage --delete-older-than 2d\nnix-store --optimise' "$TEST_ROOT")"
End

It 'skips nix build dirs with active mounts and honors positive KAMINO_NIX_GC_BUILDS_AGE_MINUTES overrides'
mkdir -p "$TEST_ROOT/builds/nix-mounted/proc" "$TEST_ROOT/builds/nix-old-custom"
touch -t 202501010000 "$TEST_ROOT/builds/nix-mounted/proc" "$TEST_ROOT/builds/nix-mounted" "$TEST_ROOT/builds/nix-old-custom"
printf '10 1 0:1 / %s/builds/nix-mounted/proc rw - proc proc rw\n' "$TEST_ROOT" >"$TEST_ROOT/mountinfo"
When run env XDG_STATE_HOME="$TEST_ROOT/empty-state" KAMINO_NIX_GC_BUILDS_DIR="$TEST_ROOT/builds" KAMINO_NIX_GC_BUILDS_AGE_MINUTES=60 KAMINO_NIX_GC_MOUNTINFO="$TEST_ROOT/mountinfo" PATH="/usr/bin:/bin" bash "$NIX_GC_SCRIPT"
The status should be success
The error should include 'nix-collect-garbage not found on PATH'
The path "$TEST_ROOT/builds/nix-mounted" should be exist
The path "$TEST_ROOT/builds/nix-old-custom" should not be exist
End

It 'skips cleanly when nix-collect-garbage is not on PATH'
When run env XDG_STATE_HOME="$TEST_ROOT/empty-state" KAMINO_NIX_GC_BUILDS_DIR="$TEST_ROOT/empty-builds" PATH="/usr/bin:/bin" bash "$NIX_GC_SCRIPT"
The status should be success
The error should include 'nix-collect-garbage not found on PATH'
End

It 'rejects non-positive rollout age overrides'
When run env KAMINO_NIX_GC_ROLLOUT_AGE_DAYS=0 XDG_STATE_HOME="$TEST_ROOT/empty-state" KAMINO_NIX_GC_BUILDS_DIR="$TEST_ROOT/empty-builds" PATH="/usr/bin:/bin" bash "$NIX_GC_SCRIPT"
The status should be failure
The error should include 'Invalid KAMINO_NIX_GC_ROLLOUT_AGE_DAYS: 0'
End

It 'rejects non-positive builds age overrides'
When run env KAMINO_NIX_GC_BUILDS_AGE_MINUTES=0 XDG_STATE_HOME="$TEST_ROOT/empty-state" KAMINO_NIX_GC_BUILDS_DIR="$TEST_ROOT/empty-builds" PATH="/usr/bin:/bin" bash "$NIX_GC_SCRIPT"
The status should be failure
The error should include 'Invalid KAMINO_NIX_GC_BUILDS_AGE_MINUTES: 0'
End
End
End
