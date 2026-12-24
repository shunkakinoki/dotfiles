#!/usr/bin/env bash
# shellcheck disable=SC2016,SC2329

Describe 'home-manager/services/k3s/activate.sh'
SCRIPT="$PWD/home-manager/services/k3s/activate.sh"

Describe 'script properties'
It 'uses bash shebang'
When run bash -c "head -1 '$SCRIPT'"
The output should include '#!/usr/bin/env bash'
End

It 'uses strict mode'
When run bash -c "grep 'set -euo pipefail' '$SCRIPT'"
The output should include 'set -euo pipefail'
End
End

Describe 'config/k3s/k3s.service'
SERVICE="$PWD/config/k3s/k3s.service"
MOUNT_UNIT="$PWD/config/k3s/containerd.mount"

It 'restarts k3s after an unexpected exit'
When run grep '^Restart=always$' "$SERVICE"
The output should include 'Restart=always'
The status should be success
End

It 'requires the dedicated containerd mount'
When run grep '^Requires=var-lib-rancher-k3s-agent-containerd.mount$' "$SERVICE"
The output should include 'Requires=var-lib-rancher-k3s-agent-containerd.mount'
The status should be success
End

It 'mounts the verified SSD filesystem UUID at the containerd path'
When run bash -c "grep -qxF 'What=/dev/disk/by-uuid/90f29a7b-38ff-460b-b534-92a02f1412ec' '$MOUNT_UNIT' && grep -qxF 'Where=/var/lib/rancher/k3s/agent/containerd' '$MOUNT_UNIT'"
The status should be success
End

It 'does not allow a missing SSD to fall back to root'
When run grep -E '^Options=.*nofail' "$MOUNT_UNIT"
The status should equal 1
End

Describe 'container garbage collection ownership'
It 'does not configure external CRI garbage collection'
When run bash -c "! grep -R -Eq 'crictl (rm|rmp)|containerd-cleanup|pods --state NotReady|ctr .* (rm|delete)' config/k3s home-manager/services/k3s"
The status should be success
End
End

Describe 'kubelet storage policy'
KUBELET_CONFIG="$PWD/config/k3s/kubelet.conf"

It 'serializes image pulls without a parallel-pull override'
When run bash -c "grep -qxF 'serializeImagePulls: true' '$KUBELET_CONFIG' && ! grep -q '^maxParallelImagePulls:' '$KUBELET_CONFIG'"
The status should be success
End

It 'collects images at seventy percent and targets sixty percent'
When run bash -c "grep -qxF 'imageGCHighThresholdPercent: 70' '$KUBELET_CONFIG' && grep -qxF 'imageGCLowThresholdPercent: 60' '$KUBELET_CONFIG'"
The status should be success
End

It 'keeps an absolute root reserve and twenty percent on imagefs'
When run bash -c "grep -qxF '  nodefs.available: \"50Gi\"' '$KUBELET_CONFIG' && grep -qxF '  imagefs.available: \"20%\"' '$KUBELET_CONFIG'"
The status should be success
End

It 'uses kubelet native container log rotation'
When run bash -c "grep -qxF 'containerLogMaxSize: 10Mi' '$KUBELET_CONFIG' && grep -qxF 'containerLogMaxFiles: 3' '$KUBELET_CONFIG'"
The status should be success
End
End

Describe 'pod DNS policy'
RESOLV_CONFIG="$PWD/config/k3s/resolv.conf"

It 'uses a dedicated non-loopback resolver file'
When run bash -c "grep -q 'resolv-conf = \"/etc/rancher/k3s/resolv.conf\"' '$PWD/config/k3s/default.nix' && grep -qxF 'nameserver 1.1.1.1' '$RESOLV_CONFIG' && ! grep -qxF 'nameserver 127.0.0.53' '$RESOLV_CONFIG'"
The status should be success
End
End

Describe 'host reliability controls'
JOURNALD_CONFIG="$PWD/config/k3s/journald.conf"
HEALTH_CHECK="$PWD/config/k3s/kyber-host-health.sh"
HEALTH_TIMER="$PWD/config/k3s/kyber-host-health.timer"
SMARTD_CONFIG="$PWD/config/k3s/kyber-smartd.conf"

It 'caps persistent and runtime journal storage with journald settings'
When run bash -c "grep -qxF 'SystemMaxUse=2G' '$JOURNALD_CONFIG' && grep -qxF 'RuntimeMaxUse=256M' '$JOURNALD_CONFIG' && grep -qxF 'MaxRetentionSec=7day' '$JOURNALD_CONFIG'"
The status should be success
End

It 'monitors SMART-capable disks with native smartd alerts'
When run bash -c "grep -q '^DEVICESCAN -a ' '$SMARTD_CONFIG' && grep -q -- '-M exec @alertScript@/bin/kyber-host-alert' '$SMARTD_CONFIG'"
The status should be success
End

It 'records alerts in the journal without broadcasting into logged-in terminals'
When run bash -c "grep -q 'logger --priority daemon.alert' '$PWD/config/k3s/kyber-host-alert.sh' && ! grep -Eq '(^|[[:space:]])wall([[:space:]]|$)|KYBER ALERT' '$PWD/config/k3s/kyber-host-alert.sh'"
The status should be success
End

It 'logs the acknowledged sda wear warning at informational priority'
When run env ALERT_SCRIPT="$PWD/config/k3s/kyber-host-alert.sh" bash -c '
  logger() { printf "%s\n" "$*"; }
  source "$ALERT_SCRIPT" disk-wear-sda "low endurance"
'
The status should be success
The output should equal '--priority daemon.info --tag kyber-host-health -- disk-wear-sda: low endurance (notification suppressed)'
End

It 'preserves alert priority for other disks, SMART failures, and host health'
When run env ALERT_SCRIPT="$PWD/config/k3s/kyber-host-alert.sh" bash -c '
  logger() {
    test "$1 $2" = "--priority daemon.alert" || return 1
    printf "alert\n"
  }
  for key in disk-wear-sdb disk-wear-read-sda /dev/sda io-pressure cri-health orchestration-circuit-breaker; do
    source "$ALERT_SCRIPT" "$key" "health warning"
  done
