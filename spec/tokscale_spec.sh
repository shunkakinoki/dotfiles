#!/usr/bin/env bash
# shellcheck disable=SC2329

Describe 'tokscale/submit.sh'
SCRIPT="$PWD/home-manager/services/tokscale/submit.sh"

Describe 'script properties'
It 'uses strict mode (set -euo pipefail)'
When run bash -c "head -5 '$SCRIPT'"
The output should include 'set -euo pipefail'
End

It 'has a descriptive comment mentioning Tokscale'
When run bash -c "head -5 '$SCRIPT'"
The output should include 'Tokscale'
End

It 'invokes tokscale submit through bun'
When run bash -c "cat '$SCRIPT'"
The output should include 'bun'
The output should include 'submit'
End

It 'runs non-interactively (stdin from /dev/null)'
When run bash -c "cat '$SCRIPT'"
The output should include '/dev/null'
End

It 'uses the bun global tokscale entrypoint'
When run bash -c "cat '$SCRIPT'"
The output should include '.bun/install/global/node_modules/tokscale/bin.js'
End

It 'runs the managed Cursor sync helper before submit'
When run bash -c "cat '$SCRIPT'"
The output should include 'sync-cursor.py'
The output should not include 'export-usage-events-csv'
End

It 'syncs the Antigravity cache before submit'
When run bash -c "cat '$SCRIPT'"
The output should include 'antigravity sync'
End

It 'bounds the Antigravity sync and never lets it block submit'
When run bash -c "cat '$SCRIPT'"
The output should include 'timeout 300 bun'
The output should include 'Antigravity sync failed'
End
End

Describe 'network handling'
It 'does not gate Tokscale on an unrelated endpoint'
When run grep -F '1.1.1.1' "$SCRIPT"
The status should be failure
End
End

Describe 'missing tokscale guard'
setup() {
  FAKE_HOME=$(mktemp -d)
}

cleanup() {
  rm -rf "$FAKE_HOME"
}

Before 'setup'
After 'cleanup'

It 'skips and exits 0 when tokscale is not installed'
When run env HOME="$FAKE_HOME" bash "$SCRIPT"
The output should include 'not installed'
The status should be success
End
End

End

Describe 'submission failure'
SCRIPT="$PWD/home-manager/services/tokscale/submit.sh"
setup() {
  MOCK_BIN=$(mktemp -d)
  MOCK_ORIGINAL_PATH="$PATH"
  export PATH="$MOCK_BIN:$PATH"
  FAKE_HOME=$(mktemp -d)
  mkdir -p "$FAKE_HOME/.bun/install/global/node_modules/tokscale"
  touch "$FAKE_HOME/.bun/install/global/node_modules/tokscale/bin.js"
  cat >"$MOCK_BIN/bun" <<'EOF'
#!/usr/bin/env bash
echo 'actual Tokscale failure' >&2
exit 42
EOF
  chmod +x "$MOCK_BIN/bun"
}

cleanup() {
  export PATH="$MOCK_ORIGINAL_PATH"
  rm -rf "$MOCK_BIN" "$FAKE_HOME"
}

Before 'setup'
After 'cleanup'

It 'propagates the real Tokscale exit status'
When run env HOME="$FAKE_HOME" bash "$SCRIPT"
The output should include 'No saved Cursor credentials; skipping Cursor sync'
The stderr should include 'actual Tokscale failure'
The status should be failure
End
End

Describe 'managed Cursor sync'
SCRIPT="$PWD/home-manager/services/tokscale/submit.sh"

