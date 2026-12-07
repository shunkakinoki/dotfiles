#!/usr/bin/env bash
# Hydrate Handy settings_store.json from template, injecting OPENROUTER_API_KEY
# from ~/dotfiles/.env at activation time.
# shellcheck source=/dev/null
set -euo pipefail
umask 077

# Hydrate the post-llm-update artifact (model placeholders already substituted
# by scripts/llm-update.sh from models.json). We only inject the API key here.
TEMPLATE="${HOME}/dotfiles/config/handy/settings_store.template.json"
ENV_FILE="${HOME}/dotfiles/.env"

case "$(uname -s)" in
Darwin) DEST_DIR="$HOME/Library/Application Support/com.pais.handy" ;;
Linux) DEST_DIR="${XDG_DATA_HOME:-$HOME/.local/share}/com.pais.handy" ;;
*)
  echo "handy hydrate: unsupported OS $(uname -s)" >&2
  exit 0
  ;;
esac

if [ ! -f "$TEMPLATE" ]; then
  echo "handy hydrate: template missing at $TEMPLATE" >&2
  exit 0
fi

if [ -f "$ENV_FILE" ]; then
  set -a
  . "$ENV_FILE"
  set +a
fi

if [ -z "${OPENROUTER_API_KEY:-}" ]; then
  echo "Warning: OPENROUTER_API_KEY not set, Handy post-processing will be unauthenticated" >&2
fi

if [ -z "${ZAI_API_KEY:-}" ]; then
  echo "Warning: ZAI_API_KEY not set, Handy Z.AI provider will be unauthenticated" >&2
fi

install -d -m 700 "$DEST_DIR"
TMP="$(mktemp "${DEST_DIR}/.settings_store.json.XXXXXX")"
trap 'rm -f "$TMP"' EXIT
# Substitute secrets from process environment so keys never appear in argv.
# shellcheck disable=SC2016
OPENROUTER_API_KEY="${OPENROUTER_API_KEY:-}" \
  ZAI_API_KEY="${ZAI_API_KEY:-}" \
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
      or_key = ENVIRON["OPENROUTER_API_KEY"]; gsub(/[\r\n]/, "", or_key)
      zai_key = ENVIRON["ZAI_API_KEY"]; gsub(/[\r\n]/, "", zai_key)
    }
    {
      line = $0
      line = replace_lit(line, "__OPENROUTER_API_KEY__", or_key)
      line = replace_lit(line, "__ZAI_API_KEY__", zai_key)
      print line
    }
  ' "$TEMPLATE" >"$TMP"
chmod 600 "$TMP"
mv -f "$TMP" "$DEST_DIR/settings_store.json"
trap - EXIT
echo "Hydrated Handy settings_store.json at $DEST_DIR" >&2
