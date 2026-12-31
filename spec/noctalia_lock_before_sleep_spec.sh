#!/usr/bin/env bash
# shellcheck disable=SC2016,SC2329

Describe 'config/noctalia/lock-before-sleep.sh'
SCRIPT="$PWD/config/noctalia/lock-before-sleep.sh"

It 'starts the transient hyprlock unit before sleeping'
When run bash -c "cat '$SCRIPT'"
The output should include '"$LOCK_SCREEN"'
The output should include '"$SLEEP" 1'
End

End
