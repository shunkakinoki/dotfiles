#!/usr/bin/env bash
# Discover live Surplus coding models capped at <=$1.00/1B across floor tiers
# (min99, min98, min97, min96) and record any model CLIProxyAPI does not yet
# advertise in the host-local added-models render input. The container mounts
# config.yaml read-only, so the management API cannot persist provider edits;
# cliproxyapi-env-reload re-renders config.yaml from that file instead.
# jq programs stay single-quoted.
# shellcheck disable=SC2016
set -euo pipefail
umask 077

JQ="${CLIPROXY_SYNC_JQ:-@jq@}"
CURL="${CLIPROXY_SYNC_CURL:-@curl@}"
DEFAULT_MANAGEMENT_URL="@management_url@"
SURPLUS_MARKETS_URL="${CLIPROXY_SURPLUS_MARKETS_URL:-https://api.surplusintelligence.ai/api/markets}"
PRIMARY_PROVIDER_NAME="surplus-bulk"
POOL_ALIAS="surplus-bulk"
ADDED_MODELS_FILE="${HOME}/.config/cliproxyapi/added-models"
# provider_name:min_discount_pct:floor_price_multiplier:enforce_floor_cap
TIERS=(
  "surplus-bulk:99:0.01:0"
  "surplus-bulk-min98:98:0.02:1"
  "surplus-bulk-min97:97:0.03:1"
  "surplus-bulk-min96:96:0.04:1"
)
DRY_RUN=0

