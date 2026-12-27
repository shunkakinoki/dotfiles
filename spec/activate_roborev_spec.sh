# shellcheck shell=bash
# ShellSpec fixtures intentionally contain literal shell/Nix expressions.
# shellcheck disable=SC2016
Describe 'home-manager/services/roborev/activate.sh'
SCRIPT="$PWD/home-manager/services/roborev/activate.sh"

It 'uses bash shebang'
When run bash -c "head -1 '$SCRIPT'"
The output should include '#!/usr/bin/env bash'
End

It 'creates the data directory'
When run bash -c "grep 'mkdir' '$SCRIPT'"
The output should include 'mkdir -p'
End

It 'sets restrictive permissions on data directory'
When run bash -c "grep 'chmod' '$SCRIPT'"
The output should include 'chmod 700'
End
End

Describe 'home-manager/services/roborev/start.sh'
SCRIPT="$PWD/home-manager/services/roborev/start.sh"

setup() {
  TEMP_HOME=$(mktemp -d)
  mkdir -p "$TEMP_HOME/dotfiles"
  printf 'CLIPROXY_API_KEY=test-key\n' >"$TEMP_HOME/dotfiles/.env"
  printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$CLIPROXY_API_KEY" "$*"\n' >"$TEMP_HOME/roborev"
  chmod +x "$TEMP_HOME/roborev"
}

cleanup() {
  rm -rf "$TEMP_HOME"
}

Before 'setup'
After 'cleanup'

It 'loads the shared CLIProxy key before starting the daemon'
When run env -u CLIPROXY_API_KEY HOME="$TEMP_HOME" bash "$SCRIPT" "$TEMP_HOME/roborev" '127.0.0.1:7373'
The status should be success
The line 1 of output should equal 'test-key'
The line 2 of output should equal 'daemon run --addr 127.0.0.1:7373'
End

It 'prunes dead locked roborev-ci worktree metadata while keeping live checkouts'
wt_root="$TEMP_HOME/ghq/github.com/org/repo/.git/worktrees"
mkdir -p "$wt_root/roborev-ci-dead-1" "$wt_root/roborev-ci-live-2" "$wt_root/other-worktree" "$TEMP_HOME/live-wt"
printf '%s\n' "$TEMP_HOME/missing-wt/.git" >"$wt_root/roborev-ci-dead-1/gitdir"
printf 'locked\n' >"$wt_root/roborev-ci-dead-1/locked"
printf '%s\n' "$TEMP_HOME/live-wt/.git" >"$wt_root/roborev-ci-live-2/gitdir"
printf 'gitdir: %s\n' "$wt_root/roborev-ci-live-2" >"$TEMP_HOME/live-wt/.git"
printf '%s\n' "$TEMP_HOME/other-missing/.git" >"$wt_root/other-worktree/gitdir"
When run env -u CLIPROXY_API_KEY HOME="$TEMP_HOME" bash "$SCRIPT" "$TEMP_HOME/roborev" '127.0.0.1:7373'
The status should be success
The line 1 of output should equal 'test-key'
The directory "$wt_root/roborev-ci-dead-1" should not be exist
The directory "$wt_root/roborev-ci-live-2" should be exist
The directory "$wt_root/other-worktree" should be exist
End

It 'terminates an orphan roborev daemon process before execing'
cat >"$TEMP_HOME/roborev" <<'BASH'
#!/usr/bin/env bash
if [ "${2:-}" = "run" ] && [ "${3:-}" = "" ]; then
  trap 'exit 0' TERM
  while true; do sleep 1; done
fi
printf '%s\n' "$CLIPROXY_API_KEY" "$*"
BASH
chmod +x "$TEMP_HOME/roborev"
"$TEMP_HOME/roborev" daemon run &
orphan_pid=$!
sleep 0.1
When run env -u CLIPROXY_API_KEY HOME="$TEMP_HOME" bash "$SCRIPT" "$TEMP_HOME/roborev" '127.0.0.1:7373'
The status should be success
The line 1 of output should equal 'test-key'
The line 2 of output should equal 'daemon run --addr 127.0.0.1:7373'
Assert bash -c "! kill -0 '$orphan_pid' 2>/dev/null"
End
End

Describe 'home-manager/services/roborev/default.nix'
It 'enables on galactica, beskar, matic, and kamino7'
When run bash -c "grep 'isGalactica || isBeskar || isMatic || isKamino7' '$PWD/home-manager/services/roborev/default.nix'"
The output should include 'isGalactica || isBeskar || isMatic || isKamino7'
End

It 'selects CI polling by host'
When run grep -F 'ciEnabled = if inputs.host.isKamino && inputs.host.nodeName == "kamino7" then "true" else "false";' "$PWD/config/roborev/default.nix"
The output should include 'ciEnabled = if inputs.host.isKamino && inputs.host.nodeName == "kamino7" then "true" else "false";'
End

It 'allocates forty-eight review workers on kamino7 and eight elsewhere'
When run grep -F 'maxWorkers = if inputs.host.isKamino && inputs.host.nodeName == "kamino7" then "48" else "8";' "$PWD/config/roborev/default.nix"
The output should include 'maxWorkers = if inputs.host.isKamino && inputs.host.nodeName == "kamino7" then "48" else "8";'
End

