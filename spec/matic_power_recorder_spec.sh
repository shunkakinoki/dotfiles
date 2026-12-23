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
  printf 'MemFree:          524288 kB\nMemAvailable:    2097152 kB\n' >"$TEST_ROOT/proc/meminfo"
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

It 'drops saved stall captures past the age and count limits'
touch "$TEST_ROOT/log/stall-20200101T000000Z.log" "$TEST_ROOT/log/stall-29990101T000000Z.log" \
  "$TEST_ROOT/log/stall-29990102T000000Z.log"
export POWER_RECORDER_KEEP_STALLS=1
When call record_until_stopped
The status should be success
The path "$TEST_ROOT/log/stall-20200101T000000Z.log" should not be exist
The path "$TEST_ROOT/log/stall-29990101T000000Z.log" should not be exist
The path "$TEST_ROOT/log/stall-29990102T000000Z.log" should be exist
End

Describe 'stall-sampler'
no_sampler_toolchain() { [ "$(uname -s)" != Linux ] || ! command -v cc >/dev/null; }
Skip if 'the sampler needs Linux and a C compiler' no_sampler_toolchain

STAT_STUCK='100 0 800 10 200 0 1600 20 3 500 30 0 0 0 0 7 5'
STAT_MOVED='101 0 808 10 200 0 1600 20 0 500 30 0 0 0 0 8 5'
STAT_IDLE='100 0 800 10 200 0 1600 20 0 500 30 0 0 0 0 7 5'
REQUEST='{.op=FLUSH, .cmd_flags=PREFLUSH, .rq_flags=FLUSH_SEQ, .state=in_flight, .tag=5, .internal_tag=-1}'

sampler_setup() {
  [ -x "$SHELLSPEC_TMPBASE/stall-sampler" ] ||
    cc -O2 -Wall -Wextra -Werror "$PWD/named-hosts/matic/stall-sampler.c" -o "$SHELLSPEC_TMPBASE/stall-sampler"
  cp -f "$SHELLSPEC_TMPBASE/stall-sampler" "$TEST_ROOT/bin/stall-sampler"
  BLOCK="$TEST_ROOT/sys/block" DEBUG="$TEST_ROOT/sys/kernel/debug/block/nvme0n1"
  mkdir -p "$TEST_ROOT/run" "$BLOCK/nvme0n1" "$BLOCK/dm-0/slaves/nvme0n1p2" \
    "$DEBUG/hctx0/cpu0" "$TEST_ROOT/proc/77" "$TEST_ROOT/proc/88" "$TEST_ROOT/proc/99"
  crypt_thread 88 dmcrypt_write/252:0 D rq_qos_wait wbt_wait
  crypt_thread 99 kworker/u97:3+kcryptd-252:0-1 D mempool_alloc crypt_convert
  mkdir -p "$TEST_ROOT/proc/100" "$TEST_ROOT/proc/101" "$BLOCK/nvme0n1/nvme0n1p2"
  crypt_thread 100 kworker/3:1H+events_highpri R busy_work process_one_work
  crypt_thread 101 kworker/4:0H-kblockd I worker_thread kthread
  echo "$STAT_IDLE" >"$BLOCK/nvme0n1/nvme0n1p2/stat"
  echo '       0        0' >"$BLOCK/nvme0n1/nvme0n1p2/inflight"
  : >"$DEBUG/state"
  echo "$STAT_IDLE" | tee "$BLOCK/nvme0n1/stat" >"$BLOCK/dm-0/stat"
  echo '       0        0' | tee "$BLOCK/nvme0n1/inflight" >"$BLOCK/dm-0/inflight"
  echo "00000000aaaaaaaa $REQUEST" >"$DEBUG/hctx0/busy"
  echo "00000000bbbbbbbb {.op=WRITE, .state=idle, .tag=-1}" >"$DEBUG/requeue_list"
  : >"$DEBUG/hctx0/dispatch"
  : >"$DEBUG/hctx0/cpu0/default_rq_list"
  echo SCHED_RESTART >"$DEBUG/hctx0/state"
  echo 'jbd2/dm-0-8' >"$TEST_ROOT/proc/77/comm"
  journal S 10
  echo '[<0>] jbd2_journal_commit_transaction+0x1' >"$TEST_ROOT/proc/77/stack"
  export POWER_RECORDER_RUN_DIR="$TEST_ROOT/run" POWER_RECORDER_IO_STALL_MS=500 \
    POWER_RECORDER_IO_TICK_MS=100 POWER_RECORDER_INTERVAL=1
}
BeforeEach 'sampler_setup'

