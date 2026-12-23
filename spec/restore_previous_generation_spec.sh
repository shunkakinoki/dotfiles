#!/usr/bin/env bash
# shellcheck disable=SC2329,SC2016

Describe 'home-manager/activation/restore-previous-generation.sh'
SCRIPT="$PWD/home-manager/activation/restore-previous-generation.sh"

setup() {
  TEST_ROOT=$(mktemp -d)
  mkdir -p "$TEST_ROOT/generation/home-files" "$TEST_ROOT/recorded/home-files"
  ln -s "$TEST_ROOT/generation" "$TEST_ROOT/home-manager-1-link"
  ln -s home-manager-1-link "$TEST_ROOT/home-manager"
}
cleanup() { rm -rf "$TEST_ROOT"; }
BeforeEach 'setup'
AfterEach 'cleanup'

# The activation script runs with errexit and nounset.
activate() {
  bash -c 'set -eu; genProfilePath=$2; if [ -n "$3" ]; then oldGenPath=$3; fi; . "$1"; printf "%s" "${oldGenPath-unset}"' \
    _ "$SCRIPT" "$1" "${2-}"
}

It 'uses the profile generation when current-home is missing'
When call activate "$TEST_ROOT/home-manager"
The status should be success
The output should equal "$(readlink -e "$TEST_ROOT/generation")"
End

It 'keeps the recorded generation'
When call activate "$TEST_ROOT/home-manager" "$TEST_ROOT/recorded"
The status should be success
The output should equal "$TEST_ROOT/recorded"
End

It 'leaves the first activation without a previous generation'
When call activate "$TEST_ROOT/absent"
The status should be success
The output should equal 'unset'
End

It 'runs before the profile moves to the new generation'
When run bash -c 'grep -A3 "home.activation.restorePreviousGeneration" home-manager/default.nix'
The status should be success
The output should include 'entryBefore [ "writeBoundary" ]'
The output should include 'builtins.readFile ./activation/restore-previous-generation.sh'
End
End
