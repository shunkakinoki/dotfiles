#!/usr/bin/env bash
# Keep a synced record of heat, load, and power so an abrupt stop, which leaves
# nothing in the journal, can still be explained on the next boot.
#   run          append one sample per interval until stopped
#                and mark any sample the disk held up as a stall
#                and save the captures stall-sampler left in RAM
#   event NAME   append a marker, such as "sleep"
#   report       describe how the previous boot ended in stops.log
set -euo pipefail

DIR="${POWER_RECORDER_DIR:-/var/log/power-recorder}"
INTERVAL="${POWER_RECORDER_INTERVAL:-10}"
KEEP_DAYS="${POWER_RECORDER_KEEP_DAYS:-30}"
KEEP_STALLS="${POWER_RECORDER_KEEP_STALLS:-100}"
RUN_DIR="${POWER_RECORDER_RUN_DIR:-/run/power-recorder}"
SYS="${POWER_RECORDER_SYS:-/sys}"
PROC="${POWER_RECORDER_PROC:-/proc}"
NVME_DEVICE="${POWER_RECORDER_NVME:-/dev/nvme0}"
STALL_SECONDS="${POWER_RECORDER_STALL_SECONDS:-60}"

append() {
  local file
  file="$DIR/samples-$(date +%F).log"
  printf '%s %s\n' "$(date -Is)" "$*" >>"$file"
  # A power cut loses everything still in the page cache.
  sync "$file"
}

read_value() { cat "$1" 2>/dev/null || true; }

temperatures() {
  local input chip label value
  for input in "$SYS"/class/hwmon/hwmon*/temp*_input; do
    [ -e "$input" ] || continue
    value="$(read_value "$input")"
    [ -n "$value" ] || continue
    chip="$(read_value "${input%/*}/name")"
    label="$(read_value "${input%_input}_label")"
    [ -n "$label" ] || label="$(basename "${input%_input}")"
    printf ' %s.%s=%sC' "${chip:-hwmon}" "${label// /_}" "$((value / 1000))"
  done
}

power() {
  local supply name draw
  for supply in "$SYS"/class/power_supply/*; do
    [ -e "$supply" ] || continue
    name="$(basename "$supply")"
    if [ -e "$supply/online" ]; then
      printf ' %s.online=%s' "$name" "$(read_value "$supply/online")"
    elif [ -e "$supply/capacity" ]; then
      # Discharging while plugged in means the charger cannot carry the load.
      draw="$(cat "$supply/current_now" "$supply/voltage_now" 2>/dev/null |
        awk '{ v[NR] = $1 } END { if (NR == 2) printf ",%.1fW", v[1] * v[2] / 1e12 }')"
      printf ' %s=%s%%,%s%s' "$name" "$(read_value "$supply/capacity")" \
        "$(read_value "$supply/status" | tr ' ' '-')" "$draw"
    fi
  done
}

sample() {
  local load available resource
  load="$(read_value "$PROC/loadavg")"
  available="$(awk '/^MemAvailable:/ { print int($2 / 1024) }' "$PROC/meminfo")"
  printf 'load=%s mem_available=%sM' "${load%% *}" "$available"
  for resource in io memory; do
    awk -v r="$resource" '$1 == "full" { sub("avg10=", "", $2); printf " %s_stall=%s%%", r, $2 }' \
      "$PROC/pressure/$resource" 2>/dev/null || true
  done
  power
  temperatures
}

last_line() {
  local file newest=""
  for file in "$DIR"/samples-*.log; do
    [ -s "$file" ] && newest="$file"
  done
  # A torn final write can leave NUL bytes behind.
  [ -z "$newest" ] || tr -d '\0' <"$newest" | grep -a . | tail -n 1
}

# At most one sample fits between the sleep marker and the suspend itself.
slept() {
  tail -q -n 3 "$DIR"/samples-*.log | tail -n 3 | grep -aq 'event=sleep'
}

# Captures hold kernel addresses and stay readable by root only, so their
# conclusion goes in the samples: the most requests seen at once with the SSD
# (in_flight) and in each kernel list, the least free memory, where the kernel's
# disk threads waited most often, innermost function first, and how long after
# the last nudge to the queue the disk recovered.
summarize_stall() {
  awk '
    function finish(place) {
      for (place in now) if (now[place] > most[place]) most[place] = now[place]
      delete now
    }
    /^== / { finish(); samples++; sub(/^t=[+]/, "", $4); seconds = $4 + 0 }
    / no_progress=/ {
      sub(/^no_progress=/, "", $2)
      if ($2 + 0 > idle[$1]) idle[$1] = $2 + 0
    }
    /^[^ ]+: seen=/ {
      n = split($1, part, "/")
      place = part[n]
      sub(/:$/, "", place)
      if (place == "busy") place = /[.]state=in_flight/ ? "in_flight" : "busy_other"
      else if (place ~ /_rq_list$/) place = "rq_list"
      now[place]++
    }
    /^MemFree:/ { if (free == "" || $2 < free) free = $2 }
    /^pressure\// { resource = $1 }
    /^full avg10=/ && resource == "pressure/memory:" {
      sub(/^avg10=/, "", $2)
      if ($2 + 0 > pressure) pressure = $2 + 0
    }
    /^thread .* state=/ {
      kind = $2
      if (match(kind, /kcryptd(_io)?|kblockd|kdmflush/)) kind = substr(kind, RSTART, RLENGTH)
      else if (kind ~ /^kworker/) kind = "highpri"
      else sub(/[\/:].*/, "", kind)
      n = split(substr($4, 6), part, "<")
      wait = part[1]
      for (i = 2; i <= n && i <= 4; i++) wait = wait "<" part[i]
      wait = substr($3, 7) ":" wait
      if (++waits[kind, wait] > often[kind]) {
        often[kind] = waits[kind, wait]
        usual[kind] = wait
      }
    }
    /^queue: / {
      nudges++
      nudge = $2
      nudged = seconds
      if ($0 !~ / sent$/) nudge = nudge "(failed)"
    }
    /^[^ ]+: shown=/ { truncated = " truncated" }
    /timed out on the queue lock/ { locked = " queue_locked" }
    END {
      finish()
      printf "event=stall-capture seconds=%.0f samples=%d", seconds, samples
      n = split("in_flight busy_other requeue_list dispatch rq_list", order, " ")
      for (i = 1; i <= n; i++) printf " %s=%d", order[i], most[order[i]]
      for (d in idle) { name = d; sub(/:$/, "", name); printf " %s.no_progress=%.0fs", name, idle[d] }
      if (free != "") printf " mem_free=%dM mem_stall=%.0f%%", free / 1024, pressure
      for (kind in usual) printf " %s=%s*%d", kind, usual[kind], often[kind]
      if (nudges) printf " nudges=%d last_nudge=%s,%.0fs_before_recovery", nudges, nudge, seconds - nudged
      print truncated locked
    }' "$1"
}