crypt_thread() {
  echo "$2" >"$TEST_ROOT/proc/$1/comm"
  printf 'Name:\tx\nState:\t%s (x)\n' "$3" >"$TEST_ROOT/proc/$1/status"
  printf '[<0>] %s+0x1/0x2\n' "$4" "$5" >"$TEST_ROOT/proc/$1/stack"
}
journal() {
  printf 'Name:\tjbd2/dm-0-8\nState:\t%s (x)\nvoluntary_ctxt_switches:\t%s\n' "$1" "$2" \
    >"$TEST_ROOT/proc/77/status"
}
freeze() {
  echo "$STAT_STUCK" >"$BLOCK/nvme0n1/stat"
  echo '       0        2' >"$BLOCK/nvme0n1/inflight"
  echo '       0        4' >"$BLOCK/dm-0/inflight"
}
thaw() {
  echo "$STAT_MOVED" >"$BLOCK/nvme0n1/stat"
  echo '       0        0' | tee "$BLOCK/nvme0n1/inflight" >"$BLOCK/dm-0/inflight"
}
sampler_for() {
  stall-sampler 2>/dev/null &
  SAMPLER=$!
  sleep "$1"
}
stop_sampler() {
  kill -TERM "$SAMPLER"
  wait "$SAMPLER"
}
captured() { cat "$TEST_ROOT"/run/stall-*; }
capture_count() { find "$TEST_ROOT/run" -type f | wc -l | tr -d ' '; }

# The recorder hangs in sync, as it does on the frozen disk, until thawed.
frozen_disk() {
  printf '#!/bin/sh\nwhile [ -e "%s/frozen" ]; do sleep 0.1; done\n' "$TEST_ROOT" >"$TEST_ROOT/bin/sync"
  chmod +x "$TEST_ROOT/bin/sync"
  touch "$TEST_ROOT/frozen"
  freeze
  bash "$SCRIPT" run &
  local recorder=$!
  sampler_for 2
  echo "during: samples=$(grep -c '^== ' "$TEST_ROOT"/run/stall-*.partial) saved=$(find "$TEST_ROOT/log" -name 'stall-*' | wc -l | tr -d ' ')"
  thaw
  rm -f "$TEST_ROOT/frozen"
  for _ in $(seq 60); do
    ! samples | grep -q event=stall-capture || break
    sleep 0.1
  done
  stop_sampler
  kill -TERM "$recorder"
  wait "$recorder"
  cat "$TEST_ROOT"/log/stall-*.log
  samples | grep event=stall-capture
  echo "left in RAM: $(capture_count)"
}
It 'samples through a frozen disk and saves the capture after recovery'
When call frozen_disk
The status should be success
The output should match pattern '*during: samples=[1-9][0-9] saved=0*'
The output should include 'nvme0n1: no_progress=0.5s inflight=[0        2] stat=[100 '
The output should include 'dm-0: no_progress=0.5s inflight=[0        4]'
The output should include 'full avg10=28.40'
The output should match pattern '*hctx0/busy: seen=1.[0-9]s 00000000aaaaaaaa {.op=FLUSH*'
The output should include 'requeue_list: seen=0.0s 00000000bbbbbbbb {.op=WRITE'
The output should include 'hctx0/state: SCHED_RESTART'
The output should include 'debugfs: read=5 empty=2 failed=0'
The output should include 'event=recovered'
The output should match pattern '*event=stall-capture seconds=* in_flight=1 busy_other=0 requeue_list=1 dispatch=0 rq_list=0*no_progress=*file=stall-*'
The output should include 'thread dmcrypt_write/252:0: state=D wait=rq_qos_wait<wbt_wait'
The output should match pattern '*event=stall-capture * mem_free=512M mem_stall=0% *'
The output should match pattern '*event=stall-capture * dmcrypt_write=D:rq_qos_wait<wbt_wait[*]*'
The output should match pattern '*event=stall-capture * kcryptd=D:mempool_alloc<crypt_convert[*]*'
The output should match pattern '*event=stall-capture * highpri=R:busy_work<process_one_work[*]*'
The output should include 'threads: idle=1'
The output should include 'left in RAM: 0'
End

