#!/usr/bin/env bash
# Filter a KEY=VALUE dotenv stream to keep only the minimal keys required by the
# target host role (default-deny allowlist for fleet/server hosts).
# Usage: filter-host-env.sh [host_name] < raw.env > filtered.env
set -euo pipefail

host_name="${1:-${HOST:-$(hostname 2>/dev/null || echo '')}}"
host_name="${host_name%%.*}"

is_shared_fleet_key() {
  case "$1" in
  # Shared CLIProxyAPI client/admin keys and non-agents/prd upstream keys.
  # SURPLUS_BULK_*, SURPLUS_UNTRUSTED_*, and BOUNDLESS_* come exclusively from
  # ~/.config/cliproxyapi/proxy-secrets.env (synced from agents/prd).
  CLIPROXY_API_KEY | CLIPROXY_API_KEY_PREVIOUS | CLIPROXY_MANAGEMENT_PASSWORD | CLIPROXY_PROXY_URL | \
    ALIYUN_TOKEN_PLAN_API_KEY | NVIDIA_API_KEY | OLLAMA_API_KEY | OLLAMA_API_KEYS | \
    OPENCODE_API_KEY | OPENCODE_API_KEYS | SURPLUS_API_KEY | ZAI_API_KEY)
    return 0
    ;;
  esac
  return 1
}

should_keep() {
  local key="$1"
  case "$host_name" in
  beskar)
    is_shared_fleet_key "$key" && return 0
    case "$key" in
    MORPH_API_KEY | \
      OBJECTSTORE_ACCESS_KEY | OBJECTSTORE_SECRET_KEY | OBJECTSTORE_BUCKET | OBJECTSTORE_ENDPOINT | \
      HERMES_GATEWAY_TOKEN | HERMES_TELEGRAM_TOKEN | HERMES_WEBHOOK_SECRET | \
      OPENCLAW_GATEWAY_TOKEN | OPENCLAW_HOOKS_TOKEN | OPENCLAW_TELEGRAM_TOKEN | \
      OPENCLAW_WHATSAPP_ALLOW_FROM | OPENCLAW_ANTHROPIC_KEY | \
      CPA_MANAGER_ADMIN_KEY | \
      ROBOREV_REPOS | ROBOREV_CI_REPOS)
      return 0
      ;;
    esac
    return 1
    ;;
  kyber)
    is_shared_fleet_key "$key" && return 0
    case "$key" in
    CRABBOX_*)
      return 0
      ;;
    esac
    return 1
    ;;
  kamino7)
    is_shared_fleet_key "$key" && return 0
    case "$key" in
    KAMINO7_TEST_POSTGRES_PASSWORD | TEST_POSTGRES_URL | \
      ROBOREV_REPOS | ROBOREV_CI_REPOS | \
      GH_FLEET_APP_11_ID | GH_FLEET_APP_11_INSTALLATION_ID | GH_FLEET_APP_11_PRIVATE_KEY_B64)
      return 0
      ;;
    esac
    return 1
    ;;
  kamino | kamino[0-9]*)
    is_shared_fleet_key "$key" && return 0
    case "$key" in
    TEST_POSTGRES_URL)
      return 0
      ;;
    esac
    return 1
    ;;
  matic)
    is_shared_fleet_key "$key" && return 0
    case "$key" in
    ROBOREV_REPOS | ROBOREV_CI_REPOS | PUSHOVER_API_TOKEN | PUSHOVER_USER_KEY)
      return 0
      ;;
    esac
    return 1
    ;;
  *)
    case "$key" in
    KAMINO7_TEST_POSTGRES_PASSWORD | TEST_POSTGRES_URL | \
      DATABASE_URL | DOPPLER_CONFIG | DOPPLER_ENVIRONMENT | DOPPLER_PROJECT | \
      DOPPLER_ADMIN_TOKEN | PULUMI_*)
      return 1
      ;;
    esac
    return 0
    ;;
  esac
}

while IFS= read -r line || [ -n "$line" ]; do
  trimmed="${line#"${line%%[![:space:]]*}"}"
  key=""
  case "$trimmed" in
  '' | '#'*) ;;
  export[[:space:]]*)
    rest="${trimmed#export}"
    rest="${rest#"${rest%%[![:space:]]*}"}"
    case "$rest" in
    *=*) key="${rest%%=*}" ;;
    esac
    ;;
  *=*)
    key="${trimmed%%=*}"
    ;;
  esac
  key="${key%"${key##*[![:space:]]}"}"
  if [ -n "$key" ] && ! should_keep "$key"; then
    continue
  fi
  printf '%s\n' "$line"
done
