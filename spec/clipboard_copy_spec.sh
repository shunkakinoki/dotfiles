#!/usr/bin/env bash
# shellcheck disable=SC2329,SC2016

Describe 'clipboard-copy.sh'
SCRIPT="$PWD/home-manager/modules/local-scripts/clipboard-copy.sh"

Describe 'when pbcopy is available'
setup() {
  mock_bin_setup pbcopy
}
cleanup() {
  mock_bin_cleanup
}
Before 'setup'
After 'cleanup'

It 'uses pbcopy'
When run bash "$SCRIPT" </dev/null
The status should be success
End
End

Describe 'when wl-copy is available on Wayland'
setup() {
  mock_bin_setup wl-copy
  export WAYLAND_DISPLAY=wayland-0
}
cleanup() {
  mock_bin_cleanup
}
Before 'setup'
After 'cleanup'

It 'uses wl-copy'
When run bash "$SCRIPT" </dev/null
The status should be success
End
End

Describe 'when xclip is available'
setup() {
  mock_bin_setup xclip
  # Restrict PATH so higher-priority backends (real xclip, pbcopy, etc.) are hidden
  local bash_dir
  bash_dir="$(resolve_cmd_dir bash)"
  export PATH="$MOCK_BIN:$bash_dir"
  unset WAYLAND_DISPLAY
}
cleanup() {
  mock_bin_cleanup
}
Before 'setup'
After 'cleanup'

It 'uses xclip'
When run bash "$SCRIPT" </dev/null
The status should be success
End
End

Describe 'when xsel is available'
setup() {
  mock_bin_setup xsel
  # Restrict PATH so higher-priority backends (real xclip, pbcopy, etc.) are hidden
  local bash_dir
  bash_dir="$(resolve_cmd_dir bash)"
  export PATH="$MOCK_BIN:$bash_dir"
  unset WAYLAND_DISPLAY
}
cleanup() {
  mock_bin_cleanup
}
Before 'setup'
After 'cleanup'

It 'uses xsel'
When run bash "$SCRIPT" </dev/null
The status should be success
End
End

Describe 'when pbcopy is available over SSH'
setup() {
  mock_bin_setup pbcopy
  MOCK_CACHE="$(mktemp -d)"
  export SSH_CONNECTION='1.2.3.4 1234 5.6.7.8 22'
  export XDG_CACHE_HOME="$MOCK_CACHE"
  export MOCK_CACHE
}
cleanup() {
  mock_bin_cleanup
  rm -rf "$MOCK_CACHE"
}
Before 'setup'
After 'cleanup'

It 'uses OSC 52 instead of the remote pbcopy'
Data "hello"
When run bash "$SCRIPT"
The status should be success
The output should start with $'\033]52;c;'
The contents of file "$MOCK_CACHE/clipboard/data" should eq "hello"
End
End

Describe 'when no clipboard backend but SSH_TTY is set'
setup() {
  MOCK_BIN="$(mktemp -d)"
  MOCK_CACHE="$(mktemp -d)"
  MOCK_ORIGINAL_PATH="${PATH:-}"
  # Symlink only the commands the script needs into MOCK_BIN to avoid
  # leaking pbcopy/xclip/etc. from shared directories like /usr/bin
  local cmd
  for cmd in bash base64 tr printf tee mkdir chmod dirname cat; do
    ln -sf "$(command -v "$cmd")" "$MOCK_BIN/$cmd"
  done
  export PATH="$MOCK_BIN"
  unset WAYLAND_DISPLAY
  export SSH_TTY=/dev/pts/0
  export XDG_CACHE_HOME="$MOCK_CACHE"
  export MOCK_BIN MOCK_CACHE MOCK_ORIGINAL_PATH
}
cleanup() {
  export PATH="$MOCK_ORIGINAL_PATH"
  rm -rf "$MOCK_BIN" "$MOCK_CACHE"
}
Before 'setup'
After 'cleanup'

It 'uses OSC 52 escape sequence'
Data "hello"
When run bash "$SCRIPT"
The status should be success
The output should start with $'\033]52;c;'
End
End

Describe 'when no clipboard backend but ZELLIJ is set'
setup() {
  MOCK_BIN="$(mktemp -d)"
  MOCK_ORIGINAL_PATH="${PATH:-}"
  # Symlink only the commands the script needs into MOCK_BIN to avoid
  # leaking pbcopy/xclip/etc. from shared directories like /usr/bin
  local cmd
  for cmd in bash base64 tr printf; do
    ln -sf "$(command -v "$cmd")" "$MOCK_BIN/$cmd"
  done
  export PATH="$MOCK_BIN"
  unset WAYLAND_DISPLAY
  export ZELLIJ=0
  export MOCK_BIN MOCK_ORIGINAL_PATH
}
cleanup() {
  export PATH="$MOCK_ORIGINAL_PATH"
  rm -rf "$MOCK_BIN"
}
Before 'setup'
After 'cleanup'

It 'uses OSC 52 escape sequence'
Data "hello"
When run bash "$SCRIPT"
The status should be success
The output should start with $'\033]52;c;'
End
End

Describe 'when no clipboard backend is available'
setup() {
  MOCK_BIN="$(mktemp -d)"
  MOCK_ORIGINAL_PATH="${PATH:-}"
  ln -sf "$(command -v bash)" "$MOCK_BIN/bash"
  export PATH="$MOCK_BIN"
  unset WAYLAND_DISPLAY SSH_TTY SSH_CONNECTION SSH_CLIENT TMUX ZELLIJ
  export MOCK_BIN MOCK_ORIGINAL_PATH
}
cleanup() {
  export PATH="$MOCK_ORIGINAL_PATH"
  rm -rf "$MOCK_BIN"
}
Before 'setup'
After 'cleanup'

It 'exits with error'
When run bash "$SCRIPT" </dev/null
The status should be failure
The stderr should include 'No clipboard backend available'
End
End
End