# stall-sampler finishes a capture only after the disk has recovered. A failed
# copy stays in RAM for the next pass, and must not end the recorder.
save_stalls() {
  local capture
  for capture in "$RUN_DIR"/stall-*.log; do
    [ -e "$capture" ] || continue
    if cp -f "$capture" "$DIR/.stall.tmp" && sync "$DIR/.stall.tmp" &&
      mv -f "$DIR/.stall.tmp" "$DIR/$(basename "$capture")" && sync "$DIR"; then
      rm -f "$capture"
      append "$(summarize_stall "$DIR/$(basename "$capture")") file=$(basename "$capture")"
    fi
  done
}

# Names sort by time. The count limit bounds disk use if stalls are frequent.
prune_stalls() {
  local oldest saved
  oldest="$DIR/stall-$(date -u -d "-$KEEP_DAYS days" +%Y%m%dT%H%M%SZ).log"
  saved=("$DIR"/stall-*.log)
  while [ -e "${saved[0]:-}" ] &&
    { [ "${#saved[@]}" -gt "$KEEP_STALLS" ] || [[ $oldest > ${saved[0]} ]]; }; do
    rm -f "${saved[0]}"
    saved=("${saved[@]:1}")
  done
}

run() {
  # Restarting this unit is not a shutdown, so only mark one systemd is running.
  trap '[ "$(systemctl is-system-running 2>/dev/null || true)" != stopping ] || append "event=clean-stop"; exit 0' TERM INT
  local begun now second
  begun="$(date +%s)"
  while true; do
    append "$(sample)"
    now="$(date +%s)"
    # Sampling hangs with everything else when the disk stops answering, and a
    # machine in that state looks switched off. Time asleep is not a stall.
    if [ "$((now - begun))" -ge "$((INTERVAL + STALL_SECONDS))" ] && ! slept; then
      append "event=stall seconds=$((now - begun))"
    fi
    begun="$now"
    find "$DIR" -name 'samples-*.log' -mtime "+$KEEP_DAYS" -delete
    prune_stalls || true
    # A reset can follow a stall within seconds, so do not leave a capture in
    # RAM until the next sample.
    for ((second = 0; second < INTERVAL; second++)); do
      save_stalls || true
      # An interruptible wait lets the trap run before systemd's stop timeout.
      sleep 1 &
      wait $! || true
    done
  done
}

report() {
  local last verdict reason
  last="$(last_line || true)"
  case "$last" in
  "") verdict="unknown (no earlier samples)" ;;
  *event=clean-stop*) verdict="clean" ;;
  *event=sleep*) verdict="ABRUPT while asleep" ;;
  *) verdict="ABRUPT while running" ;;
  esac
  reason="$(journalctl -k -b --no-pager -o cat 2>/dev/null | grep -im1 'previous system reset reason' || true)"

  {
    printf '== boot %s: previous stop %s\n' "$(date -Is)" "$verdict"
    printf 'last sample: %s\n' "${last:-none}"
    printf 'reset reason: %s\n' "${reason:-not reported by the kernel}"
    printf 'crash dumps: %s\n' "$(find "$SYS/fs/pstore" /var/lib/systemd/pstore -type f 2>/dev/null | wc -l)"
    nvme smart-log "$NVME_DEVICE" 2>/dev/null |
      grep -iE 'temp|critical|media_errors|power_cycles|unsafe' || true
  } >>"$DIR/stops.log"
  sync "$DIR/stops.log"

  case "$verdict" in
  ABRUPT*) logger -p daemon.crit -t power-recorder "previous stop: $verdict; last sample: $last; see $DIR/stops.log" ;;
  esac
}

mkdir -p "$DIR"
case "${1:-}" in
run) run ;;
event) append "event=${2:?event name required}" ;;
report) report ;;
*)
  echo "usage: power-recorder run|event NAME|report" >&2
  exit 2
  ;;
esac
