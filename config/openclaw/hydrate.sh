#!/usr/bin/env bash
# OpenClaw config hydration with runtime secret injection
# Mode is set by nix: "gateway" for Kyber, "client" for macOS
# shellcheck source=/dev/null
set -euo pipefail
umask 077

MODE="@mode@"
STATE_DIR="${OPENCLAW_STATE_DIR:-${HOME}/.openclaw}"
mkdir -p "$STATE_DIR"
chmod 700 "$STATE_DIR"
CONFIG="${OPENCLAW_CONFIG_PATH:-${STATE_DIR}/openclaw.json}"
TEMPLATE="@template@"
SOUL_SOURCE="@soul@"
TRACES_HOOK_MANIFEST="@tracesHookManifest@"
TRACES_HOOK_HANDLER="@tracesHookHandler@"
SECRETS_DIR="${HOME}/.config/openclaw"
CLIPROXY_CONFIG="${OPENCLAW_CLIPROXY_CONFIG_PATH:-${HOME}/.cli-proxy-api/config.yaml}"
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

# Load gateway token (required for both modes)
GATEWAY_TOKEN="${OPENCLAW_GATEWAY_TOKEN:-${GATEWAY_TOKEN:-$(read_secret "${SECRETS_DIR}/gateway-token")}}"

if [ -z "${GATEWAY_TOKEN}" ]; then
  echo "Warning: OPENCLAW_GATEWAY_TOKEN not set, skipping OpenClaw hydration" >&2
  exit 0
fi

mkdir -p "$STATE_DIR"

# Sync SOUL.md from dotfiles root (single source of truth)
install -m 600 "$SOUL_SOURCE" "${STATE_DIR}/SOUL.md"

# Install the Traces hook pack. OpenClaw only loads hook directories holding
# HOOK.md plus a JS handler, so the traces-generated *.sh files are inert.
install -d -m 700 "${STATE_DIR}/hooks/traces"
install -m 600 "$TRACES_HOOK_MANIFEST" "${STATE_DIR}/hooks/traces/HOOK.md"
install -m 600 "$TRACES_HOOK_HANDLER" "${STATE_DIR}/hooks/traces/handler.js"
rm -f "${STATE_DIR}/hooks/session-start.sh" "${STATE_DIR}/hooks/prompt-submitted.sh" "${STATE_DIR}/hooks/agent-done.sh"

# traces refuses to run outside a git repository and resolves the destination
# namespace from the working directory, so the hook needs a stable repo root.
install -d -m 700 "${STATE_DIR}/workspace"
if [ ! -d "${STATE_DIR}/workspace/.git" ]; then
  @git@ -C "${STATE_DIR}/workspace" init -q
fi