stuck_journal() {
  journal D 10
  sampler_for 1
  stop_sampler
  captured
}
It 'captures a journal thread stuck in one wait while the disk makes progress'
When call stuck_journal
The status should be success
The output should match pattern '*jbd2/dm-0-8: blocked=0.[5-9]s*'
The output should include 'jbd2_journal_commit_transaction'
End

# Reads go on completing, so only the flush count shows the wait.
stuck_flush() {
  export POWER_RECORDER_IO_STALL_MS=200
  stall-sampler 2>/dev/null &
  SAMPLER=$!
  for i in $(seq 15); do
    echo "$((100 + i)) ${STAT_IDLE#* }" | tee "$BLOCK/nvme0n1/stat" >"$BLOCK/dm-0/stat"
    echo "$((100 + i)) ${STAT_STUCK#* }" >"$BLOCK/nvme0n1/nvme0n1p2/stat"
    sleep 0.1
  done
  stop_sampler
  captured
  echo "queue: $(cat "$DEBUG/state")"
}
It 'captures a flush that waits while reads go on, and nudges the queue'
When call stuck_flush
The status should be success
The output should match pattern '*nvme0n1: no_progress=0.0s*flushes: no_progress=0.[6-9]s completed=7*'
The output should match pattern '*queue: kick t=+0.[2-4]s sent*'
The output should include 'queue: kick'
End

It 'nudges the queue even when there is no room for a capture'
nudge_without_room() {
  touch "$TEST_ROOT"/run/stall-{1,2,3,4}.log
  freeze
  sampler_for 1.5
  stop_sampler
  cat "$DEBUG/state"
}
When call nudge_without_room
The status should be success
The output should eq kick
End

busy_disk() {
  freeze
  stall-sampler 2>/dev/null &
  SAMPLER=$!
  for i in $(seq 12); do
    echo "$((100 + i)) ${STAT_STUCK#* }" >"$BLOCK/nvme0n1/stat"
    echo "$((100 + i)) ${STAT_STUCK#* }" >"$BLOCK/dm-0/stat"
    journal D "$i"
    sleep 0.1
  done
  stop_sampler
  capture_count
}
It 'captures nothing while requests keep completing'
When call busy_disk
The status should be success
The output should eq 0
End

idle_disk() {
  sampler_for 1
  stop_sampler
  capture_count
}
It 'captures nothing on an idle disk'
When call idle_disk
The status should be success
The output should eq 0
End

without_debugfs() {
  rm -rf "$TEST_ROOT/sys/kernel" "$TEST_ROOT/proc/77" "$TEST_ROOT/proc/pressure"
  freeze
  sampler_for 1
  stop_sampler
  captured
}
It 'still captures disk counters without debugfs, PSI, or a journal'
When call without_debugfs
The status should be success
The output should include 'nvme0n1: no_progress='
The output should include 'debugfs: read=0 empty=0 failed=0'
End

full_buffer() {
  touch "$TEST_ROOT"/run/stall-{1,2,3,4}.log
  freeze
  sampler_for 1
  stop_sampler
  capture_count
}
It 'stops capturing while unsaved captures fill the RAM limit'
When call full_buffer
The status should be success
The output should eq 4
End
End
End
