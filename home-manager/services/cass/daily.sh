#!/usr/bin/env bash
set -euo pipefail

CASS="$HOME/.local/bin/cass"
# cass is an opt-in local build (.local-binaries.txt), so hosts without it
# have nothing to sync.
if [ ! -e "$CASS" ]; then
  echo "cass binary not found at $CASS; skipping"
  exit 0
fi
if [ ! -x "$CASS" ]; then
  echo "cass at $CASS is not executable" >&2
  exit 1
fi
if [ -n "${CASS_DAILY_TIMEOUT_BIN:-}" ]; then
  TIMEOUT_BIN="$CASS_DAILY_TIMEOUT_BIN"
elif command -v timeout >/dev/null 2>&1; then
  TIMEOUT_BIN="$(command -v timeout)"
else
  echo "cass daily: timeout binary not found; refusing to run unbounded" >&2
  exit 1
fi
SYNC_TIMEOUT="${CASS_DAILY_SYNC_TIMEOUT:-60m}"

echo "$(date): starting cass daily sync"

status=0
"$TIMEOUT_BIN" --signal=TERM --kill-after=30s "$SYNC_TIMEOUT" \
  "$CASS" sources sync || status=$?

# cass exits 8 when any directory failed, which includes directories the peer
# does not have, and 12 when no source gave it anything. timeout exits 124 after
# TERM, or 137 when it had to KILL.
case "$status" in
0) echo "$(date): cass daily sync complete" ;;
8)
  echo "$(date): cass daily sync complete; some directories were missing or failed" >&2
  status=0
  ;;
124 | 137) echo "$(date): cass source sync cut off after $SYNC_TIMEOUT" >&2 ;;
*) echo "$(date): cass source sync failed with exit code $status" >&2 ;;
esac
exit "$status"