'
The status should be success
The output should equal "$(printf 'alert\nalert\nalert\nalert\nalert\nalert')"
End

It 'checks each incident reliability signal without mutating CRI state'
When run bash -c "grep -q '/proc/pressure/io' '$HEALTH_CHECK' && grep -q 'D_STATE_SUSTAINED_SAMPLES=5' '$HEALTH_CHECK' && grep -q 'IMAGEFS_USAGE_THRESHOLD=70' '$HEALTH_CHECK' && grep -q 'k3s crictl info' '$HEALTH_CHECK' && grep -q 'journalctl --unit k3s' '$HEALTH_CHECK' && grep -q 'generated by tailscale' '$HEALTH_CHECK' && grep -q 'getent hosts' '$HEALTH_CHECK' && ! grep -Eq 'crictl (rm|rmp)|ctr .* (rm|delete)|kill .*shim' '$HEALTH_CHECK'"
The status should be success
End

It 'captures incident attribution before freezing only the orchestration slice'
When run bash -c "grep -q 'pidstat -d -p ALL 1 1' '$HEALTH_CHECK' && grep -q 'systemd-cgtop.*--order=io' '$HEALTH_CHECK' && grep -q 'wchan:32' '$HEALTH_CHECK' && grep -q 'orchestration_control freeze' '$HEALTH_CHECK' && ! grep -Eq 'systemctl .* (stop|freeze) (k3s|containerd)' '$HEALTH_CHECK'"
The status should be success
End

It 'controls the user slice through the target users runtime directory'
When run bash -c "grep -q 'runuser --user \"\$ORCHESTRATION_USER\"' '$HEALTH_CHECK' && grep -q 'XDG_RUNTIME_DIR=\"/run/user/\$orchestration_uid\"' '$HEALTH_CHECK' && ! grep -q -- '--machine=' '$HEALTH_CHECK'"
The status should be success
End

It 'freezes orchestration after sustained pressure the slice is implicated in'
When run env HEALTH_CHECK="$HEALTH_CHECK" bash -c '
  state="$(mktemp -d)"
  export KYBER_HOST_HEALTH_STATE_DIR="$state"
  source "$HEALTH_CHECK"
  ORCHESTRATION_DISK_KNOWN=1
  IO_PRESSURE_UNHEALTHY=1
  IO_PRESSURE_CURRENT_UNHEALTHY=1
  ORCHESTRATION_IMPLICATED=1
  ORCHESTRATION_IO_ATTRIBUTED=1
  ORCHESTRATION_DISK_UNHEALTHY=1
  capture_orchestration_evidence() { printf "%s/evidence/test\n" "$STATE_DIR"; }
  orchestration_control() { test -e "$STATE_DIR/orchestration.frozen"; printf "control:%s\n" "$1"; }
  set_alert() { printf "alert:%s:%s\n" "$1" "$2"; }
  clear_alert() { printf "clear:%s\n" "$1"; }
  manage_orchestration_circuit_breaker
  test -e "$state/orchestration.frozen"
  rm -rf "$state"
'
The output should include 'control:freeze'
The output should include 'alert:orchestration-circuit-breaker:froze orchestration.slice'
The output should include 'clear:orchestration-freeze-failed'
The status should be success
End

It 'leaves orchestration running when host pressure comes from elsewhere'
When run env HEALTH_CHECK="$HEALTH_CHECK" bash -c '
  state="$(mktemp -d)"
  export KYBER_HOST_HEALTH_STATE_DIR="$state"
  source "$HEALTH_CHECK"
  ORCHESTRATION_DISK_KNOWN=1
  IO_PRESSURE_UNHEALTHY=1
  IO_PRESSURE_CURRENT_UNHEALTHY=1
  D_STATE_UNHEALTHY=1
  ORCHESTRATION_IMPLICATED=0
  capture_orchestration_evidence() { printf "%s/evidence/test\n" "$STATE_DIR"; }
  orchestration_control() { printf "control:%s\n" "$1"; }
  set_alert() { printf "alert:%s:%s\n" "$1" "$2"; }
  clear_alert() { printf "clear:%s\n" "$1"; }
  manage_orchestration_circuit_breaker
  test ! -e "$state/orchestration.frozen"
  rm -rf "$state"
'
The output should not include 'control:freeze'
The output should include 'clear:orchestration-circuit-breaker'
The status should be success
End

It 'attributes pressure to the orchestration slice from its own cgroup PSI and D-state count'
When run bash -c "grep -q 'ORCHESTRATION_IO_SOME_AVG300_THRESHOLD=10' '$HEALTH_CHECK' && grep -q 'ORCHESTRATION_D_STATE_THRESHOLD=3' '$HEALTH_CHECK' && grep -q 'io.pressure' '$HEALTH_CHECK' && grep -q 'stat=,cgroup=' '$HEALTH_CHECK' && grep -q 'ORCHESTRATION_IMPLICATED\" -eq 1' '$HEALTH_CHECK'"
The status should be success
End

It 'raises a flapping alert when the slice re-trips repeatedly within the window'
When run env HEALTH_CHECK="$HEALTH_CHECK" bash -c '
  state="$(mktemp -d)"
  export KYBER_HOST_HEALTH_STATE_DIR="$state"
  source "$HEALTH_CHECK"
  ORCHESTRATION_DISK_KNOWN=1
  set_alert() { printf "alert:%s:%s\n" "$1" "$2"; }
  clear_alert() { printf "clear:%s\n" "$1"; }
  now="$(date +%s)"
  printf "%s\n%s\n%s\n" "$((now - ORCHESTRATION_FLAP_WINDOW_SECONDS - 60))" "$((now - 600))" "$((now - 300))" >"$state/orchestration.freezes"
  record_orchestration_freeze
  printf "entries:%s\n" "$(wc -l <"$state/orchestration.freezes" | tr -d "[:space:]")"
  clear_orchestration_flapping
  printf "%s\n" "$((now - ORCHESTRATION_FLAP_WINDOW_SECONDS - 60))" >"$state/orchestration.freezes"
  clear_orchestration_flapping
  rm -rf "$state"
