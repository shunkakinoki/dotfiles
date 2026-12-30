#!/usr/bin/env bash
# Sync proxy API keys (SURPLUS_*, BOUNDLESS_*, NVIDIA_API_KEY*, BOT_ACCOUNT_*_NVIDIA_API_KEY*)
# from Doppler (dotfiles/prd) into $HOME/.config/cliproxyapi/proxy-secrets.env
# atomically with 0600 permissions.
# Only runs on hosts provisioned with a read-only dotfiles/prd token; never
# falls back to agents/prd so inference spend keys stay out of agents/prd.
# Only replaces the file when filtered output changes so cliproxyapi-env-reload.path
# does not reload on no-ops.
set -euo pipefail

DOPPLER_BIN="@doppler@"
GREP_BIN="@grep@"
CMP_BIN="@cmp@"
CHMOD_BIN="@chmod@"
MKDIR_BIN="@mkdir@"
MV_BIN="@mv@"
MKTEMP_BIN="@mktemp@"
RM_BIN="@rm@"
SED_BIN="@sed@"
TR_BIN="@tr@"
HEAD_BIN="@head@"
FLOCK_BIN="@flock@"

home_dir="${HOME:?HOME must be set}"
token_file="${CLIPROXY_DOPPLER_TOKEN_FILE:-$home_dir/.config/doppler/cliproxy-dotfiles-prd.token}"
agenix_env="${DOTFILES_PRD_ENV_FILE:-$home_dir/.config/agenix/dotfiles-prd.env}"
output_dir="${CLIPROXY_PROXY_SECRETS_DIR:-$home_dir/.config/cliproxyapi}"
output_file="$output_dir/proxy-secrets.env"
project="${CLIPROXY_DOPPLER_PROJECT:-dotfiles}"
config="${CLIPROXY_DOPPLER_CONFIG:-prd}"

resolve_token() {
  local raw=""
  # Ignore ambient DOPPLER_TOKEN (systemd --user exports the host's agents/prd
  # token on Linux fleet hosts, which cannot read dotfiles/prd).
  if [ -n "${CLIPROXY_DOPPLER_TOKEN:-}" ]; then
    raw="$CLIPROXY_DOPPLER_TOKEN"
  elif [ -r "$token_file" ]; then
    raw="$(<"$token_file")"
  elif [ -r "$agenix_env" ]; then
    raw="$("$SED_BIN" -n 's/^DOPPLER_TOKEN=//p' "$agenix_env" | "$HEAD_BIN" -n 1)"
  fi
  raw="$(printf '%s' "$raw" | "$TR_BIN" -d '[:space:]')"
  raw="${raw%\"}"
  raw="${raw#\"}"
  raw="${raw%\'}"
  raw="${raw#\'}"
  printf '%s' "$raw"
}

token="$(resolve_token)"
if [ -z "$token" ]; then
  exit 0
fi

umask 077
"$MKDIR_BIN" -p "$output_dir"
"$CHMOD_BIN" 700 "$output_dir"

if [ -n "${CLIPROXY_PROXY_SECRETS_SYNC_LOCK:-}" ]; then
  lock_file="$CLIPROXY_PROXY_SECRETS_SYNC_LOCK"
elif [ -n "${XDG_RUNTIME_DIR:-}" ]; then
  lock_file="$XDG_RUNTIME_DIR/cliproxyapi-proxy-secrets-sync.lock"
else
  lock_file="$output_dir/.proxy-secrets-sync.lock"
fi

# Serialize concurrent runs; skip cleanly if another sync is already active.
exec 9>"$lock_file"
if ! "$FLOCK_BIN" -n 9; then
  exit 0
fi

raw_file="$("$MKTEMP_BIN" "$output_dir/.proxy-secrets.raw.XXXXXX")"
tmp_file="$("$MKTEMP_BIN" "$output_dir/.proxy-secrets.env.XXXXXX")"
cleanup() {
  "$RM_BIN" -f "$raw_file" "$tmp_file"
}
trap cleanup EXIT

"$CHMOD_BIN" 600 "$raw_file" "$tmp_file"

(
  unset DOPPLER_PROJECT DOPPLER_CONFIG
  export DOPPLER_TOKEN="$token"
  exec "$DOPPLER_BIN" secrets download --project "$project" --config "$config" --format env --no-file
) >"$raw_file"

if [ ! -s "$raw_file" ]; then
  printf 'cliproxyapi-proxy-secrets-sync: empty doppler payload; keeping existing proxy-secrets.env\n' >&2
  exit 1
fi

grep_rc=0
# Exclude SURPLUS_BILLING_* (telemetry/read-only billing keys) so only proxy
# inference keys enter proxy-secrets.env.
"$GREP_BIN" -E '^(SURPLUS_(API_KEY|API_KEYS|BULK_|UNTRUSTED_|DEEPSEEK_)|BOUNDLESS_|NVIDIA_API_KEY(S|_[A-Za-z0-9_]+)?=|BOT_ACCOUNT_[A-Za-z0-9_]+_NVIDIA_API_KEYS?=)' "$raw_file" >"$tmp_file" || grep_rc=$?
if [ "$grep_rc" -eq 1 ]; then
  exit 0
elif [ "$grep_rc" -ne 0 ]; then
  exit "$grep_rc"
fi

"$CHMOD_BIN" 600 "$tmp_file"

if [ -f "$output_file" ] && "$CMP_BIN" -s "$tmp_file" "$output_file"; then
  exit 0
fi

"$MV_BIN" -f "$tmp_file" "$output_file"
