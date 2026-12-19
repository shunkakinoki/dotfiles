#!/usr/bin/env bash
# Idempotently mask halt.target and poweroff.target on headless Linux hosts so
# stray halt/poweroff invocations cannot power down remote servers.
set -euo pipefail

# Skip in container/CI environments without a live systemd PID 1.
if [ ! -d /run/systemd/system ]; then
  exit 0
fi

SYSTEMCTL=""
for candidate in /usr/bin/systemctl /run/current-system/sw/bin/systemctl; do
  if [ -x "$candidate" ]; then
    SYSTEMCTL="$candidate"
    break
  fi
done
if [ -z "$SYSTEMCTL" ] && command -v systemctl >/dev/null 2>&1; then
  SYSTEMCTL="$(command -v systemctl)"
fi
if [ -z "$SYSTEMCTL" ]; then
  exit 0
fi

is_masked() {
  local state
  state="$("$SYSTEMCTL" is-enabled "$1" 2>/dev/null || true)"
  [ "$state" = "masked" ] || [ "$state" = "masked-runtime" ]
}

if is_masked halt.target && is_masked poweroff.target; then
  exit 0
fi

if [ "$(id -u)" -eq 0 ]; then
  "$SYSTEMCTL" mask halt.target poweroff.target >/dev/null 2>&1 || true
elif command -v sudo >/dev/null 2>&1 && sudo -n true >/dev/null 2>&1; then
  sudo -n "$SYSTEMCTL" mask halt.target poweroff.target >/dev/null 2>&1 || true
fi
