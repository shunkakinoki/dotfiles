#!/usr/bin/env sh
# Single .env parser for every shell and for the GUI exporter: each consumer only
# applies the KEY=VALUE lines printed here, so the parsing rules cannot drift.
set -eu

env_file=""
for candidate in "${DOTFILES_ENV_FILE:-}" "$HOME/dotfiles/.env" "$HOME/.env"; do
  [ -n "$candidate" ] || continue
  if [ -f "$candidate" ]; then
    env_file="$candidate"
    break
  fi
done

emit_file() {
  source_file="$1"
  only_key="$2"
  # `|| [ -n "$line" ]` keeps a trailing line that has no newline.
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
    value="${value#"${value%%[![:space:]]*}"}"
    value="${value%"${value##*[![:space:]]}"}"

    case "$key" in
    '' | [0-9]* | *[!A-Za-z0-9_]*) continue ;;
    # Upstream provider, proxy admin, objectstore, gateway, GitHub App private
    # keys, and bot-account mailbox credentials belong only to
    # services/hydrators that read ~/dotfiles/.env directly, never to
    # interactive shells or the macOS GUI environment where agents can snapshot
    # or log them.
    OPENROUTER_API_KEY | OPENROUTER_BYOK_API_KEY | OPENROUTER_BILLING_MANAGEMENT_KEY | \
      CLOUDFLARE_AI_GATEWAY_TOKEN | \
      CLIPROXY_MANAGEMENT_PASSWORD | CLIPROXY_MANAGEMENT_KEY | CPA_MANAGER_ADMIN_KEY | \
      OBJECTSTORE_ACCESS_KEY | OBJECTSTORE_SECRET_KEY | \
      ALIYUN_TOKEN_PLAN_API_KEY | VERBOO_API_KEY | \
      SURPLUS_API_KEY | SURPLUS_API_KEYS | SURPLUS_API_KEY_* | \
      SURPLUS_BULK_API_KEY | SURPLUS_BULK_API_KEYS | SURPLUS_BULK_API_KEY_* | \
      SURPLUS_BULK_PRIMARY_API_KEY | SURPLUS_BULK_PRIMARY_API_KEYS | SURPLUS_BULK_PRIMARY_API_KEY_* | \
      SURPLUS_BULK_MIN98_API_KEY | SURPLUS_BULK_MIN98_API_KEYS | SURPLUS_BULK_MIN98_API_KEY_* | \
      SURPLUS_BULK_MIN97_API_KEY | SURPLUS_BULK_MIN97_API_KEYS | SURPLUS_BULK_MIN97_API_KEY_* | \
      SURPLUS_BULK_MIN96_API_KEY | SURPLUS_BULK_MIN96_API_KEYS | SURPLUS_BULK_MIN96_API_KEY_* | \
      SURPLUS_UNTRUSTED_API_KEY | SURPLUS_UNTRUSTED_API_KEYS | SURPLUS_UNTRUSTED_API_KEY_* | \
      SURPLUS_UNTRUSTED_MIN98_API_KEY | SURPLUS_UNTRUSTED_MIN98_API_KEYS | SURPLUS_UNTRUSTED_MIN98_API_KEY_* | \
      SURPLUS_UNTRUSTED_MIN97_API_KEY | SURPLUS_UNTRUSTED_MIN97_API_KEYS | SURPLUS_UNTRUSTED_MIN97_API_KEY_* | \
      SURPLUS_UNTRUSTED_MIN96_API_KEY | SURPLUS_UNTRUSTED_MIN96_API_KEYS | SURPLUS_UNTRUSTED_MIN96_API_KEY_* | \
      SURPLUS_DEEPSEEK_API_KEY | SURPLUS_DEEPSEEK_API_KEYS | SURPLUS_DEEPSEEK_API_KEY_* | \
      SURPLUS_BILLING_API_KEY | SURPLUS_BILLING_API_KEYS | SURPLUS_BILLING_API_KEY_* | \
      BOUNDLESS_API_KEY | BOUNDLESS_API_KEYS | BOUNDLESS_API_KEY_* | \
      HERMES_GATEWAY_TOKEN | OPENCLAW_GATEWAY_TOKEN | OPENCLAW_HOOKS_TOKEN | \
      GH_FLEET_APP_*_PRIVATE_KEY_B64 | BOT_ACCOUNT_*) continue ;;
    # `doppler secrets download` adds these config markers. Exported, they
    # retarget every implicit `doppler` call at the downloaded config.
    DOPPLER_PROJECT | DOPPLER_CONFIG | DOPPLER_ENVIRONMENT) continue ;;
    esac
    if [ -n "$only_key" ] && [ "$key" != "$only_key" ]; then
      continue
    fi

    case "$value" in
    \"*\") value="${value%\"}" && value="${value#\"}" ;;
    \'*\') value="${value%\'}" && value="${value#\'}" ;;
    esac

    printf '%s=%s\n' "$key" "$value"
  done <"$source_file"
}

if [ -n "$env_file" ]; then
  emit_file "$env_file" ""
fi

# On Linux fleet hosts the agents/prd host identity overrides a stale shared
# dotenv token on every shell path. macOS is an operator machine: an exported
# DOPPLER_TOKEN beats the personal `doppler login` for every --project call, so
# its shells keep the login and fleet tooling reads the identity file directly.
# Explicit DOTFILES_ENV_FILE reads stay scoped to their requested file.
if [ -z "${DOTFILES_ENV_FILE:-}" ] && [ -f "$HOME/.config/agenix/agents-prd.env" ] &&
  [ "$(uname -s)" = Linux ]; then
  emit_file "$HOME/.config/agenix/agents-prd.env" "DOPPLER_TOKEN"
fi

if [ -z "${DOTFILES_ENV_FILE:-}" ] && [ -f "$HOME/.config/agenix/traces.env" ]; then
  emit_file "$HOME/.config/agenix/traces.env" "TRACES_API_KEY"
fi
