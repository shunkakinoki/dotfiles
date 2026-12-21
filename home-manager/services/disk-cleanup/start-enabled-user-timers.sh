#!/usr/bin/env bash
set -uo pipefail

systemctl_bin="${1:-systemctl}"
if ! command -v "$systemctl_bin" >/dev/null 2>&1 && [ ! -x "$systemctl_bin" ]; then
  exit 0
fi

if ! units=$("$systemctl_bin" --user list-unit-files --type=timer --state=enabled --no-legend 2>/dev/null); then
  echo "Warning: could not list enabled user timers." >&2
  exit 0
fi

while read -r unit _; do
  [ -n "$unit" ] || continue
  "$systemctl_bin" --user start -- "$unit" || echo "Warning: could not start $unit" >&2
done <<<"$units"