install_common_mocks() {
  MOCK_BIN=$(mktemp -d)
  MOCK_ORIGINAL_PATH="$PATH"
  export PATH="$MOCK_BIN:$PATH"
  FAKE_HOME=$(mktemp -d)
  mkdir -p "$FAKE_HOME/.bun/install/global/node_modules/tokscale"
  touch "$FAKE_HOME/.bun/install/global/node_modules/tokscale/bin.js"
  cat >"$MOCK_BIN/timeout" <<'EOF'
#!/usr/bin/env bash
shift
exec "$@"
EOF
  cat >"$MOCK_BIN/bun" <<'EOF'
#!/usr/bin/env bash
case "$*" in
  *"antigravity sync"*) exit "${ANTIGRAVITY_FIXTURE_STATUS:-0}" ;;
  *) echo submitted; exit "${SUBMIT_FIXTURE_STATUS:-0}" ;;
esac
EOF
  cat >"$MOCK_BIN/python3" <<'EOF'
#!/usr/bin/env bash
echo 'Cursor helper called'
exit "${CURSOR_FIXTURE_STATUS:-0}"
EOF
  chmod +x "$MOCK_BIN/timeout" "$MOCK_BIN/bun" "$MOCK_BIN/python3"
}

cleanup_prefetch() {
  export PATH="$MOCK_ORIGINAL_PATH"
  rm -rf "$MOCK_BIN" "$FAKE_HOME"
}

Before 'install_common_mocks'
After 'cleanup_prefetch'

It 'runs the Cursor helper and uploads available data'
When run env HOME="$FAKE_HOME" bash "$SCRIPT"
The output should include 'Cursor helper called'
The output should include 'submitted'
The status should be success
End

It 'uploads existing data but reports a failed Cursor refresh'
When run env HOME="$FAKE_HOME" CURSOR_FIXTURE_STATUS=17 bash "$SCRIPT"
The output should include 'submitted'
The stderr should include 'Cursor sync incomplete'
The status should equal 17
End

It 'preserves the real upload failure when Cursor refresh also fails'
When run env HOME="$FAKE_HOME" CURSOR_FIXTURE_STATUS=17 SUBMIT_FIXTURE_STATUS=42 bash "$SCRIPT"
The output should include 'submitted'
The stderr should include 'Cursor sync incomplete'
The status should equal 42
End

It 'uploads when Antigravity is unavailable'
When run env HOME="$FAKE_HOME" ANTIGRAVITY_FIXTURE_STATUS=1 bash "$SCRIPT"
The output should include 'submitted'
The stderr should include 'Antigravity sync failed'
The status should be success
End

It 'keeps the summed step limits inside the three-hour timer slot'
step_limit_total() {
  grep -hoE '(^|[[:space:]])timeout [0-9]+' "$SCRIPT" "${SCRIPT%/*}/submit-vm-pool.sh" |
    awk '{ total += $2 } END { print (total > 0 && total < 10800) ? "fits" : "exceeds: " total }'
}
When call step_limit_total
The output should equal 'fits'
End

submit_with_recorded_limits() {
  cat >"$MOCK_BIN/timeout" <<'EOF'
#!/usr/bin/env bash
limit="$1"
shift
case "$*" in
*"--no-spinner submit") echo "submit limit $limit" ;;
esac
exec "$@"
EOF
  env HOME="$FAKE_HOME" bash "$SCRIPT"
}

It 'gives a full rescan of large live stores two hours'
When call submit_with_recorded_limits
The output should include 'submit limit 7200'
The output should include 'submitted'
The status should be success
End

It 'fails the job when the submit hits its limit'
When run env HOME="$FAKE_HOME" SUBMIT_FIXTURE_STATUS=124 bash "$SCRIPT"
The output should include 'submitted'
The stderr should equal ''
The status should equal 124
End

submit_with_stamp() {
  env HOME="$FAKE_HOME" TOKSCALE_SUBMIT_STAMP="$FAKE_HOME/state/last-submit" "$@" bash "$SCRIPT"
}

It 'records a successful submit even when the Cursor refresh failed'
When call submit_with_stamp CURSOR_FIXTURE_STATUS=17
The status should equal 17
The output should include 'submitted'
The stderr should include 'Cursor sync incomplete'
The path "$FAKE_HOME/state/last-submit" should be file
End

