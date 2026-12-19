#!/usr/bin/env bash
# Copy dcg config and custom packs (atomic writes break symlinks)
# Usage: activate.sh <config_toml> [packs_dir]
set -euo pipefail
CONFIG_TOML="$1"
PACKS_DIR="${2:-}"

mkdir -p ~/.config/dcg/packs
cp -f "$CONFIG_TOML" ~/.config/dcg/config.toml
chmod 644 ~/.config/dcg/config.toml

if [ -n "$PACKS_DIR" ] && [ -d "$PACKS_DIR" ]; then
  for pack in "$PACKS_DIR"/*.yaml; do
    [ -e "$pack" ] || continue
    dest="$HOME/.config/dcg/packs/$(basename "$pack")"
    cp -f "$pack" "$dest"
    chmod 644 "$dest"
  done
fi
