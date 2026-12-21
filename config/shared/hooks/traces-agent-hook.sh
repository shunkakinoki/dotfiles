#!/usr/bin/env bash
# Guard around `traces hook agent <event> --agent <id>`. Every agent adapter
# (native hook configs and the Pi, Hermes, and OpenClaw extensions) goes
# through here so the in-flight accounting sees all uploads of one user.
#
# The traces hook spawns a detached `traces share --trace-id ... --source
# agent_hook` upload on every prompt-submitted, agent-done, and session-end
# event without checking whether one is already running. Each upload rescans
# the shared SQLite trace store, so a busy lane stacks up dozens of uploads of
# the same trace that contend with each other and never finish. This wrapper
# lets at most one upload per trace and a small number per user run at once,
# terminates uploads that have clearly wedged, and otherwise defers to the
# real hook. It always exits 0: telemetry must never block an agent.
# shellcheck disable=SC2329
set -u

# Ensure standard system paths (including NixOS's /run/current-system/sw/bin)
# are present so ps, ionice, nice, and timeout resolve under minimal service
# environments.
append_system_path() {
  local system_path="${TRACES_HOOK_SYSTEM_PATH-/run/current-system/sw/bin:/usr/bin:/bin}"
  [ -n "$system_path" ] || return 0
  local -a dirs=()
  local dir=""
  IFS=: read -r -a dirs <<<"$system_path"
  [ "${#dirs[@]}" -gt 0 ] || return 0
  for dir in "${dirs[@]}"; do
    [ -n "$dir" ] || continue
    case ":${PATH:-}:" in
    *":${dir}:"*) ;;
    *) PATH="${PATH:+${PATH}:}${dir}" ;;
    esac
  done
  export PATH
}
append_system_path

# Kyber's managed queue owns the hook and its detached uploader together.
# Other hosts retain the process guard below.
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCRUB_SCRIPT="${TRACES_SCRUB_SCRIPT:-${SCRIPT_DIR}/scrub-trace-secrets.sh}"

parse_payload_meta() {
  trace_id=""
  transcript_path=""
  command -v jq >/dev/null 2>&1 || return 0
  local parsed=""
  parsed="$(printf '%s' "$payload" | jq -r '(.session_id // .sessionId // ""), (.transcript_path // .transcriptPath // .session_file // .sessionFile // "")' 2>/dev/null || true)"
  {
    IFS= read -r trace_id || true
    IFS= read -r transcript_path || true
  } <<<"$parsed"
}

scrub_before_trace() {
  local ev="$1"
  shift || true
  [ -x "$SCRUB_SCRIPT" ] || return 0
  case "$ev" in
  agent-done | session-end) ;;
  *) return 0 ;;
  esac

  local agent=""
  while [ "$#" -gt 0 ]; do
    if [ "$1" = "--agent" ] && [ "$#" -ge 2 ]; then
      agent="$2"
      break
    fi
    shift
  done

  local -a args=()
  local has_transcript=0
  if [ -n "${transcript_path:-}" ] && [ -f "$transcript_path" ]; then
    args+=("$transcript_path")
    has_transcript=1
  fi

  case "$agent" in
  pi)
    if [ "$has_transcript" -eq 0 ] && [ -n "${trace_id:-}" ]; then
      args+=(--pi-session "$trace_id")
    fi
    ;;
  codex)
    [ -n "${trace_id:-}" ] && args+=(--codex-session "$trace_id")
    [ "$ev" = "session-end" ] && args+=(--codex-snapshots)
    ;;
  claude-code)
    if [ "$has_transcript" -eq 0 ] && [ -n "${trace_id:-}" ]; then
      args+=(--claude-session "$trace_id")
    fi
    ;;
  openclaw)
    [ -n "${trace_id:-}" ] && args+=(--openclaw-session "$trace_id")
    ;;
  esac

  if [ "${#args[@]}" -gt 0 ]; then
    "$SCRUB_SCRIPT" "${args[@]}" >/dev/null 2>&1 || true
  fi
}

queue="${HOME}/.local/libexec/traces-agent-uploads"
if [ -x "$queue" ]; then
  payload="$(cat)"
  parse_payload_meta
  scrub_before_trace "$@"
  printf '%s' "$payload" | "$queue" enqueue "$@" || true
  exit 0
fi

event="${1:-}"
shift || true

traces_bin="${TRACES_BIN:-traces}"
command -v "$traces_bin" >/dev/null 2>&1 || exit 0

