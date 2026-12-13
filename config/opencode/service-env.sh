#!/usr/bin/env bash
set -euo pipefail

svc="$HOME/.config/opencode/service.json"
mkdir -p "$(dirname "$svc")"
umask 077

env_file=""
for candidate in "${DOTFILES_ENV_FILE:-}" "$HOME/dotfiles/.env" "$HOME/.env"; do
  [ -n "$candidate" ] || continue
  if [ -f "$candidate" ]; then
    env_file="$candidate"
    break
  fi
done

read_dotenv_key() {
  local target_key="$1"
  local file="$2"
  local line key value result=""

  [ -n "$file" ] && [ -f "$file" ] || return 0

  while IFS= read -r line || [ -n "$line" ]; do
    line="${line#"${line%%[![:space:]]*}"}"
    line="${line%"${line##*[![:space:]]}"}"

    case "$line" in
    '' | '#'*) continue ;;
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
    value="${line#*=}"
    key="${key%"${key##*[![:space:]]}"}"
    [ "$key" = "$target_key" ] || continue

    value="${value#"${value%%[![:space:]]*}"}"
    value="${value%"${value##*[![:space:]]}"}"

    case "$value" in
    \"*\")
      value="${value#\"}"
      value="${value%\"}"
      ;;
    \'*\')
      value="${value#\'}"
      value="${value%\'}"
      ;;
    esac

    result="$value"
  done <"$file"

  printf '%s' "$result"
}

resolve_key() {
  local key="$1"
  local val="${!key:-}"
  if [ -z "$val" ]; then
    val="$(read_dotenv_key "$key" "$env_file")"
  fi
  printf '%s' "$val"
}

cliproxy_api_key="$(resolve_key CLIPROXY_API_KEY)"
opencode_api_key="$(resolve_key OPENCODE_API_KEY)"
if [ -z "$opencode_api_key" ]; then
  opencode_api_keys="$(resolve_key OPENCODE_API_KEYS)"
  if [ -n "$opencode_api_keys" ]; then
    first_key="${opencode_api_keys%%,*}"
    first_key="${first_key#"${first_key%%[![:space:]]*}"}"
    first_key="${first_key%"${first_key##*[![:space:]]}"}"
    opencode_api_key="$first_key"
  fi
fi
ollama_api_key="$(resolve_key OLLAMA_API_KEY)"
xai_api_key="$(resolve_key XAI_API_KEY)"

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
  jq --slurp --arg db "opencode-v2.db" '
    (.[0] // {})
    | .env = ((.env // {}) + {OPENCODE_DB: $db})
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
    timeout 10 "$bin" service "$@" >/dev/null 2>&1
  else
    "$bin" service "$@" >/dev/null 2>&1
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
    run_opencode_service "$oc_bin" status || status_rc=$?
    if [ "$status_rc" -eq 0 ]; then
      if run_opencode_service "$oc_bin" restart; then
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
