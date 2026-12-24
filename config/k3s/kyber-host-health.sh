#!/usr/bin/env bash
set -euo pipefail

readonly EXPECTED_CONTAINERD_UUID="90f29a7b-38ff-460b-b534-92a02f1412ec"
readonly CONTAINERD_MOUNT="/var/lib/rancher/k3s/agent/containerd"
readonly K3S_ENABLED="${KYBER_K3S_ENABLED:-1}"
readonly STATE_DIR="${KYBER_HOST_HEALTH_STATE_DIR:-/run/kyber-host-health}"
readonly ORCHESTRATION_USER="${KYBER_ORCHESTRATION_USER:-ubuntu}"
readonly ORCHESTRATION_SLICE="orchestration.slice"
readonly ORCHESTRATION_RECOVERY_SAMPLES=5
readonly ORCHESTRATION_EVIDENCE_RETENTION=5
readonly D_STATE_THRESHOLD=3
readonly D_STATE_SUSTAINED_SAMPLES=5
readonly IO_SOME_AVG300_THRESHOLD=20
readonly IO_FULL_AVG300_THRESHOLD=10
readonly ORCHESTRATION_IO_SOME_AVG300_THRESHOLD=10
readonly ORCHESTRATION_D_STATE_THRESHOLD=3
readonly ORCHESTRATION_DISK_LATENCY_THRESHOLD_MS=20
readonly ORCHESTRATION_IO_SHARE_THRESHOLD=25
readonly ORCHESTRATION_FLAP_WINDOW_SECONDS=3600
readonly ORCHESTRATION_FLAP_THRESHOLD=3
readonly NODEFS_USAGE_THRESHOLD=70
readonly NODEFS_AVAILABLE_WARNING_GIB=200
readonly NODEFS_AVAILABLE_WARNING_BYTES=$((NODEFS_AVAILABLE_WARNING_GIB * 1024 * 1024 * 1024))
readonly NODEFS_AVAILABLE_URGENT_BYTES=$((80 * 1024 * 1024 * 1024))
readonly NODEFS_KUBELET_RESERVE_GIB=50
readonly IMAGEFS_USAGE_THRESHOLD=70
readonly CRI_LATENCY_THRESHOLD_SECONDS=5
readonly CRI_ERROR_THRESHOLD=5
readonly DISK_WEAR_WARNING_PERCENT=10
readonly DISK_WEAR_CHECK_INTERVAL_SECONDS=21600

IO_PRESSURE_UNHEALTHY=0
IO_PRESSURE_CURRENT_UNHEALTHY=0
D_STATE_UNHEALTHY=0
ORCHESTRATION_IMPLICATED=0
ORCHESTRATION_IO_SOME_AVG10=0
ORCHESTRATION_IO_SOME_AVG300=0
ORCHESTRATION_D_STATE_COUNT=0
ORCHESTRATION_DISK_KNOWN=0
ORCHESTRATION_DISK_UNHEALTHY=0
ORCHESTRATION_DISK_SUMMARY="not measured"
ORCHESTRATION_IO_ATTRIBUTED=0

set_alert() {
  local key="$1"
  local message="$2"
  local marker="$STATE_DIR/${key}.alerted"

  if [ ! -e "$marker" ]; then
    kyber-host-alert "$key" "$message"
    : >"$marker"
  fi
}

clear_alert() {
  local key="$1"
  local marker="$STATE_DIR/${key}.alerted"

  if [ -e "$marker" ]; then
    logger --priority daemon.notice --tag kyber-host-health -- "$key recovered"
    rm -f "$marker"
  fi
}