usage() {
  cat <<'EOF'
Usage: cliproxy-sync-surplus-models [--dry-run]

Poll the Surplus markets API once and sync eligible coding models (<= $1.00 / 1B
blended 90% input / 10% output, >=10 healthy sellers) across floor providers,
appending models the live config lacks to ~/.config/cliproxyapi/added-models:
  - surplus-bulk       (>=99% live discount)
  - surplus-bulk-min98 (>=98% discount, <= $1.00 / 1B worst-case at 2% of list)
  - surplus-bulk-min97 (>=97% discount, <= $1.00 / 1B worst-case at 3% of list)
  - surplus-bulk-min96 (>=96% discount, <= $1.00 / 1B worst-case at 4% of list)

Options:
  --dry-run   Print eligible models and pending additions without recording them.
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

management_get() {
  local path="$1" out
  [ -n "$MANAGEMENT_KEY" ] || die "CLIPROXY_MANAGEMENT_PASSWORD is not set in ~/dotfiles/.env"
  out="$("$CURL" -sS --fail-with-body --max-time 30 -X GET \
    --config <(curl_bearer "$MANAGEMENT_KEY") \
    "${MANAGEMENT_URL%/}${path}")" || {
      echo "cliproxy-sync-surplus-models: GET $path failed: ${out:-no response}" >&2
      return 1
    }
  printf '%s\n' "$out"
}

fetch_markets() {
  "$CURL" -sS --fail --max-time 15 "$SURPLUS_MARKETS_URL" ||
    die "failed to fetch Surplus markets from $SURPLUS_MARKETS_URL"
}

eligible_models_for_tier() {
  local markets="$1" min_disc="$2" multiplier="$3" enforce_floor_cap="$4"
  "$JQ" -c \
    --argjson min_disc "$min_disc" \
    --argjson multiplier "$multiplier" \
    --argjson enforce_floor_cap "$enforce_floor_cap" '
    (if type == "object" then .markets else . end) // []
    | [
        .[]
        | select((.best_trusted_offer_discount_pct // 0) >= $min_disc)
        | select((.healthy_seller_count // 0) >= 10)
        | select(((.best_input_per_1m // 999999) * 0.9 + (.best_output_per_1m // 999999) * 0.1) <= 1000)
        | select(
            ($enforce_floor_cap == 0) or
            ((((.direct_input_per_1m // 999999999) * 0.9 + (.direct_output_per_1m // 999999999) * 0.1) * $multiplier) <= 1000)
          )
        | select((.model // "") | test("^(qwen|gemma-4|openai-gpt-oss|nvidia-nemotron-3|deepseek|devstral|kimi)"; "i"))
        | select((.model // "") | test("(image|video|t2v|i2v|vision|\\bvl\\b|uncensored|embed|tts|asr|audio|speech|whisper|realtime|e2ee|thinking-only)"; "i") | not)
        | .model
      ]
    | unique
  ' <<<"$markets"
}

main() {
  local markets compat="" tier provider_name min_disc multiplier enforce_floor_cap
  local eligible eligible_count provider missing missing_count entries new_entries
  local any_eligible=0 pending="" entry
  local -A recorded=()

  markets="$(fetch_markets)"

  if [ -f "$ADDED_MODELS_FILE" ]; then
    while IFS= read -r entry; do
      [ -z "$entry" ] || recorded["$entry"]=1
    done <"$ADDED_MODELS_FILE"
  fi

  if [ "$DRY_RUN" = "1" ] && [ -z "$MANAGEMENT_KEY" ]; then
    for tier in "${TIERS[@]}"; do
      IFS=':' read -r provider_name min_disc multiplier enforce_floor_cap <<<"$tier"
      eligible="$(eligible_models_for_tier "$markets" "$min_disc" "$multiplier" "$enforce_floor_cap")"
      eligible_count="$("$JQ" -r 'length' <<<"$eligible")"
      echo "Eligible Surplus models for ${provider_name} (min${min_disc}, ${eligible_count}):"
      "$JQ" -r '.[] | "  - \(.)"' <<<"$eligible"
    done
    echo "Dry run: CLIPROXY_MANAGEMENT_PASSWORD unset; skipping management API diff."
    return 0
  fi

  for tier in "${TIERS[@]}"; do
    IFS=':' read -r provider_name min_disc multiplier enforce_floor_cap <<<"$tier"
    eligible="$(eligible_models_for_tier "$markets" "$min_disc" "$multiplier" "$enforce_floor_cap")"
    eligible_count="$("$JQ" -r 'length' <<<"$eligible")"

    if [ "$DRY_RUN" = "1" ]; then
      echo "Eligible Surplus models for ${provider_name} (min${min_disc}, ${eligible_count}):"
      "$JQ" -r '.[] | "  - \(.)"' <<<"$eligible"
    fi

    if [ "$eligible_count" -eq 0 ]; then
      continue
    fi
    any_eligible=1

    if [ -z "$compat" ]; then
      compat="$(management_get /openai-compatibility)" || exit 1
    fi

    provider="$("$JQ" -c --arg name "$provider_name" \
      'first(.["openai-compatibility"][]? | select(.name == $name)) // empty' <<<"$compat")"
    if [ -z "$provider" ]; then
      if [ "$provider_name" = "$PRIMARY_PROVIDER_NAME" ]; then
        die "provider '${provider_name}' not found in /openai-compatibility"
      fi
      continue
    fi

    missing="$("$JQ" -c --argjson eligible "$eligible" '
      ([.models[]?.name] | unique) as $existing
      | [$eligible[] | select(. as $id | ($existing | index($id)) == null)]
    ' <<<"$provider")"
    missing_count="$("$JQ" -r 'length' <<<"$missing")"

    if [ "$missing_count" -eq 0 ]; then
      echo "All ${eligible_count} eligible Surplus models are already advertised in ${provider_name}."
      continue
    fi

    if [ "$DRY_RUN" = "1" ]; then
      echo "Dry run: would add ${missing_count} model(s) to ${provider_name}:"
      "$JQ" -r '.[] | "  + \(.)"' <<<"$missing"
      continue
    fi

    entries="$("$JQ" -r --arg provider "$provider_name" --arg alias "$POOL_ALIAS" \
      '.[] | "\($provider) \(.) \($alias)", "\($provider) \(.) \(.)"' <<<"$missing")"
    new_entries=""
    while IFS= read -r entry; do
      [ -n "${recorded[$entry]:-}" ] || new_entries+="${entry}"$'\n'
    done <<<"$entries"

    # Recorded entries that are still missing either await the re-render or are
    # dropped by removed-models; appending them again would only retrigger it.
    if [ -z "$new_entries" ]; then
      echo "${missing_count} missing model(s) for ${provider_name} already recorded in ${ADDED_MODELS_FILE}; awaiting re-render."
      continue
    fi

    pending+="$new_entries"
    echo "Added ${missing_count} Surplus model(s) to ${provider_name}: $("$JQ" -r 'join(", ")' <<<"$missing")"
  done

  if [ -n "$pending" ]; then
    mkdir -p "${ADDED_MODELS_FILE%/*}"
    printf '%s' "$pending" >>"$ADDED_MODELS_FILE"
  fi

  if [ "$any_eligible" -eq 0 ] && [ "$DRY_RUN" = "0" ]; then
    echo "No eligible Surplus models found; nothing to sync."
  fi
}

main