It 'does not record a failed submit'
When call submit_with_stamp SUBMIT_FIXTURE_STATUS=124
The status should equal 124
The output should include 'submitted'
The path "$FAKE_HOME/state/last-submit" should not be exist
End

submit_with_vm_pool() {
  printf '%s\n' 'echo "vm pool submit"' "exit $1" >"$MOCK_BIN/submit-vm-pool.sh"
  env HOME="$FAKE_HOME" VM_POOL_SUBMIT="$MOCK_BIN/submit-vm-pool.sh" bash "$SCRIPT"
}

It 'runs the VM Pool submit alongside the host submit'
When call submit_with_vm_pool 0
The output should include 'vm pool submit'
The output should include 'submitted'
The status should be success
End

It 'uploads host usage but reports a failed VM Pool submit'
When call submit_with_vm_pool 23
The output should include 'submitted'
The stderr should include 'VM Pool submit failed'
The status should equal 23
End
End

Describe 'tokscale/io-pressure-gate.sh'
GATE="$PWD/home-manager/services/tokscale/io-pressure-gate.sh"
# ShellSpec removes its own temporary base, so these fixtures need no cleanup.
setup() {
  GATE_DIR=$(mktemp -d "$SHELLSPEC_TMPBASE/io-gate.XXXXXX")
  MOCK_ORIGINAL_PATH="$PATH"
  export PATH="$GATE_DIR:$PATH" GATE_DIR
  cat >"$GATE_DIR/sleep" <<'EOF'
#!/usr/bin/env bash
echo "$1" >>"$GATE_DIR/sleeps"
[ -z "${CALM_AFTER_SLEEP:-}" ] || echo 'full avg10=0.00 avg60=3.00 avg300=9.00 total=2' >>"$GATE_DIR/io"
EOF
  chmod +x "$GATE_DIR/sleep"
}

restore_path() {
  export PATH="$MOCK_ORIGINAL_PATH"
}

Before 'setup'
After 'restore_path'

# Usage: gate <full avg60> <hours since the last submit, or never>
gate() {
  printf 'some avg10=90.00 avg60=90.00 avg300=90.00 total=1\nfull avg10=90.00 avg60=%s avg300=90.00 total=1\n' "$1" >"$GATE_DIR/io"
  [ "$2" = never ] || touch -d "$2 hours ago" "$GATE_DIR/stamp"
  bash "$GATE" "$GATE_DIR/stamp" "$GATE_DIR/io"
}

total_wait() {
  awk '{ total += $1 } END { print total }' "$GATE_DIR/sleeps"
}

It 'starts at once below 15% full pressure, whatever the other averages'
When call gate 14.99 1
The status should be success
The output should equal ''
The path "$GATE_DIR/sleeps" should not be exist
End

It 'skips at exactly 15% after waiting 30 minutes'
When call gate 15.00 1
The status should equal 1
The output should include 'full avg60=15.00%'
The output should include 'skipping this run'
The result of function total_wait should equal 1800
End

It 'skips above 15%'
When call gate 58.70 11
The status should equal 1
The output should include 'skipping this run'
End

It 'starts when the pressure drops during the wait'
drops() {
  export CALM_AFTER_SLEEP=1
  gate 40.00 1
}
When call drops
The status should be success
The output should include 'waiting'
The output should not include 'skipping'
The contents of file "$GATE_DIR/sleeps" should equal 60
End

It 'runs under pressure once the last submit is 12 hours old'
When call gate 40.00 12
The status should be success
The output should include 'running anyway'
End

It 'runs under pressure when no submit was ever recorded'
When call gate 40.00 never
The status should be success
The output should include 'running anyway'
End

It 'runs and says so when the pressure file is missing'
When call bash "$GATE" "$GATE_DIR/stamp" "$GATE_DIR/absent"
The status should be success
The output should include 'cannot read'
The path "$GATE_DIR/sleeps" should not be exist
End

# A directory opens but fails every read, also for root.
It 'runs and says so when the pressure file cannot be read'
When call bash "$GATE" "$GATE_DIR/stamp" "$GATE_DIR"
The status should be success
The output should include 'cannot read'
End