check_io_pressure() {
  local some_avg10 full_avg10 some_avg300 full_avg300

  # shellcheck disable=SC2016
  some_avg300="$(awk '$1 == "some" { for (i = 1; i <= NF; i++) if ($i ~ /^avg300=/) { sub(/^avg300=/, "", $i); print $i } }' /proc/pressure/io)"
  # shellcheck disable=SC2016
  full_avg300="$(awk '$1 == "full" { for (i = 1; i <= NF; i++) if ($i ~ /^avg300=/) { sub(/^avg300=/, "", $i); print $i } }' /proc/pressure/io)"

  # A five-minute average can remain high after the offending work has ended.
  # Require current stalls too before starting another freeze.
  # shellcheck disable=SC2016
  some_avg10="$(awk '$1 == "some" { for (i = 1; i <= NF; i++) if ($i ~ /^avg10=/) { sub(/^avg10=/, "", $i); print $i } }' /proc/pressure/io)"
  # shellcheck disable=SC2016
  full_avg10="$(awk '$1 == "full" { for (i = 1; i <= NF; i++) if ($i ~ /^avg10=/) { sub(/^avg10=/, "", $i); print $i } }' /proc/pressure/io)"
  if awk -v some="$some_avg10" -v full="$full_avg10" -v some_limit="$IO_SOME_AVG300_THRESHOLD" -v full_limit="$IO_FULL_AVG300_THRESHOLD" 'BEGIN { exit !(some >= some_limit || full >= full_limit) }'; then
    IO_PRESSURE_CURRENT_UNHEALTHY=1
  else
    IO_PRESSURE_CURRENT_UNHEALTHY=0
  fi

  if awk -v some="$some_avg300" -v full="$full_avg300" -v some_limit="$IO_SOME_AVG300_THRESHOLD" -v full_limit="$IO_FULL_AVG300_THRESHOLD" 'BEGIN { exit !(some >= some_limit || full >= full_limit) }'; then
    IO_PRESSURE_UNHEALTHY=1
    set_alert "io-pressure" "sustained I/O PSI is elevated (some avg300=${some_avg300}, full avg300=${full_avg300})"
  else
    IO_PRESSURE_UNHEALTHY=0
    clear_alert "io-pressure"
  fi
}

check_d_state() {
  local count_file="$STATE_DIR/d-state.samples"
  local d_state_count previous_samples=0 samples=0

  d_state_count="$(ps --no-headers -eo stat= | awk '$1 ~ /^D/ { count++ } END { print count + 0 }')"
  if [ -r "$count_file" ]; then
    read -r previous_samples <"$count_file" || previous_samples=0
  fi

  if [ "$d_state_count" -ge "$D_STATE_THRESHOLD" ]; then
    samples=$((previous_samples + 1))
  fi
  printf '%s\n' "$samples" >"$count_file"

  if [ "$samples" -ge "$D_STATE_SUSTAINED_SAMPLES" ]; then
    D_STATE_UNHEALTHY=1
    set_alert "d-state" "${d_state_count} processes have remained in uninterruptible sleep for ${samples} consecutive samples"
  else
    D_STATE_UNHEALTHY=0
  fi
  if [ "$samples" -eq 0 ]; then
    clear_alert "d-state"
  fi
}

check_node_filesystem() {
  local available_bytes available_gib usage_percent

  if ! available_bytes="$(df --block-size=1 --output=avail / 2>/dev/null | tail -n 1 | tr -d '[:space:]')" ||
    [[ ! $available_bytes =~ ^[0-9]+$ ]]; then
    set_alert "node-filesystem" "unable to read available bytes on root nodefs"
    return
  fi

  if ! usage_percent="$(df --output=pcent / 2>/dev/null | tail -n 1 | tr -cd '0-9')" ||
    [[ ! $usage_percent =~ ^[0-9]+$ ]]; then
    set_alert "node-filesystem" "unable to read usage percentage on root nodefs"
    return
  fi

  available_gib=$((available_bytes / 1024 / 1024 / 1024))
  if [ "$available_bytes" -le "$NODEFS_AVAILABLE_URGENT_BYTES" ]; then
    set_alert "node-filesystem-urgent" "root nodefs has ${available_gib} GiB free (80 GiB urgent, 50 GiB kubelet emergency floor); run the bounded controller cache response, then verify actual headroom; preserve Atuin and CRI state"
  else
    clear_alert "node-filesystem-urgent"
  fi
  if [ "$usage_percent" -ge "$NODEFS_USAGE_THRESHOLD" ]; then
    set_alert "node-filesystem" "root nodefs usage is ${usage_percent}% (threshold ${NODEFS_USAGE_THRESHOLD}%) with ${available_gib} GiB available"
  elif [ "$available_bytes" -le "$NODEFS_AVAILABLE_WARNING_BYTES" ]; then
    set_alert "node-filesystem" "root nodefs has ${available_gib} GiB available (warning threshold ${NODEFS_AVAILABLE_WARNING_GIB} GiB, kubelet emergency reserve ${NODEFS_KUBELET_RESERVE_GIB} GiB)"
  else
    clear_alert "node-filesystem"
  fi
}