if [ "$MODE" = "gateway" ]; then
  # Gateway mode (Kyber): hydrate full template and start gateway
  cliproxy_api_key_from_env="${CLIPROXY_API_KEY:-}"
  CLIPROXY_API_KEY="${OPENCLAW_CLIPROXY_API_KEY:-}"
  if [ -z "$CLIPROXY_API_KEY" ]; then
    CLIPROXY_API_KEY="$(read_cliproxy_api_key_from_config "$CLIPROXY_CONFIG")"
  fi
  if [ -z "$CLIPROXY_API_KEY" ]; then
    CLIPROXY_API_KEY="$cliproxy_api_key_from_env"
  fi
  if [ -z "$CLIPROXY_API_KEY" ]; then
    CLIPROXY_API_KEY="$(read_secret "${SECRETS_DIR}/cliproxy-key")"
  fi
  TELEGRAM_TOKEN="${OPENCLAW_TELEGRAM_TOKEN:-${TELEGRAM_TOKEN:-$(read_secret "${SECRETS_DIR}/telegram-token")}}"
  WHATSAPP_ALLOW_FROM="${OPENCLAW_WHATSAPP_ALLOW_FROM:-${WHATSAPP_ALLOW_FROM:-$(read_secret "${SECRETS_DIR}/whatsapp-allow-from")}}"
  ANTHROPIC_API_KEY="${OPENCLAW_ANTHROPIC_API_KEY:-${ANTHROPIC_API_KEY:-$(read_secret "${SECRETS_DIR}/anthropic-key")}}"
  HOOKS_TOKEN="${OPENCLAW_HOOKS_TOKEN:-${HOOKS_TOKEN:-$(read_secret "${SECRETS_DIR}/hooks-token")}}"
  CHROMIUM_PATH="@chromium@/bin/chromium"

  # Resolve Alloy OTLP ClusterIP for local telemetry export
  OTEL_ENDPOINT="http://$(@kubectl@ get svc alloy -n alloy -o jsonpath='{.spec.clusterIP}' 2>/dev/null || echo localhost):4318"

  CONFIG_DIR="$(dirname "$CONFIG")"
  mkdir -p "$CONFIG_DIR"
  TMP_CONFIG="$(mktemp "${CONFIG_DIR}/.openclaw.json.XXXXXX")"
  trap 'rm -f "$TMP_CONFIG"' EXIT

  # Substitute secrets from process environment so tokens never appear in argv.
  # shellcheck disable=SC2016
  CLIPROXY_API_KEY="$CLIPROXY_API_KEY" \
    TELEGRAM_TOKEN="$TELEGRAM_TOKEN" \
    WHATSAPP_ALLOW_FROM="$WHATSAPP_ALLOW_FROM" \
    HOOKS_TOKEN="$HOOKS_TOKEN" \
    GATEWAY_TOKEN="$GATEWAY_TOKEN" \
    CHROMIUM_PATH="$CHROMIUM_PATH" \
    OTEL_ENDPOINT="$OTEL_ENDPOINT" \
    HOME="$HOME" \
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
        c = ENVIRON["CLIPROXY_API_KEY"]; gsub(/[\r\n]/, "", c)
        t = ENVIRON["TELEGRAM_TOKEN"]; gsub(/[\r\n]/, "", t)
        w = ENVIRON["WHATSAPP_ALLOW_FROM"]; gsub(/[\r\n]/, "", w)
        h = ENVIRON["HOOKS_TOKEN"]; gsub(/[\r\n]/, "", h)
        g = ENVIRON["GATEWAY_TOKEN"]; gsub(/[\r\n]/, "", g)
        ch = ENVIRON["CHROMIUM_PATH"]; gsub(/[\r\n]/, "", ch)
        ot = ENVIRON["OTEL_ENDPOINT"]; gsub(/[\r\n]/, "", ot)
        hm = ENVIRON["HOME"]; gsub(/[\r\n]/, "", hm)
      }
      {
        line = $0
        line = replace_lit(line, "__CLIPROXY_API_KEY__", c)
        line = replace_lit(line, "__TELEGRAM_TOKEN__", t)
        line = replace_lit(line, "__WHATSAPP_ALLOW_FROM__", w)
        line = replace_lit(line, "__HOOKS_TOKEN__", h)
        line = replace_lit(line, "__GATEWAY_TOKEN__", g)
        line = replace_lit(line, "__CHROMIUM_PATH__", ch)
        line = replace_lit(line, "__OTEL_ENDPOINT__", ot)
        line = replace_lit(line, "__HOME__", hm)
        print line
      }
    ' "$TEMPLATE" >"$TMP_CONFIG"
  chmod 600 "$TMP_CONFIG"
  mv -f "$TMP_CONFIG" "$CONFIG"
  trap - EXIT

  echo "Generated openclaw gateway config at $CONFIG" >&2

else
  # Client mode (macOS): connect through beskar's Tailscale Serve endpoint
  CONFIG_DIR="$(dirname "$CONFIG")"
  mkdir -p "$CONFIG_DIR"
  TMP_CONFIG="$(mktemp "${CONFIG_DIR}/.openclaw.json.XXXXXX")"
  trap 'rm -f "$TMP_CONFIG"' EXIT
  cat >"$TMP_CONFIG" <<EOF
{
  "gateway": {
    "mode": "remote",
    "remote": {
      "transport": "direct",
      "url": "wss://beskar.tail950b36.ts.net:18789",
      "token": "${GATEWAY_TOKEN}"
    }
  }
}
EOF
  chmod 600 "$TMP_CONFIG"
  mv -f "$TMP_CONFIG" "$CONFIG"
  trap - EXIT

  echo "Generated openclaw client config at $CONFIG" >&2
fi