It 'runs and says so when the pressure file has no full line'
malformed() {
  echo 'some avg10=90.00 avg60=90.00 avg300=90.00 total=1' >"$GATE_DIR/io"
  bash "$GATE" "$GATE_DIR/stamp" "$GATE_DIR/io"
}
When call malformed
The status should be success
The output should include 'cannot read'
End
End

Describe 'tokscale/submit-vm-pool.sh'
VM_POOL_SCRIPT="$PWD/home-manager/services/tokscale/submit-vm-pool.sh"
setup() {
  MOCK_BIN=$(mktemp -d)
  MOCK_ORIGINAL_PATH="$PATH"
  export PATH="$MOCK_BIN:$PATH"
  FAKE_HOME=$(mktemp -d)
  SUBMIT_ENV_LOG="$FAKE_HOME/.local/state/tokscale-vm-pool/submit-env"
  cat >"$MOCK_BIN/timeout" <<'EOF'
#!/usr/bin/env bash
shift
exec "$@"
EOF
  cat >"$MOCK_BIN/bun" <<'EOF'
#!/usr/bin/env bash
{
  echo "args=$*"
  echo "HOME=$HOME"
  echo "TOKSCALE_API_TOKEN=$TOKSCALE_API_TOKEN"
  echo "TOKSCALE_DEVICE_NAME=$TOKSCALE_DEVICE_NAME"
  echo "TOKSCALE_EXTRA_DIRS=$TOKSCALE_EXTRA_DIRS"
  echo "CLAUDE_CONFIG_DIR=${CLAUDE_CONFIG_DIR:-}"
  echo "XDG_DATA_HOME=${XDG_DATA_HOME:-}"
  echo "XDG_CACHE_HOME=${XDG_CACHE_HOME:-}"
  echo "RAYON_NUM_THREADS=${RAYON_NUM_THREADS:-}"
} >"$HOME/submit-env"
EOF
  echo 'echo pulled' >"$MOCK_BIN/pull.sh"
  chmod +x "$MOCK_BIN/timeout" "$MOCK_BIN/bun"
}

cleanup() {
  export PATH="$MOCK_ORIGINAL_PATH"
  rm -rf "$MOCK_BIN" "$FAKE_HOME"
}

Before 'setup'
After 'cleanup'

submit_vm_pool() {
  env HOME="$FAKE_HOME" CLAUDE_CONFIG_DIR="$FAKE_HOME/.claude-host" XDG_DATA_HOME="$FAKE_HOME/.data-host" \
    XDG_CACHE_HOME="$FAKE_HOME/.cache-host" VM_POOL_SESSIONS_ROOT=/pool \
    VM_POOL_SESSIONS_PULL="$MOCK_BIN/pull.sh" "$@" bash "$VM_POOL_SCRIPT" /tokscale/bin.js
}

It 'submits only pulled VM Pool sessions as the VM Pool device'
When call submit_vm_pool TOKSCALE_VM_POOL_API_TOKEN=vm-pool-token
The output should include 'pulled'
The contents of file "$SUBMIT_ENV_LOG" should include 'args=/tokscale/bin.js --no-spinner submit --client claude,codex,opencode,pi'
The contents of file "$SUBMIT_ENV_LOG" should include "HOME=$FAKE_HOME/.local/state/tokscale-vm-pool"
The contents of file "$SUBMIT_ENV_LOG" should include 'TOKSCALE_API_TOKEN=vm-pool-token'
The contents of file "$SUBMIT_ENV_LOG" should include 'TOKSCALE_DEVICE_NAME=VM Pool'
The contents of file "$SUBMIT_ENV_LOG" should include "TOKSCALE_EXTRA_DIRS=claude:/pool/claude/projects,claude:/pool/claude-cliproxy/projects,codex:/pool/codex-cliproxy/sessions,pi:/pool/pi-cliproxy/sessions,opencode:$FAKE_HOME/.local/state/tokscale-vm-pool/opencode-messages"
The contents of file "$SUBMIT_ENV_LOG" should not include '.claude-host'
The contents of file "$SUBMIT_ENV_LOG" should not include '.data-host'
The contents of file "$SUBMIT_ENV_LOG" should not include '.cache-host'
End

