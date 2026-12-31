#!/usr/bin/env bash
# shellcheck disable=SC2016,SC2329

Describe 'home-manager/programs/neovim/activate-copy-pack-lock.sh'
SCRIPT="$PWD/home-manager/programs/neovim/activate-copy-pack-lock.sh"

It 'creates nvim config directory'
When run bash -c "grep 'mkdir -p' '$SCRIPT'"
The output should include '.config/nvim'
End

It 'copies pack-lock.json'
When run bash -c "grep 'cp -f' '$SCRIPT'"
The output should include 'nvim-pack-lock.json'
End

It 'sets readable permissions'
When run bash -c "grep 'chmod 644' '$SCRIPT'"
The output should include 'chmod 644'
End
End

Describe 'home-manager/programs/neovim/activate-build-plugins.sh'
SCRIPT="$PWD/home-manager/programs/neovim/activate-build-plugins.sh"

Describe 'telescope-fzf-native build'
It 'builds with make'
When run bash -c "grep 'make -C' '$SCRIPT'"
The output should include 'make -C'
End
End

Describe 'fff.nvim binary download'
It 'detects architecture'
When run bash -c "grep 'uname -m' '$SCRIPT'"
The output should include 'uname -m'
End

It 'normalizes Apple Silicon architecture'
When run grep 'aarch64' "$SCRIPT"
The output should include 'aarch64'
End

It 'uses the Darwin fff.nvim target triple'
When run grep 'apple-darwin' "$SCRIPT"
The output should include 'apple-darwin'
End

It 'uses curl for download'
When run bash -c "grep 'curl' '$SCRIPT'"
The output should include 'curl'
End
End

Describe 'vscode-diff build'
It 'uses build.sh script'
When run bash -c "grep 'build.sh' '$SCRIPT'"
The output should include 'build.sh'
End
End

Describe 'activation wrapper quoting'
It 'quotes the pack lock source path'
When run cat "$PWD/home-manager/programs/neovim/default.nix"
The output should include '"${nvimPackLockJson}"'
End

It 'quotes the pack directory argument for plugin builds'
When run cat "$PWD/home-manager/programs/neovim/default.nix"
The output should include '"${packDir}" "${libExt}"'
End

It 'uses the Darwin shared-library extension'
When run grep 'dylib' "$PWD/home-manager/programs/neovim/default.nix"
The output should include 'dylib'
End
End
End
