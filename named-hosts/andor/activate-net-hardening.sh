#!/usr/bin/env bash
# Apply Tailscale+K3s-safe kernel network and LPE zero-day hardening sysctls on Andor.
# Preserves ip_forward=1 (K3s) and uses loose rp_filter=2 (Tailscale).
set -euo pipefail
export PATH="${PATH:-}:/usr/sbin:/usr/bin:/sbin:/bin"

SYSCTL_CONF="${ANDOR_NET_SYSCTL_CONF:-/etc/sysctl.d/60-andor-net-hardening.conf}"

case "$SYSCTL_CONF" in
*..* | *"//"*)
  echo "Refusing unsafe sysctl path: $SYSCTL_CONF" >&2
  exit 1
  ;;
esac

SUDO_CMD=""
if [ "${ANDOR_SKIP_SUDO:-0}" = "1" ]; then
  SUDO_CMD=""
else
  case "$SYSCTL_CONF" in
  /etc/sysctl.d/*.conf) ;;
  *)
    echo "Refusing privileged write outside /etc/sysctl.d/*.conf: $SYSCTL_CONF" >&2
    exit 1
    ;;
  esac
  if [ "$(id -u)" -eq 0 ]; then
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
    echo "Andor kernel hardening requires root privileges, but sudo/doas is not available." >&2
    exit 1
  fi
fi

run_root() {
  if [ -n "$SUDO_CMD" ]; then
    "$SUDO_CMD" "$@"
  else
    "$@"
  fi
}

sysctl_content=$(
  cat <<'EOF'
net.ipv4.tcp_syncookies = 1
net.ipv4.conf.all.rp_filter = 2
net.ipv4.conf.default.rp_filter = 2
net.ipv4.conf.all.accept_redirects = 0
net.ipv4.conf.default.accept_redirects = 0
net.ipv6.conf.all.accept_redirects = 0
net.ipv6.conf.default.accept_redirects = 0
net.ipv4.conf.all.send_redirects = 0
net.ipv4.conf.default.send_redirects = 0
net.ipv4.conf.all.accept_source_route = 0
net.ipv4.conf.default.accept_source_route = 0
net.ipv6.conf.all.accept_source_route = 0
net.ipv6.conf.default.accept_source_route = 0
net.ipv4.conf.all.log_martians = 1
kernel.io_uring_disabled = 2
kernel.unprivileged_bpf_disabled = 1
net.core.bpf_jit_harden = 2
kernel.kptr_restrict = 2
kernel.dmesg_restrict = 1
kernel.yama.ptrace_scope = 1
kernel.perf_event_paranoid = 3
kernel.kexec_load_disabled = 1
dev.tty.ldisc_autoload = 0
kernel.sysrq = 0
fs.suid_dumpable = 0
fs.protected_regular = 2
fs.protected_fifos = 2
fs.protected_hardlinks = 1
fs.protected_symlinks = 1
EOF
)

if [ "$(cat "$SYSCTL_CONF" 2>/dev/null || true)" != "$sysctl_content" ]; then
  run_root mkdir -p "$(dirname "$SYSCTL_CONF")"
  printf '%s\n' "$sysctl_content" | run_root tee "$SYSCTL_CONF" >/dev/null
  run_root chmod 0644 "$SYSCTL_CONF"
fi
run_root sysctl -q -e -p "$SYSCTL_CONF"
