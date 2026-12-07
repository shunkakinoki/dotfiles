#!/usr/bin/env bash
# Hermes config hydration with runtime secret injection
# Mode is set by nix: "gateway" for Kyber, "client" for macOS
# shellcheck source=/dev/null
set -euo pipefail
umask 077

MODE="@mode@"
STATE_DIR="${HOME}/.hermes"
mkdir -p "$STATE_DIR"
chmod 700 "$STATE_DIR"
CONFIG_TEMPLATE="@configTemplate@"
ENV_TEMPLATE="@envTemplate@"
SOUL_SOURCE="@soul@"
TRACES_PLUGIN_MANIFEST="@tracesPluginManifest@"
TRACES_PLUGIN_MODULE="@tracesPluginModule@"
SECRETS_DIR="${HOME}/.config/hermes"
CLIPROXY_CONFIG="${HOME}/.cli-proxy-api/config.yaml"
ENV_FILE="${HOME}/dotfiles/.env"

# Source .env if it exists
if [ -f "$ENV_FILE" ]; then
  set -a
  . "$ENV_FILE"
  set +a
fi

# Read secret from file, stripping whitespace
read_secret() {
  local file
  for file in "$@"; do
    if [ -f "$file" ]; then
      tr -d '\n\r' <"$file"
      return
    fi
  done
  echo ""
}

