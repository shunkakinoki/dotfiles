#!/usr/bin/env bash
# shellcheck disable=SC2329,SC2016

Describe 'neovim/run_tests.sh'
SCRIPT="$PWD/home-manager/programs/neovim/run_tests.sh"

Describe 'script structure'
It 'uses bash shebang'
When run bash -c "head -1 '$SCRIPT'"
The output should include '#!/usr/bin/env bash'
End
End
End
