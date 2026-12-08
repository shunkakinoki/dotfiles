#!/usr/bin/env bash
# Cap user.slice memory on Beskar. The root profile runs every agent lane,
# planner scope and cloud ship under user@0.service; uncapped, they once grew
# to 117G of 128G and starved tailscaled until its watchdog crashed it and the
# host fell off the tailnet. A ceiling keeps reclaim and OOM kills inside
# user.slice so tailscaled, sshd and docker in system.slice stay responsive.
# MemoryHigh stays infinity: a soft limit throttles every process in the slice,
# SSH logins and cliproxy included, while one runaway job holds memory below
# MemoryMax, so the host stalls instead of OOM-killing the offender.
set -euo pipefail

DROP_IN_FILE="${BESKAR_USER_MEMORY_DROP_IN:-/etc/systemd/system/user.slice.d/20-beskar-memory-ceiling.conf}"
MEMORY_HIGH="${BESKAR_USER_MEMORY_HIGH:-infinity}"
MEMORY_MAX="${BESKAR_USER_MEMORY_MAX:-85%}"

content=$(printf '[Slice]\nMemoryAccounting=true\nMemoryHigh=%s\nMemoryMax=%s\n' "$MEMORY_HIGH" "$MEMORY_MAX")

changed=0
if [ ! -f "$DROP_IN_FILE" ] || ! printf '%s\n' "$content" | cmp -s - "$DROP_IN_FILE"; then
  mkdir -p "$(dirname "$DROP_IN_FILE")"
  printf '%s\n' "$content" >"$DROP_IN_FILE"
  chmod 0644 "$DROP_IN_FILE"
  echo "Wrote $DROP_IN_FILE."
  changed=1
fi

if ! command -v systemctl >/dev/null 2>&1; then
  exit 0
fi

if [ "$changed" -eq 1 ]; then
  systemctl daemon-reload
fi

# The drop-in owns future boots; set-property --runtime applies the ceiling to
# the running slice without restarting user@0.service and its lanes.
current="$(systemctl show user.slice --property MemoryMax --value 2>/dev/null || true)"
if [ "$changed" -eq 1 ] || [ -z "$current" ] || [ "$current" = "infinity" ]; then
  systemctl set-property --runtime user.slice MemoryAccounting=true \
    "MemoryHigh=$MEMORY_HIGH" "MemoryMax=$MEMORY_MAX"
fi

echo "user.slice memory ceiling: high $MEMORY_HIGH, max $MEMORY_MAX"
