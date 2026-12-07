#!/usr/bin/env bash
# Install declarative OpenSSH hardening drop-in for Andor.
set -euo pipefail
export PATH="/usr/sbin:/usr/bin:/sbin:/bin:${PATH:-}"

DROP_IN_DIR="${SSHD_CONFIG_DIR:-/etc/ssh/sshd_config.d}"
DROP_IN_FILE="${DROP_IN_DIR}/00-andor-hardening.conf"
MARKER_BEGIN="# BEGIN andor-hardening"
MARKER_END="# END andor-hardening"

SUDO_CMD=""
if command -v sudo >/dev/null 2>&1; then
  SUDO_CMD="sudo"
elif [ -x /run/wrappers/bin/sudo ]; then
  SUDO_CMD="/run/wrappers/bin/sudo"
elif [ -x /usr/bin/sudo ]; then
  SUDO_CMD="/usr/bin/sudo"
elif command -v doas >/dev/null 2>&1; then
  SUDO_CMD="doas"
elif [ "$(id -u)" -ne 0 ]; then
  echo "sshd hardening requires root privileges." >&2
  exit 1
fi

run_root() {
  if [ -n "$SUDO_CMD" ]; then
    "$SUDO_CMD" "$@"
  else
    "$@"
  fi
}

CONTENT=$(
  cat <<EOF
${MARKER_BEGIN}
PasswordAuthentication no
KbdInteractiveAuthentication no
PermitEmptyPasswords no
PermitRootLogin no
PubkeyAuthentication yes
AllowUsers ubuntu
MaxAuthTries 3
AuthenticationMethods publickey
X11Forwarding no
AllowAgentForwarding no
PermitTunnel no
LoginGraceTime 30
ClientAliveInterval 300
ClientAliveCountMax 2
KexAlgorithms sntrup761x25519-sha512@openssh.com,curve25519-sha256,curve25519-sha256@libssh.org
Ciphers chacha20-poly1305@openssh.com,aes256-gcm@openssh.com,aes128-gcm@openssh.com
MACs hmac-sha2-512-etm@openssh.com,hmac-sha2-256-etm@openssh.com,umac-128-etm@openssh.com
${MARKER_END}
EOF
)

if [ -f "$DROP_IN_FILE" ] && printf '%s\n' "$CONTENT" | cmp -s - "$DROP_IN_FILE"; then
  echo "sshd hardening already up to date at $DROP_IN_FILE"
  exit 0
fi

echo "Installing sshd hardening drop-in at $DROP_IN_FILE..."
BACKUP_DIR=$(mktemp -d)
trap 'rm -rf "$BACKUP_DIR"' EXIT
if [ -f "$DROP_IN_FILE" ]; then
  cp -p "$DROP_IN_FILE" "$BACKUP_DIR/"
fi

restore() {
  run_root rm -f "$DROP_IN_FILE"
  if [ -f "$BACKUP_DIR/$(basename "$DROP_IN_FILE")" ]; then
    run_root cp -p "$BACKUP_DIR/$(basename "$DROP_IN_FILE")" "$DROP_IN_FILE"
  fi
}

run_root mkdir -p "$DROP_IN_DIR"
STAGED="${DROP_IN_DIR}/.andor-hardening.tmp"
printf '%s\n' "$CONTENT" | run_root tee "$STAGED" >/dev/null
run_root chmod 0644 "$STAGED"
run_root mv -f "$STAGED" "$DROP_IN_FILE"

if run_root sshd -t; then
  if command -v systemctl >/dev/null 2>&1; then
    if ! run_root systemctl reload ssh 2>/dev/null && ! run_root systemctl reload sshd 2>/dev/null; then
      echo "Failed to reload ssh/sshd after writing $DROP_IN_FILE; restoring previous drop-in." >&2
      restore
      exit 1
    fi
  fi
  echo "sshd hardening applied."
else
  echo "sshd -t failed after writing $DROP_IN_FILE; restoring previous drop-in." >&2
  restore
  exit 1
fi
