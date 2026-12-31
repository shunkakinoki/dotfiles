#!/usr/bin/env bash
# shellcheck disable=SC2329

Describe 'record-screen.sh'
SCRIPT="$PWD/config/hyprland/scripts/record-screen.sh"

Describe 'script structure'
It 'has a bash shebang'
When run bash -c "head -1 '$SCRIPT'"
The output should include '#!/usr/bin/env bash'
End
End

End
