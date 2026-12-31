#!/usr/bin/env bash
# shellcheck disable=SC2329

Describe 'brew-upgrader/upgrade.sh'
SCRIPT="$PWD/home-manager/services/brew-upgrader/upgrade.sh"

Describe 'brew upgrade command'
It 'calls brew upgrade'
# Test by checking what the script would do
When run bash -c "cat '$SCRIPT' | grep 'brew upgrade'"
The output should include 'brew upgrade'
End

It 'uses /opt/homebrew/bin/brew path'
When run bash -c "cat '$SCRIPT'"
The output should include '/opt/homebrew/bin/brew'
End
End

End
