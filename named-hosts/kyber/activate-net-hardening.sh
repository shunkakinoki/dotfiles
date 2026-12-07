#!/usr/bin/env bash
# Apply Tailscale+K3s-safe kernel network hardening sysctls on Kyber.
# Preserves ip_forward=1 (Tailscale exit node + K3s) and uses loose rp_filter=2.
set -euo pipefail

SUDO_CMD=""
if command -v sudo >/dev/null 2>&1; then
  SUDO_CMD="sudo"
elif [ -x /run/wrappers/bin/sudo ]; then
  SUDO_CMD="/run/wrappers/bin/sudo"
elif [ -x /usr/bin/sudo ]; then
  SUDO_CMD="/usr/bin/sudo"
elif command -v doas >/dev/null 2>&1; then
  SUDO_CMD="doas"
elif [ -x /usr/bin/doas ]; then
  SUDO_CMD="/usr/bin/doas"
elif [ "$(id -u)" -ne 0 ]; then
  echo "Kyber network hardening requires root privileges, but sudo/doas is not available." >&2
  exit 1
fi

run_root() {
  if [ -n "$SUDO_CMD" ]; then
    "$SUDO_CMD" "$@"
  else
    "$@"
  fi
}

SYSCTL_CONF="${KYBER_NET_SYSCTL_CONF:-/etc/sysctl.d/60-kyber-net-hardening.conf}"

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
fs.inotify.max_user_instances = 8192
user.max_inotify_instances = 8192
fs.inotify.max_user_watches = 2097152
user.max_inotify_watches = 2097152
fs.protected_regular = 2
fs.protected_fifos = 2
fs.protected_hardlinks = 1
fs.protected_symlinks = 1
EOF
)

if [ "$(cat "$SYSCTL_CONF" 2>/dev/null || true)" != "$sysctl_content" ]; then
  printf '%s\n' "$sysctl_content" | run_root tee "$SYSCTL_CONF" >/dev/null
  run_root chmod 0644 "$SYSCTL_CONF"
fi
run_root sysctl -q -e -p "$SYSCTL_CONF"
