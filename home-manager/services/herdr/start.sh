#!/usr/bin/env bash
set -euo pipefail

# Use the shared shell injector on every server start, including after login.
# shellcheck source=/dev/null
. "${HOME}/.config/shell/load-env-file.sh"
_hm_load_env_file

# Scrub daemon-only secrets that systemd EnvironmentFile=-~/dotfiles/.env may
# have injected into the unit before this wrapper ran, keeping herdr agent
# panes aligned with print-env-file.sh exclusions.
unset \
  OPENROUTER_API_KEY OPENROUTER_BYOK_API_KEY OPENROUTER_BILLING_MANAGEMENT_KEY \
  CLOUDFLARE_AI_GATEWAY_TOKEN \
  CLIPROXY_MANAGEMENT_PASSWORD CLIPROXY_MANAGEMENT_KEY CPA_MANAGER_ADMIN_KEY \
  OBJECTSTORE_ACCESS_KEY OBJECTSTORE_SECRET_KEY \
  ALIYUN_TOKEN_PLAN_API_KEY VERBOO_API_KEY \
  SURPLUS_API_KEY SURPLUS_API_KEYS \
  SURPLUS_BULK_API_KEY SURPLUS_BULK_API_KEYS \
  SURPLUS_BULK_PRIMARY_API_KEY SURPLUS_BULK_PRIMARY_API_KEYS \
  SURPLUS_DEEPSEEK_API_KEY SURPLUS_DEEPSEEK_API_KEYS \
  SURPLUS_BILLING_API_KEY SURPLUS_BILLING_API_KEYS \
  BOUNDLESS_API_KEY BOUNDLESS_API_KEYS \
  HERMES_GATEWAY_TOKEN OPENCLAW_GATEWAY_TOKEN OPENCLAW_HOOKS_TOKEN
for _herdr_env_var in "${!BOT_ACCOUNT_@}" "${!GH_FLEET_APP_@}" "${!SURPLUS_API_KEY_@}" "${!SURPLUS_BULK_API_KEY_@}" "${!SURPLUS_BULK_PRIMARY_API_KEY_@}" "${!SURPLUS_DEEPSEEK_API_KEY_@}" "${!SURPLUS_BILLING_API_KEY_@}" "${!BOUNDLESS_API_KEY_@}"; do
  case "$_herdr_env_var" in
  BOT_ACCOUNT_* | *_PRIVATE_KEY_B64 | SURPLUS_API_KEY_* | SURPLUS_BULK_API_KEY_* | SURPLUS_BULK_PRIMARY_API_KEY_* | SURPLUS_DEEPSEEK_API_KEY_* | SURPLUS_BILLING_API_KEY_* | BOUNDLESS_API_KEY_*) unset "$_herdr_env_var" ;;
  esac
done
unset _herdr_env_var

exec "$1" server
