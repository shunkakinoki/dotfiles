#!/usr/bin/env bash
# shellcheck disable=SC2329

Describe 'toggle-terminal.sh'
SCRIPT="$PWD/config/hyprland/scripts/toggle-terminal.sh"

Describe 'script structure'
It 'has a bash shebang'
When run bash -c "head -1 '$SCRIPT'"
The output should include '#!/usr/bin/env bash'
End
End

End
