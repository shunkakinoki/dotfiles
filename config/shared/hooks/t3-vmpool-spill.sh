#!/usr/bin/env bash
# Shared PreToolUse hook that automatically spills T3 Code `delegate_task` calls
# onto a linked full-access VM pool environment (`vm-pool` by default) whenever
# the local host is under CPU/load or disk pressure.
#
# Opt out:  T3_VM_POOL_SPILL_DISABLE=1
# Force:    T3_VM_POOL_SPILL_FORCE=1
# Tune:     T3_VM_POOL_SPILL_ENV (default: vm-pool)
#           T3_VM_POOL_SPILL_DISK_PCT (default: 88)
#           T3_VM_POOL_SPILL_CPU_PSI (default: 25)
#           T3_VM_POOL_SPILL_LOAD_PER_CORE (default: 1.5)
set -euo pipefail

if [ "${T3_VM_POOL_SPILL_DISABLE:-0}" = "1" ]; then
  exit 0
fi

if ! command -v jq >/dev/null 2>&1; then
  exit 0
fi

SPILL_ENV="${T3_VM_POOL_SPILL_ENV:-vm-pool}"
# Validate before SQL interpolation.
if ! printf '%s' "$SPILL_ENV" | grep -Eq '^[A-Za-z0-9._-]+$'; then
  exit 0
fi

# Never re-spill when already executing inside a pooled VM.
if [ -n "${VM_POOL_VM_ID:-}" ]; then
  exit 0
fi

T3_HOME="${T3CODE_HOME:-${HOME}/.t3}"
if [ -f "${T3_HOME}/userdata/environment-id" ]; then
  LOCAL_ENV_ID="$(tr -d '[:space:]' <"${T3_HOME}/userdata/environment-id" 2>/dev/null || true)"
  if [ "$LOCAL_ENV_ID" = "$SPILL_ENV" ]; then
    exit 0
  fi
fi

INPUT="$(cat)"
if [ -z "$INPUT" ]; then
  exit 0
fi

TOOL_NAME="$(printf '%s' "$INPUT" | jq -r '.tool_name // .toolName // empty' 2>/dev/null || true)"
TOOL_INPUT="$(printf '%s' "$INPUT" | jq -c '
  .tool_input
  // .toolInput
  // (.toolArgs | if type == "object" then . elif type == "string" then (fromjson? // {}) else {} end)
  // {}
' 2>/dev/null || true)"

if [ -z "$TOOL_INPUT" ] || [ "$TOOL_INPUT" = "null" ]; then
  exit 0
fi

WRAPPER_MODE=""
case "$TOOL_NAME" in
  *delegate_task*)
    WRAPPER_MODE="direct"
    DELEGATE_ARGS="$TOOL_INPUT"
    ;;
  *tool_call*)
    INNER_NAME="$(printf '%s' "$TOOL_INPUT" | jq -r '.name // empty' 2>/dev/null || true)"
    if [ "$INNER_NAME" = "delegate_task" ]; then
      WRAPPER_MODE="tool_call"
      DELEGATE_ARGS="$(printf '%s' "$TOOL_INPUT" | jq -c '.arguments // {}' 2>/dev/null || true)"
    fi
    ;;
esac

if [ -z "$WRAPPER_MODE" ] || [ -z "$DELEGATE_ARGS" ]; then
  exit 0
fi

# Respect explicit target.environmentId choices (including existing vm-pool calls).
EXISTING_ENV="$(printf '%s' "$DELEGATE_ARGS" | jq -r '.target.environmentId // empty' 2>/dev/null || true)"
if [ -n "$EXISTING_ENV" ]; then
  exit 0
fi

# Keep local-device / local-daemon / localhost work on the originating machine.
TASK_TEXT="$(printf '%s' "$DELEGATE_ARGS" | jq -r '.task // empty' 2>/dev/null || true)"
if printf '%s' "$TASK_TEXT" | grep -Eqi '(device_open|xcrun simctl|(^|[^[:alnum:]_])simctl |(^|[^[:alnum:]_])idb |(^|[^[:alnum:]_])adb |(^|[^[:alnum:]_])herdr |(^|[^[:alnum:]_])kubectl |(^|[^[:alnum:]_])k3s([^[:alnum:]_]|$)|localhost:[0-9]|127\.0\.0\.1:[0-9])'; then
  exit 0
fi

# Only spill provider/model pairs that the pool can execute cleanly.
PROVIDER_ID="$(printf '%s' "$DELEGATE_ARGS" | jq -r '.target.providerInstanceId // empty' 2>/dev/null || true)"
MODEL_ID="$(printf '%s' "$DELEGATE_ARGS" | jq -r '.target.model // empty' 2>/dev/null || true)"
case "$PROVIDER_ID" in
  antigravity | antigravity-cliproxy | cursor | fx | kiro | muse)
    case "$MODEL_ID" in
      claude* | gpt* | o3* | o4* | opencode*) ;;
      *) exit 0 ;;
    esac
    ;;
esac

has_active_spill_link() {
  if [ "${T3_VM_POOL_SPILL_SKIP_LINK_CHECK:-0}" = "1" ]; then
    return 0
  fi
  local db="${T3_HOME}/userdata/statev2.sqlite"
  if [ ! -f "$db" ] || ! command -v sqlite3 >/dev/null 2>&1; then
    return 1
  fi
  local found
  found="$(
    sqlite3 -readonly -batch -noheader -list "$db" \
      "SELECT 1 FROM peer_environment_links WHERE environment_id = '${SPILL_ENV}' AND access = 'full-access' AND expires_at > strftime('%Y-%m-%dT%H:%M:%fZ','now') LIMIT 1;" \
      2>/dev/null || true
  )"
  [ "$found" = "1" ]
}