It 'runs roborev daemon run'
When run bash -c "grep 'start.sh' '$PWD/home-manager/services/roborev/default.nix'"
The output should include 'start.sh'
End

It 'passes data dir to activate script'
When run cat "$PWD/home-manager/services/roborev/default.nix"
# shellcheck disable=SC2016
The output should include '"${./activate.sh}" "${dataDir}"'
End

It 'includes the Nix profile in the daemon PATH'
When run grep -F '/etc/profiles/per-user/${config.home.username}/bin' "$PWD/home-manager/services/roborev/default.nix"
The output should include '/etc/profiles/per-user/${config.home.username}/bin'
End

It 'includes Bun-installed agents in the launchd PATH'
When run grep -F 'PATH = "${homeDir}/.local/bin:${homeDir}/.bun/bin:' "$PWD/home-manager/services/roborev/default.nix"
The output should include '${homeDir}/.bun/bin'
End

It 'deprioritizes and throttles the Darwin daemon'
When run grep -E 'ThrottleInterval = 30|ProcessType = "Background"|LowPriorityIO = true|Nice = 10' "$PWD/home-manager/services/roborev/default.nix"
The output should include 'ThrottleInterval = 30'
The output should include 'ProcessType = "Background"'
The output should include 'LowPriorityIO = true'
The output should include 'Nice = 10'
End

It 'includes Bun-installed agents in the systemd PATH'
When run grep -F '"PATH=${homeDir}/.local/bin:${homeDir}/.bun/bin:' "$PWD/home-manager/services/roborev/default.nix"
The output should include '${homeDir}/.bun/bin'
End

It 'includes procps, util-linux, and NixOS system binaries in the systemd PATH'
When run grep -F '${pkgs.procps}/bin:${pkgs.util-linux}/bin:/run/current-system/sw/bin' "$PWD/home-manager/services/roborev/default.nix"
The status should be success
The output should include '${pkgs.procps}/bin:${pkgs.util-linux}/bin:/run/current-system/sw/bin'
End

It 'binds the daemon to the local host'
When run grep -F '127.0.0.1:7373' "$PWD/home-manager/services/roborev/default.nix"
The output should include '127.0.0.1:7373'
End

It 'bounds Beskar worker resources and restart behavior'
When run grep -E 'optionalAttrs isBeskar|RestartSec = 5|StartLimitIntervalSec = 300|StartLimitBurst = 3|RestartSec = 30|TimeoutStopSec = 30|TasksMax = 2048|CPUQuota = "1600%"|MemoryHigh = "24G"|MemoryMax = "32G"' "$PWD/home-manager/services/roborev/default.nix"
The output should include 'optionalAttrs isBeskar'
The output should include 'RestartSec = 5'
The output should include 'StartLimitIntervalSec = 300'
The output should include 'StartLimitBurst = 3'
The output should include 'RestartSec = 30'
The output should include 'TimeoutStopSec = 30'
The output should include 'TasksMax = 2048'
The output should include 'CPUQuota = "1600%"'
The output should include 'MemoryHigh = "24G"'
The output should include 'MemoryMax = "32G"'
End

It 'gives kamino7 dedicated RoboRev host resources without a CPU quota cap'
When run grep -E 'ConditionFileIsExecutable = roborevBin|MemoryHigh = "42G"|MemoryMax = "45G"|TasksMax = 8192' "$PWD/home-manager/services/roborev/default.nix"
The output should include 'ConditionFileIsExecutable = roborevBin'
The output should include 'MemoryHigh = "42G"'
The output should include 'MemoryMax = "45G"'
The output should include 'TasksMax = 8192'
End

It 'reclaims the Kyber daemon port from escaped RoboRev processes'
When run grep -F -- "-\${pkgs.procps}/bin/pkill -KILL -f '[r]oborev daemon run'" "$PWD/home-manager/services/roborev/default.nix"
The output should include "-\${pkgs.procps}/bin/pkill -KILL -f '[r]oborev daemon run'"
End

It 'assigns the Linux roborev service to background.slice'
When run bash -c "sed -n '/systemd\.user\.services\.roborev =/,/Install = {/p' '$PWD/home-manager/services/roborev/default.nix' | sed -n '/^    Service = {/,/^    }/p'"
The status should be success
The output should include 'Slice = "background.slice";'
End

It 'bounds Matic worker IO scheduling, IO accounting, and memory'
When run bash -c "sed -n '/optionalAttrs isMatic {/,/^    };/p' '$PWD/home-manager/services/roborev/default.nix'"
The status should be success
The output should include 'IOSchedulingClass = "idle";'
The output should include 'IOAccounting = true;'
The output should include 'MemoryHigh = "12G";'
The output should include 'MemoryMax = "16G";'
End

It 'sets no hard IO caps on any host'
When run grep -E 'IO(Read|Write)(Bandwidth|IOPS)Max' "$PWD/home-manager/services/roborev/default.nix"
The status should eq 1
End
End

Describe 'shared RoboRev hooks'
It 'provides the local agent hook'
The path "$PWD/config/shared/hooks/roborev-agent.sh" should be exist
End

End