read_cliproxy_api_key_from_config() {
  local config_file="$1"
  [ -f "$config_file" ] || return 0

  # shellcheck disable=SC2016
  @awk@ '
    /^api-keys:/ { in_api_keys = 1; next }
    in_api_keys && /^  - / {
      value = $0
      sub(/^  - "/, "", value)
      sub(/"$/, "", value)
      print value
      exit
    }
    in_api_keys && /^[^[:space:]]/ { exit }
  ' "$config_file"
}

# Resolve secrets
CLIPROXY_API_KEY="${CLIPROXY_API_KEY:-}"
if [ -z "$CLIPROXY_API_KEY" ]; then
  CLIPROXY_API_KEY="$(read_cliproxy_api_key_from_config "$CLIPROXY_CONFIG")"
fi
if [ -z "$CLIPROXY_API_KEY" ]; then
  CLIPROXY_API_KEY="$(read_secret "${SECRETS_DIR}/cliproxy-key")"
fi

TELEGRAM_TOKEN="${HERMES_TELEGRAM_TOKEN:-${TELEGRAM_TOKEN:-$(read_secret "${SECRETS_DIR}/telegram-token")}}"
GATEWAY_TOKEN="${HERMES_GATEWAY_TOKEN:-${GATEWAY_TOKEN:-$(read_secret "${SECRETS_DIR}/gateway-token")}}"
WHATSAPP_ALLOW_FROM="${WHATSAPP_ALLOW_FROM:-$(read_secret "${SECRETS_DIR}/whatsapp-allow-from")}"
WEBHOOK_SECRET="${HERMES_WEBHOOK_SECRET:-$(read_secret "${SECRETS_DIR}/webhook-secret")}"
VERCEL_TOKEN="${VERCEL_TOKEN:-$(read_secret "${SECRETS_DIR}/vercel-token")}"
VERCEL_TEAM_ID="${VERCEL_TEAM_ID:-$(read_secret "${SECRETS_DIR}/vercel-team-id")}"

if [ -z "${GATEWAY_TOKEN}" ]; then
  echo "Warning: HERMES_GATEWAY_TOKEN not set, skipping Hermes hydration" >&2
  exit 0
fi

# Hydrate config.yaml and .env atomically without passing secrets in argv.
TMP_CONFIG="$(mktemp "${STATE_DIR}/.config.yaml.XXXXXX")"
TMP_ENV="$(mktemp "${STATE_DIR}/.env.XXXXXX")"
trap 'rm -f "$TMP_CONFIG" "$TMP_ENV"' EXIT

# shellcheck disable=SC2016
CLIPROXY_API_KEY="$CLIPROXY_API_KEY" \
  WEBHOOK_SECRET="$WEBHOOK_SECRET" \
  @awk@ '
    function replace_lit(str, needle, val,    pos, out, nlen) {
      nlen = length(needle)
      out = ""
      while ((pos = index(str, needle)) > 0) {
        out = out substr(str, 1, pos - 1) val
        str = substr(str, pos + nlen)
      }
      return out str
    }
    BEGIN {
      k1 = ENVIRON["CLIPROXY_API_KEY"]; gsub(/[\r\n]/, "", k1)
      k2 = ENVIRON["WEBHOOK_SECRET"]; gsub(/[\r\n]/, "", k2)
    }
    {
      line = $0
      line = replace_lit(line, "__CLIPROXY_API_KEY__", k1)
      line = replace_lit(line, "__WEBHOOK_SECRET__", k2)
      print line
    }
  ' "$CONFIG_TEMPLATE" >"$TMP_CONFIG"
chmod 600 "$TMP_CONFIG"
mv -f "$TMP_CONFIG" "${STATE_DIR}/config.yaml"

# shellcheck disable=SC2016
TELEGRAM_TOKEN="$TELEGRAM_TOKEN" \
  WHATSAPP_ALLOW_FROM="$WHATSAPP_ALLOW_FROM" \
  GATEWAY_TOKEN="$GATEWAY_TOKEN" \
  CLIPROXY_API_KEY="$CLIPROXY_API_KEY" \
  VERCEL_TOKEN="$VERCEL_TOKEN" \
  VERCEL_TEAM_ID="$VERCEL_TEAM_ID" \
  @awk@ '
    function replace_lit(str, needle, val,    pos, out, nlen) {
      nlen = length(needle)
      out = ""
      while ((pos = index(str, needle)) > 0) {
        out = out substr(str, 1, pos - 1) val
        str = substr(str, pos + nlen)
      }
      return out str
    }
    BEGIN {
      t = ENVIRON["TELEGRAM_TOKEN"]; gsub(/[\r\n]/, "", t)
      w = ENVIRON["WHATSAPP_ALLOW_FROM"]; gsub(/[\r\n]/, "", w)
      g = ENVIRON["GATEWAY_TOKEN"]; gsub(/[\r\n]/, "", g)
      c = ENVIRON["CLIPROXY_API_KEY"]; gsub(/[\r\n]/, "", c)
      vt = ENVIRON["VERCEL_TOKEN"]; gsub(/[\r\n]/, "", vt)
      vi = ENVIRON["VERCEL_TEAM_ID"]; gsub(/[\r\n]/, "", vi)
    }
    {
      line = $0
      line = replace_lit(line, "__TELEGRAM_TOKEN__", t)
      line = replace_lit(line, "__WHATSAPP_ALLOW_FROM__", w)
      line = replace_lit(line, "__GATEWAY_TOKEN__", g)
      line = replace_lit(line, "__CLIPROXY_API_KEY__", c)
      line = replace_lit(line, "__VERCEL_TOKEN__", vt)
      line = replace_lit(line, "__VERCEL_TEAM_ID__", vi)
      print line
    }
  ' "$ENV_TEMPLATE" >"$TMP_ENV"
chmod 600 "$TMP_ENV"
mv -f "$TMP_ENV" "${STATE_DIR}/.env"
trap - EXIT

# Sync SOUL.md from dotfiles root (single source of truth)
install -m 600 "$SOUL_SOURCE" "${STATE_DIR}/SOUL.md"

# Install the Traces plugin. Hermes only discovers plugin directories that
# carry a manifest, so the traces-generated flat traces_hook.py is inert.
install -d -m 700 "${STATE_DIR}/plugins/traces"
install -m 600 "$TRACES_PLUGIN_MANIFEST" "${STATE_DIR}/plugins/traces/plugin.yaml"
install -m 600 "$TRACES_PLUGIN_MODULE" "${STATE_DIR}/plugins/traces/__init__.py"
rm -f "${STATE_DIR}/plugins/traces_hook.py"

# traces refuses to run outside a git repository and resolves the destination
# namespace from the working directory, so the plugin needs a stable repo root.
install -d -m 700 "${STATE_DIR}/workspace"
if [ ! -d "${STATE_DIR}/workspace/.git" ]; then
  @git@ -C "${STATE_DIR}/workspace" init -q
fi

echo "Generated hermes ${MODE} config at ${STATE_DIR}" >&2
