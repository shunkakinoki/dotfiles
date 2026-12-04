#!/usr/bin/env bash
set -euo pipefail

# Self-healing guard for Beskar root directory permissions and DNS/network daemons.
# Recovers automatically if a root-owned process strips execute bits on top-level
# directories (e.g. `chmod 600 /*`), which breaks non-root daemons like systemd-resolved.

ROOT_PREFIX="${ROOT_PREFIX:-}"

dir_mode() {
  local target="$1"
  local mode
  if mode=$(stat -c '%a' "$target" 2>/dev/null); then
    printf '%s\n' "$mode"
  else
    mode=$(stat -f '%Mp%Lp' "$target")
    printf '%s\n' "${mode#0}"
  fi
}

repaired=0

repair_dir() {
  local expected="$1"
  local rel="$2"
  local target="${ROOT_PREFIX}${rel}"
  [ -d "$target" ] || return 0
  [ ! -L "$target" ] || return 0
  local current
  current=$(dir_mode "$target")
  if [ "$current" != "$expected" ]; then
    echo "beskar-root-guard: restoring $target mode $current -> $expected"
    chmod "$expected" "$target"
    repaired=1
  fi
}

for d in /boot /cdrom /dev /etc /home /media /mnt /nix /opt /run /snap /srv /usr /usr/bin /usr/lib /usr/lib32 /usr/lib64 /usr/libx32 /usr/sbin /var; do
  repair_dir 755 "$d"
done

for d in /proc /sys; do
  repair_dir 555 "$d"
done

repair_dir 1777 /tmp
repair_dir 700 /root
repair_dir 700 /lost+found

if command -v systemctl >/dev/null 2>&1; then
  if [ "$repaired" -eq 1 ]; then
    systemctl reset-failed systemd-resolved.service systemd-networkd.socket systemd-networkd.service systemd-timesyncd.service >/dev/null 2>&1 || true
    systemctl restart systemd-resolved.service >/dev/null 2>&1 || true
    systemctl start systemd-networkd.socket systemd-networkd.service systemd-timesyncd.service >/dev/null 2>&1 || true
  elif ! systemctl is-active --quiet systemd-resolved.service; then
    echo "beskar-root-guard: systemd-resolved is inactive; restarting"
    systemctl reset-failed systemd-resolved.service >/dev/null 2>&1 || true
    systemctl restart systemd-resolved.service >/dev/null 2>&1 || true
  fi
fi
