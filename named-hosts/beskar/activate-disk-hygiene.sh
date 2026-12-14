#!/usr/bin/env bash
# Configure durable journald caps and tmpfiles.d age-based cleanup on Beskar.
set -euo pipefail

JOURNALD_DROP_IN="${BESKAR_JOURNALD_DROP_IN:-/etc/systemd/journald.conf.d/10-beskar-limits.conf}"
TMPFILES_CONF="${BESKAR_TMPFILES_CONF:-/etc/tmpfiles.d/99-beskar-tmp.conf}"
LEGACY_JOURNALD_DROP_IN="$(dirname "$JOURNALD_DROP_IN")/10-kyber-limits.conf"

write_if_changed() {
  local file="$1" content="$2"
  if [ -f "$file" ] && printf '%s\n' "$content" | cmp -s - "$file"; then
    return 1
  fi
  mkdir -p "$(dirname "$file")"
  printf '%s\n' "$content" >"$file"
  chmod 0644 "$file"
  echo "Wrote $file."
}

journald_content=$(
  cat <<'EOF'
[Journal]
Storage=persistent
SystemMaxUse=500M
RuntimeMaxUse=128M
MaxRetentionSec=3day
MaxFileSec=1day
EOF
)

tmpfiles_content=$(
  cat <<'EOF'
e /tmp - - - 2d
e /var/tmp - - - 3d
x /tmp/herdr*
x /tmp/tmux-*
x /tmp/ssh-*
x /tmp/systemd-*
x /tmp/merged-tree-host-lock
x /var/tmp/herdr*
x /var/tmp/tmux-*
x /var/tmp/ssh-*
x /var/tmp/systemd-*
x /var/tmp/merged-tree-host-lock
EOF
)

journald_changed=0
if write_if_changed "$JOURNALD_DROP_IN" "$journald_content"; then
  journald_changed=1
fi
if [ "$LEGACY_JOURNALD_DROP_IN" != "$JOURNALD_DROP_IN" ] && [ -e "$LEGACY_JOURNALD_DROP_IN" ]; then
  rm -f -- "$LEGACY_JOURNALD_DROP_IN"
  echo "Removed legacy $LEGACY_JOURNALD_DROP_IN."
  journald_changed=1
fi

write_if_changed "$TMPFILES_CONF" "$tmpfiles_content" || true

if [ "$journald_changed" -eq 1 ] && command -v systemctl >/dev/null 2>&1; then
  if ! systemctl reload-or-restart systemd-journald.service; then
    rm -f -- "$JOURNALD_DROP_IN"
    echo "Failed to reload or restart systemd-journald.service; removed $JOURNALD_DROP_IN for retry." >&2
    exit 1
  fi
  if command -v journalctl >/dev/null 2>&1; then
    journalctl --rotate --vacuum-size=500M --vacuum-time=3d >/dev/null 2>&1 || true
  fi
fi
