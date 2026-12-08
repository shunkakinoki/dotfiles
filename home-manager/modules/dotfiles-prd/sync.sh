#!/usr/bin/env bash
# Sync ~/dotfiles/.env from Doppler dotfiles/prd using an agenix-decrypted
# read-only service token, filtering host-inappropriate keys via
# filter-host-env.sh, rewriting atomically (0600) only on actual changes, and
# hot-reloading cliproxyapi.service when secrets change.
set -euo pipefail

strip_quotes() {
  local value="$1"
  value="${value%\"}"
  value="${value#\"}"
  value="${value%\'}"
  value="${value#\'}"
  printf '%s' "$value"
}

file_mode() {
  stat -c '%a' "$1" 2>/dev/null || stat -f '%Lp' "$1" 2>/dev/null || true
}

host_name="${1:-${HOST:-$(hostname 2>/dev/null || echo '')}}"
host_name="${host_name%%.*}"

agenix_env="${DOTFILES_PRD_ENV_FILE:-${HOME}/.config/agenix/dotfiles-prd.env}"
target_env="${DOTFILES_ENV_FILE:-${HOME}/dotfiles/.env}"
filter_script="${FILTER_HOST_ENV_SCRIPT:-@filter_host_env@}"
doppler_bin="${DOPPLER_BIN:-@doppler@}"
systemctl_bin="${SYSTEMCTL_BIN:-@systemctl@}"
project="${DOTFILES_DOPPLER_PROJECT:-dotfiles}"
config="${DOTFILES_DOPPLER_CONFIG:-prd}"

# Prefer the dedicated dotfiles-prd agenix token over any ambient DOPPLER_TOKEN
# (fleet shells export agents/prd's DOPPLER_TOKEN into the environment).
doppler_token=""
if [ -r "$agenix_env" ]; then
  doppler_token="$(sed -n 's/^DOPPLER_TOKEN=//p' "$agenix_env" | head -n 1)"
  doppler_token="$(strip_quotes "$doppler_token")"
fi
if [ -z "$doppler_token" ]; then
  doppler_token="${DOPPLER_TOKEN:-}"
fi

if [ -z "$doppler_token" ]; then
  echo "dotfiles-doppler-sync: missing DOPPLER_TOKEN (checked env and ${agenix_env})" >&2
  exit 1
fi

target_dir="$(dirname "$target_env")"
mkdir -p "$target_dir"

umask 077
tmp_config_dir="$(mktemp -d "${TMPDIR:-/tmp}/dotfiles-doppler-cfg.XXXXXX")"
tmp_raw="${tmp_config_dir}/raw.env"
tmp_filtered="$(mktemp "${target_dir}/.env.doppler-sync.XXXXXX")"
trap 'rm -rf "$tmp_config_dir" "$tmp_filtered"' EXIT

DOPPLER_TOKEN="$doppler_token" \
  DOPPLER_CONFIG_DIR="$tmp_config_dir" \
  "$doppler_bin" secrets download \
  --project "$project" \
  --config "$config" \
  --format env \
  --no-file >"$tmp_raw"

bash "$filter_script" "$host_name" <"$tmp_raw" >"$tmp_filtered"

if [ ! -s "$tmp_filtered" ] || ! grep -qE '^[A-Za-z_][A-Za-z0-9_]*=' "$tmp_filtered"; then
  echo "dotfiles-doppler-sync: refused empty or invalid Doppler payload for ${project}/${config}" >&2
  exit 1
fi

chmod 600 "$tmp_filtered"

if [ -f "$target_env" ] && cmp -s "$tmp_filtered" "$target_env"; then
  if [ "$(file_mode "$target_env")" != "600" ]; then
    chmod 600 "$target_env"
  fi
  exit 0
fi

mv -f "$tmp_filtered" "$target_env"

if [ -z "${DOTFILES_SKIP_CLIPROXY_RELOAD:-}" ] && [ -x "$systemctl_bin" ]; then
  "$systemctl_bin" --user try-reload-or-restart cliproxyapi.service >/dev/null 2>&1 || true
fi