'
The output should equal "$(printf 'alert:orchestration-circuit-breaker-flapping:froze orchestration.slice 3 times in the last 60 minutes; the slice re-trips after every thaw, so inspect its top writers in the evidence captures instead of waiting for auto-thaw\nentries:3\nclear:orchestration-circuit-breaker-flapping')"
The status should be success
End

It 'removes the frozen marker when the freeze command fails'
When run env HEALTH_CHECK="$HEALTH_CHECK" bash -c '
  state="$(mktemp -d)"
  export KYBER_HOST_HEALTH_STATE_DIR="$state"
  source "$HEALTH_CHECK"
  ORCHESTRATION_DISK_KNOWN=1
  IO_PRESSURE_UNHEALTHY=1
  IO_PRESSURE_CURRENT_UNHEALTHY=1
  ORCHESTRATION_IMPLICATED=1
  ORCHESTRATION_IO_ATTRIBUTED=1
  ORCHESTRATION_DISK_UNHEALTHY=1
  capture_orchestration_evidence() { printf "%s/evidence/test\n" "$STATE_DIR"; }
  orchestration_control() { return 1; }
  set_alert() { printf "alert:%s:%s\n" "$1" "$2"; }
  manage_orchestration_circuit_breaker
  test ! -e "$state/orchestration.frozen"
  rm -rf "$state"
'
The output should include 'alert:orchestration-freeze-failed:failed to freeze orchestration.slice'
The status should be success
End

It 'retains only the five newest orchestration evidence captures'
When run env HEALTH_CHECK="$HEALTH_CHECK" bash -c '
  state="$(mktemp -d)"
  export KYBER_HOST_HEALTH_STATE_DIR="$state"
  source "$HEALTH_CHECK"
  ORCHESTRATION_DISK_KNOWN=1
  mkdir -p "$state/evidence"
  for stamp in 20260829T000001Z 20260829T000002Z 20260829T000003Z 20260829T000004Z 20260829T000005Z 20260829T000006Z 20260829T000007Z; do
    mkdir "$state/evidence/$stamp"
    : >"$state/evidence/$stamp/processes.txt"
  done
  prune_orchestration_evidence
  test "$(find "$state/evidence" -mindepth 1 -maxdepth 1 -type d | wc -l | tr -d " ")" = 5
  test ! -e "$state/evidence/20260829T000001Z"
  test -e "$state/evidence/20260829T000007Z"
  rm -rf "$state"
'
The status should be success
End

It 'thaws orchestration only after five healthy samples'
When run env HEALTH_CHECK="$HEALTH_CHECK" bash -c '
  state="$(mktemp -d)"
  export KYBER_HOST_HEALTH_STATE_DIR="$state"
  source "$HEALTH_CHECK"
  ORCHESTRATION_DISK_KNOWN=1
  : >"$state/orchestration.frozen"
  printf "4\n" >"$state/orchestration.recovery-samples"
  orchestration_control() { printf "control:%s\n" "$1"; }
  clear_alert() { printf "clear:%s\n" "$1"; }
  manage_orchestration_circuit_breaker
  test ! -e "$state/orchestration.frozen"
  rm -rf "$state"
'
The output should include 'control:thaw'
The output should include 'clear:orchestration-circuit-breaker'
The status should be success
End

It 'keeps orchestration frozen through the fourth healthy sample'
When run env HEALTH_CHECK="$HEALTH_CHECK" bash -c '
  state="$(mktemp -d)"
  export KYBER_HOST_HEALTH_STATE_DIR="$state"
  source "$HEALTH_CHECK"
  ORCHESTRATION_DISK_KNOWN=1
  : >"$state/orchestration.frozen"
  printf "3\n" >"$state/orchestration.recovery-samples"
  orchestration_control() { printf "unexpected:%s\n" "$1"; }
  manage_orchestration_circuit_breaker
  test "$(cat "$state/orchestration.recovery-samples")" = 4
  test -e "$state/orchestration.frozen"
  rm -rf "$state"
'
The output should equal ''
The status should be success
End

It 'thaws on a healthy worktree disk even while the separate CRI is unhealthy'
When run env HEALTH_CHECK="$HEALTH_CHECK" bash -c '
  state="$(mktemp -d)"
  trap "rm -rf \"$state\"" EXIT
  export KYBER_HOST_HEALTH_STATE_DIR="$state"
  source "$HEALTH_CHECK"
  ORCHESTRATION_DISK_KNOWN=1
  timeout() { return 1; }
  set_alert() { printf "alert:%s\n" "$1"; }
  check_cri
  : >"$state/orchestration.frozen"
  printf "4\n" >"$state/orchestration.recovery-samples"
  orchestration_control() { printf "control:%s\n" "$1"; }
  clear_alert() { :; }
  manage_orchestration_circuit_breaker
  test ! -e "$state/orchestration.frozen"
'
The output should equal "$(printf 'alert:cri-health\ncontrol:thaw')"
The status should be success
End

It 'clears the CRI alert without probing when k3s is not declared'
When run env KYBER_K3S_ENABLED=0 HEALTH_CHECK="$HEALTH_CHECK" bash -c '
  source "$HEALTH_CHECK"
  timeout() { printf "unexpected-probe\n"; }
  set_alert() { printf "alert:%s\n" "$1"; }
  clear_alert() { printf "clear:%s\n" "$1"; }
  check_cri
'
The output should equal 'clear:cri-health'
The status should be success
End

It 'does not freeze from stale host PSI after current stalls have cleared'
When run env HEALTH_CHECK="$HEALTH_CHECK" bash -c '
  state="$(mktemp -d)"
  trap "rm -rf \"$state\"" EXIT
  export KYBER_HOST_HEALTH_STATE_DIR="$state"
  source "$HEALTH_CHECK"
  ORCHESTRATION_DISK_KNOWN=1
  IO_PRESSURE_UNHEALTHY=1
  IO_PRESSURE_CURRENT_UNHEALTHY=0
  ORCHESTRATION_IMPLICATED=1
  ORCHESTRATION_DISK_UNHEALTHY=1
  orchestration_control() { printf "unexpected:%s\n" "$1"; }
  capture_orchestration_evidence() { printf "unexpected:capture\n"; }
  clear_alert() { :; }
  manage_orchestration_circuit_breaker
  test ! -e "$state/orchestration.frozen"
