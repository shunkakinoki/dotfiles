#!/usr/bin/env bash
set -euo pipefail
@hyprctl@ clients -j | @jq@ -r '.[].address' | while read -r addr; do
  @hyprctl@ dispatch "hl.dsp.window.close({ window = 'address:$addr' })" || true
done
