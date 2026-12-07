#!/usr/bin/env bash
# Decrypt and deploy an agenix secret, replacing the destination when content changes.
# Usage: deploy-agenix-secret.sh <dest_path> <secret_file> <identity_key> <rage_bin>
set -euo pipefail
umask 077
DEST="$1"
SECRET_FILE="$2"
IDENTITY_KEY="$3"
RAGE_BIN="$4"

if [[ ! -f $SECRET_FILE ]]; then
  echo "Warning: Secret file not found at $SECRET_FILE" >&2
  exit 0
fi

DEST_DIR="$(dirname "$DEST")"
install -d -m 700 "$DEST_DIR"

TMP="$(mktemp "${DEST_DIR}/.agenix.XXXXXX")"
cleanup() {
  rm -f "$TMP"
}
trap cleanup EXIT

echo "Deploying secret from agenix..."
if ! "$RAGE_BIN" -d -i "$IDENTITY_KEY" "$SECRET_FILE" -o "$TMP" 2>/dev/null; then
  echo "Warning: SSH key not authorized to decrypt - skipping" >&2
  exit 0
fi

chmod 0600 "$TMP"

if [[ -f $DEST ]] && cmp -s "$TMP" "$DEST"; then
  chmod 0600 "$DEST"
  echo "Secret already up to date"
  exit 0
fi

# Atomic same-filesystem replace into the destination directory
mv -f "$TMP" "$DEST"
trap - EXIT
chmod 0600 "$DEST"
echo "Secret deployed successfully"
