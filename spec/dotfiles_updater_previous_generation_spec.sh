#!/usr/bin/env bash
# shellcheck disable=SC2329,SC2016

Describe 'dotfiles-updater/adopt-previous-generation.sh'
SCRIPT="$PWD/home-manager/services/dotfiles-updater/adopt-previous-generation.sh"

setup() {
  TEMP_GEN=$(cd "$(mktemp -d)" && pwd -P)
  mkdir -p "$TEMP_GEN/previous/home-files" "$TEMP_GEN/registered/home-files"
  ln -s previous "$TEMP_GEN/profile"
}

cleanup() {
  rm -rf "$TEMP_GEN"
}

BeforeEach 'setup'
AfterEach 'cleanup'

# Matches the shell options of Home Manager's activate script.
adopt() {
  bash -euo pipefail -c '
    genProfilePath="$2"
    if [ -n "$3" ]; then oldGenPath="$3"; fi
    . "$1"
    echo "old=${oldGenPath-unset}"
  ' _ "$SCRIPT" "$1" "${2:-}"
}

It 'uses the profile generation when no current generation is registered'
When call adopt "$TEMP_GEN/profile"
The status should be success
The output should equal "old=$TEMP_GEN/previous"
End

It 'keeps the registered current generation'
When call adopt "$TEMP_GEN/profile" "$TEMP_GEN/registered"
The status should be success
The output should equal "old=$TEMP_GEN/registered"
End

It 'leaves a first activation without a previous generation'
When call adopt "$TEMP_GEN/missing"
The status should be success
The output should equal 'old=unset'
End
End
