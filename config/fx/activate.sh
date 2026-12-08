#!/usr/bin/env bash
# Install the managed fx hook file.
# fx reads user hooks from $FX_HOME/hooks.json (default ~/.fx) in Claude Code format,
# and refuses hook files that are group- or world-writable.
# Usage: activate.sh <hooks_json>
set -euo pipefail
umask 077
HOOKS_JSON="$1"
FX_DIR="${FX_HOME:-$HOME/.fx}"

install -d -m 700 "$FX_DIR"
cp -f "$HOOKS_JSON" "$FX_DIR/hooks.json"
chmod 600 "$FX_DIR/hooks.json"
