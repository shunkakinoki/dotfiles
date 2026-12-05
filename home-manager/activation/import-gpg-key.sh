#!/usr/bin/env bash
# Import GPG key from agenix-encrypted file
# Usage: import-gpg-key.sh <gpg_secret_file> <identity_key> <rage_bin> <gpg_bin> <key_fingerprint>
set -euo pipefail
GPG_SECRET_FILE="$1"
IDENTITY_KEY="$2"
RAGE_BIN="$3"
GPG_BIN="$4"
KEY_FINGERPRINT="$5"
umask 077

if [[ ! -f $GPG_SECRET_FILE ]]; then
  exit 0
fi

if "$GPG_BIN" --list-secret-keys 2>/dev/null | grep -q "$KEY_FINGERPRINT"; then
  exit 0
fi

if [[ ! -f $IDENTITY_KEY || ! -r $IDENTITY_KEY ]]; then
  echo "Warning: GPG decryption identity unavailable at $IDENTITY_KEY; skipping optional GPG key import" >&2
  exit 0
fi

echo "Importing GPG key from agenix..."
rage_err=$(mktemp)
trap 'rm -f "$rage_err"' EXIT
if ! key=$("$RAGE_BIN" -d -i "$IDENTITY_KEY" "$GPG_SECRET_FILE" 2>"$rage_err"); then
  # New hosts (e.g. CI boxes) are not recipients of the secret until their key is added.
  if grep -q "No matching keys found" "$rage_err"; then
    echo "Warning: $IDENTITY_KEY is not a recipient of $GPG_SECRET_FILE; skipping optional GPG key import" >&2
    exit 0
  fi
  cat "$rage_err" >&2
  exit 1
fi
printf '%s\n' "$key" | "$GPG_BIN" --batch --import
echo "GPG key imported successfully"