'
The status should be success
The output should equal ''
End

It 'does not freeze on a current spike without sustained host pressure'
When run env HEALTH_CHECK="$HEALTH_CHECK" bash -c '
  state="$(mktemp -d)"
  trap "rm -rf \"$state\"" EXIT
  export KYBER_HOST_HEALTH_STATE_DIR="$state"
  source "$HEALTH_CHECK"
  ORCHESTRATION_DISK_KNOWN=1
  IO_PRESSURE_CURRENT_UNHEALTHY=1
  ORCHESTRATION_IMPLICATED=1
  ORCHESTRATION_DISK_UNHEALTHY=1
  orchestration_control() { printf "unexpected:%s\n" "$1"; }
  clear_alert() { :; }
  manage_orchestration_circuit_breaker
  test ! -e "$state/orchestration.frozen"
'
The status should be success
The output should equal ''
End

It 'retains the sustained D-state freeze trigger independently of PSI'
When run env HEALTH_CHECK="$HEALTH_CHECK" bash -c '
  state="$(mktemp -d)"
  trap "rm -rf \"$state\"" EXIT
  export KYBER_HOST_HEALTH_STATE_DIR="$state"
  source "$HEALTH_CHECK"
  ORCHESTRATION_DISK_KNOWN=1
  D_STATE_UNHEALTHY=1
  ORCHESTRATION_IMPLICATED=1
  ORCHESTRATION_IO_ATTRIBUTED=1
  ORCHESTRATION_DISK_UNHEALTHY=1
  capture_orchestration_evidence() { printf "%s/evidence/test\n" "$STATE_DIR"; }
  orchestration_control() { printf "control:%s\n" "$1"; }
  set_alert() { :; }
  clear_alert() { :; }
  manage_orchestration_circuit_breaker
  test -e "$state/orchestration.frozen"
'
The status should be success
The output should equal 'control:freeze'
End

It 'does not let pressure on another disk block recovery'
When run env HEALTH_CHECK="$HEALTH_CHECK" bash -c '
  state="$(mktemp -d)"
  trap "rm -rf \"$state\"" EXIT
  export KYBER_HOST_HEALTH_STATE_DIR="$state"
  source "$HEALTH_CHECK"
  ORCHESTRATION_DISK_KNOWN=1
  IO_PRESSURE_UNHEALTHY=1
  IO_PRESSURE_CURRENT_UNHEALTHY=1
  D_STATE_UNHEALTHY=1
  ORCHESTRATION_IMPLICATED=1
  : >"$state/orchestration.frozen"
  printf "4\n" >"$state/orchestration.recovery-samples"
  orchestration_control() { printf "control:%s\n" "$1"; }
  clear_alert() { :; }
  manage_orchestration_circuit_breaker
  test ! -e "$state/orchestration.frozen"
'
The status should be success
The output should equal 'control:thaw'
End

It 'withholds freezing without disk attribution and recovery without a healthy disk'
When run env HEALTH_CHECK="$HEALTH_CHECK" bash -c '
  state="$(mktemp -d)"
  trap "rm -rf \"$state\"" EXIT
  export KYBER_HOST_HEALTH_STATE_DIR="$state"
  source "$HEALTH_CHECK"
  IO_PRESSURE_UNHEALTHY=1
  IO_PRESSURE_CURRENT_UNHEALTHY=1
  ORCHESTRATION_IMPLICATED=1
  ORCHESTRATION_IO_ATTRIBUTED=1
  orchestration_control() { printf "unexpected:%s\n" "$1"; }
  clear_alert() { :; }
  for flags in "0 0" "1 0"; do
    read -r ORCHESTRATION_DISK_KNOWN ORCHESTRATION_DISK_UNHEALTHY <<<"$flags"
    manage_orchestration_circuit_breaker
    test ! -e "$state/orchestration.frozen"
  done
  IO_PRESSURE_UNHEALTHY=0
  IO_PRESSURE_CURRENT_UNHEALTHY=0
  : >"$state/orchestration.frozen"
  for flags in "0 0" "1 1"; do
    read -r ORCHESTRATION_DISK_KNOWN ORCHESTRATION_DISK_UNHEALTHY <<<"$flags"
    printf "4\n" >"$state/orchestration.recovery-samples"
    manage_orchestration_circuit_breaker
    test "$(cat "$state/orchestration.recovery-samples")" = 0
    test -e "$state/orchestration.frozen"
  done
'
The status should be success
The output should equal ''
End

It 'leaves orchestration running when another cgroup owns the worktree-disk I/O'
When run env HEALTH_CHECK="$HEALTH_CHECK" bash -c '
  state="$(mktemp -d)"
  trap "rm -rf \"$state\"" EXIT
  export KYBER_HOST_HEALTH_STATE_DIR="$state"
  source "$HEALTH_CHECK"
  ORCHESTRATION_DISK_KNOWN=1
  IO_PRESSURE_UNHEALTHY=1
  IO_PRESSURE_CURRENT_UNHEALTHY=1
  D_STATE_UNHEALTHY=1
  ORCHESTRATION_IMPLICATED=1
  ORCHESTRATION_IO_ATTRIBUTED=0
  ORCHESTRATION_DISK_UNHEALTHY=1
  orchestration_control() { printf "unexpected:%s\n" "$1"; }
  capture_orchestration_evidence() { printf "unexpected:capture\n"; }
  clear_alert() { :; }
  manage_orchestration_circuit_breaker
  test ! -e "$state/orchestration.frozen"
'
The status should be success
The output should equal ''
End

It 'thaws when congestion persists without the frozen slice contributing'
When run env HEALTH_CHECK="$HEALTH_CHECK" bash -c '
  state="$(mktemp -d)"
  trap "rm -rf \"$state\"" EXIT
  export KYBER_HOST_HEALTH_STATE_DIR="$state"
  source "$HEALTH_CHECK"
  ORCHESTRATION_DISK_KNOWN=1
  ORCHESTRATION_DISK_UNHEALTHY=1
  ORCHESTRATION_IO_ATTRIBUTED=0
  : >"$state/orchestration.frozen"
  printf "4\n" >"$state/orchestration.recovery-samples"
  orchestration_control() { printf "control:%s\n" "$1"; }
  clear_alert() { :; }
  manage_orchestration_circuit_breaker
  test ! -e "$state/orchestration.frozen"