It 'keeps the scan thread limit for the VM Pool submit'
When call submit_vm_pool TOKSCALE_VM_POOL_API_TOKEN=vm-pool-token RAYON_NUM_THREADS=4
The output should include 'pulled'
The contents of file "$SUBMIT_ENV_LOG" should include 'RAYON_NUM_THREADS=4'
End

submit_with_opencode_sessions() {
  mkdir -p "$FAKE_HOME/pool/opencode/sessions/vm_a"
  printf '%s\n' '{"role":"user","id":"msg_1","sessionID":"ses_a"}' '{"role":"assistant","text":"a\tb","id":"msg_2","sessionID":"ses_a"}' \
    '{"id":"msg_3","sessionID":"../escape"}' '{"id":"msg_4","sessionID":"ok\n../../x"}' >"$FAKE_HOME/pool/opencode/sessions/vm_a/ses_a.jsonl"
  submit_vm_pool TOKSCALE_VM_POOL_API_TOKEN=vm-pool-token VM_POOL_SESSIONS_ROOT="$FAKE_HOME/pool" >/dev/null
  messages="$FAKE_HOME/.local/state/tokscale-vm-pool/opencode-messages"
  (cd "$messages" && find . -type f | sort)
  jq -r .text "$messages/vm_a-ses_a/msg_2.json"
}

It 'expands OpenCode session rows into the per-message layout Tokscale reads'
When call submit_with_opencode_sessions
The line 1 of output should equal './vm_a-ses_a/msg_1.json'
The line 2 of output should equal './vm_a-ses_a/msg_2.json'
The line 3 of output should equal "$(printf 'a\tb')"
The lines of output should equal 3
End

It 'skips the submit without a VM Pool token'
When call submit_vm_pool AGENTS_PRD_ENV_FILE=/nonexistent
The output should include 'pulled'
The stderr should include 'skipping VM Pool submit'
The path "$SUBMIT_ENV_LOG" should not be exist
The status should be success
End
End

Describe 'tokscale service schedule'
CONFIG="$PWD/home-manager/services/tokscale/default.nix"

It 'uses fixed three-hour calendar slots on macOS'
When run bash -c "awk '/calendarHours = \\[/,/\\];/' '$CONFIG' | grep -Eo '[0-9]+' | paste -sd, -"
The output should equal '0,3,6,9,12,15,18,21'
End

It 'maps the fixed hours to launchd calendar intervals at minute 35'
When run bash -c "grep -E 'calendarMinute = |Hour = hour;|Minute = calendarMinute;' '$CONFIG'"
The output should include 'calendarMinute = 35;'
The output should include 'Hour = hour;'
The output should include 'Minute = calendarMinute;'
End

It 'submits when the macOS user agent loads after startup'
When run bash -c "grep -F 'RunAtLoad = true;' '$CONFIG'"
The output should include 'RunAtLoad = true;'
End

It 'sets the macOS PATH through the launchd environment key'
When run bash -c "grep -F 'EnvironmentVariables = {' '$CONFIG'"
The output should include 'EnvironmentVariables'
End

It 'does not use the ignored Environment key'
When run bash -c "grep -F 'Environment = {' '$CONFIG'"
The status should be failure
End

It 'does not use a load-relative interval on macOS'
When run bash -c "grep -F 'StartInterval' '$CONFIG'"
The status should be failure
End

It 'defines a Linux systemd oneshot service'
When run bash -c "cat '$CONFIG'"
The output should include 'systemd.user.services.tokscale'
The output should include 'Type = "oneshot";'
The output should include 'ExecStart ='
End

