#!/usr/bin/env bash
# Cap dirty page writeback on Kyber's QLC SSD to avoid multi-gigabyte flush
# bursts that trigger jbd2/blk_mq stalls and high I/O PSI.
set -euo pipefail

SUDO_CMD=""
if [ "${KYBER_SKIP_SUDO:-0}" = "1" ] || [ "$(id -u)" -eq 0 ]; then
  SUDO_CMD=""
elif command -v sudo >/dev/null 2>&1; then
  SUDO_CMD="sudo"
elif [ -x /run/wrappers/bin/sudo ]; then
  SUDO_CMD="/run/wrappers/bin/sudo"
elif [ -x /usr/bin/sudo ]; then
  SUDO_CMD="/usr/bin/sudo"
elif command -v doas >/dev/null 2>&1; then
  SUDO_CMD="doas"
elif [ -x /usr/bin/doas ]; then
  SUDO_CMD="/usr/bin/doas"
else
  echo "Kyber dirty-flush sysctl requires root privileges, but sudo/doas is not available." >&2
  exit 1
fi

run_root() {
  if [ -n "$SUDO_CMD" ]; then
    "$SUDO_CMD" -n "$@"
  else
    "$@"
  fi
}

SYSCTL_CONF="${KYBER_DIRTY_SYSCTL_CONF:-/etc/sysctl.d/99-kyber-qlc-dirty-flush.conf}"

case "$SYSCTL_CONF" in
*..* | *$'\n'*)
  echo "Refusing unsafe sysctl path: $SYSCTL_CONF" >&2
  exit 1
  ;;
esac

if [ "${KYBER_SKIP_SUDO:-0}" != "1" ]; then
  case "$SYSCTL_CONF" in
  /etc/sysctl.d/*.conf) ;;
  *)
    echo "Refusing privileged write outside /etc/sysctl.d/*.conf: $SYSCTL_CONF" >&2
    exit 1
    ;;
  esac
fi

sysctl_content=$(
  cat <<'EOF'
vm.dirty_background_bytes = 67108864
vm.dirty_bytes = 268435456
EOF
)

if [ "$(cat "$SYSCTL_CONF" 2>/dev/null || true)" != "$sysctl_content" ]; then
  printf '%s\n' "$sysctl_content" | run_root tee "$SYSCTL_CONF" >/dev/null
  run_root chmod 0644 "$SYSCTL_CONF"
fi

run_root sysctl -q -e -p "$SYSCTL_CONF"
