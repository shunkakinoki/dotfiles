#!/usr/bin/env bash
# shellcheck disable=SC2016
# Converge host WAN firewall on every activation and boot (IPv4 + IPv6).
# Public ingress is denied on the WAN NIC; access is via Tailscale only.
set -euo pipefail

CHAIN="kyber-firewall"
TAILSCALE_IF="${TAILSCALE_IF:-tailscale0}"
MANAGE_UFW="${FIREWALL_MANAGE_UFW:-@manageUfw@}"

SUDO_CMD=""
if [ "$(id -u)" -ne 0 ]; then
  if command -v sudo >/dev/null 2>&1; then
    SUDO_CMD="sudo"
  elif [ -x /run/wrappers/bin/sudo ]; then
    SUDO_CMD="/run/wrappers/bin/sudo"
  elif [ -x /usr/bin/sudo ]; then
    SUDO_CMD="/usr/bin/sudo"
  elif command -v doas >/dev/null 2>&1; then
    SUDO_CMD="doas"
  else
    echo "Firewall setup requires root privileges." >&2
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

tailscale_interface_up() {
  @ip@ -o link show dev "$TAILSCALE_IF" 2>/dev/null | grep -Eq '<([^>]*,)?UP(,[^>]*)?>'
}

find_ufw() {
  if [ -n "${UFW_BIN+x}" ]; then
    if [ -n "$UFW_BIN" ] && [ -x "$UFW_BIN" ]; then
      printf '%s\n' "$UFW_BIN"
    fi
    return 0
  fi
  if command -v ufw >/dev/null 2>&1; then
    command -v ufw
  elif [ -x /usr/sbin/ufw ]; then
    printf '/usr/sbin/ufw\n'
  elif [ -x /sbin/ufw ]; then
    printf '/sbin/ufw\n'
  fi
}

converge_ufw() {
  local ufw_bin
  ufw_bin="$(find_ufw)"
  if [ -z "$ufw_bin" ]; then
    echo "Skipping UFW convergence: ufw is not installed."
    return 0
  fi

  echo "Converging Tailscale-only UFW policy on $TAILSCALE_IF..."
  run_root "$ufw_bin" default deny incoming >/dev/null
  run_root "$ufw_bin" default allow outgoing >/dev/null
  run_root "$ufw_bin" allow 41641/udp comment "Tailscale" >/dev/null
  run_root "$ufw_bin" allow in on "$TAILSCALE_IF" comment "Tailscale mesh" >/dev/null

  # Remove any legacy public ingress rules (SSH, Caddy HTTP/HTTPS, cliproxyapi, DBs).
  local legacy_rule
  for legacy_rule in \
    "allow 22/tcp" \
    "limit 22/tcp" \
    "allow 80/tcp" \
    "allow 443/tcp" \
    "allow 8317/tcp" \
    "allow 3307/tcp" \
    "allow 5432/tcp"; do
    # shellcheck disable=SC2086
    run_root "$ufw_bin" --force delete $legacy_rule >/dev/null 2>&1 || true
  done

  run_root "$ufw_bin" --force enable >/dev/null
}

ipt() {
  run_root @iptables@ "$@"
}

ip6t() {
  run_root @ip6tables@ "$@"
}

detect_public_if() {
  local ifc=""
  if [ -n "${WAN_PUBLIC_IF:-${KYBER_PUBLIC_IF:-}}" ]; then
    printf '%s\n' "${WAN_PUBLIC_IF:-$KYBER_PUBLIC_IF}"
    return 0
  fi

  ifc="$(@ip@ -4 route show default 2>/dev/null | @awk@ '/default/ {
    for (i = 1; i <= NF; i++) {
      if ($i == "dev") {
        print $(i + 1)
        exit
      }
    }
  }')"

  if [ -z "$ifc" ]; then
    echo "Could not detect public interface (no default IPv4 route). Set KYBER_PUBLIC_IF." >&2
    exit 1
  fi

  if [ ! -d "/sys/class/net/$ifc" ]; then
    echo "Detected public interface '$ifc' does not exist. Set KYBER_PUBLIC_IF." >&2
    exit 1
  fi

  printf '%s\n' "$ifc"
}

# Remove every INPUT jump into CHAIN, then attach for the current WAN NIC.
resync_input_jump() {
  local ipt_cmd="$1"
  local public_if="$2"
  local rule

  while IFS= read -r rule; do
    # shellcheck disable=SC2086
    $ipt_cmd -D ${rule#-A }
  done < <($ipt_cmd -S INPUT 2>/dev/null | @awk@ -v chain="$CHAIN" '
    $1 == "-A" && $0 ~ ("-j " chain "$") { print }
  ' || true)

  $ipt_cmd -I INPUT 1 -i "$public_if" -j "$CHAIN"
}

ensure_chain() {
  local ipt_cmd="$1"

  if $ipt_cmd -L "$CHAIN" -n >/dev/null 2>&1; then
    $ipt_cmd -F "$CHAIN"
  else
    $ipt_cmd -N "$CHAIN"
  fi

  # Established/related only. No public SSH: Tailscale owns remote access.
  $ipt_cmd -A "$CHAIN" -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT
  # IPv6 requires ICMPv6 (NDP, Router Advertisements, Path MTU Discovery) for
  # link connectivity and direct IPv6 Tailscale peers.
  if [ "$ipt_cmd" = "ip6t" ]; then
    $ipt_cmd -A "$CHAIN" -p ipv6-icmp -j ACCEPT
  fi
  # Tailscale direct UDP: without it peers behind NAT fall back to DERP relays.
  $ipt_cmd -A "$CHAIN" -p udp --dport 41641 -j ACCEPT
  $ipt_cmd -A "$CHAIN" -j DROP
}

if ! tailscale_interface_up; then
  echo "Skipping firewall lockdown: $TAILSCALE_IF is not up yet (avoiding SSH lockout before Tailscale joins)."
  exit 0
fi

if [ "$MANAGE_UFW" = "1" ]; then
  converge_ufw
fi

PUBLIC_IF="$(detect_public_if)"

echo "Converging firewall on $PUBLIC_IF (IPv4 + IPv6)..."

ensure_chain ipt
resync_input_jump ipt "$PUBLIC_IF"

ensure_chain ip6t
resync_input_jump ip6t "$PUBLIC_IF"

echo "Firewall enabled: WAN $PUBLIC_IF drops new ingress except Tailscale UDP 41641 (SSH via Tailscale only)."
echo "Tailscale, k3s, and container traffic on other interfaces are unaffected."
