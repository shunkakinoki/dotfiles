#!/usr/bin/env bash
# shellcheck disable=SC2329,SC2016

Describe 'home-manager/services/firewall/activate.sh'
SCRIPT="$PWD/home-manager/services/firewall/activate.sh"

Describe 'script properties'
It 'uses bash shebang'
When run bash -c "head -1 '$SCRIPT'"
The output should include '#!/usr/bin/env bash'
End

It 'uses strict mode'
When run bash -c "head -5 '$SCRIPT'"
The output should include 'set -euo pipefail'
End
End

Describe 'sudo detection'
It 'checks for sudo command'
When run bash -c "grep 'command -v sudo' '$SCRIPT'"
The output should include 'command -v sudo'
End

It 'checks NixOS wrapper path'
When run bash -c "grep '/run/wrappers/bin/sudo' '$SCRIPT'"
The output should include '/run/wrappers/bin/sudo'
End
End

Describe 'firewall configuration'
It 'defines a custom iptables chain name'
When run bash -c "grep 'CHAIN=' '$SCRIPT'"
The output should include 'kyber-firewall'
End

It 'detects the public interface from the default route'
When run bash -c "grep 'route show default' '$SCRIPT'"
The output should include 'route show default'
End

It 'allows KYBER_PUBLIC_IF override'
When run bash -c "grep 'KYBER_PUBLIC_IF' '$SCRIPT'"
The output should include 'KYBER_PUBLIC_IF'
End

It 'allows established connections'
When run bash -c "grep 'ESTABLISHED,RELATED' '$SCRIPT'"
The output should include 'ESTABLISHED,RELATED'
End

It 'does not allow public SSH on the WAN chain'
When run bash -c "grep -E 'dport[[:space:]]+22' '$SCRIPT' || true"
The output should equal ''
End

It 'allows Tailscale direct UDP on the WAN chain'
When run bash -c "grep -- '-p udp --dport 41641 -j ACCEPT' '$SCRIPT'"
The output should include 'dport 41641'
End

It 'drops other traffic'
When run bash -c "grep -- '-j DROP' '$SCRIPT'"
The output should include 'DROP'
End

It 'reconverges by flushing the chain'
When run bash -c "grep -- '-F \"\$CHAIN\"' '$SCRIPT'"
The output should include '-F'
End

It 'programs ip6tables as well as iptables'
When run bash -c "grep '@ip6tables@' '$SCRIPT' && grep 'ensure_chain ip6t' '$SCRIPT'"
The output should include '@ip6tables@'
The output should include 'ensure_chain ip6t'
End

It 'allows essential ICMPv6 on the IPv6 WAN chain'
When run grep -- '-p ipv6-icmp -j ACCEPT' "$SCRIPT"
The status should be success
The output should include 'ipv6-icmp'
End

It 'uses nix-substituted iptables and ip paths'
When run bash -c "grep '@iptables@' '$SCRIPT' && grep '@ip@' '$SCRIPT'"
The output should include '@iptables@'
The output should include '@ip@'
End

It 'uses nix-substituted awk'
When run grep '@awk@' "$SCRIPT"
The output should include '@awk@'
End
End

Describe 'Tailscale-only UFW and WAN lockdown behavior'
setup_fw_harness() {
  FW_TMP="$(mktemp -d)"
  mkdir -p "$FW_TMP/bin"
  : >"$FW_TMP/calls.log"

  cat >"$FW_TMP/bin/sudo" <<'EOF'
#!/usr/bin/env bash
exec "$@"
EOF

  cat >"$FW_TMP/bin/iptables" <<'EOF'
#!/usr/bin/env bash
printf 'iptables %s\n' "$*" >>"$FW_CALL_LOG"
if [ "${1:-}" = "-L" ]; then
  exit 1
fi
exit 0
EOF

  cat >"$FW_TMP/bin/ip6tables" <<'EOF'
#!/usr/bin/env bash
printf 'ip6tables %s\n' "$*" >>"$FW_CALL_LOG"
if [ "${1:-}" = "-L" ]; then
  exit 1
fi
exit 0
EOF

  cat >"$FW_TMP/bin/ip" <<'EOF'
#!/usr/bin/env bash
if [ "${1:-}" = "-o" ] && [ "${2:-}" = "link" ] && [ "${3:-}" = "show" ]; then
  if [ "${MOCK_TAILSCALE_UP:-1}" = "1" ]; then
    printf '4: tailscale0: <POINTOPOINT,MULTICAST,NOARP,UP,LOWER_UP> mtu 1280 state UNKNOWN\n'
    exit 0
  fi
  if [ "${MOCK_TAILSCALE_UP:-1}" = "down" ]; then
    printf '4: tailscale0: <POINTOPOINT,MULTICAST,NOARP> mtu 1280 state DOWN\n'
    exit 0
  fi
  exit 1
fi
if [ "${1:-}" = "-4" ] && [ "${2:-}" = "route" ]; then
  printf 'default via 192.0.2.1 dev eth0 proto dhcp\n'
  exit 0
fi
exit 0
EOF

  cat >"$FW_TMP/bin/ufw" <<'EOF'
#!/usr/bin/env bash
printf 'ufw %s\n' "$*" >>"$FW_CALL_LOG"
exit 0
EOF

  chmod +x "$FW_TMP/bin/"*

  sed \
    -e "s|@iptables@|$FW_TMP/bin/iptables|g" \
    -e "s|@ip6tables@|$FW_TMP/bin/ip6tables|g" \
    -e "s|@ip@|$FW_TMP/bin/ip|g" \
    -e "s|@awk@|$(command -v awk)|g" \
    -e "s|@manageUfw@|1|g" \
    "$SCRIPT" >"$FW_TMP/activate.sh"
  chmod +x "$FW_TMP/activate.sh"
}

