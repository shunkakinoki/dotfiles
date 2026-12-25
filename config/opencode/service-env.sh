#!/usr/bin/env bash
set -euo pipefail

svc="$HOME/.config/opencode/service.json"
mkdir -p "$(dirname "$svc")"
umask 077

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
printer=""
for candidate in \
  "${HM_PRINT_ENV_FILE:-}" \
  "$script_dir/../../home-manager/modules/dotenv/print-env-file.sh" \
  "$HOME/.config/shell/print-env-file.sh"; do
  [ -n "$candidate" ] || continue
  if [ -f "$candidate" ]; then
    printer="$candidate"
    break
  fi
done

dotenv_cliproxy_api_key=""
dotenv_opencode_api_key=""
dotenv_opencode_api_keys=""
dotenv_ollama_api_key=""
dotenv_xai_api_key=""

if [ -n "$printer" ]; then
  while IFS= read -r assignment; do
    case "$assignment" in
    *=*) ;;
    *) continue ;;
    esac
    key="${assignment%%=*}"
    value="${assignment#*=}"
    case "$key" in
    CLIPROXY_API_KEY) dotenv_cliproxy_api_key="$value" ;;
    OPENCODE_API_KEY) dotenv_opencode_api_key="$value" ;;
    OPENCODE_API_KEYS) dotenv_opencode_api_keys="$value" ;;
    OLLAMA_API_KEY) dotenv_ollama_api_key="$value" ;;
    XAI_API_KEY) dotenv_xai_api_key="$value" ;;
    esac
  done < <(bash "$printer")
fi

# Prefer the dotenv file over inherited shell variables so key rotation via
# `make doppler-sync && make switch` in an already-open shell takes effect.
cliproxy_api_key="${dotenv_cliproxy_api_key:-${CLIPROXY_API_KEY:-}}"
opencode_api_key="${dotenv_opencode_api_key:-${OPENCODE_API_KEY:-}}"
if [ -z "$opencode_api_key" ]; then
  opencode_api_keys="${dotenv_opencode_api_keys:-${OPENCODE_API_KEYS:-}}"
  if [ -n "$opencode_api_keys" ]; then
    first_key="${opencode_api_keys%%,*}"
    first_key="${first_key#"${first_key%%[![:space:]]*}"}"
    first_key="${first_key%"${first_key##*[![:space:]]}"}"
    opencode_api_key="$first_key"
  fi
fi
ollama_api_key="${dotenv_ollama_api_key:-${OLLAMA_API_KEY:-}}"
xai_api_key="${dotenv_xai_api_key:-${XAI_API_KEY:-}}"

if [ -f "$svc" ] && ! jq empty "$svc" >/dev/null 2>&1; then
  echo "Warning: OpenCode service.json is malformed, leaving it unchanged: $svc" >&2
  exit 0
fi

tmp="$(mktemp "$svc.XXXXXX")"
trap 'rm -f "$tmp"' EXIT

input_file=/dev/null
if [ -f "$svc" ]; then
  input_file="$svc"
fi

CLIPROXY_API_KEY="$cliproxy_api_key" \
  OPENCODE_API_KEY="$opencode_api_key" \
  OLLAMA_API_KEY="$ollama_api_key" \
  XAI_API_KEY="$xai_api_key" \
  jq --slurp --arg db "opencode-v2.db" --arg disable_claude "1" '
    (.[0] // {})
    | .env = ((.env // {}) + {OPENCODE_DB: $db, OPENCODE_DISABLE_CLAUDE_CODE: $disable_claude})
    | if (env.CLIPROXY_API_KEY // "") != "" then .env.CLIPROXY_API_KEY = env.CLIPROXY_API_KEY else . end
    | if (env.OPENCODE_API_KEY // "") != "" then .env.OPENCODE_API_KEY = env.OPENCODE_API_KEY else . end
    | if (env.OLLAMA_API_KEY // "") != "" then .env.OLLAMA_API_KEY = env.OLLAMA_API_KEY else . end
    | if (env.XAI_API_KEY // "") != "" then .env.XAI_API_KEY = env.XAI_API_KEY else . end
  ' "$input_file" >"$tmp"

chmod 600 "$tmp"

pending_marker="$(dirname "$svc")/.service-restart-pending"

changed=false
if [ ! -f "$svc" ] || [ "$(jq -S . "$tmp")" != "$(jq -S . "$svc")" ]; then
  mv -f "$tmp" "$svc"
  trap - EXIT
  changed=true
  if [ "${OPENCODE_SERVICE_NO_RESTART:-0}" != "1" ]; then
    : >"$pending_marker"
    chmod 600 "$pending_marker"
  fi
else
  chmod 600 "$svc"
  rm -f "$tmp"
  trap - EXIT
fi

run_opencode_service() {
  local bin="$1"
  shift
  if command -v timeout >/dev/null 2>&1; then
    timeout 10 "$bin" service "$@" 2>/dev/null
  else
    "$bin" service "$@" 2>/dev/null
  fi
}

if { [ "$changed" = true ] || [ -f "$pending_marker" ]; } && [ "${OPENCODE_SERVICE_NO_RESTART:-0}" != "1" ]; then
  oc_bin="${OPENCODE_BIN:-}"
  if [ -z "$oc_bin" ]; then
    oc_bin="$(command -v opencode 2>/dev/null || true)"
  fi
  if [ -z "$oc_bin" ]; then
    for candidate in "$HOME/.bun/bin/opencode" "$HOME/.local/bin/opencode"; do
      if [ -x "$candidate" ]; then
        oc_bin="$candidate"
        break
      fi
    done
  fi
  if [ -z "$oc_bin" ] || [ ! -x "$oc_bin" ]; then
    rm -f "$pending_marker"
  else
    status_rc=0
    status="$(run_opencode_service "$oc_bin" status)" || status_rc=$?
    # `service status` also exits 0 when it prints "stopped", and `service
    # restart` would then start a server that no client asked for.
    if [ "$status_rc" -eq 0 ] && [ "$status" != "stopped" ]; then
      if run_opencode_service "$oc_bin" restart >/dev/null; then
        rm -f "$pending_marker"
      else
        echo "Warning: could not restart opencode service to pick up updated env" >&2
      fi
    elif [ "$status_rc" -eq 124 ]; then
      echo "Warning: opencode service status timed out; restart remains pending" >&2
    else
      rm -f "$pending_marker"
    fi
  fi
fi
