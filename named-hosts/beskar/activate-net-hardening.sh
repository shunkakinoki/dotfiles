#!/usr/bin/env bash
# Converge Beskar kernel network/filesystem sysctls.
# Host firewall rules are owned by home-manager/services/firewall.
set -euo pipefail

SYSCTL_CONF="${BESKAR_NET_SYSCTL_CONF:-/etc/sysctl.d/60-beskar-net-hardening.conf}"

sysctl_content=$(
  cat <<'SYSCTL'
# Beskar network & filesystem hardening (loose rp_filter=2 keeps Tailscale routing working)
fs.protected_regular = 2
fs.protected_fifos = 2
fs.protected_symlinks = 1
fs.protected_hardlinks = 1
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
net.ipv4.tcp_syncookies = 1
net.ipv4.icmp_echo_ignore_broadcasts = 1
net.ipv4.icmp_ignore_bogus_error_responses = 1
net.ipv4.conf.all.rp_filter = 2
net.ipv4.conf.default.rp_filter = 2
SYSCTL
)

mkdir -p "$(dirname "$SYSCTL_CONF")"
if [ ! -f "$SYSCTL_CONF" ] || [ "$(cat "$SYSCTL_CONF")" != "$sysctl_content" ]; then
  printf '%s\n' "$sysctl_content" >"$SYSCTL_CONF"
  chmod 0644 "$SYSCTL_CONF"
  echo "Wrote $SYSCTL_CONF."
fi
if command -v sysctl >/dev/null 2>&1; then
  sysctl -q -p "$SYSCTL_CONF"
fi