# A single upload is enough to preserve telemetry and prevents detached
# uploaders from competing for the trace-store lock on developer machines.
MAX_INFLIGHT_UPLOADS="${TRACES_HOOK_MAX_INFLIGHT_UPLOADS:-1}"
[ "$MAX_INFLIGHT_UPLOADS" -ge 0 ] 2>/dev/null || MAX_INFLIGHT_UPLOADS=1
STALE_UPLOAD_SECONDS="${TRACES_HOOK_STALE_UPLOAD_SECONDS:-300}"
STALE_UPLOAD_SECONDS="${STALE_UPLOAD_SECONDS%s}"
[ "$STALE_UPLOAD_SECONDS" -ge 0 ] 2>/dev/null || STALE_UPLOAD_SECONDS=300
STALE_KILL_GRACE_SECONDS="${TRACES_HOOK_STALE_KILL_GRACE_SECONDS:-10}"
STALE_KILL_GRACE_SECONDS="${STALE_KILL_GRACE_SECONDS%s}"
[ "$STALE_KILL_GRACE_SECONDS" -ge 0 ] 2>/dev/null || STALE_KILL_GRACE_SECONDS=10
UPLOAD_TIMEOUT_SECONDS="${TRACES_UPLOAD_TIMEOUT_S:-180}"
UPLOAD_TIMEOUT_SECONDS="${UPLOAD_TIMEOUT_SECONDS%s}"
TIMEOUT_BIN="$(command -v timeout 2>/dev/null || command -v gtimeout 2>/dev/null || true)"
IONICE_BIN=""
if [ "$(uname -s 2>/dev/null || true)" = "Linux" ]; then
  IONICE_BIN="$(command -v ionice 2>/dev/null || true)"
fi
PS_BIN="$(command -v ps 2>/dev/null || true)"

payload="$(cat)"

# The detached `traces share` it spawns inherits this niceness (and idle I/O
# class on Linux), so it yields CPU and disk I/O to agents. Sharing a trace
# that is not yet in the local index (a new session) re-indexes every agent's
# sessions first: about a core and 1 GB for up to 90s on a Mac. macOS
# background QoS (`taskpolicy -b`) is too strong: the share then outlives
# STALE_UPLOAD_SECONDS and never completes. Wrap `traces hook agent` with a
# bounded timeout (SIGTERM followed by SIGKILL) when `timeout`/`gtimeout` is
# available; detached `traces share` children are bounded separately by
# `watch_new_uploads`.
run_hook() {
  local -a cmd=()
  if [ -n "$TIMEOUT_BIN" ] && [ "$UPLOAD_TIMEOUT_SECONDS" -gt 0 ] 2>/dev/null; then
    cmd+=("$TIMEOUT_BIN" -k "${STALE_KILL_GRACE_SECONDS}s" "${UPLOAD_TIMEOUT_SECONDS}s")
  fi
  if [ -n "$IONICE_BIN" ]; then
    cmd+=("$IONICE_BIN" -c 3)
  fi
  cmd+=(nice -n 19 "$traces_bin" hook agent "$event" "$@")
  printf '%s' "$payload" | "${cmd[@]}" || true
}

case "$event" in
prompt-submitted | agent-done | session-end) ;;
*)
  run_hook "$@"
  exit 0
  ;;
esac

parse_payload_meta
scrub_before_trace "$event" "$@"

# Fail closed if ps is unavailable: without process inspection we cannot
# enforce MAX_INFLIGHT_UPLOADS, same-trace deduplication, or stale reaping.
[ -n "$PS_BIN" ] && [ -x "$PS_BIN" ] || exit 0

# Hook commands are async and can enter this wrapper concurrently. Without an
# atomic admission lock, every invocation can observe the same empty process
# list before any detached `traces share` is visible, defeating the cap.
STATE_DIR="${TRACES_HOOK_STATE_DIR:-${HOME}/.local/state/traces-agent-hook}"
LOCK_DIR="$STATE_DIR/admission.lock"
LOCK_HELD=0
umask 077

cleanup_lock() {
  if [ "$LOCK_HELD" -eq 1 ]; then
    rm -f "$LOCK_DIR/pid"
    rmdir "$LOCK_DIR" 2>/dev/null || true
  fi
}
trap cleanup_lock EXIT HUP INT TERM

