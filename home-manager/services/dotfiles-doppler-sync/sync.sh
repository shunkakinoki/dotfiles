#!/usr/bin/env bash
# Sync Doppler secrets (dotfiles/prd) into $HOME/dotfiles/.env atomically.
# Only replaces .env when the filtered output actually changes so path units
# watching .env (for example cliproxyapi-env-reload.path) do not reload on no-ops.
set -euo pipefail

DOPPLER_BIN="@doppler@"
BASH_BIN="@bash@"
CMP_BIN="@cmp@"
CHMOD_BIN="@chmod@"
ENV_BIN="@env@"
MV_BIN="@mv@"
MKTEMP_BIN="@mktemp@"
RM_BIN="@rm@"
TR_BIN="@tr@"
UNAME_BIN="@uname@"
FLOCK_BIN="@flock@"

home_dir="${HOME:?HOME must be set}"
token_file="${DOTFILES_DOPPLER_TOKEN_FILE:-$home_dir/.config/doppler/dotfiles-prd.token}"
dotfiles_dir="${DOTFILES_DIR:-$home_dir/dotfiles}"
env_file="$dotfiles_dir/.env"
filter_script="$dotfiles_dir/scripts/filter-host-env.sh"

if [ -n "${DOTFILES_DOPPLER_SYNC_LOCK:-}" ]; then
  lock_file="$DOTFILES_DOPPLER_SYNC_LOCK"
elif [ -n "${XDG_RUNTIME_DIR:-}" ]; then
  lock_file="$XDG_RUNTIME_DIR/dotfiles-doppler-sync.lock"
else
  lock_file="$dotfiles_dir/.dotfiles-doppler-sync.lock"
fi

# Clean no-op if the token file is absent (mirrors systemd ConditionPathExists).
if [ ! -r "$token_file" ]; then
  exit 0
fi

# Serialize concurrent runs; skip cleanly if another sync is already active.
exec 9>"$lock_file"
if ! "$FLOCK_BIN" -n 9; then
  exit 0
fi

token="$("$TR_BIN" -d '[:space:]' <"$token_file")"
if [ -z "$token" ]; then
  exit 0
fi

if [ ! -f "$filter_script" ]; then
  printf 'dotfiles-doppler-sync: missing filter script: %s\n' "$filter_script" >&2
  exit 1
fi

host_name="${HOST:-$("$UNAME_BIN" -n)}"
host_name="${host_name%%.*}"

umask 077
tmp_file="$("$MKTEMP_BIN" "$dotfiles_dir/.env.doppler-sync.XXXXXX")"
cleanup() {
  "$RM_BIN" -f "$tmp_file"
}
trap cleanup EXIT

"$CHMOD_BIN" 600 "$tmp_file"

"$ENV_BIN" -u DOPPLER_PROJECT -u DOPPLER_CONFIG DOPPLER_TOKEN="$token" \
  "$DOPPLER_BIN" secrets download --project dotfiles --config prd --format env --no-file |
  "$BASH_BIN" "$filter_script" "$host_name" >"$tmp_file"

if [ ! -s "$tmp_file" ]; then
  printf 'dotfiles-doppler-sync: empty env payload; keeping existing .env\n' >&2
  exit 1
fi

"$CHMOD_BIN" 600 "$tmp_file"

if [ -f "$env_file" ] && "$CMP_BIN" -s "$tmp_file" "$env_file"; then
  exit 0
fi

"$MV_BIN" -f "$tmp_file" "$env_file"
trap - EXIT