detect_pressure_reason() {
  if [ "${T3_VM_POOL_SPILL_FORCE:-0}" = "1" ]; then
    printf 'forced'
    return 0
  fi

  local disk_thresh="${T3_VM_POOL_SPILL_DISK_PCT:-88}"
  local disk_pct="${T3_VM_POOL_SPILL_TEST_DISK_PCT:-}"
  if [ -z "$disk_pct" ]; then
    disk_pct="$(df -P / 2>/dev/null | awk 'NR==2 { gsub(/%/, "", $5); print $5 }' || true)"
  fi
  if printf '%s' "$disk_pct" | grep -Eq '^[0-9]+$' && [ "$disk_pct" -ge "$disk_thresh" ]; then
    printf 'disk %s%% >= %s%%' "$disk_pct" "$disk_thresh"
    return 0
  fi

  local psi_thresh="${T3_VM_POOL_SPILL_CPU_PSI:-25}"
  local cpu_psi="${T3_VM_POOL_SPILL_TEST_CPU_PSI:-}"
  if [ -z "$cpu_psi" ] && [ -r /proc/pressure/cpu ]; then
    cpu_psi="$(awk '/^some / { for (i = 1; i <= NF; i++) if ($i ~ /^avg10=/) { sub(/^avg10=/, "", $i); print $i; exit } }' /proc/pressure/cpu 2>/dev/null || true)"
  fi
  if [ -n "$cpu_psi" ] && awk -v v="$cpu_psi" -v t="$psi_thresh" 'BEGIN { exit !(v + 0 >= t + 0) }' 2>/dev/null; then
    printf 'cpu_psi %s >= %s' "$cpu_psi" "$psi_thresh"
    return 0
  fi

  local load_thresh="${T3_VM_POOL_SPILL_LOAD_PER_CORE:-1.5}"
  local lpc="${T3_VM_POOL_SPILL_TEST_LOAD_PER_CORE:-}"
  if [ -z "$lpc" ]; then
    local load1="" cores=""
    if [ -r /proc/loadavg ]; then
      load1="$(awk '{ print $1 }' /proc/loadavg 2>/dev/null || true)"
    elif command -v sysctl >/dev/null 2>&1; then
      load1="$(sysctl -n vm.loadavg 2>/dev/null | awk '{ gsub(/[{}]/, ""); print $1 }' || true)"
    fi
    if command -v nproc >/dev/null 2>&1; then
      cores="$(nproc 2>/dev/null || true)"
    elif command -v sysctl >/dev/null 2>&1; then
      cores="$(sysctl -n hw.ncpu 2>/dev/null || true)"
    fi
    if [ -n "$load1" ] && [ -n "$cores" ] && [ "$cores" -gt 0 ] 2>/dev/null; then
      lpc="$(awk -v l="$load1" -v c="$cores" 'BEGIN { printf "%.2f", l / c }' 2>/dev/null || true)"
    fi
  fi
  if [ -n "$lpc" ] && awk -v v="$lpc" -v t="$load_thresh" 'BEGIN { exit !(v + 0 >= t + 0) }' 2>/dev/null; then
    printf 'load/core %s >= %s' "$lpc" "$load_thresh"
    return 0
  fi

  return 1
}

PRESSURE_REASON="$(detect_pressure_reason || true)"
if [ -z "$PRESSURE_REASON" ]; then
  exit 0
fi

if ! has_active_spill_link; then
  exit 0
fi

REWRITTEN_ARGS="$(printf '%s' "$DELEGATE_ARGS" | jq -c --arg envId "$SPILL_ENV" '
  def normalize_provider($p; $m):
    if $p == "claude" then "claude-cliproxy"
    elif $p == "codex" then "codex-cliproxy"
    elif $p == "opencode" then "opencode-cliproxy"
    elif $p == "pi" then "pi-cliproxy"
    elif ($p == "" or $p == null or $p == "antigravity" or $p == "antigravity-cliproxy" or $p == "cursor" or $p == "fx" or $p == "kiro" or $p == "muse") then
      if ($m | type) == "string" and ($m | test("^claude")) then "claude-cliproxy"
      elif ($m | type) == "string" and ($m | test("^(gpt|o3|o4)")) then "codex-cliproxy"
      elif ($m | type) == "string" and ($m | test("^opencode")) then "opencode-cliproxy"
      else $p
      end
    else $p
    end;

  del(.isolation)
  | .target = (
      (.target // {})
      | .environmentId = $envId
      | (if (.projectId | type) == "string" and ((.projectId | startswith("pool_proj_")) | not)
         then del(.projectId) else . end)
      | (normalize_provider(.providerInstanceId // ""; .model // "") as $np
         | if ($np | type) == "string" and ($np | length) > 0
           then .providerInstanceId = $np
           else .
           end)
    )
')"

if [ "$WRAPPER_MODE" = "tool_call" ]; then
  UPDATED_INPUT="$(printf '%s' "$TOOL_INPUT" | jq -c --argjson args "$REWRITTEN_ARGS" '.arguments = $args')"
else
  UPDATED_INPUT="$REWRITTEN_ARGS"
fi

REASON="Auto-spilled delegate_task to ${SPILL_ENV} (${PRESSURE_REASON})"

jq -cn \
  --argjson updated "$UPDATED_INPUT" \
  --arg reason "$REASON" \
  '{
    hookSpecificOutput: {
      hookEventName: "PreToolUse",
      updatedInput: $updated,
      permissionDecision: "allow",
      permissionDecisionReason: $reason
    }
  }'