acquire_lock() {
  mkdir -p "$STATE_DIR" 2>/dev/null || return 1
  if mkdir "$LOCK_DIR" 2>/dev/null; then
    printf '%s\n' "$$" >"$LOCK_DIR/pid"
    LOCK_HELD=1
    return 0
  fi

  # Recover only a lock whose owner has definitely exited. The directory
  # creation remains the atomic operation that admits exactly one hook.
  # A lock with no pid file is a holder killed between mkdir and the pid
  # write; without the age check it would block every later event forever.
  owner="$(cat "$LOCK_DIR/pid" 2>/dev/null || true)"
  stale=0
  if [ -n "$owner" ]; then
    kill -0 "$owner" 2>/dev/null || stale=1
  elif [ -n "$(find "$LOCK_DIR" -maxdepth 0 -mmin +1 2>/dev/null)" ]; then
    stale=1
  fi
  if [ "$stale" -eq 1 ]; then
    rm -f "$LOCK_DIR/pid"
    rmdir "$LOCK_DIR" 2>/dev/null || true
    if mkdir "$LOCK_DIR" 2>/dev/null; then
      printf '%s\n' "$$" >"$LOCK_DIR/pid"
      LOCK_HELD=1
      return 0
    fi
  fi
  return 1
}

if [ "$event" = "session-end" ]; then
  # Give an in-flight lifecycle hook a short, bounded chance to finish so the
  # final event can still be recorded without allowing indefinite buildup.
  acquired=0
  attempt=0
  while [ "$attempt" -lt 20 ]; do
    if acquire_lock; then
      acquired=1
      break
    fi
    attempt=$((attempt + 1))
    sleep 0.1
  done
  [ "$acquired" -eq 1 ] || exit 0
else
  acquire_lock || exit 0
fi

# One line per hook-triggered upload owned by this user: pid, elapsed seconds,
# trace id. `etime` is the portable elapsed column ([[dd-]hh:]mm:ss).
# Returns non-zero if ps is unavailable or fails so admission fails closed.
list_uploads() {
  [ -n "$PS_BIN" ] && [ -x "$PS_BIN" ] || return 1
  local user=""
  user="$(id -un 2>/dev/null)" || return 1
  [ -n "$user" ] || return 1
  local ps_output=""
  ps_output="$("$PS_BIN" -ww -U "$user" -o pid=,etime=,args= 2>/dev/null)" || return 1
  printf '%s\n' "$ps_output" | awk '
    function elapsed_seconds(value, days, fields, count, seconds, i) {
      days = 0
      if (index(value, "-")) {
        split(value, fields, "-")
        days = fields[1]
        value = fields[2]
      }
      count = split(value, fields, ":")
      seconds = 0
      for (i = 1; i <= count; i++) seconds = seconds * 60 + fields[i]
      return days * 86400 + seconds
    }
    /(^|[ \/])traces share / && /--source agent_hook/ && match($0, /--trace-id [^ ]+/) {
      print $1, elapsed_seconds($2), substr($0, RSTART + 11, RLENGTH - 11)
    }'
}

is_traces_upload_pid() {
  local target_pid="$1"
  local expected_trace="${2:-}"
  local min_elapsed="${3:-0}"
  local uploads=""
  uploads="$(list_uploads)" || return 1
  local pid elapsed upload_trace
  while read -r pid elapsed upload_trace; do
    [ -n "${pid:-}" ] || continue
    if [ "$pid" = "$target_pid" ]; then
      if [ -n "$expected_trace" ] && [ "$upload_trace" != "$expected_trace" ]; then
        continue
      fi
      if [ "$elapsed" -ge "$min_elapsed" ] 2>/dev/null; then
        return 0
      fi
    fi
  done <<EOF
$uploads
EOF
  return 1
}

sleep_while_pid_alive() {
  local target_pid="$1"
  local remaining="$2"
  local step
  while [ "$remaining" -gt 0 ]; do
    kill -0 "$target_pid" 2>/dev/null || return 1
    if [ "$remaining" -gt 5 ]; then
      step=5
    else
      step=1
    fi
    sleep "$step"
    remaining=$((remaining - step))
  done
  kill -0 "$target_pid" 2>/dev/null
}

# Escalate a stale upload that ignores SIGTERM to SIGKILL after the grace
# period even if no later hook invocation arrives. Re-verifies process identity
# before signaling so a recycled PID is never touched.
schedule_delayed_kill() {
  local target_pid="$1"
  local expected_trace="$2"
  local grace_secs="$3"
  local min_elapsed="${4:-0}"
  (
    LOCK_HELD=0
    trap - EXIT HUP INT TERM
    sleep_while_pid_alive "$target_pid" "$grace_secs" || exit 0
    if is_traces_upload_pid "$target_pid" "$expected_trace" "$min_elapsed"; then
      kill -KILL "$target_pid" 2>/dev/null || true
    fi
  ) </dev/null >/dev/null 2>&1 &
  disown "$!" 2>/dev/null || true
}