check_image_filesystem() {
  local mounted_source mounted_uuid usage_percent

  if ! findmnt --mountpoint "$CONTAINERD_MOUNT" >/dev/null 2>&1; then
    set_alert "image-filesystem" "$CONTAINERD_MOUNT is not mounted"
    return
  fi

  mounted_source="$(findmnt --noheadings --output SOURCE --target "$CONTAINERD_MOUNT")"
  mounted_uuid="$(blkid --match-tag UUID --output value "$mounted_source")"
  if [ "$mounted_uuid" != "$EXPECTED_CONTAINERD_UUID" ]; then
    set_alert "image-filesystem" "$CONTAINERD_MOUNT has UUID $mounted_uuid, expected $EXPECTED_CONTAINERD_UUID"
    return
  fi

  usage_percent="$(df --output=pcent "$CONTAINERD_MOUNT" | tail -n 1 | tr -cd '0-9')"
  if [ "$usage_percent" -ge 75 ]; then
    set_alert "image-filesystem-urgent" "containerd + protected Atuin filesystem is ${usage_percent}% used (urgent 75%, kubelet floor 20% free); measure both owners; kubelet owns CRI reclamation"
  else
    clear_alert "image-filesystem-urgent"
  fi
  if [ "$usage_percent" -ge "$IMAGEFS_USAGE_THRESHOLD" ]; then
    set_alert "image-filesystem" "containerd image filesystem usage is ${usage_percent}% (threshold ${IMAGEFS_USAGE_THRESHOLD}%)"
  else
    clear_alert "image-filesystem"
  fi
}

