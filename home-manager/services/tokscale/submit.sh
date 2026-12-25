#!/usr/bin/env bash
# Submit local usage data to Tokscale. Schedule: see README.md.
set -euo pipefail

# Workaround for junhoyeo/tokscale#1002: the Rust binary's TLS stack cannot
# locate NixOS CA certs without an explicit pointer.
export SSL_CERT_FILE=/etc/ssl/certs/ca-certificates.crt

# tokscale is installed as a bun global (see modules/npm-globals). Invoke its
# entrypoint through bun so we do not depend on `node` being on PATH (bin.js
# uses an `env node` shebang).
TOKSCALE_BIN="${HOME}/.bun/install/global/node_modules/tokscale/bin.js"
if [ ! -f "$TOKSCALE_BIN" ]; then
  echo "tokscale not installed at ${TOKSCALE_BIN}, skipping"
  exit 0
fi

# Native sync handles ordinary increments. The managed helper bootstraps missing
# or over-limit caches through verified date chunks without changing Tokscale.
CURSOR_SYNC_SCRIPT="${1:-$(dirname "${BASH_SOURCE[0]}")/sync-cursor.py}"
cursor_status=0
if timeout 900 python3 "$CURSOR_SYNC_SCRIPT" "$TOKSCALE_BIN" </dev/null; then
  :
else
  cursor_status=$?
  echo "Cursor sync incomplete; uploading available data before reporting failure" >&2
fi

# Antigravity IDE usage is pull-based: `submit` only reads the local
# antigravity-cache, which stays empty unless this sync runs while an
# Antigravity language server is up. It exits 0 with an empty cache when the IDE
# is closed or absent, so it never blocks the submit below.
if ! timeout 300 bun "$TOKSCALE_BIN" antigravity sync </dev/null; then
  echo "Antigravity sync failed; submit will use the existing cache" >&2
fi

# VM Pool usage goes to its own Tokscale device, so it never enters the host's
# submit below.
vm_pool_status=0
if [ -n "${VM_POOL_SUBMIT:-}" ]; then
  if bash "$VM_POOL_SUBMIT" "$TOKSCALE_BIN" </dev/null; then
    :
  else
    vm_pool_status=$?
    echo "VM Pool submit failed; submitting this host's usage before reporting failure" >&2
  fi
fi

# stdin from /dev/null keeps submit non-interactive (skips the "star the repo"
# prompt seen on a TTY).
#
# Every submit rereads the live OpenCode and Devin SQLite stores in full:
# Tokscale does not cache a store that is written during the scan, and saves its
# cache only after the whole scan, so a run cut short uploads nothing and leaves
# the next one the same work. On a host under disk contention that is several
# gigabytes at 1-2 MB/s. Two hours plus the limits of the steps above still fits
# the three-hour timer slot.
submit_started="$(date +%s)"
timeout 7200 bun "$TOKSCALE_BIN" --no-spinner submit </dev/null
# io-pressure-gate.sh reads this. The start time, because usage written during
# the scan may not be in it.
if [ -n "${TOKSCALE_SUBMIT_STAMP:-}" ]; then
  mkdir -p "$(dirname "$TOKSCALE_SUBMIT_STAMP")"
  touch -d "@$submit_started" "$TOKSCALE_SUBMIT_STAMP"
fi
if [ "$cursor_status" -ne 0 ]; then
  exit "$cursor_status"
fi
exit "$vm_pool_status"