'
The status should be success
The output should equal 'control:thaw'
End

It 'attributes the slice share of worktree-disk bytes from its cgroup io.stat'
When run env HEALTH_CHECK="$HEALTH_CHECK" bash -c '
  state="$(mktemp -d)"
  trap "rm -rf \"$state\"" EXIT
  export KYBER_HOST_HEALTH_STATE_DIR="$state"
  source "$HEALTH_CHECK"
  mkdir -p "$state/disk" "$state/cg"
  printf "8:16\n" >"$state/disk/dev"
  orchestration_disk_path() { printf "%s/disk\n" "$state"; }
  orchestration_cgroup_dir() { printf "%s/cg\n" "$state"; }
  set_alert() { printf "unexpected-alert:%s\n" "$1"; }
  clear_alert() { :; }
  sleep() { cp "$state/after" "$state/disk/stat"; cp "$state/io.after" "$state/cg/io.stat"; }
  for row in "102400 102400:1:50%" "0 40960:0:10%"; do
    printf "100 0 1000 100 100 0 1000 100 0 10000 10000 0 0 0 0 0 0\n" >"$state/disk/stat"
    printf "110 0 1400 110 110 0 1400 110 0 10000 10000 0 0 0 0 0 0\n" >"$state/after"
    printf "8:0 rbytes=0 wbytes=0\n8:16 rbytes=0 wbytes=0 rios=0 wios=0 dbytes=0 dios=0\n" >"$state/cg/io.stat"
    read -r rbytes wbytes <<<"${row%%:*}"
    printf "8:0 rbytes=999999999 wbytes=999999999\n8:16 rbytes=%s wbytes=%s rios=1 wios=1 dbytes=0 dios=0\n" "$rbytes" "$wbytes" >"$state/io.after"
    check_orchestration_disk
    expected="${row#*:}"
    test "$ORCHESTRATION_DISK_KNOWN:$ORCHESTRATION_DISK_UNHEALTHY:$ORCHESTRATION_IO_ATTRIBUTED" = "1:0:${expected%%:*}"
    case "$ORCHESTRATION_DISK_SUMMARY" in *"slice_io_share=${expected#*:}") ;; *) exit 1 ;; esac
  done
  rm "$state/disk/dev"
  cp "$state/disk/stat" "$state/after"
  check_orchestration_disk
  test "$ORCHESTRATION_DISK_KNOWN:$ORCHESTRATION_IO_ATTRIBUTED" = 1:0
  case "$ORCHESTRATION_DISK_SUMMARY" in *"slice_io_share=unknown") ;; *) exit 1 ;; esac
'
The status should be success
The output should equal ''
End

It 'can thaw after five healthy current samples while historical PSI decays'
When run env HEALTH_CHECK="$HEALTH_CHECK" bash -c '
  state="$(mktemp -d)"
  trap "rm -rf \"$state\"" EXIT
  export KYBER_HOST_HEALTH_STATE_DIR="$state"
  source "$HEALTH_CHECK"
  ORCHESTRATION_DISK_KNOWN=1
  IO_PRESSURE_UNHEALTHY=1
  ORCHESTRATION_IMPLICATED=1
  : >"$state/orchestration.frozen"
  printf "4\n" >"$state/orchestration.recovery-samples"
  orchestration_control() { printf "control:%s\n" "$1"; }
  clear_alert() { :; }
  manage_orchestration_circuit_breaker
  test ! -e "$state/orchestration.frozen"
'
The status should be success
The output should equal 'control:thaw'
End

It 'requires current cgroup pressure or actual D-state to implicate orchestration'
When run env HEALTH_CHECK="$HEALTH_CHECK" bash -c '
  state="$(mktemp -d)"
  trap "rm -rf \"$state\"" EXIT
  export KYBER_HOST_HEALTH_STATE_DIR="$state"
  source "$HEALTH_CHECK"
  ORCHESTRATION_DISK_KNOWN=1
  orchestration_cgroup_dir() { printf "%s\n" "$state"; }
  ps() { :; }
  printf "some avg10=1.00 avg60=10.00 avg300=30.00 total=0\n" >"$state/io.pressure"
  check_orchestration_pressure
  test "$ORCHESTRATION_IMPLICATED" = 0
  printf "some avg10=30.00 avg60=30.00 avg300=30.00 total=0\n" >"$state/io.pressure"
  check_orchestration_pressure
  test "$ORCHESTRATION_IMPLICATED" = 1
  printf "some avg10=0.00 avg60=0.00 avg300=0.00 total=0\n" >"$state/io.pressure"
  ps() { printf "D 0::/orchestration.slice/test.scope\nD 0::/orchestration.slice/test.scope\nD 0::/orchestration.slice/test.scope\n"; }
  check_orchestration_pressure
  test "$ORCHESTRATION_IMPLICATED" = 1
'
The status should be success
The output should equal ''
End

