#!/usr/bin/env bash
# Discover live >=99% trusted-discount, <=$1.00/1B Surplus coding models and
# advertise any missing ones in CLIProxyAPI's surplus-bulk provider via the
# management API.
# jq programs stay single-quoted.
# shellcheck disable=SC2016
set -euo pipefail
umask 077

JQ="${CLIPROXY_SYNC_JQ:-@jq@}"
CURL="${CLIPROXY_SYNC_CURL:-@curl@}"
DEFAULT_MANAGEMENT_URL="@management_url@"
SURPLUS_MARKETS_URL="${CLIPROXY_SURPLUS_MARKETS_URL:-https://api.surplusintelligence.ai/api/markets}"
PROVIDER_NAME="surplus-bulk"
DRY_RUN=0

usage() {
  cat <<'EOF'
Usage: cliproxy-sync-surplus-models [--dry-run]

Poll the Surplus markets API for live >=99% trusted-discount coding models at or
below $1.00 / 1B blended (90% input / 10% output) with >=10 healthy sellers, and
append any missing models to the surplus-bulk provider in CLIProxyAPI.

Options:
  --dry-run   Print eligible models and pending additions without calling PATCH.
  -h, --help  Show this help message.

Environment:
  CLIPROXY_MANAGEMENT_URL      Override the management API base URL.
  CLIPROXY_MANAGEMENT_PASSWORD Management API bearer token (or CLIPROXY_MANAGEMENT_KEY).
  CLIPROXY_SURPLUS_MARKETS_URL Override the Surplus markets endpoint.
EOF
}

die() {
  echo "cliproxy-sync-surplus-models: $*" >&2
  exit 1
}

for arg in "$@"; do
  case "$arg" in
  --dry-run) DRY_RUN=1 ;;
  -h | --help)
    usage
    exit 0
    ;;
  *)
    die "unknown option: $arg"
    ;;
  esac
done

env_file="${HOME}/dotfiles/.env"
if [ -f "$env_file" ]; then
  set -a
  # shellcheck source=/dev/null
  . "$env_file"
  set +a
fi

MANAGEMENT_URL="${CLIPROXY_MANAGEMENT_URL:-$DEFAULT_MANAGEMENT_URL}"
MANAGEMENT_KEY="${CLIPROXY_MANAGEMENT_PASSWORD:-${CLIPROXY_MANAGEMENT_KEY:-}}"

# Keys go to curl through a config file descriptor, never through argv.
curl_bearer() {
  local token="${1//\\/\\\\}"
  token="${token//\"/\\\"}"
  printf 'header = "Authorization: Bearer %s"\n' "$token"
}

management() {
  local method="$1" path="$2" body="${3:-}" out
  [ -n "$MANAGEMENT_KEY" ] || die "CLIPROXY_MANAGEMENT_PASSWORD is not set in ~/dotfiles/.env"
  if [ -n "$body" ]; then
    out="$(printf '%s' "$body" | "$CURL" -sS --fail-with-body --max-time 30 -X "$method" \
      --config <(curl_bearer "$MANAGEMENT_KEY") \
      -H 'Content-Type: application/json' --data-binary @- \
      "${MANAGEMENT_URL%/}${path}")" || {
        echo "cliproxy-sync-surplus-models: $method $path failed: ${out:-no response}" >&2
        return 1
      }
  else
    out="$("$CURL" -sS --fail-with-body --max-time 30 -X "$method" \
      --config <(curl_bearer "$MANAGEMENT_KEY") \
      "${MANAGEMENT_URL%/}${path}")" || {
        echo "cliproxy-sync-surplus-models: $method $path failed: ${out:-no response}" >&2
        return 1
      }
  fi
  printf '%s\n' "$out"
}

fetch_eligible_models() {
  local markets
  markets="$("$CURL" -sS --fail --max-time 15 "$SURPLUS_MARKETS_URL")" ||
    die "failed to fetch Surplus markets from $SURPLUS_MARKETS_URL"
  "$JQ" -c '
    (if type == "object" then .markets else . end) // []
    | [
        .[]
        | select((.best_trusted_offer_discount_pct // 0) >= 99)
        | select((.healthy_seller_count // 0) >= 10)
        | select(((.best_input_per_1m // 999999) * 0.9 + (.best_output_per_1m // 999999) * 0.1) <= 1000)
        | select((.model // "") | test("^(qwen|gemma-4|openai-gpt-oss|nvidia-nemotron-3|deepseek|devstral|kimi)"; "i"))
        | select((.model // "") | test("(image|video|t2v|i2v|vision|\\bvl\\b|uncensored|embed|tts|asr|audio|speech|whisper|realtime|e2ee|thinking-only)"; "i") | not)
        | .model
      ]
    | unique
  ' <<<"$markets"
}

main() {
  local eligible eligible_count compat provider missing missing_count patch_body

  eligible="$(fetch_eligible_models)"
  eligible_count="$("$JQ" -r 'length' <<<"$eligible")"

  if [ "$DRY_RUN" = "1" ]; then
    echo "Eligible Surplus models (${eligible_count}):"
    "$JQ" -r '.[] | "  - \(.)"' <<<"$eligible"
    if [ -z "$MANAGEMENT_KEY" ]; then
      echo "Dry run: CLIPROXY_MANAGEMENT_PASSWORD unset; skipping management API diff."
      return 0
    fi
  fi

  if [ "$eligible_count" -eq 0 ]; then
    echo "No eligible Surplus models found; nothing to sync."
    return 0
  fi

  compat="$(management GET /openai-compatibility)" || exit 1
  provider="$("$JQ" -c --arg name "$PROVIDER_NAME" \
    'first(.["openai-compatibility"][]? | select(.name == $name)) // empty' <<<"$compat")"
  [ -n "$provider" ] || die "provider '${PROVIDER_NAME}' not found in /openai-compatibility"

  missing="$("$JQ" -c --argjson eligible "$eligible" '
    ([.models[]?.name] | unique) as $existing
    | [$eligible[] | select(. as $id | ($existing | index($id)) == null)]
  ' <<<"$provider")"
  missing_count="$("$JQ" -r 'length' <<<"$missing")"

  if [ "$missing_count" -eq 0 ]; then
    echo "All ${eligible_count} eligible Surplus models are already advertised in ${PROVIDER_NAME}."
    return 0
  fi

  if [ "$DRY_RUN" = "1" ]; then
    echo "Dry run: would add ${missing_count} model(s) to ${PROVIDER_NAME}:"
    "$JQ" -r '.[] | "  + \(.)"' <<<"$missing"
    return 0
  fi

  patch_body="$("$JQ" -nc --arg name "$PROVIDER_NAME" --argjson provider "$provider" --argjson missing "$missing" '
    ($provider | .models = ((.models // []) + [$missing[] | {name: ., alias: $name}, {name: ., alias: .}])) as $updated
    | {name: $name, value: $updated}
  ')"

  management PATCH /openai-compatibility "$patch_body" >/dev/null
  echo "Added ${missing_count} Surplus model(s) to ${PROVIDER_NAME}: $("$JQ" -r 'join(", ")' <<<"$missing")"
}

main