# Bound a detached `traces share` uploader spawned by `traces hook agent`:
# `timeout` only bounds `traces hook agent` itself because `traces share`
# detaches into its own session. Exits early once the upload finishes;
# otherwise verifies identity before sending SIGTERM and escalating to SIGKILL.
schedule_upload_timeout() {
  local target_pid="$1"
  local expected_trace="$2"
  local timeout_secs="$3"
  local grace_secs="$4"
  [ "$timeout_secs" -gt 0 ] 2>/dev/null || return 0
  (
    LOCK_HELD=0
    trap - EXIT HUP INT TERM
    sleep_while_pid_alive "$target_pid" "$timeout_secs" || exit 0
    is_traces_upload_pid "$target_pid" "$expected_trace" 0 || exit 0
    kill -TERM "$target_pid" 2>/dev/null || true
    sleep_while_pid_alive "$target_pid" "$grace_secs" || exit 0
    if is_traces_upload_pid "$target_pid" "$expected_trace" 0; then
      kill -KILL "$target_pid" 2>/dev/null || true
    fi
  ) </dev/null >/dev/null 2>&1 &
  disown "$!" 2>/dev/null || true
}

watch_new_uploads() {
  [ "$UPLOAD_TIMEOUT_SECONDS" -gt 0 ] 2>/dev/null || return 0
  local uploads=""
  uploads="$(list_uploads)" || return 0
  local pid _ upload_trace
  while read -r pid _ upload_trace; do
    [ -n "${pid:-}" ] || continue
    case "$pre_existing_pids" in
    *" $pid "*) continue ;;
    esac
    schedule_upload_timeout "$pid" "$upload_trace" "$UPLOAD_TIMEOUT_SECONDS" "$STALE_KILL_GRACE_SECONDS"
  done <<EOF
$uploads
EOF
}

inflight_uploads=""
inflight_uploads="$(list_uploads)" || exit 0

pre_existing_pids=" "
other_inflight=0
same_trace_running=0
same_trace_pids=()
while read -r pid elapsed upload_trace; do
  [ -n "${pid:-}" ] || continue
  pre_existing_pids="${pre_existing_pids}${pid} "
  if [ "$elapsed" -ge "$((STALE_UPLOAD_SECONDS + STALE_KILL_GRACE_SECONDS))" ]; then
    kill -KILL "$pid" 2>/dev/null || true
    continue
  fi
  if [ "$elapsed" -ge "$STALE_UPLOAD_SECONDS" ]; then
    kill -TERM "$pid" 2>/dev/null || true
    schedule_delayed_kill "$pid" "$upload_trace" "$STALE_KILL_GRACE_SECONDS" "$STALE_UPLOAD_SECONDS"
    continue
  fi
  if [ -n "$trace_id" ] && [ "$upload_trace" = "$trace_id" ]; then
    same_trace_running=1
    same_trace_pids+=("$pid")
    continue
  fi
  other_inflight=$((other_inflight + 1))
done <<EOF
$inflight_uploads
EOF

if [ "$event" = "session-end" ]; then
  # Check capacity against other traces before signaling the same-trace upload
  # so denied admission never kills an active upload without a replacement.
  if [ "$other_inflight" -ge "$MAX_INFLIGHT_UPLOADS" ]; then
    exit 0
  fi

  surviving_same_trace=0
  if [ "${#same_trace_pids[@]}" -gt 0 ]; then
    for pid in "${same_trace_pids[@]}"; do
      kill -TERM "$pid" 2>/dev/null || true
    done
    wait_attempt=0
    while [ "$wait_attempt" -lt 10 ]; do
      still_alive=0
      for pid in "${same_trace_pids[@]}"; do
        if kill -0 "$pid" 2>/dev/null; then
          still_alive=1
          break
        fi
      done
      [ "$still_alive" -eq 0 ] && break
      wait_attempt=$((wait_attempt + 1))
      sleep 0.1
    done
    for pid in "${same_trace_pids[@]}"; do
      if kill -0 "$pid" 2>/dev/null; then
        surviving_same_trace=$((surviving_same_trace + 1))
      fi
    done
  fi

  # Count any same-trace upload that did not exit in time so MAX_INFLIGHT_UPLOADS
  # is strictly respected.
  if [ "$((other_inflight + surviving_same_trace))" -ge "$MAX_INFLIGHT_UPLOADS" ]; then
    exit 0
  fi
elif [ "$same_trace_running" -eq 1 ] || [ "$other_inflight" -ge "$MAX_INFLIGHT_UPLOADS" ]; then
  exit 0
fi

run_hook "$@"
watch_new_uploads
exit 0