It 'separates current and historical host PSI using the same thresholds'
When run env HEALTH_CHECK="$HEALTH_CHECK" bash -c '
  state="$(mktemp -d)"
  trap "rm -rf \"$state\"" EXIT
  export KYBER_HOST_HEALTH_STATE_DIR="$state"
  source "$HEALTH_CHECK"
  ORCHESTRATION_DISK_KNOWN=1
  set_alert() { :; }
  clear_alert() { :; }
  awk() {
    local args=("$@") last
    last=$((${#args[@]} - 1))
    if [ "${args[$last]}" = /proc/pressure/io ]; then args[$last]="$state/io.pressure"; fi
    command awk "${args[@]}"
  }
  printf "some avg10=1.00 avg60=10.00 avg300=30.00 total=0\nfull avg10=0.00 avg60=0.00 avg300=0.00 total=0\n" >"$state/io.pressure"
  check_io_pressure
  test "$IO_PRESSURE_UNHEALTHY:$IO_PRESSURE_CURRENT_UNHEALTHY" = 1:0
  printf "some avg10=30.00 avg60=10.00 avg300=1.00 total=0\nfull avg10=0.00 avg60=0.00 avg300=0.00 total=0\n" >"$state/io.pressure"
  check_io_pressure
  test "$IO_PRESSURE_UNHEALTHY:$IO_PRESSURE_CURRENT_UNHEALTHY" = 0:1
  printf "some avg10=0.00 avg60=0.00 avg300=0.00 total=0\nfull avg10=11.00 avg60=11.00 avg300=11.00 total=0\n" >"$state/io.pressure"
  check_io_pressure
  test "$IO_PRESSURE_UNHEALTHY:$IO_PRESSURE_CURRENT_UNHEALTHY" = 1:1
'
The status should be success
The output should equal ''
End

It 'classifies disk latency from actual counter deltas, including outstanding I/O'
When run env HEALTH_CHECK="$HEALTH_CHECK" bash -c '
  state="$(mktemp -d)"
  trap "rm -rf \"$state\"" EXIT
  export KYBER_HOST_HEALTH_STATE_DIR="$state"
  source "$HEALTH_CHECK"
  orchestration_disk_path() { printf "%s\n" "$state"; }
  set_alert() { printf "unexpected-alert:%s\n" "$1"; }
  clear_alert() { :; }
  sleep() { cp "$state/after" "$state/stat"; }
  for row in \
    "110 0 1000 110 110 0 1000 110 0 10000 10000 0 0 0 0 0 0:0" \
    "110 0 1000 310 110 0 1000 110 0 10000 10000 0 0 0 0 0 0:1" \
    "110 0 1000 110 110 0 1000 310 0 10000 10000 0 0 0 0 0 0:1" \
    "100 0 1000 100 100 0 1000 100 1 10000 10000 0 0 0 0 0 0:1" \
    "100 0 1000 100 100 0 1000 100 0 10000 10000 0 0 0 0 0 0:0" \
    "110 0 1000 110 110 0 1000 110 0 10000 10000 0 0 0 0 1 21:1" \
    "110 0 1000 110 110 0 1000 110 0 10000 10000 1 0 1 21 0 0:1"; do
    printf "100 0 1000 100 100 0 1000 100 1 10000 10000 0 0 0 0 0 0\n" >"$state/stat"
    printf "%s\n" "${row%:*}" >"$state/after"
    check_orchestration_disk
    test "$ORCHESTRATION_DISK_KNOWN:$ORCHESTRATION_DISK_UNHEALTHY" = "1:${row##*:}"
  done
'
The status should be success
The output should equal ''
End

It 'does not treat missing, reset or malformed disk counters as recovery'
When run env HEALTH_CHECK="$HEALTH_CHECK" bash -c '
  state="$(mktemp -d)"
  trap "rm -rf \"$state\"" EXIT
  export KYBER_HOST_HEALTH_STATE_DIR="$state"
  source "$HEALTH_CHECK"
  orchestration_disk_path() { printf "%s\n" "$state"; }
  set_alert() { test "$1" = orchestration-disk-read; }
  clear_alert() { printf "unexpected-clear:%s\n" "$1"; }
  sleep() { cp "$state/after" "$state/stat"; }
  for row in "99 0 1000 100 100 0 1000 100 0 10000 10000 0 0 0 0 0 0" "bad counters" ""; do
    printf "100 0 1000 100 100 0 1000 100 0 10000 10000 0 0 0 0 0 0\n" >"$state/stat"
    printf "%s\n" "$row" >"$state/after"
    ORCHESTRATION_DISK_KNOWN=1
    check_orchestration_disk
    test "$ORCHESTRATION_DISK_KNOWN" = 0
  done
  orchestration_disk_path() { return 1; }
  check_orchestration_disk
  test "$ORCHESTRATION_DISK_KNOWN" = 0
'
The status should be success
The output should equal ''
End

It 'resolves the physical root disk and refuses unsupported stacked devices'
When run env HEALTH_CHECK="$HEALTH_CHECK" bash -c '
  state="$(mktemp -d)"
  trap "rm -rf \"$state\"" EXIT
  source "$HEALTH_CHECK"
  mkdir -p "$state/disk/partition"
  : >"$state/disk/stat"
  : >"$state/disk/partition/partition"
  findmnt() { test "$*" = "--noheadings --output MAJ:MIN --target /"; printf "  8:18 \n"; }
  readlink() { test "$*" = "-f /sys/dev/block/8:18"; printf "%s/disk/partition\n" "$state"; }
  test "$(orchestration_disk_path)" = "$state/disk"
  mkdir "$state/disk/dm"
  if orchestration_disk_path; then exit 1; fi
'
The status should be success
The output should equal ''
End

It 'runs the read-only reliability check every minute'
When run bash -c "grep -qxF 'OnUnitActiveSec=1min' '$HEALTH_TIMER' && grep -qxF 'Persistent=true' '$HEALTH_TIMER'"
The status should be success
End
End

It 'does not run the destructive killall helper after service exit'
When run grep 'ExecStopPost=.*k3s-killall' "$SERVICE"
The status should equal 1
End
End

Describe 'sudo detection'
It 'checks for sudo command'
When run bash -c "grep 'command -v sudo' '$SCRIPT'"
The output should include 'command -v sudo'
End

It 'checks NixOS wrapper path'
When run bash -c "grep '/run/wrappers/bin/sudo' '$SCRIPT'"
The output should include '/run/wrappers/bin/sudo'
End

It 'warns when sudo is unavailable'
When run bash -c "grep 'sudo not found' '$SCRIPT'"
The output should include 'sudo not found'
End

It 'returns success when sudo is available'
When run bash -c "sed -n '/^require_sudo()/,/^}/p' '$SCRIPT' | grep -xF '  return 0'"
The output should include 'return 0'
The status should be success
End
End

Describe 'k3s setup'
SERVER_MODULE="$PWD/config/k3s/default.nix"

It 'installs the generated systemd service'
When run bash -c "grep '/etc/systemd/system/k3s.service' '$SCRIPT'"
The output should include '/etc/systemd/system/k3s.service'
End

It 'installs and starts the dedicated containerd mount first'
When run bash -c "grep '/etc/systemd/system/var-lib-rancher-k3s-agent-containerd.mount' '$SCRIPT' && grep 'enable --now var-lib-rancher-k3s-agent-containerd.mount' '$SCRIPT'"
The output should include 'var-lib-rancher-k3s-agent-containerd.mount'
The status should be success
End

It 'installs native log limits and reliability monitors'
When run bash -c "grep -q '/etc/systemd/journald.conf.d/10-kyber-limits.conf' '$SCRIPT' && grep -q 'enable --now kyber-smartd.service' '$SCRIPT' && grep -q 'enable --now kyber-host-health.timer' '$SCRIPT'"
The status should be success
End

It 'restarts smartd to activate the generated alert script path'
When run grep 'restart kyber-smartd.service' "$SCRIPT"
The output should include 'restart kyber-smartd.service'
The status should be success
End

It 'schedules the host-health timer relative to activation'
When run bash -c "grep -q '^OnActiveSec=1min$' '$PWD/config/k3s/kyber-host-health.timer' && grep -q '^OnUnitActiveSec=1min$' '$PWD/config/k3s/kyber-host-health.timer' && grep -q 'restart kyber-host-health.timer' '$SCRIPT'"
The status should be success
End

It 'warns at an absolute margin before the root nodefs emergency reserve'
When run bash -c "grep -q 'NODEFS_AVAILABLE_WARNING_GIB=200' '$PWD/config/k3s/kyber-host-health.sh' && grep -q 'NODEFS_KUBELET_RESERVE_GIB=50' '$PWD/config/k3s/kyber-host-health.sh'"
The status should be success
End

It 'warns when root nodefs reaches seventy percent usage'
When run grep 'NODEFS_USAGE_THRESHOLD=70' "$PWD/config/k3s/kyber-host-health.sh"
The output should include 'NODEFS_USAGE_THRESHOLD=70'
The status should be success
End

Describe 'root nodefs check behavior'
HEALTH_CHECK="$PWD/config/k3s/kyber-host-health.sh"

It 'clears the alert after available space recovers above 200 GiB'
When run env HEALTH_CHECK="$HEALTH_CHECK" bash -c '
  source "$HEALTH_CHECK"
  ORCHESTRATION_DISK_KNOWN=1
  df() {
    case "$*" in
      *--output=avail*) printf "Avail\n%s\n" "$((201 * 1024 * 1024 * 1024))" ;;
      *--output=pcent*) printf "Use%%\n69%%\n" ;;
    esac
  }
  set_alert() { printf "alert:%s:%s\n" "$1" "$2"; }
  clear_alert() { printf "clear:%s\n" "$1"; }
  check_node_filesystem
'
The output should equal 'clear:node-filesystem-urgent
clear:node-filesystem'
The status should be success
End

It 'alerts at the 200 GiB warning threshold'
When run env HEALTH_CHECK="$HEALTH_CHECK" bash -c '
  source "$HEALTH_CHECK"
  ORCHESTRATION_DISK_KNOWN=1
  df() {
    case "$*" in
      *--output=avail*) printf "Avail\n%s\n" "$((200 * 1024 * 1024 * 1024))" ;;
      *--output=pcent*) printf "Use%%\n69%%\n" ;;
    esac
  }
  set_alert() { printf "alert:%s:%s\n" "$1" "$2"; }
  clear_alert() { printf "clear:%s\n" "$1"; }
  check_node_filesystem
