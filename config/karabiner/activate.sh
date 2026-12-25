#!/usr/bin/env bash
# Install karabiner.json as a writable file that Karabiner-Elements can save to.
# A later change to the managed file is installed only while the live file still
# matches the copy installed last, so edits made in the settings app survive.
#
# Usage: activate.sh <managed_json> <jq_bin> <live_json> <installed_json>
set -euo pipefail

MANAGED="$1"
JQ_BIN="$2"
LIVE="$3"
INSTALLED="$4"

# Karabiner reformats the file when it saves, so compare content, not bytes.
same_json() {
  local left right
  left="$("$JQ_BIN" -S . "$1" 2>/dev/null)" || return 1
  right="$("$JQ_BIN" -S . "$2" 2>/dev/null)" || return 1
  [ -n "$left" ] && [ "$left" = "$right" ]
}

# Rename into place: Karabiner watches the live file and must not read half of it.
install_copy() {
  local dest="$1" temp
  mkdir -p "$(dirname "$dest")"
  temp="$(mktemp "${dest}.XXXXXX")"
  cat "$MANAGED" >"$temp"
  chmod 600 "$temp"
  mv -f "$temp" "$dest"
}

if [ -L "$LIVE" ] || [ ! -e "$LIVE" ]; then
  install_copy "$LIVE"
elif ! same_json "$LIVE" "$MANAGED"; then
  if same_json "$MANAGED" "$INSTALLED"; then
    exit 0
  fi
  if ! same_json "$LIVE" "$INSTALLED"; then
    echo "Warning: $LIVE has local edits, so the newer dotfiles version was not installed. Copy the edits to config/karabiner/karabiner.json to keep them, or delete the live file to take the dotfiles version." >&2
    exit 0
  fi
  install_copy "$LIVE"
fi

install_copy "$INSTALLED"