# mkIf is stubbed to return its condition, so each unit evaluates to whether it is enabled.
linux_units_enabled() {
  nix-instantiate --eval --strict --json --expr "
    let
      units = (import $CONFIG {
        config = { };
        inputs.host = $1;
        lib.mkIf = condition: _: condition;
        pkgs.stdenv.hostPlatform = { isLinux = true; isDarwin = false; };
      }).systemd.user;
    in [ units.services.tokscale units.timers.tokscale ]"
}

It 'leaves the Linux units off CI-only boxes, which have no usage to submit'
When call linux_units_enabled '{ isCiBox = true; }'
The output should equal '[false,false]'
End

It 'keeps the Linux units on every other host'
When call linux_units_enabled '{ }'
The output should equal '[true,true]'
End

linux_service_limits() {
  nix-instantiate --eval --strict --json --expr "
    let
      service = (import $CONFIG {
        config.home.homeDirectory = \"\";
        inputs.host = { isBeskar = false; isKyber = false; };
        lib = {
          mkIf = _: value: value;
          makeBinPath = _: \"\";
          mapAttrsToList = _: _: [ ];
          filterAttrs = _: attrs: attrs;
          concatStringsSep = _: _: \"\";
          importJSON = _: { providerInstances = { }; };
          optionals = _: _: [ ];
        };
        pkgs = {
          stdenv.hostPlatform = { isLinux = true; isDarwin = false; };
          bun = null; bash = \"\"; coreutils = null; doppler = null; gnugrep = null;
          gnused = null; jq = null; python3 = null; rclone = null;
        };
      }).systemd.user.services.tokscale.Service;
    in {
      inherit (service) IOWeight MemoryHigh MemoryMax TimeoutStartSec;
      fourThreads = builtins.elem \"RAYON_NUM_THREADS=4\" service.Environment;
    }"
}

It 'limits the reads, memory and run time of the Linux service'
When call linux_service_limits
The output should equal '{"IOWeight":10,"MemoryHigh":"8G","MemoryMax":"12G","TimeoutStartSec":10500,"fourThreads":true}'
End

It 'gives the Linux service its managed runtime environment'
When run bash -c "cat '$CONFIG'"
The output should include 'HOME='
The output should include 'home.homeDirectory'
The output should include 'PATH='
The output should include 'binPath'
End

It 'provides the managed Python runtime and Cursor helper'
When run bash -c "cat '$CONFIG'"
The output should include 'pkgs.python3'
The output should include './sync-cursor.py'
End

linux_timer_calendar() {
  nix-instantiate --eval --strict --json --expr "
    (import $CONFIG {
      config = { };
      inputs.host.isKyber = $1;
      lib = {
        mkIf = _: value: value;
        makeBinPath = _: \"\";
      };
      pkgs.stdenv.hostPlatform = { isLinux = true; isDarwin = false; };
    }).systemd.user.timers.tokscale.Timer.OnCalendar"
}

It 'runs the Linux timer on staggered three-hour wall-clock slots'
When call linux_timer_calendar false
The output should equal '"*-*-* 0/3:35:00"'
End

It 'runs the Kyber timer every six hours'
When call linux_timer_calendar true
The output should equal '"*-*-* 0/6:35:00"'
End

It 'catches up missed Linux timer slots'
When run bash -c "cat '$CONFIG'"
The output should include 'Persistent = true;'
The output should include 'Unit = "tokscale.service";'
End

It 'submits shortly after Linux boot'
When run bash -c "grep -F 'OnBootSec = \"1min\";' '$CONFIG'"
The output should include 'OnBootSec = "1min";'
End

It 'enables the Linux timer without requiring cron'
When run bash -c "cat '$CONFIG'"
The output should include 'WantedBy = [ "timers.target" ];'
The output should not include 'installTokscaleCron'
The output should not include 'crontab'
End

End