'
The output should include 'alert:node-filesystem:root nodefs has 200 GiB available'
The status should be success
End

It 'alerts at seventy percent root usage with ample absolute headroom'
When run env HEALTH_CHECK="$HEALTH_CHECK" bash -c '
  source "$HEALTH_CHECK"
  ORCHESTRATION_DISK_KNOWN=1
  df() {
    case "$*" in
      *--output=avail*) printf "Avail\n%s\n" "$((500 * 1024 * 1024 * 1024))" ;;
      *--output=pcent*) printf "Use%%\n70%%\n" ;;
    esac
  }
  set_alert() { printf "alert:%s:%s\n" "$1" "$2"; }
  clear_alert() { printf "clear:%s\n" "$1"; }
  check_node_filesystem
'
The output should include 'alert:node-filesystem:root nodefs usage is 70% (threshold 70%)'
The status should be success
End

It 'alerts without clearing on malformed available-space output'
When run env HEALTH_CHECK="$HEALTH_CHECK" bash -c '
  source "$HEALTH_CHECK"
  ORCHESTRATION_DISK_KNOWN=1
  df() { printf "Avail\nnot-a-number\n"; }
  set_alert() { printf "alert:%s:%s\n" "$1" "$2"; }
  clear_alert() { printf "clear:%s\n" "$1"; }
  check_node_filesystem
'
The output should equal 'alert:node-filesystem:unable to read available bytes on root nodefs'
The status should be success
End

It 'alerts without aborting when df fails'
When run env HEALTH_CHECK="$HEALTH_CHECK" bash -c '
  source "$HEALTH_CHECK"
  ORCHESTRATION_DISK_KNOWN=1
  df() { return 1; }
  set_alert() { printf "alert:%s:%s\n" "$1" "$2"; }
  clear_alert() { printf "clear:%s\n" "$1"; }
  check_node_filesystem
  printf "continued\n"
'
The output should equal 'alert:node-filesystem:unable to read available bytes on root nodefs
continued'
The status should be success
End
End

It 'orders the k3s config hook after the mount hook'
When run grep 'entryAfter \[ "setupK3s" \]' "$SERVER_MODULE"
The output should include 'entryAfter [ "setupK3s" ]'
The status should be success
End

It 'refuses to hide a running or non-empty containerd directory'
When run bash -c "grep -q 'Refusing to mount the containerd SSD while k3s is running' '$SCRIPT' && grep -q 'Refusing to hide a non-empty containerd directory' '$SCRIPT'"
The status should be success
End

It 'rejects an already-mounted filesystem with the wrong UUID'
When run bash -c "grep -q 'EXPECTED_CONTAINERD_UUID=\"90f29a7b-38ff-460b-b534-92a02f1412ec\"' '$SCRIPT' && grep -q 'mounted_uuid=.*run_sudo @blkid@' '$SCRIPT' && grep -q 'unexpected containerd filesystem UUID' '$SCRIPT'"
The status should be success
End

