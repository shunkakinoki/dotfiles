#!/usr/bin/env bash
# Copy Gemini settings.json if it doesn't already exist
# Usage: activate.sh <settings_json>
set -euo pipefail
umask 077
SETTINGS_JSON="$1"

install -d -m 700 "$HOME/.gemini"
if [ ! -f "$HOME/.gemini/settings.json" ]; then
  cp -f "$SETTINGS_JSON" "$HOME/.gemini/settings.json"
fi
chmod 600 "$HOME/.gemini/settings.json"
