#!/usr/bin/env bash
# shellcheck disable=SC2016,SC2329

Describe 'named-hosts/matic/power-recorder.sh'
SCRIPT="$PWD/named-hosts/matic/power-recorder.sh"

setup() {
  TEST_ROOT="$(mktemp -d)"
  mkdir -p "$TEST_ROOT/bin" "$TEST_ROOT/log" "$TEST_ROOT/proc/pressure" \
    "$TEST_ROOT/sys/class/hwmon/hwmon0" "$TEST_ROOT/sys/class/power_supply/ACAD" \
    "$TEST_ROOT/sys/class/power_supply/BAT1"
  echo k10temp >"$TEST_ROOT/sys/class/hwmon/hwmon0/name"
  echo 96375 >"$TEST_ROOT/sys/class/hwmon/hwmon0/temp1_input"
  echo Tctl >"$TEST_ROOT/sys/class/hwmon/hwmon0/temp1_label"
  echo 1 >"$TEST_ROOT/sys/class/power_supply/ACAD/online"
  echo 97 >"$TEST_ROOT/sys/class/power_supply/BAT1/capacity"
  echo Discharging >"$TEST_ROOT/sys/class/power_supply/BAT1/status"
  echo 1000000 >"$TEST_ROOT/sys/class/power_supply/BAT1/current_now"
  echo 16000000 >"$TEST_ROOT/sys/class/power_supply/BAT1/voltage_now"
  echo '45.10 41.00 39.00 3/900 1234' >"$TEST_ROOT/proc/loadavg"
  echo 'MemAvailable:    2097152 kB' >"$TEST_ROOT/proc/meminfo"
  echo 'full avg10=28.40 avg60=0.00 avg300=0.00 total=1' >"$TEST_ROOT/proc/pressure/io"
  printf '#!/bin/sh\necho "$*" >>"%s/logger"\n' "$TEST_ROOT" >"$TEST_ROOT/bin/logger"
  printf '#!/bin/sh\necho "unsafe_shutdowns : 7"\n' >"$TEST_ROOT/bin/nvme"
  printf '#!/bin/sh\nexit 0\n' >"$TEST_ROOT/bin/journalctl"
  printf '#!/bin/sh\necho "${SYSTEM_STATE:-running}"\nexit 1\n' >"$TEST_ROOT/bin/systemctl"
  chmod +x "$TEST_ROOT"/bin/*
  export PATH="$TEST_ROOT/bin:$PATH"
  export POWER_RECORDER_DIR="$TEST_ROOT/log" POWER_RECORDER_SYS="$TEST_ROOT/sys" \
    POWER_RECORDER_PROC="$TEST_ROOT/proc" POWER_RECORDER_INTERVAL=30
}
cleanup() { rm -rf "$TEST_ROOT"; }
BeforeEach 'setup'
AfterEach 'cleanup'

samples() { cat "$TEST_ROOT"/log/samples-*.log; }
record_until_stopped() {
  bash "$SCRIPT" run &
  local pid=$!
  for _ in $(seq 50); do
    [ -s "$TEST_ROOT/log/samples-$(date +%F).log" ] && break
    sleep 0.1
  done
  sleep 0.3
  kill -TERM "$pid"
  wait "$pid"
}

It 'records heat, load, stalls, and battery drain while plugged in'
When call record_until_stopped
The status should be success
The result of function samples should include 'load=45.10 mem_available=2048M io_stall=28.40%'
The result of function samples should include 'ACAD.online=1 BAT1=97%,Discharging,16.0W'
The result of function samples should include 'k10temp.Tctl=96C'
The result of function samples should not include 'clean-stop'
End

It 'marks a stop as clean only while the system is shutting down'
export SYSTEM_STATE=stopping
When call record_until_stopped
The status should be success
The result of function samples should include 'event=clean-stop'
End

# Holds the disk up for three seconds on the second sample.
slow_disk() {
  printf '#!/bin/sh\necho x >>"%s/syncs"\n[ "$(wc -l <"%s/syncs")" -ne 2 ] || sleep 3\n' \
    "$TEST_ROOT" "$TEST_ROOT" >"$TEST_ROOT/bin/sync"
  chmod +x "$TEST_ROOT/bin/sync"
  export POWER_RECORDER_INTERVAL=1 POWER_RECORDER_STALL_SECONDS=2
}
record_for_six_seconds() { timeout 6 bash "$SCRIPT" run || true; }

It 'marks a sample that the disk held up as a stall'
slow_disk
When call record_for_six_seconds
The status should be success
The result of function samples should include 'event=stall seconds='
End

It 'does not mistake time asleep for a stall'
slow_disk
echo '2026-01-01T00:00:00+00:00 event=sleep' >"$TEST_ROOT/log/samples-2026-01-01.log"
When call record_for_six_seconds
The status should be success
The result of function samples should not include 'event=stall'
End

It 'reports an abrupt stop with its last sample and alerts'
echo '2026-01-01T00:00:00+00:00 load=45.10 k10temp.Tctl=100C' >"$TEST_ROOT/log/samples-2026-01-01.log"
When run bash "$SCRIPT" report
The status should be success
The contents of file "$TEST_ROOT/log/stops.log" should include 'previous stop ABRUPT while running'
The contents of file "$TEST_ROOT/log/stops.log" should include 'last sample: 2026-01-01T00:00:00+00:00 load=45.10 k10temp.Tctl=100C'
The contents of file "$TEST_ROOT/log/stops.log" should include 'unsafe_shutdowns : 7'
The contents of file "$TEST_ROOT/logger" should include 'daemon.crit'
End

It 'uses the newest day and survives a torn final write'
echo 'old event=clean-stop' >"$TEST_ROOT/log/samples-2026-01-01.log"
printf 'new event=sleep\n\0\0\0\0' >"$TEST_ROOT/log/samples-2026-01-02.log"
When run bash "$SCRIPT" report
The status should be success
The contents of file "$TEST_ROOT/log/stops.log" should include 'previous stop ABRUPT while asleep'
End

It 'stays quiet after a clean stop and on the first boot'
echo 'x event=clean-stop' >"$TEST_ROOT/log/samples-2026-01-01.log"
When run bash "$SCRIPT" report
The status should be success
The contents of file "$TEST_ROOT/log/stops.log" should include 'previous stop clean'
The path "$TEST_ROOT/logger" should not be exist
End

It 'reports an unknown previous stop when nothing was recorded'
When run bash "$SCRIPT" report
The status should be success
The contents of file "$TEST_ROOT/log/stops.log" should include 'unknown (no earlier samples)'
End

It 'rejects an unknown command'
When run bash "$SCRIPT" nonsense
The status should eq 2
The stderr should include 'usage: power-recorder'
End
End