check_atuin_storage() {
  local path="/home/ubuntu/.local/share/atuin" actual bytes=0 size file
  if ! actual="$(findmnt --noheadings --raw --mountpoint "$path" --output UUID,FSROOT)" ||
    [ "$actual" != "$EXPECTED_CONTAINERD_UUID /host-state/atuin-ubuntu" ]; then
    set_alert "atuin-storage" "protected persistent Atuin history is missing its data-disk bind mount; owner: host account, dotfiles storage configuration; do not start the daemon on root or recreate/migrate history"
    return
  fi
  for file in history.db records.db threads.db; do
    if [ ! -r "$path/$file" ]; then
      set_alert "atuin-storage" "protected Atuin $file is missing or unreadable; history measurement is unknown"
      return
    fi
  done
  for file in "$path"/*.db "$path"/*.db-wal; do
    [ -e "$file" ] || continue
    if ! size="$(stat --format=%s "$file")" || [[ ! $size =~ ^[0-9]+$ ]]; then
      set_alert "atuin-storage" "cannot measure protected Atuin database/WAL bytes; mount ownership is known but history size is unverified"
      return
    fi
    bytes=$((bytes + size))
  done
  printf '%s %s\n' "$(date +%s)" "$bytes" >"$STATE_DIR/atuin-storage.bytes"
  logger --priority daemon.info --tag kyber-host-health -- "Atuin protected persistent history: owner=$ORCHESTRATION_USER bytes=$bytes (database/WAL logical bytes); shares data filesystem with containerd"
  clear_alert "atuin-storage"
}

check_dns() {
  local resolv="/etc/resolv.conf"
  local nameservers=""

  if [ -r "$resolv" ] && grep -q 'generated by tailscale' "$resolv"; then
    set_alert "dns" "Tailscale overwrote /etc/resolv.conf; MagicDNS has no public upstreams and returns SERVFAIL"
    return
  fi

  if [ -r "$resolv" ]; then
    nameservers="$(awk '/^nameserver[[:space:]]/ { print $2 }' "$resolv")"
    if printf '%s\n' "$nameservers" | grep -qx '100.100.100.100' &&
      ! printf '%s\n' "$nameservers" | grep -Eqx '127\.0\.0\.53|1\.1\.1\.1|8\.8\.8\.8|8\.8\.4\.4|1\.0\.0\.1'; then
      set_alert "dns" "resolv.conf nameservers are MagicDNS-only; public name resolution will fail"
      return
    fi
  fi

  if ! getent hosts one.one.one.one >/dev/null 2>&1 && ! getent hosts github.com >/dev/null 2>&1; then
    set_alert "dns" "public DNS lookup failed"
    return
  fi

  clear_alert "dns"
}

check_cri() {
  local started_at finished_at latency_seconds error_count

  if [ "$K3S_ENABLED" != 1 ]; then
    clear_alert "cri-health"
    return
  fi

  started_at="$(date +%s)"
  if ! timeout 15 k3s crictl info >/dev/null 2>&1; then
    set_alert "cri-health" "k3s crictl info failed or exceeded 15 seconds"
    return
  fi
  finished_at="$(date +%s)"
  latency_seconds=$((finished_at - started_at))

  error_count="$(journalctl --unit k3s --since '5 minutes ago' --no-pager --quiet 2>/dev/null |
    grep -Eci 'DeadlineExceeded|deadline exceeded|FailedPrecondition|failed precondition|reserved (container )?name|failed to (create|stop|remove).*(sandbox|container)|cgroup.*(busy|failed)' || true)"

  if [ "$latency_seconds" -ge "$CRI_LATENCY_THRESHOLD_SECONDS" ] || [ "$error_count" -ge "$CRI_ERROR_THRESHOLD" ]; then
    set_alert "cri-health" "CRI latency was ${latency_seconds}s with ${error_count} lifecycle errors in the last five minutes"
  else
    clear_alert "cri-health"
  fi
}

prune_orchestration_evidence() {
  local evidence_root="$STATE_DIR/evidence"
  local evidence_name evidence_path retained=0

  [ -d "$evidence_root" ] || return
  while IFS= read -r evidence_name; do
    [[ $evidence_name =~ ^[0-9]{8}T[0-9]{6}Z$ ]] || continue
    retained=$((retained + 1))
    if [ "$retained" -le "$ORCHESTRATION_EVIDENCE_RETENTION" ]; then
      continue
    fi

    evidence_path="$evidence_root/$evidence_name"
    [ -d "$evidence_path" ] || continue
    find "$evidence_path" -depth -delete
  done < <(
    for evidence_path in "$evidence_root"/*; do
      [ -d "$evidence_path" ] || continue
      basename "$evidence_path"
    done | sort -r
  )
}

capture_orchestration_evidence() {
  local evidence_dir evidence_root timestamp

  timestamp="$(date --utc +%Y%m%dT%H%M%SZ)"
  evidence_root="$STATE_DIR/evidence"
  evidence_dir="$evidence_root/$timestamp"
  install -d --mode 0700 "$evidence_root" "$evidence_dir"

  cat /proc/pressure/io >"$evidence_dir/io-pressure.txt"
  cat /proc/diskstats >"$evidence_dir/diskstats.txt"
  printf '%s\n' "$ORCHESTRATION_DISK_SUMMARY" >"$evidence_dir/worktree-disk.txt"
  ps -eo state,pid,ppid,uid,unit,cgroup,wchan:32,comm,args >"$evidence_dir/processes.txt"
  pidstat -d -p ALL 1 1 >"$evidence_dir/process-io.txt" 2>&1 || true
  systemd-cgtop --batch --iterations=1 --depth=6 --order=io >"$evidence_dir/cgroup-io.txt" 2>&1 || true
  journalctl --unit k3s --since '10 minutes ago' --no-pager --quiet >"$evidence_dir/k3s-journal.txt" 2>&1 || true

  prune_orchestration_evidence
  printf '%s\n' "$evidence_dir"
}

orchestration_control() {
  local action="$1"
  local orchestration_uid

  orchestration_uid="$(id --user "$ORCHESTRATION_USER")"
  runuser --user "$ORCHESTRATION_USER" -- env \
    XDG_RUNTIME_DIR="/run/user/$orchestration_uid" \
    systemctl --user "$action" "$ORCHESTRATION_SLICE"
}

orchestration_cgroup_dir() {
  local orchestration_uid

  orchestration_uid="$(id --user "$ORCHESTRATION_USER")"
  printf '/sys/fs/cgroup/user.slice/user-%s.slice/user@%s.service/%s\n' \
    "$orchestration_uid" "$orchestration_uid" "$ORCHESTRATION_SLICE"
}

# Read the physical disk backing the worktrees. Containerd has its own disk;
# host PSI and CRI health cannot establish congestion on this one.
orchestration_disk_path() {
  local device disk
  device="$(findmnt --noheadings --output MAJ:MIN --target / | tr -d '[:space:]')" || return 1
  [[ $device =~ ^[0-9]+:[0-9]+$ ]] || return 1
  disk="$(readlink -f "/sys/dev/block/$device")" || return 1
  if [ -f "$disk/partition" ]; then
    disk="$(dirname "$disk")"
  fi
  # A stacked device needs attribution to its underlying disks, not a guess.
  [ -f "$disk/stat" ] && [ ! -d "$disk/dm" ] && [ ! -d "$disk/md" ] || return 1
  printf '%s\n' "$disk"
}

read_orchestration_disk_stat() {
  awk '
    NF < 17 { exit 1 }
    { for (i = 1; i <= 17; i++) if ($i !~ /^[0-9]+$/) exit 1 }
    { print $1, $4, $5, $8, $12, $15, $16, $17, $9, $3, $7; found = 1 }
    END { if (!found) exit 1 }
  ' "$1/stat"
}

read_orchestration_slice_io_bytes() {
  local device="$1" cgroup_dir
  cgroup_dir="$(orchestration_cgroup_dir)" || return 1
  # io.stat omits a device the slice has never touched.
  if [ ! -r "$cgroup_dir/io.stat" ]; then
    printf '0\n'
    return
  fi
  awk -v device="$device" '
    $1 == device { for (i = 2; i <= NF; i++) if ($i ~ /^[rw]bytes=[0-9]+$/) { sub(/^[rw]bytes=/, "", $i); total += $i } }
    END { print total + 0 }
  ' "$cgroup_dir/io.stat"
}

check_orchestration_disk() {
  local disk device before after result slice_before="" slice_after=""
  ORCHESTRATION_DISK_KNOWN=0
  ORCHESTRATION_DISK_UNHEALTHY=0
  ORCHESTRATION_IO_ATTRIBUTED=0
  ORCHESTRATION_DISK_SUMMARY="measurement unavailable"
  if ! disk="$(orchestration_disk_path)" ||
    ! before="$(read_orchestration_disk_stat "$disk")"; then
    set_alert "orchestration-disk-read" "unable to read the worktree disk; automatic freeze and thaw withheld"
    return
  fi
  # Slice PSI and D-state also rise for processes that are only waiting behind
  # another cgroup's I/O. Its byte share of this disk shows whether it is a cause.
  if read -r device 2>/dev/null <"$disk/dev" && [[ $device =~ ^[0-9]+:[0-9]+$ ]]; then
    slice_before="$(read_orchestration_slice_io_bytes "$device")" || slice_before=""
  fi
  sleep 2
  if [ -n "$slice_before" ]; then
    slice_after="$(read_orchestration_slice_io_bytes "$device")" || slice_after=""
  fi
  if ! after="$(read_orchestration_disk_stat "$disk")" ||
    ! result="$(awk -v before="$before" -v after="$after" -v limit="$ORCHESTRATION_DISK_LATENCY_THRESHOLD_MS" \
      -v slice_before="$slice_before" -v slice_after="$slice_after" -v share_limit="$ORCHESTRATION_IO_SHARE_THRESHOLD" '
      BEGIN {
        split(before, a); split(after, b)
        for (i = 1; i <= 8; i++) if (b[i] < a[i]) exit 1
        reads = b[1] - a[1]; writes = b[3] - a[3]
        read_ms = reads ? (b[2] - a[2]) / reads : 0
        write_ms = writes ? (b[4] - a[4]) / writes : 0
        discards = b[5] - a[5]; flushes = b[7] - a[7]
        discard_ms = discards ? (b[6] - a[6]) / discards : 0
        flush_ms = flushes ? (b[8] - a[8]) / flushes : 0
        stuck = !reads && !writes && !discards && !flushes && a[9] > 0 && b[9] > 0
        disk_bytes = (b[10] - a[10] + b[11] - a[11]) * 512
        share = "unknown"; attributed = 0
        if (slice_before != "" && slice_after != "" && slice_after + 0 >= slice_before + 0 && b[10] >= a[10] && b[11] >= a[11]) {
          share = disk_bytes ? 100 * (slice_after - slice_before) / disk_bytes : 0
          if (share > 100) share = 100
          attributed = share >= share_limit
          share = sprintf("%d%%", share)
        }
        printf "%d %d read_await=%.2fms write_await=%.2fms discard_await=%.2fms flush_await=%.2fms outstanding=%d slice_io_share=%s", \
          (read_ms >= limit || write_ms >= limit || discard_ms >= limit || flush_ms >= limit || stuck), attributed, \
          read_ms, write_ms, discard_ms, flush_ms, b[9], share
      }
    ')"; then
    set_alert "orchestration-disk-read" "worktree disk counters unavailable or reset; automatic freeze and thaw withheld"
    return
  fi
  ORCHESTRATION_DISK_KNOWN=1
  read -r ORCHESTRATION_DISK_UNHEALTHY ORCHESTRATION_IO_ATTRIBUTED result <<<"$result"
  ORCHESTRATION_DISK_SUMMARY="$(basename "$disk") $result"
  clear_alert "orchestration-disk-read"
}

# Cgroup PSI can include waiting for its own I/O limits. Combine it with
# measured worktree-disk latency before treating the slice as a freeze candidate.
check_orchestration_pressure() {
  local cgroup_dir some_avg10=0 some_avg300=0 d_state_count=0

  cgroup_dir="$(orchestration_cgroup_dir)"
  if [ -r "$cgroup_dir/io.pressure" ]; then
    # shellcheck disable=SC2016
    some_avg300="$(awk '$1 == "some" { for (i = 1; i <= NF; i++) if ($i ~ /^avg300=/) { sub(/^avg300=/, "", $i); print $i } }' "$cgroup_dir/io.pressure")"
  fi
  if [ -r "$cgroup_dir/io.pressure" ]; then
    # shellcheck disable=SC2016
    some_avg10="$(awk '$1 == "some" { for (i = 1; i <= NF; i++) if ($i ~ /^avg10=/) { sub(/^avg10=/, "", $i); print $i } }' "$cgroup_dir/io.pressure")"
  fi
  d_state_count="$(ps --no-headers -eo stat=,cgroup= | awk -v slice="/$ORCHESTRATION_SLICE/" '$1 ~ /^D/ && index($2, slice) { count++ } END { print count + 0 }')"

  ORCHESTRATION_IO_SOME_AVG10="${some_avg10:-0}"
  ORCHESTRATION_IO_SOME_AVG300="${some_avg300:-0}"
  ORCHESTRATION_D_STATE_COUNT="$d_state_count"
  if awk -v current="$ORCHESTRATION_IO_SOME_AVG10" -v sustained="$ORCHESTRATION_IO_SOME_AVG300" -v some_limit="$ORCHESTRATION_IO_SOME_AVG300_THRESHOLD" 'BEGIN { exit !(current >= some_limit && sustained >= some_limit) }' ||
    [ "$d_state_count" -ge "$ORCHESTRATION_D_STATE_THRESHOLD" ]; then
    ORCHESTRATION_IMPLICATED=1
  else
    ORCHESTRATION_IMPLICATED=0
  fi
}

orchestration_pressure_summary() {
  printf 'slice io some avg10=%s avg300=%s, slice D-state=%s; worktree disk %s' "$ORCHESTRATION_IO_SOME_AVG10" "$ORCHESTRATION_IO_SOME_AVG300" "$ORCHESTRATION_D_STATE_COUNT" "$ORCHESTRATION_DISK_SUMMARY"
}

record_orchestration_freeze() {
  local freeze_log="$STATE_DIR/orchestration.freezes"
  local now cutoff count

  now="$(date +%s)"
  cutoff=$((now - ORCHESTRATION_FLAP_WINDOW_SECONDS))
  {
    if [ -r "$freeze_log" ]; then
      awk -v cutoff="$cutoff" '$1 >= cutoff' "$freeze_log"
    fi
    printf '%s\n' "$now"
  } >"$freeze_log.next"
  mv -f "$freeze_log.next" "$freeze_log"
  count="$(wc -l <"$freeze_log" | tr -d '[:space:]')"
  if [ "$count" -ge "$ORCHESTRATION_FLAP_THRESHOLD" ]; then
    set_alert "orchestration-circuit-breaker-flapping" "froze $ORCHESTRATION_SLICE $count times in the last $((ORCHESTRATION_FLAP_WINDOW_SECONDS / 60)) minutes; the slice re-trips after every thaw, so inspect its top writers in the evidence captures instead of waiting for auto-thaw"
  fi
}

clear_orchestration_flapping() {
  local freeze_log="$STATE_DIR/orchestration.freezes"
  local cutoff count=0

  cutoff=$(($(date +%s) - ORCHESTRATION_FLAP_WINDOW_SECONDS))
  if [ -r "$freeze_log" ]; then
    count="$(awk -v cutoff="$cutoff" '$1 >= cutoff { count++ } END { print count + 0 }' "$freeze_log")"
  fi
  if [ "$count" -lt "$ORCHESTRATION_FLAP_THRESHOLD" ]; then
    clear_alert "orchestration-circuit-breaker-flapping"
  fi
}

manage_orchestration_circuit_breaker() {
  local capture_file="$STATE_DIR/orchestration.capture"
  local frozen_file="$STATE_DIR/orchestration.frozen"
  local recovery_file="$STATE_DIR/orchestration.recovery-samples"
  local freeze_failure_alert="orchestration-freeze-failed"
  local state_failure_alert="orchestration-state-persist-failed"
  local thaw_failure_alert="orchestration-thaw-failed"
  local evidence_dir recovery_samples=0 newly_frozen=0

  if [ "$ORCHESTRATION_DISK_KNOWN" -eq 1 ] && [ "$ORCHESTRATION_DISK_UNHEALTHY" -eq 1 ] && { { [ "$IO_PRESSURE_UNHEALTHY" -eq 1 ] && [ "$IO_PRESSURE_CURRENT_UNHEALTHY" -eq 1 ]; } || [ "$D_STATE_UNHEALTHY" -eq 1 ]; } && [ "$ORCHESTRATION_IMPLICATED" -eq 1 ] && [ "$ORCHESTRATION_IO_ATTRIBUTED" -eq 1 ]; then
    printf '0\n' >"$recovery_file"
    if [ ! -s "$capture_file" ]; then
      evidence_dir="$(capture_orchestration_evidence)"
      printf '%s\n' "$evidence_dir" >"$capture_file"
    else
      read -r evidence_dir <"$capture_file"
    fi

    [ -e "$frozen_file" ] || newly_frozen=1
    if ! : >"$frozen_file"; then
      clear_alert "orchestration-circuit-breaker"
      set_alert "$state_failure_alert" "failed to persist frozen state for $ORCHESTRATION_SLICE; evidence: $evidence_dir"
    elif orchestration_control freeze; then
      clear_alert "$state_failure_alert"
      clear_alert "$freeze_failure_alert"
      clear_alert "$thaw_failure_alert"
      set_alert "orchestration-circuit-breaker" "froze $ORCHESTRATION_SLICE after sustained host I/O pressure ($(orchestration_pressure_summary)); evidence: $evidence_dir"
      if [ "$newly_frozen" -eq 1 ]; then
        record_orchestration_freeze
      fi
    else
      rm -f "$frozen_file"
      clear_alert "orchestration-circuit-breaker"
      set_alert "$freeze_failure_alert" "failed to freeze $ORCHESTRATION_SLICE after sustained host I/O pressure; evidence: $evidence_dir"
    fi
    return
  fi

  if [ ! -e "$frozen_file" ]; then
    rm -f "$capture_file" "$recovery_file"
    clear_alert "orchestration-circuit-breaker"
    clear_alert "$state_failure_alert"
    clear_alert "$freeze_failure_alert"
    clear_alert "$thaw_failure_alert"
    clear_orchestration_flapping
    return
  fi

  # Recovery belongs to the worktree disk. A fault on the separate container
  # disk remains an alert, but cannot indefinitely suspend unrelated agents.
  # A frozen slice issues no I/O, so congestion that persists without its share
  # belongs to another writer and the freeze only stalls agents.
  if [ "$ORCHESTRATION_DISK_KNOWN" -ne 1 ] || { [ "$ORCHESTRATION_DISK_UNHEALTHY" -eq 1 ] && [ "$ORCHESTRATION_IO_ATTRIBUTED" -eq 1 ]; }; then
    printf '0\n' >"$recovery_file"
    return
  fi

  if [ -r "$recovery_file" ]; then
    read -r recovery_samples <"$recovery_file" || recovery_samples=0
  fi
  recovery_samples=$((recovery_samples + 1))
  printf '%s\n' "$recovery_samples" >"$recovery_file"
  if [ "$recovery_samples" -lt "$ORCHESTRATION_RECOVERY_SAMPLES" ]; then
    return
  fi

  if orchestration_control thaw; then
    rm -f "$capture_file" "$frozen_file" "$recovery_file"
    clear_alert "orchestration-circuit-breaker"
    clear_alert "$state_failure_alert"
    clear_alert "$freeze_failure_alert"
    clear_alert "$thaw_failure_alert"
  else
    set_alert "$thaw_failure_alert" "failed to thaw $ORCHESTRATION_SLICE after $recovery_samples healthy samples"
  fi
}

check_disk_wear_device() {
  local disk="$1"
  local name output remaining status=0

  name="$(basename "$disk")"
  # SMART health warnings are exit-status bits, not necessarily read failures.
  # Capture the status separately so a worn disk cannot abort host recovery.
  output="$(timeout --kill-after=2 10 smartctl -A "$disk" 2>/dev/null)" || status=$?
  if [ $((status & 7)) -ne 0 ]; then
    set_alert "disk-wear-read-$name" "unable to read SMART attributes for $name (status $status); previous wear warning retained"
    return
  fi

  # Samsung reports remaining endurance as the normalized VALUE, not RAW_VALUE.
  remaining="$(printf '%s\n' "$output" | awk '$2 == "Wear_Leveling_Count" { print $4; exit }')"
  if [[ ! $remaining =~ ^[0-9]{1,3}$ ]] || [ "$((10#${remaining:-0}))" -gt 100 ]; then
    set_alert "disk-wear-read-$name" "no valid remaining-endurance attribute for $name; previous wear warning retained"
    return
  fi
  remaining=$((10#$remaining))
  clear_alert "disk-wear-read-$name"
  if [ "$remaining" -le "$DISK_WEAR_WARNING_PERCENT" ]; then
    set_alert "disk-wear-$name" "$name has ${remaining}% of its rated write endurance left; schedule a replacement before moving write-heavy state onto it"
  else
    clear_alert "disk-wear-$name"
  fi
}

check_disk_wear() {
  local stamp="$STATE_DIR/disk-wear.checked"
  local now last=0 disk

  now="$(date +%s)"
  if [ -r "$stamp" ]; then
    read -r last <"$stamp" || last=0
  fi
  if [ $((now - last)) -lt "$DISK_WEAR_CHECK_INTERVAL_SECONDS" ]; then
    return
  fi
  printf '%s\n' "$now" >"$stamp"

  for disk in /dev/sd[a-z]; do
    [ -b "$disk" ] || continue
    check_disk_wear_device "$disk"
  done
}

main() {
  install -d --mode 0755 "$STATE_DIR"
  check_io_pressure
  check_d_state
  check_orchestration_pressure
  check_orchestration_disk
  manage_orchestration_circuit_breaker
  check_node_filesystem
  check_image_filesystem
  check_atuin_storage
  check_cri
  check_dns
  check_disk_wear
}

if [[ ${BASH_SOURCE[0]} == "$0" ]]; then
  main "$@"
fi
