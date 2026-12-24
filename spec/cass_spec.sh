#!/usr/bin/env bash
# shellcheck disable=SC2329

Describe 'cass interactive defaults'
PROGRAM="$PWD/home-manager/programs/cass/default.nix"

It 'defaults search to lexical mode'
When run bash -c "grep -F 'CASS_SEARCH_MODE = \"lexical\"' '$PROGRAM'"
The output should include 'CASS_SEARCH_MODE = "lexical"'
End
End

Describe 'cass/hydrate.sh'
HYDRATE="$PWD/home-manager/programs/cass/hydrate.sh"

render() {
  rm -rf "$SHELLSPEC_TMPBASE/cass-home"
  mkdir -p "$SHELLSPEC_TMPBASE/cass-home"
  env -u HOSTNAME -u XDG_CONFIG_HOME HOME="$SHELLSPEC_TMPBASE/cass-home" HOST="$1" bash "$HYDRATE" 2>/dev/null
  if [ "$(uname -s)" = "Darwin" ]; then
    cat "$SHELLSPEC_TMPBASE/cass-home/Library/Application Support/cass/sources.toml"
  else
    cat "$SHELLSPEC_TMPBASE/cass-home/.config/cass/sources.toml"
  fi
}

Describe 'script properties'
It 'uses strict mode'
When run bash -c "head -5 '$HYDRATE'"
The output should include 'set -euo pipefail'
End
End

Describe 'source paths'
It 'leaves out the directory that automated runs fill'
When call render galactica
The output should include '.claude/projects'
The output should not include '.pi/agent/sessions'
End
End

Describe 'peer selection'
It 'gives kyber the matic source only'
When call render kyber
The output should include 'shunkakinoki@matic'
The output should not include 'ubuntu@kyber'
End

It 'gives matic the kyber source only'
When call render matic
The output should include 'ubuntu@kyber'
The output should not include 'shunkakinoki@matic'
End

It 'gives non-peer hosts every source'
When call render galactica
The output should include 'ubuntu@kyber'
The output should include 'shunkakinoki@matic'
End
End
End
