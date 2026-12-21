#!/usr/bin/env bash
# shellcheck disable=SC2329

Describe 'cass/daily.sh'
SCRIPT="$PWD/home-manager/services/cass/daily.sh"

Describe 'script properties'
It 'uses strict mode'
When run bash -c "head -5 '$SCRIPT'"
The output should include 'set -euo pipefail'
End

It 'uses bash shebang'
When run bash -c "head -1 '$SCRIPT'"
The output should include '#!/usr/bin/env bash'
End
End

Describe 'cass commands'
It 'does not start a persistent watch indexer'
When run bash -c "! rg -F '\${cass} index --watch' home-manager/services/cass/default.nix"
The status should be success
End

It 'runs sources sync'
When run bash -c "cat '$SCRIPT'"
The output should include 'sources sync'
End

It 'runs analytics rebuild'
When run bash -c "cat '$SCRIPT'"
The output should include 'analytics rebuild'
End

It 'uses ~/.local/bin/cass path'
When run bash -c "cat '$SCRIPT'"
The output should include '.local/bin/cass'
End

It 'checks cass binary exists before running'
When run bash -c "cat '$SCRIPT'"
The output should include '! -x'
End

It 'skips without failing on hosts that do not build cass'
When run env HOME="$(mktemp -d)" bash "$SCRIPT"
The status should be success
The output should include 'skipping'
End

It 'fails when cass exists but is not executable'
When run bash -c "h=\$(mktemp -d); mkdir -p \"\$h/.local/bin\"; touch \"\$h/.local/bin/cass\"; HOME=\"\$h\" bash '$SCRIPT'"
The status should be failure
The error should include 'not executable'
End
End

End

Describe 'cass interactive defaults'
PROGRAM="$PWD/home-manager/programs/cass/default.nix"

It 'defaults search to lexical mode'
When run bash -c "grep -F 'CASS_SEARCH_MODE = \"lexical\"' '$PROGRAM'"
The output should include 'CASS_SEARCH_MODE = "lexical"'
End
End

Describe 'cass daily service'
MODULE="$PWD/home-manager/services/cass/default.nix"

It 'bounds root-disk reads and writes on Linux'
When run bash -c "grep -q 'IOAccounting = true' '$MODULE' && grep -q 'IOReadBandwidthMax = \"/ 10M\"' '$MODULE' && grep -q 'IOWriteBandwidthMax = \"/ 10M\"' '$MODULE' && grep -q 'IOReadIOPSMax = \"/ 50\"' '$MODULE' && grep -q 'IOWriteIOPSMax = \"/ 25\"' '$MODULE'"
The status should be success
End

It 'schedules cass-daily with idle I/O, low CPU priority, and memory limits on Linux'
When run bash -c "grep -q 'Nice = 19;' '$MODULE' && grep -q 'IOSchedulingClass = \"idle\";' '$MODULE' && grep -q 'MemoryHigh = \"2G\";' '$MODULE' && grep -q 'MemoryMax = \"4G\";' '$MODULE'"
The status should be success
End

It 'staggers cass-daily timer away from top-of-hour bursts on Linux and Darwin'
When run bash -c "grep -q 'OnCalendar = \"\\*-\\*-\\* 04:23:00\";' '$MODULE' && grep -q 'RandomizedDelaySec = \"10m\";' '$MODULE' && grep -q 'Hour = 4;' '$MODULE' && grep -q 'Minute = 23;' '$MODULE' && grep -q 'LowPriorityIO = true;' '$MODULE'"
The status should be success
End

It 'assigns the Linux cass-daily service to background.slice'
When run bash -c "sed -n '/systemd\.user\.services\.cass-daily =/,/^  };/p' '$MODULE' | sed -n '/^    Service = {/,/^    };/p'"
The status should be success
The output should include 'Slice = "background.slice";'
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
