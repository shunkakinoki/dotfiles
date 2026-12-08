#!/usr/bin/env bash
# Cap user.slice memory on Beskar. The root profile runs every agent lane,
# planner scope and cloud ship under user@0.service; uncapped, they once grew
# to 117G of 128G and starved tailscaled until its watchdog crashed it and the
# host fell off the tailnet. A ceiling keeps reclaim and OOM kills inside
# user.slice so tailscaled, sshd and docker in system.slice stay responsive.
# MemoryHigh stays infinity: a soft limit throttles every process in the slice,
# SSH logins and cliproxy included, while one runaway job holds memory below
# MemoryMax, so the host stalls instead of OOM-killing the offender.
# SSH login sessions (session-*.scope) are siblings of user@0.service inside
# user.slice, so user@0.service gets a lower ceiling: when agent lanes peg it,
# the gap is still free for an operator shell to log in and kill them.
set -euo pipefail

SLICE_DROP_IN="${BESKAR_USER_MEMORY_DROP_IN:-/etc/systemd/system/user.slice.d/20-beskar-memory-ceiling.conf}"
MANAGER_DROP_IN="${BESKAR_USER_MANAGER_MEMORY_DROP_IN:-/etc/systemd/system/user@0.service.d/20-beskar-memory-ceiling.conf}"
MEMORY_HIGH="${BESKAR_USER_MEMORY_HIGH:-infinity}"
MEMORY_MAX="${BESKAR_USER_MEMORY_MAX:-85%}"
MANAGER_MEMORY_MAX="${BESKAR_USER_MANAGER_MEMORY_MAX:-80%}"

write_drop_in() {
  local file="$1" content="$2"
  if [ -f "$file" ] && printf '%s\n' "$content" | cmp -s - "$file"; then
    return 1
  fi
  mkdir -p "$(dirname "$file")"
  printf '%s\n' "$content" >"$file"
  chmod 0644 "$file"
  echo "Wrote $file."
}

slice_changed=0
manager_changed=0
write_drop_in "$SLICE_DROP_IN" \
  "$(printf '[Slice]\nMemoryAccounting=true\nMemoryHigh=%s\nMemoryMax=%s\n' "$MEMORY_HIGH" "$MEMORY_MAX")" &&
  slice_changed=1
write_drop_in "$MANAGER_DROP_IN" \
  "$(printf '[Service]\nMemoryAccounting=true\nMemoryMax=%s\n' "$MANAGER_MEMORY_MAX")" &&
  manager_changed=1

if ! command -v systemctl >/dev/null 2>&1; then
  exit 0
fi

if [ "$slice_changed" -eq 1 ] || [ "$manager_changed" -eq 1 ]; then
  systemctl daemon-reload
fi

# The drop-ins own future boots; set-property --runtime applies the ceilings to
# the running units without restarting user@0.service and its lanes.
current="$(systemctl show user.slice --property MemoryMax --value 2>/dev/null || true)"
if [ "$slice_changed" -eq 1 ] || [ -z "$current" ] || [ "$current" = "infinity" ]; then
  systemctl set-property --runtime user.slice MemoryAccounting=true \
    "MemoryHigh=$MEMORY_HIGH" "MemoryMax=$MEMORY_MAX"
fi

current="$(systemctl show user@0.service --property MemoryMax --value 2>/dev/null || true)"
if [ "$manager_changed" -eq 1 ] || [ -z "$current" ] || [ "$current" = "infinity" ]; then
  systemctl set-property --runtime user@0.service MemoryAccounting=true \
    "MemoryMax=$MANAGER_MEMORY_MAX"
fi

echo "user.slice memory ceiling: high $MEMORY_HIGH, max $MEMORY_MAX; user@0.service max $MANAGER_MEMORY_MAX"
