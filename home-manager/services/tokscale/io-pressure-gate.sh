#!/usr/bin/env bash
# ExecCondition of tokscale.service: hold a scan back while the disk is stalled.
# Exit 1 makes systemd skip the run without failing the unit.
set -euo pipefail

stamp="$1"
pressure_file="${2:-/proc/pressure/io}"
stall_percent=15
# tests/eval.nix adds this wait to the step limits the unit must outlive.
wait_limit=1800
poll_interval=60
# With six-hour slots this skips at most two in a row, so usage is submitted
# before opencode-history-archive prunes its source after 24 idle hours.
max_submit_age=43200

avg60=""
read_pressure() {
  local kind field rest
  avg60=""
  while read -r kind _ field rest; do
    if [ "$kind" = full ] && [[ $field =~ ^avg60=([0-9]+[.][0-9]+)$ ]]; then
      avg60="${BASH_REMATCH[1]}"
    fi
  done <"$pressure_file"
  [ -n "$avg60" ]
}

for ((waited = 0; ; waited += poll_interval)); do
  if ! read_pressure 2>/dev/null; then
    echo "cannot read full avg60 from ${pressure_file}; running without the I/O pressure check"
    exit 0
  fi
  if [ "${avg60%.*}" -lt "$stall_percent" ]; then
    exit 0
  fi
  if [ "$waited" -ge "$wait_limit" ]; then
    break
  fi
  if [ "$waited" -eq 0 ]; then
    echo "I/O full avg60=${avg60}% is at or above ${stall_percent}%; waiting up to ${wait_limit}s"
  fi
  sleep "$poll_interval"
done

if ! last_submit="$(stat -c %Y "$stamp" 2>/dev/null)"; then
  echo "I/O full avg60=${avg60}%, but no submit is recorded; running anyway"
  exit 0
fi
age=$(($(date +%s) - last_submit))
if [ "$age" -ge "$max_submit_age" ]; then
  echo "I/O full avg60=${avg60}%, but the last submit was ${age}s ago; running anyway"
  exit 0
fi
echo "I/O full avg60=${avg60}% after ${waited}s; skipping this run, last submit was ${age}s ago"
exit 1
