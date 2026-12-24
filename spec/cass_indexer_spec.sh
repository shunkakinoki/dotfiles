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

Describe 'sync result'
run_with_cass() {
  local home
  home="$(mktemp -d)"
  mkdir -p "$home/.local/bin"
  printf '#!/bin/sh\n%s\n' "$1" >"$home/.local/bin/cass"
  chmod +x "$home/.local/bin/cass"
  HOME="$home" CASS_DAILY_SYNC_TIMEOUT="${2:-10s}" bash "$SCRIPT"
}

It 'succeeds when the sync succeeds'
When call run_with_cass 'test "$*" = "sources sync"'
The status should be success
The output should include 'sync complete'
End

It 'succeeds with a warning when only some directories failed'
When call run_with_cass 'exit 8'
The status should be success
The output should include 'starting cass daily sync'
The error should include 'some directories were missing or failed'
End

It 'fails when no source could be synced'
When call run_with_cass 'exit 12'
The status should equal 12
The output should include 'starting cass daily sync'
The error should include 'failed with exit code 12'
End

It 'fails and names the limit when the sync is cut off'
When call run_with_cass 'exec sleep 20' 1s
The status should equal 124
The output should include 'starting cass daily sync'
The error should include 'cut off after 1s'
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

It 'accounts for IO without hard caps on Linux'
When run bash -c "grep -q 'IOAccounting = true' '$MODULE' && ! grep -qE 'IO(Read|Write)(Bandwidth|IOPS)Max' '$MODULE'"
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
