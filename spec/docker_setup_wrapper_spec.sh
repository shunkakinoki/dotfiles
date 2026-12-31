#!/usr/bin/env bash
# shellcheck disable=SC2329

Describe 'home-manager/services/docker/docker-setup.sh'
SCRIPT="$PWD/home-manager/services/docker/docker-setup.sh"

Describe 'script properties'
It 'passes bash syntax check after stripping placeholders'
When run bash -c "sed 's|@[a-z_]*@|/usr/bin/true|g' '$SCRIPT' | bash -n"
The status should be success
End
End

End