Describe 'tokscale/pull-vm-pool-sessions.sh'
PULL_SCRIPT="$PWD/home-manager/services/tokscale/pull-vm-pool-sessions.sh"
setup() {
  MOCK_BIN=$(mktemp -d)
  MOCK_ORIGINAL_PATH="$PATH"
  export PATH="$MOCK_BIN:$PATH"
  FAKE_HOME=$(mktemp -d)
  SERVED=$(mktemp -d)
  mkdir -p "$SERVED/manifests" "$SERVED/sessions/vm_a/claude/projects/-workspace"
  touch "$SERVED/manifests/bad id.json"
  printf '%s\n' '{"files":[{"path":"claude/projects/-workspace/session-1.jsonl","size":3}]}' >"$SERVED/manifests/vm_a.json"
  printf '%s\n' '{}' >"$SERVED/sessions/vm_a/claude/projects/-workspace/session-1.jsonl"
  export SERVED
  cat >"$MOCK_BIN/rclone" <<'EOF'
#!/usr/bin/env bash
[ "$RCLONE_CONFIG_VMPOOL_ACCESS_KEY_ID" = key-id ] || exit 1
case "$1" in
  lsf) ls "$SERVED/manifests" ;;
  cat) head -c "$3" "$SERVED/manifests/${4##*/}" ;;
  copy)
    [ "${COPY_STATUS:-0}" = 0 ] || exit "$COPY_STATUS"
    [ "$4" = --files-from-raw ] || exit 3
    src="$SERVED/sessions/${2#vmpool:vm-pool-sessions/sessions/}"
    [ -d "$src" ] || exit 3
    while IFS= read -r path; do
      mkdir -p "$3/$(dirname "$path")"
      [ ! -f "$src/$path" ] || cp "$src/$path" "$3/$path"
    done <"$5"
    ;;
  *) exit 1 ;;
esac
EOF
  chmod +x "$MOCK_BIN/rclone"
}

cleanup() {
  export PATH="$MOCK_ORIGINAL_PATH"
  rm -rf "$MOCK_BIN" "$FAKE_HOME" "$SERVED"
}

Before 'setup'
After 'cleanup'

pull() {
  env HOME="$FAKE_HOME" VM_POOL_SESSIONS_R2_ACCESS_KEY_ID=key-id \
    VM_POOL_SESSIONS_R2_SECRET_ACCESS_KEY=secret VM_POOL_SESSIONS_ROOT="$FAKE_HOME/vm-pool-sessions" bash "$PULL_SCRIPT"
}

pull_twice() {
  pull >/dev/null && pull
}

pull_harness_sessions() {
  mkdir -p "$SERVED/sessions/vm_a/pi-cliproxy/sessions/--workspace--" "$SERVED/sessions/vm_a/opencode/sessions"
  printf '%s\n' '{}' >"$SERVED/sessions/vm_a/pi-cliproxy/sessions/--workspace--/p.jsonl"
  printf '%s\n' '{}' >"$SERVED/sessions/vm_a/opencode/sessions/ses_a.jsonl"
  printf '%s\n' '{"files":[{"path":"pi-cliproxy/sessions/--workspace--/p.jsonl","size":3},{"path":"opencode/sessions/ses_a.jsonl","size":3}]}' >"$SERVED/manifests/vm_a.json"
  pull
}

It 'files Pi and OpenCode sessions under each harness root by VM'
When call pull_harness_sessions
The output should include 'ingested=1 failed=0'
The path "$FAKE_HOME/vm-pool-sessions/pi-cliproxy/sessions/vm_a/--workspace--/p.jsonl" should be file
The path "$FAKE_HOME/vm-pool-sessions/opencode/sessions/vm_a/ses_a.jsonl" should be file
End

It 'copies each harvested VM from R2 and records it'
When call pull
The output should include 'ingested=1 failed=0'
The path "$FAKE_HOME/vm-pool-sessions/claude/projects/vm_a/-workspace/session-1.jsonl" should be file
The contents of file "$FAKE_HOME/.local/state/vm-pool-sessions/ingested" should equal 'vm_a'
End

It 'does not download an already ingested VM again'
When call pull_twice
The output should include 'ingested=0 failed=0'
End

