#!/usr/bin/env bash
# shellcheck disable=SC2016,SC2329

Describe 'Makefile switch post-activation dependencies'
MAKEFILE="$PWD/Makefile"

setup() {
  TEST_ROOT="$(mktemp -d)"
}

cleanup() {
  rm -rf "$TEST_ROOT"
}

Before 'setup'
After 'cleanup'

It 'uses a switch-specific checked-in dotagents sync'
When run grep 'dotagents-switch-sync' "$MAKEFILE"
The output should include 'dotagents-switch-sync'
End

It 'initializes dotagents before syncing it'
When run bash -c "grep -A8 '^dotagents-prepare:' '$MAKEFILE'"
The output should include 'git submodule update --init dotagents'
End

It 'does not require the optional dotagents sync target during switch'
When run bash -c "grep -A2 '^dotagents-switch-sync:' '$MAKEFILE'"
The output should include 'DOTAGENTS_SKIP_SYNC=1'
End

It 'serializes Linux switches with the dotfiles-updater lock'
When run bash -c "sed -n '/^switch:/,/^else\$/p' '$MAKEFILE'"
The output should include '/run/user/$$(id -u)'
The output should include 'dotfiles-switch.lock'
The output should include 'flock "$$lock" $(MAKE) apply-switch'
End

It 'runs Darwin switches without the lock'
When run bash -c "sed -n '/^switch:/,/^endif\$/p' '$MAKEFILE' | sed -n '/^else\$/,/^endif\$/p'"
The output should include '$(MAKE) apply-switch'
The output should not include 'flock'
End

It 'keeps the switch steps behind the lock'
When run bash -c "grep '^apply-switch:' '$MAKEFILE'"
The output should include 'nix-switch services nvim-plugins-install dotagents-switch-sync'
End

It 'starts enabled user timers after restarting the updater'
When run bash -c "sed -n '/^systemctl-dotfiles-updater:/,/^systemctl-hermes:/p' '$MAKEFILE'"
The output should include 'start-enabled-user-timers.sh'
End

It 'starts enabled timers in order and continues after a timer fails'
mkdir -p "$TEST_ROOT/bin"
cat >"$TEST_ROOT/bin/systemctl" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$COMMAND_LOG"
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
When run bash -c 'PATH="$1/bin:$PATH" COMMAND_LOG="$1/commands" make --no-print-directory systemctl-dotfiles-updater >/dev/null; cat "$1/commands"' _ "$TEST_ROOT"
The status should be success
The output should equal $'--user restart dotfiles-updater.service\n--user daemon-reload\n--user list-unit-files --type=timer --state=enabled --no-legend\n--user start -- disk-cleanup.timer\n--user start -- dotfiles-updater.timer'
The error should include 'Warning: could not start disk-cleanup.timer'
End
End
