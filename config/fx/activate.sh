#!/usr/bin/env bash
# Install the managed fx hook file and enable fx hooks.
# fx reads user hooks from $FX_HOME/hooks.json (default ~/.fx) in Claude Code format,
# refuses hook files that are group- or world-writable, and ignores them unless
# experimental.hooks is on in settings.json. Profile hooks also need a trust approval
# keyed to the file's hash, so every change to hooks.json needs a fresh approval.
# Usage: activate.sh <hooks_json> <fx_bin>
set -euo pipefail
umask 077
HOOKS_JSON="$1"
FX_BIN="$2"
FX_DIR="${FX_HOME:-$HOME/.fx}"

install -d -m 700 "$FX_DIR"
# Replace atomically so a running fx session never reads a partial file without the guards.
tmp=$(mktemp "$FX_DIR/hooks.json.XXXXXX")
trust_dir=""
trap 'rm -f "$tmp"; [ -z "$trust_dir" ] || rm -rf "$trust_dir"' EXIT
cp -f "$HOOKS_JSON" "$tmp"
chmod 600 "$tmp"
mv -f "$tmp" "$FX_DIR/hooks.json"

# fx config set merges into settings.json under fx's own settings lock.
FX_HOME="$FX_DIR" "$FX_BIN" config set experimental.hooks true >/dev/null

# `fx hook trust` also trusts the current folder's repo hooks; an empty non-repo
# folder limits the approval to the person's own hook files.
trust_dir=$(mktemp -d)
(cd "$trust_dir" && FX_HOME="$FX_DIR" "$FX_BIN" hook trust </dev/null >/dev/null)