pull_over_existing() {
  mkdir -p "$FAKE_HOME/vm-pool-sessions/claude/projects/vm_a/-workspace"
  echo original >"$FAKE_HOME/vm-pool-sessions/claude/projects/vm_a/-workspace/session-1.jsonl"
  pull
}

It 'never overwrites sessions already in the root'
When call pull_over_existing
The stdout should include 'ingested=0 failed=1'
The stderr should include 'incomplete; not recorded as ingested'
The status should be failure
The contents of file "$FAKE_HOME/vm-pool-sessions/claude/projects/vm_a/-workspace/session-1.jsonl" should equal 'original'
End

pull_two_vms() {
  mkdir -p "$SERVED/sessions/vm_b/claude/projects/-workspace"
  cp "$SERVED/manifests/vm_a.json" "$SERVED/manifests/vm_b.json"
  printf '%s\n' '[]' >"$SERVED/sessions/vm_b/claude/projects/-workspace/session-1.jsonl"
  pull
}

It 'keeps matching relative paths under distinct VM namespaces'
When call pull_two_vms
The output should include 'ingested=2 failed=0'
The contents of file "$FAKE_HOME/vm-pool-sessions/claude/projects/vm_a/-workspace/session-1.jsonl" should equal '{}'
The contents of file "$FAKE_HOME/vm-pool-sessions/claude/projects/vm_b/-workspace/session-1.jsonl" should equal '[]'
End

pull_wrong_size() {
  printf '%s\n' '{"files":[{"path":"claude/projects/-workspace/session-1.jsonl","size":4}]}' >"$SERVED/manifests/vm_a.json"
  pull
}

pull_bad_path() {
  printf '%s\n' '{"files":[{"path":"claude/projects/../other.jsonl","size":3}]}' >"$SERVED/manifests/vm_a.json"
  pull
}

pull_duplicate() {
  printf '%s\n' '{"files":[{"path":"claude/projects/a.jsonl","size":3},{"path":"claude/projects/a.jsonl","size":3}]}' >"$SERVED/manifests/vm_a.json"
  pull
}

pull_missing() {
  rm -f "$SERVED/sessions/vm_a/claude/projects/-workspace/session-1.jsonl"
  pull
}

pull_oversized_total() {
  jq -n '{files: [range(9)|{path: ("claude/projects/" + tostring + ".jsonl"), size: 268435456}]}' >"$SERVED/manifests/vm_a.json"
  pull
}

pull_symlink_parent() {
  mkdir -p "$FAKE_HOME/vm-pool-sessions/claude/projects"
  ln -s "$FAKE_HOME" "$FAKE_HOME/vm-pool-sessions/claude/projects/vm_a"
  pull
}

pull_capped() {
  COPY_STATUS=8 pull
}

pull_excess_files() {
  jq -n '{files: [range(5001)|{path: ("claude/projects/" + tostring + ".jsonl"), size: 0}]}' >"$SERVED/manifests/vm_a.json"
  pull
}

Describe 'invalid or incomplete harvest'
Parameters
pull_wrong_size
pull_bad_path
pull_duplicate
pull_missing
pull_oversized_total
pull_symlink_parent
pull_capped
pull_excess_files
End
It "leaves no scanned files or ingest marker after $1"
When call "$1"
The stdout should include 'ingested=0 failed=1'
The stderr should include 'incomplete; not recorded as ingested'
The status should be failure
The path "$FAKE_HOME/vm-pool-sessions/claude/projects/vm_a/-workspace/session-1.jsonl" should not be exist
The contents of file "$FAKE_HOME/.local/state/vm-pool-sessions/ingested" should equal ''
End
End

It 'skips quietly without an agents/prd token'
When run env HOME="$FAKE_HOME" VM_POOL_SESSIONS_ROOT="$FAKE_HOME/root" bash "$PULL_SCRIPT"
The stderr should include 'skipping VM Pool session pull'
The status should be success
End
End
