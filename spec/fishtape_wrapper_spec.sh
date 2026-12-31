#!/usr/bin/env bash
# shellcheck disable=SC2329

Describe 'scripts/fishtape-wrapper.sh'
SCRIPT="$PWD/scripts/fishtape-wrapper.sh"

Describe 'script properties'
It 'passes bash syntax check after stripping placeholders'
When run bash -c "sed 's|@[a-z0-9_]*@|/usr|g' '$SCRIPT' | bash -n"
The status should be success
End
End

End