It 'reads the root-owned block-device UUID through sudo'
When run grep 'mounted_uuid=.*run_sudo @blkid@' "$SCRIPT"
The output should include 'run_sudo @blkid@'
The status should be success
End

It 'inspects the root-owned containerd directory through sudo'
When run grep 'run_sudo @find@ "$MOUNT_POINT"' "$SCRIPT"
The output should include 'run_sudo @find@ "$MOUNT_POINT"'
The status should be success
End

It 'reloads and enables k3s'
When run bash -c "grep 'enable --now k3s' '$SCRIPT'"
The output should include 'enable --now k3s'
End

Describe 'activation behavior'
run_activation() {
  root="$(readlink -f "$(mktemp -d "$SHELLSPEC_TMPBASE/activation.XXXXXX")")"
  store="$root/nix/store"
  src="$root/src"
  mkdir -p "$root/bin" "$src" "$store" "$root/etc/systemd/system"
  printf '#!/bin/sh\nexec "$@"\n' >"$root/bin/sudo"
  printf '#!/bin/sh\necho "systemctl $*"\n' >"$root/bin/systemctl"
  printf '#!/bin/sh\ncase "$*" in *--mountpoint*) exit 1 ;; *) echo none ;; esac\n' >"$root/bin/findmnt"
  chmod +x "$root/bin/"*
  for unit in kyber-host-health.service kyber-host-health.timer "$@"; do
    printf '%s\n' "$unit" >"$store/new-$unit"
    ln -s "$store/new-$unit" "$src/$unit"
  done
  printf 'stale\n' >"$root/etc/systemd/system/kyber-host-health.service"
  sed -e "s|@systemctl@|$root/bin/systemctl|g" \
    -e "s|@findmnt@|$root/bin/findmnt|g" \
    -e "s|@diff@|diff|g" \
    -e "s|@smartctl@|$root/bin/smartctl|g" \
    -e "s|/etc/|$root/etc/|g" \
    -e "s|/usr/local/bin/|$root/usr/local/bin/|g" \
    -e "s|/nix/store/|$root/nix/store/|g" \
    -e "s|/nix/var/|$root/nix/var/|g" \
    "$SCRIPT" >"$root/activate.sh"
  PATH="$root/bin:$PATH" bash "$root/activate.sh" \
    "$src/k3s.service" "$root/kube" "$src/none.mount" "$src/none.conf" \
    "$src/kyber-host-health.service" "$src/kyber-host-health.timer" \
    "$src/none-smartd" "$src/none-tmp" "$src/none-io" "$src/none-pods" \
    "$src/none-openclaw" "$src/none-atuin" || return 1
  echo "installed: $(cat "$root/etc/systemd/system/kyber-host-health.service")"
  echo "pinned: $(basename "$(readlink "$root/nix/var/nix/gcroots/kyber-system-units/kyber-host-health.service")")"
}

It 'refreshes and pins host monitors without starting an undeclared k3s'
When call run_activation
The status should be success
The output should include 'systemctl restart kyber-host-health.timer'
The output should include 'installed: kyber-host-health.service'
The output should include 'pinned: new-kyber-host-health.service'
The output should not include 'enable --now k3s'
End

It 'starts k3s when the service is declared'
When call run_activation k3s.service
The status should be success
The output should include 'systemctl enable --now k3s'
End
End

It 'syncs kubeconfig into the user kube directory'
When run bash -c "grep '/etc/rancher/k3s/k3s.yaml' '$SCRIPT'"
The output should include '/etc/rancher/k3s/k3s.yaml'
End

It 'preserves dry-run command handling'
When run bash -c "grep 'DRY_RUN_CMD' '$SCRIPT'"
The output should include 'DRY_RUN_CMD'
End

It 'keeps one percent of the ext4 root volume reserved'
When run bash -c "grep -xF '  local target_reserved_percent=1' '$SCRIPT'"
The output should include 'target_reserved_percent=1'
End

It 'resolves the mounted root block device instead of hard-coding it'
When run bash -c "grep '@findmnt@ --noheadings --output SOURCE --target /' '$SCRIPT'"
The output should include '@findmnt@ --noheadings --output SOURCE --target /'
End
End

Describe 'named-hosts/kyber/prepare-containerd-disk.sh'
PREPARE_SCRIPT="$PWD/named-hosts/kyber/prepare-containerd-disk.sh"

It 'requires explicit destructive confirmation'
When run grep -- '--confirm-wipe' "$PREPARE_SCRIPT"
The output should include '--confirm-wipe'
The status should be success
End

It 'refuses to run while k3s is active'
When run grep 'systemctl is-active --quiet k3s' "$PREPARE_SCRIPT"
The output should include 'systemctl is-active --quiet k3s'
The status should be success
End

It 'creates the pinned containerd filesystem UUID'
When run grep 'mkfs.ext4 -F -L "$MOUNT_LABEL" -U "$FILESYSTEM_UUID"' "$PREPARE_SCRIPT"
The output should include 'mkfs.ext4 -F -L "$MOUNT_LABEL" -U "$FILESYSTEM_UUID"'
The status should be success
End

It 'inspects the root-owned target through sudo'
When run grep 'sudo find "$MOUNT_POINT"' "$PREPARE_SCRIPT"
The output should include 'sudo find "$MOUNT_POINT"'
The status should be success
End

It 'rejects a pinned UUID already owned by another device'
When run bash -c "grep -q 'existing_uuid_device=.*readlink -f' '$PREPARE_SCRIPT' && grep -q '\"\$existing_uuid_device\" != \"\$resolved_device\"' '$PREPARE_SCRIPT'"
The status should be success
End

It 'validates the type and UUID before mounting by UUID'
When run bash -c "grep -q 'prepared_uuid=.*blkid' '$PREPARE_SCRIPT' && grep -q 'prepared_fs_type=.*blkid' '$PREPARE_SCRIPT' && grep -q 'mount \"/dev/disk/by-uuid/\$FILESYSTEM_UUID\"' '$PREPARE_SCRIPT'"
The status should be success
End
End
End
