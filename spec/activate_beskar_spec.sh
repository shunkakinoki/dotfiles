#!/usr/bin/env bash
# shellcheck disable=SC2329
Describe 'named-hosts/beskar/activate-t3-runtime-libs.sh'
SCRIPT="$PWD/named-hosts/beskar/activate-t3-runtime-libs.sh"

setup() {
  TEST_ROOT=$(mktemp -d)
  mkdir -p "$TEST_ROOT/bin"
  COMMAND_LOG="$TEST_ROOT/commands.log"
  : >"$COMMAND_LOG"
  cat >"$TEST_ROOT/bin/dpkg-query" <<'EOF'
#!/usr/bin/env bash
printf '%s' "${MOCK_STATUS:-}"
[ -n "${MOCK_STATUS:-}" ]
EOF
  cat >"$TEST_ROOT/bin/id" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "${MOCK_UID:-1000}"
EOF
  for name in sudo apt-get; do
    cat >"$TEST_ROOT/bin/$name" <<EOF
#!/usr/bin/env bash
printf '%s %s\\n' '$name' "\$*" >>"\$COMMAND_LOG"
[ '$name' = sudo ] && exec "\$@"
exit 0
EOF
  done
  chmod +x "$TEST_ROOT"/bin/*
  export COMMAND_LOG
}

cleanup() {
  rm -rf "$TEST_ROOT"
}

BeforeEach 'setup'
AfterEach 'cleanup'

run_script() {
  PATH="$TEST_ROOT/bin:$PATH" bash "$SCRIPT"
}

It 'appends the system tool directories to the activation PATH'
When run bash -c "grep -F 'export PATH=\"\$PATH:/usr/sbin:/usr/bin:/sbin:/bin\"' '$SCRIPT'"
The status should be success
The output should include '/usr/bin'
End

It 'skips the install when libatomic1 is present'
export MOCK_STATUS='install ok installed'
When call run_script
The status should be success
The contents of file "$COMMAND_LOG" should eq ''
End

It 'installs libatomic1 through sudo when it is missing'
export MOCK_STATUS=''
When call run_script
The status should be success
The output should include 'Installing libatomic1'
The contents of file "$COMMAND_LOG" should include 'sudo env DEBIAN_FRONTEND=noninteractive apt-get install -y -qq libatomic1'
The contents of file "$COMMAND_LOG" should include 'apt-get install -y -qq libatomic1'
End

It 'installs without sudo when run as root'
export MOCK_STATUS='' MOCK_UID=0
When call run_script
The status should be success
The output should include 'Installing libatomic1'
The contents of file "$COMMAND_LOG" should not include 'sudo'
The contents of file "$COMMAND_LOG" should include 'apt-get install -y -qq libatomic1'
End
End

Describe 'named-hosts/beskar/activate-sshd.sh'
SCRIPT="$PWD/named-hosts/beskar/activate-sshd.sh"

setup() {
  TEST_ROOT=$(mktemp -d)
  mkdir -p "$TEST_ROOT/bin" "$TEST_ROOT/sshd_config.d"
  COMMAND_LOG="$TEST_ROOT/commands.log"
  : >"$COMMAND_LOG"
  cat >"$TEST_ROOT/bin/id" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "${MOCK_UID:-0}"
EOF
  cat >"$TEST_ROOT/bin/sshd" <<'EOF'
#!/usr/bin/env bash
printf 'sshd %s\n' "$*" >>"$COMMAND_LOG"
exit "${MOCK_SSHD_STATUS:-0}"
EOF
  cat >"$TEST_ROOT/bin/systemctl" <<'EOF'
#!/usr/bin/env bash
printf 'systemctl %s\n' "$*" >>"$COMMAND_LOG"
exit "${MOCK_SYSTEMCTL_STATUS:-0}"
EOF
  chmod +x "$TEST_ROOT"/bin/*
  export COMMAND_LOG SSHD_CONFIG_DIR="$TEST_ROOT/sshd_config.d"
}

cleanup() {
  rm -rf "$TEST_ROOT"
}

BeforeEach 'setup'
AfterEach 'cleanup'

run_script() {
  PATH="$TEST_ROOT/bin:$PATH" bash "$SCRIPT"
}

It 'replaces the Kyber drop-in with a key-only root policy'
printf 'PermitRootLogin no\n' >"$SSHD_CONFIG_DIR/99-kyber-hardening.conf"
When call run_script
The status should be success
The output should include 'sshd hardening applied'
The path "$SSHD_CONFIG_DIR/99-kyber-hardening.conf" should not be exist
The contents of file "$SSHD_CONFIG_DIR/99-beskar-hardening.conf" should include 'PermitRootLogin prohibit-password'
The contents of file "$SSHD_CONFIG_DIR/99-beskar-hardening.conf" should include 'AllowUsers root'
The contents of file "$SSHD_CONFIG_DIR/99-beskar-hardening.conf" should not include 'AllowUsers root ubuntu'
The contents of file "$SSHD_CONFIG_DIR/99-beskar-hardening.conf" should include 'MaxStartups 64:30:128'
The contents of file "$SSHD_CONFIG_DIR/99-beskar-hardening.conf" should include 'PasswordAuthentication no'
The contents of file "$COMMAND_LOG" should include 'systemctl reload ssh'
End

It 'restores the previous drop-in when sshd -t fails'
printf 'PermitRootLogin no\n' >"$SSHD_CONFIG_DIR/99-kyber-hardening.conf"
export MOCK_SSHD_STATUS=1
When call run_script
The status should be failure
The stderr should include 'restoring the previous drop-in'
The output should include 'Installing'
The path "$SSHD_CONFIG_DIR/99-beskar-hardening.conf" should not be exist
The contents of file "$SSHD_CONFIG_DIR/99-kyber-hardening.conf" should eq 'PermitRootLogin no'
End

It 'keeps an existing Beskar drop-in when sshd -t fails'
printf 'old beskar\n' >"$SSHD_CONFIG_DIR/99-beskar-hardening.conf"
printf 'PermitRootLogin no\n' >"$SSHD_CONFIG_DIR/99-kyber-hardening.conf"
export MOCK_SSHD_STATUS=1
When call run_script
The status should be failure
The stderr should include 'restoring the previous drop-ins'
The output should include 'Installing'
The contents of file "$SSHD_CONFIG_DIR/99-beskar-hardening.conf" should eq 'old beskar'
The contents of file "$SSHD_CONFIG_DIR/99-kyber-hardening.conf" should eq 'PermitRootLogin no'
End

It 'fails and restores when sshd cannot reload'
printf 'PermitRootLogin no\n' >"$SSHD_CONFIG_DIR/99-kyber-hardening.conf"
export MOCK_SYSTEMCTL_STATUS=1
When call run_script
The status should be failure
The stderr should include 'Reloading sshd failed'
The output should include 'Installing'
The path "$SSHD_CONFIG_DIR/99-beskar-hardening.conf" should not be exist
The contents of file "$SSHD_CONFIG_DIR/99-kyber-hardening.conf" should eq 'PermitRootLogin no'
End

It 'does nothing when already up to date'
PATH="$TEST_ROOT/bin:$PATH" bash "$SCRIPT" >/dev/null
: >"$COMMAND_LOG"
When call run_script
The status should be success
The contents of file "$COMMAND_LOG" should eq ''
End

It 'refuses to run without root even when up to date'
PATH="$TEST_ROOT/bin:$PATH" bash "$SCRIPT" >/dev/null
export MOCK_UID=1000
When call run_script
The status should be failure
The stderr should include 'requires root'
End
End

Describe 'named-hosts/beskar/guard-root-permissions.sh'
SCRIPT="$PWD/named-hosts/beskar/guard-root-permissions.sh"

setup() {
  TEST_ROOT=$(mktemp -d)
  mkdir -p "$TEST_ROOT/bin" "$TEST_ROOT/fs/usr/lib" "$TEST_ROOT/fs/etc" "$TEST_ROOT/fs/run" "$TEST_ROOT/fs/tmp" "$TEST_ROOT/fs/root"
  chmod 755 "$TEST_ROOT/fs/usr" "$TEST_ROOT/fs/usr/lib" "$TEST_ROOT/fs/etc" "$TEST_ROOT/fs/run"
  chmod 1777 "$TEST_ROOT/fs/tmp"
  chmod 700 "$TEST_ROOT/fs/root"
  COMMAND_LOG="$TEST_ROOT/commands.log"
  : >"$COMMAND_LOG"
  cat >"$TEST_ROOT/bin/systemctl" <<'EOF'
#!/usr/bin/env bash
printf 'systemctl %s\n' "$*" >>"$COMMAND_LOG"
if [ "$1" = "is-active" ]; then
  exit "${MOCK_RESOLVED_ACTIVE:-0}"
fi
exit 0
EOF
  chmod +x "$TEST_ROOT/bin/systemctl"
  export COMMAND_LOG ROOT_PREFIX="$TEST_ROOT/fs"
}

cleanup() {
  chmod -R u+rwx "$TEST_ROOT" 2>/dev/null || true
  rm -rf "$TEST_ROOT"
}

BeforeEach 'setup'
AfterEach 'cleanup'

run_guard() {
  PATH="$TEST_ROOT/bin:$PATH" bash "$SCRIPT"
}

It 'does nothing when modes are intact and systemd-resolved is active'
export MOCK_RESOLVED_ACTIVE=0
When call run_guard
The status should be success
The output should eq ''
The contents of file "$COMMAND_LOG" should eq 'systemctl is-active --quiet systemd-resolved.service'
End

It 'restores 0600 system directories and restarts DNS and network daemons'
chmod 600 "$TEST_ROOT/fs/etc" "$TEST_ROOT/fs/run" "$TEST_ROOT/fs/tmp"
When call run_guard
The status should be success
The output should include 'restoring'
The contents of file "$COMMAND_LOG" should include 'systemctl reset-failed systemd-resolved.service systemd-networkd.socket systemd-networkd.service systemd-timesyncd.service'
The contents of file "$COMMAND_LOG" should include 'systemctl restart systemd-resolved.service'
The contents of file "$COMMAND_LOG" should include 'systemctl start systemd-networkd.socket systemd-networkd.service systemd-timesyncd.service'
End

It 'restarts systemd-resolved when inactive even if permissions are intact'
export MOCK_RESOLVED_ACTIVE=3
When call run_guard
The status should be success
The output should include 'systemd-resolved is inactive; restarting'
The contents of file "$COMMAND_LOG" should include 'systemctl restart systemd-resolved.service'
End
End

Describe 'named-hosts/beskar/activate-user-memory-ceiling.sh'
SCRIPT="$PWD/named-hosts/beskar/activate-user-memory-ceiling.sh"

setup() {
  TEST_ROOT=$(mktemp -d)
  mkdir -p "$TEST_ROOT/bin"
  COMMAND_LOG="$TEST_ROOT/commands.log"
  : >"$COMMAND_LOG"
  cat >"$TEST_ROOT/bin/systemctl" <<'MOCK'
#!/usr/bin/env bash
printf 'systemctl %s\n' "$*" >>"$COMMAND_LOG"
if [ "$1" = show ]; then
  printf '%s\n' "${MOCK_MEMORY_MAX:-infinity}"
fi
MOCK
  chmod +x "$TEST_ROOT/bin/systemctl"
  export COMMAND_LOG BESKAR_USER_MEMORY_DROP_IN="$TEST_ROOT/user.slice.d/20-beskar-memory-ceiling.conf"
  export BESKAR_USER_MANAGER_MEMORY_DROP_IN="$TEST_ROOT/user@0.service.d/20-beskar-memory-ceiling.conf"
}

cleanup() {
  rm -rf "$TEST_ROOT"
}

BeforeEach 'setup'
AfterEach 'cleanup'

run_script() {
  PATH="$TEST_ROOT/bin:$PATH" bash "$SCRIPT"
}

It 'is wired into the beskar activation'
When run bash -c "grep -F 'activate-user-memory-ceiling.sh' '$PWD/named-hosts/beskar/default.nix'"
The output should include 'activate-user-memory-ceiling.sh'
End

It 'writes the drop-in and applies the ceiling at runtime'
When call run_script
The status should be success
The output should include 'user.slice memory ceiling: high infinity, max 85%; user@0.service max 80%'
The contents of file "$BESKAR_USER_MEMORY_DROP_IN" should include 'MemoryMax=85%'
The contents of file "$BESKAR_USER_MEMORY_DROP_IN" should include 'MemoryHigh=infinity'
The contents of file "$COMMAND_LOG" should include 'systemctl daemon-reload'
The contents of file "$COMMAND_LOG" should include 'systemctl set-property --runtime user.slice MemoryAccounting=true MemoryHigh=infinity MemoryMax=85%'
The contents of file "$BESKAR_USER_MANAGER_MEMORY_DROP_IN" should include 'MemoryMax=80%'
The contents of file "$COMMAND_LOG" should include 'systemctl set-property --runtime user@0.service MemoryAccounting=true MemoryMax=80%'
End

It 'is a no-op when the drop-in and runtime ceiling are already in place'
run_twice() {
  run_script >/dev/null
  : >"$COMMAND_LOG"
  MOCK_MEMORY_MAX=116000000000 run_script
}
When call run_twice
The status should be success
The output should not include 'Wrote'
The contents of file "$COMMAND_LOG" should not include 'daemon-reload'
The contents of file "$COMMAND_LOG" should not include 'set-property'
End
End

Describe 'named-hosts/beskar/activate-disk-hygiene.sh'
SCRIPT="$PWD/named-hosts/beskar/activate-disk-hygiene.sh"

setup() {
  TEST_ROOT=$(mktemp -d)
  mkdir -p "$TEST_ROOT/bin" "$TEST_ROOT/journald.conf.d" "$TEST_ROOT/tmpfiles.d"
  COMMAND_LOG="$TEST_ROOT/commands.log"
  : >"$COMMAND_LOG"
  cat >"$TEST_ROOT/bin/systemctl" <<'MOCK'
#!/usr/bin/env bash
printf 'systemctl %s\n' "$*" >>"$COMMAND_LOG"
exit "${MOCK_SYSTEMCTL_STATUS:-0}"
MOCK
  cat >"$TEST_ROOT/bin/journalctl" <<'MOCK'
#!/usr/bin/env bash
printf 'journalctl %s\n' "$*" >>"$COMMAND_LOG"
MOCK
  chmod +x "$TEST_ROOT"/bin/*
  export COMMAND_LOG
  export BESKAR_JOURNALD_DROP_IN="$TEST_ROOT/journald.conf.d/10-beskar-limits.conf"
  export BESKAR_TMPFILES_CONF="$TEST_ROOT/tmpfiles.d/99-beskar-tmp.conf"
}

cleanup() {
  rm -rf "$TEST_ROOT"
}

BeforeEach 'setup'
AfterEach 'cleanup'

run_script() {
  PATH="$TEST_ROOT/bin:$PATH" bash "$SCRIPT"
}

It 'is wired into the beskar activation'
When run bash -c "grep -F 'activate-disk-hygiene.sh' '$PWD/named-hosts/beskar/default.nix'"
The output should include 'activate-disk-hygiene.sh'
End

It 'writes journald caps and tmpfiles cleanup rules, removes legacy drop-in, and reloads journald'
printf '[Journal]\nSystemMaxUse=2G\n' >"$TEST_ROOT/journald.conf.d/10-kyber-limits.conf"
When call run_script
The status should be success
The output should include 'Wrote'
The path "$TEST_ROOT/journald.conf.d/10-kyber-limits.conf" should not be exist
The contents of file "$BESKAR_JOURNALD_DROP_IN" should include 'SystemMaxUse=500M'
The contents of file "$BESKAR_JOURNALD_DROP_IN" should include 'RuntimeMaxUse=128M'
The contents of file "$BESKAR_JOURNALD_DROP_IN" should include 'MaxRetentionSec=3day'
The contents of file "$BESKAR_JOURNALD_DROP_IN" should include 'MaxFileSec=1day'
The contents of file "$BESKAR_TMPFILES_CONF" should include 'e /tmp - - - 2d'
The contents of file "$BESKAR_TMPFILES_CONF" should include 'e /var/tmp - - - 3d'
The contents of file "$BESKAR_TMPFILES_CONF" should include 'x /tmp/herdr*'
The contents of file "$BESKAR_TMPFILES_CONF" should include 'x /var/tmp/merged-tree-host-lock'
The contents of file "$COMMAND_LOG" should include 'systemctl reload-or-restart systemd-journald.service'
The contents of file "$COMMAND_LOG" should include 'journalctl --rotate --vacuum-size=500M --vacuum-time=3d'
End

It 'is a no-op when journald caps and tmpfiles rules are already up to date'
run_twice() {
  run_script >/dev/null
  : >"$COMMAND_LOG"
  run_script
}
When call run_twice
The status should be success
The output should eq ''
The contents of file "$COMMAND_LOG" should eq ''
End

It 'removes the journald drop-in for retry when reload-or-restart fails'
export MOCK_SYSTEMCTL_STATUS=1
When call run_script
The status should be failure
The output should include 'Wrote'
The stderr should include 'Failed to reload or restart systemd-journald.service'
The path "$BESKAR_JOURNALD_DROP_IN" should not be exist
End
End
