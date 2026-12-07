#!/usr/bin/env bash
# Converge Beskar kernel network/filesystem sysctls and UFW baseline rules.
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

# Converge UFW baseline: default deny incoming, Tailscale mesh + UDP 41641,
# Caddy HTTP/HTTPS (80/443), and rate-limited out-of-band SSH (22/tcp).
if [ "${BESKAR_SKIP_UFW:-0}" != "1" ] && command -v ufw >/dev/null 2>&1; then
  ufw default deny incoming >/dev/null
  ufw default allow outgoing >/dev/null
  ufw allow in on tailscale0 comment "Tailscale mesh" >/dev/null
  ufw allow 41641/udp comment "Tailscale" >/dev/null
  ufw allow 80/tcp comment "HTTP Caddy" >/dev/null
  ufw allow 443/tcp comment "HTTPS Caddy" >/dev/null
  ufw limit 22/tcp comment "SSH rate-limited" >/dev/null
  # Drop any legacy unlimited 22/tcp ALLOW rule now that rate-limited SSH is in place.
  ufw delete allow 22/tcp >/dev/null 2>&1 || true
  ufw --force enable >/dev/null
fi
