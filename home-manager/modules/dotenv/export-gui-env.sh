#!/usr/bin/env bash
# @launchctl@ and @printer@ are substituted by pkgs.replaceVars.
# GUI apps (CodexBar and friends) are started by launchd, not by a shell, so they
# never see the .env values that _hm_load_env_file exports into fish/bash/zsh.
# `launchctl setenv` puts every parsed assignment in the GUI session; apps pick
# them up on next launch. Values are never written to activation output.
set -euo pipefail

LAUNCHCTL="@launchctl@"
PRINTER="@printer@"

# launchd keeps a value until it is unset, and the printer never emits Doppler
# CLI auth/scope on macOS or daemon-only Surplus primary keys, so clear any
# earlier export: GUI apps and the shells they spawn must resolve Doppler
# through the personal login and never receive Surplus primary credentials.
for key in DOPPLER_TOKEN DOPPLER_PROJECT DOPPLER_CONFIG DOPPLER_ENVIRONMENT \
  SURPLUS_BULK_PRIMARY_API_KEY SURPLUS_BULK_PRIMARY_API_KEYS; do
  "$LAUNCHCTL" unsetenv "$key"
done

env_file=""
for candidate in "${DOTFILES_ENV_FILE:-}" "$HOME/dotfiles/.env" "$HOME/.env"; do
  [ -n "$candidate" ] || continue
  if [ -f "$candidate" ]; then
    env_file="$candidate"
    break
  fi
done
if [ -n "$env_file" ]; then
  while IFS= read -r line || [ -n "$line" ]; do
    line="${line#"${line%%[![:space:]]*}"}"
    case "$line" in
    export[[:space:]]*)
      line="${line#export}"
      line="${line#"${line%%[![:space:]]*}"}"
      ;;
    esac
    case "$line" in
    *=*) ;;
    *) continue ;;
    esac
    key="${line%%=*}"
    key="${key%"${key##*[![:space:]]}"}"
    case "$key" in
    SURPLUS_BULK_PRIMARY_API_KEY_*)
      case "$key" in
      *[!A-Za-z0-9_]*) continue ;;
      esac
      "$LAUNCHCTL" unsetenv "$key"
      ;;
    esac
  done <"$env_file"
fi

while IFS= read -r assignment; do
  [ -n "$assignment" ] || continue
  key="${assignment%%=*}"
  value="${assignment#*=}"

  "$LAUNCHCTL" setenv "$key" "$value"
  echo "Exported $key to the GUI session"
done <<EOF
$(sh "$PRINTER")
EOF