cleanup_fw_harness() {
  rm -rf "$FW_TMP"
}

Before 'setup_fw_harness'
After 'cleanup_fw_harness'

It 'skips lockdown cleanly when tailscale0 does not exist'
When run bash -c '
      FW_CALL_LOG="'"$FW_TMP"'/calls.log" MOCK_TAILSCALE_UP=0 WAN_PUBLIC_IF=eth0 PATH="'"$FW_TMP"'/bin:$PATH" bash "'"$FW_TMP"'/activate.sh"
      [ ! -s "'"$FW_TMP"'/calls.log" ] || { cat "'"$FW_TMP"'/calls.log"; exit 1; }
    '
The status should be success
The output should include 'Skipping firewall lockdown: tailscale0 is not up yet'
End

It 'skips lockdown cleanly when tailscale0 is DOWN'
When run bash -c '
      FW_CALL_LOG="'"$FW_TMP"'/calls.log" MOCK_TAILSCALE_UP=down WAN_PUBLIC_IF=eth0 PATH="'"$FW_TMP"'/bin:$PATH" bash "'"$FW_TMP"'/activate.sh"
      [ ! -s "'"$FW_TMP"'/calls.log" ] || { cat "'"$FW_TMP"'/calls.log"; exit 1; }
    '
The status should be success
The output should include 'Skipping firewall lockdown: tailscale0 is not up yet'
End

It 'converges Tailscale-only UFW and WAN iptables when tailscale0 is UP and manageUfw=1'
When run bash -c '
      FW_CALL_LOG="'"$FW_TMP"'/calls.log" MOCK_TAILSCALE_UP=1 WAN_PUBLIC_IF=eth0 UFW_BIN="'"$FW_TMP"'/bin/ufw" PATH="'"$FW_TMP"'/bin:$PATH" bash "'"$FW_TMP"'/activate.sh" >/dev/null
      grep -Fxq "ufw default deny incoming" "'"$FW_TMP"'/calls.log" || exit 1
      grep -Fxq "ufw default allow outgoing" "'"$FW_TMP"'/calls.log" || exit 2
      grep -Fq "ufw allow 41641/udp" "'"$FW_TMP"'/calls.log" || exit 3
      grep -Fq "ufw allow in on tailscale0" "'"$FW_TMP"'/calls.log" || exit 4
      grep -Fxq "ufw --force enable" "'"$FW_TMP"'/calls.log" || exit 5
      grep -Fxq "ufw --force delete allow 22/tcp" "'"$FW_TMP"'/calls.log" || exit 6
      grep -Fxq "ufw --force delete limit 22/tcp" "'"$FW_TMP"'/calls.log" || exit 7
      grep -Fxq "ufw --force delete allow 80/tcp" "'"$FW_TMP"'/calls.log" || exit 8
      grep -Fxq "ufw --force delete allow 443/tcp" "'"$FW_TMP"'/calls.log" || exit 9
      grep -Fxq "ufw --force delete allow 8317/tcp" "'"$FW_TMP"'/calls.log" || exit 10
      grep -Fxq "ufw --force delete allow 3307/tcp" "'"$FW_TMP"'/calls.log" || exit 11
      grep -Fxq "ufw --force delete allow 5432/tcp" "'"$FW_TMP"'/calls.log" || exit 12
      ! grep -Eq "^ufw (allow|limit) (22|80|443|8317|3307|5432)(/tcp)?([[:space:]]|$)" "'"$FW_TMP"'/calls.log" || exit 13
      grep -Fq "iptables -I INPUT 1 -i eth0 -j kyber-firewall" "'"$FW_TMP"'/calls.log" || exit 14
      grep -Fq "ip6tables -I INPUT 1 -i eth0 -j kyber-firewall" "'"$FW_TMP"'/calls.log" || exit 15
      echo ok
    '
The status should be success
The output should equal 'ok'
End

It 'skips UFW cleanly when ufw is not installed while still converging WAN iptables'
When run bash -c '
      out=$(FW_CALL_LOG="'"$FW_TMP"'/calls.log" MOCK_TAILSCALE_UP=1 WAN_PUBLIC_IF=eth0 UFW_BIN="" PATH="'"$FW_TMP"'/bin:$PATH" bash "'"$FW_TMP"'/activate.sh")
      printf "%s\n" "$out" | grep -Fq "Skipping UFW convergence: ufw is not installed." || exit 1
      ! grep -Fq "ufw " "'"$FW_TMP"'/calls.log" || exit 2
      grep -Fq "iptables -I INPUT 1 -i eth0 -j kyber-firewall" "'"$FW_TMP"'/calls.log" || exit 3
      echo ok
    '
The status should be success
The output should equal 'ok'
End

It 'does not invoke ufw when manageUfw=0 (e.g. kyber with k3s)'
When run bash -c '
      FW_CALL_LOG="'"$FW_TMP"'/calls.log" MOCK_TAILSCALE_UP=1 FIREWALL_MANAGE_UFW=0 WAN_PUBLIC_IF=eth0 UFW_BIN="'"$FW_TMP"'/bin/ufw" PATH="'"$FW_TMP"'/bin:$PATH" bash "'"$FW_TMP"'/activate.sh" >/dev/null
      ! grep -Fq "ufw " "'"$FW_TMP"'/calls.log" || exit 1
      grep -Fq "iptables -I INPUT 1 -i eth0 -j kyber-firewall" "'"$FW_TMP"'/calls.log" || exit 2
      echo ok
    '
The status should be success
The output should equal 'ok'
End
End
End
