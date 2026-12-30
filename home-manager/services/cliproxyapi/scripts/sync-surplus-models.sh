#!/usr/bin/env bash
# Discover live Trusted Surplus coding/bulk LLMs whose 93% prefix-cache
# agent-blended price (0.06 * fresh_in + 0.93 * cache_read + 0.01 * output
# <= $1.20/1B on /min99, /min98, /min97, and /min96, plus <= $3.50/1B market-real
# blended) qualifies, and advertise any
# missing liquid ones in CLIProxyAPI via the management API. Models already
# managed in a cooled sibling provider (such as surplus-bulk-cooled) are never
# duplicated into the uncooled pool and any existing cooled duplicates are
# pruned. Non-duplicate already-advertised models are never removed.
# jq programs stay single-quoted.
# shellcheck disable=SC2016
set -euo pipefail
umask 077

JQ="${CLIPROXY_SYNC_JQ:-@jq@}"
CURL="${CLIPROXY_SYNC_CURL:-@curl@}"
GREP="${CLIPROXY_SYNC_GREP:-@grep@}"
AWK="${CLIPROXY_SYNC_AWK:-@awk@}"
SED="${CLIPROXY_SYNC_SED:-@sed@}"
MKTEMP="${CLIPROXY_SYNC_MKTEMP:-@mktemp@}"
MKDIR="${CLIPROXY_SYNC_MKDIR:-@mkdir@}"
DIRNAME="${CLIPROXY_SYNC_DIRNAME:-@dirname@}"
CAT="${CLIPROXY_SYNC_CAT:-@cat@}"
MV="${CLIPROXY_SYNC_MV:-@mv@}"
RM="${CLIPROXY_SYNC_RM:-@rm@}"
SLEEP="${CLIPROXY_SYNC_SLEEP:-@sleep@}"
DEFAULT_MANAGEMENT_URL="@management_url@"
SURPLUS_MARKETS_URL="${CLIPROXY_SURPLUS_MARKETS_URL:-https://api.surplusintelligence.ai/api/markets}"
PRIMARY_PROVIDER_NAME="surplus-bulk"
UNTRUSTED_PROVIDER_NAME="surplus-bulk-untrusted"
UNTRUSTED_MIN98_PROVIDER_NAME="surplus-bulk-untrusted-min98"
UNTRUSTED_MIN97_PROVIDER_NAME="surplus-bulk-untrusted-min97"
UNTRUSTED_MIN96_PROVIDER_NAME="surplus-bulk-untrusted-min96"
COOLED_SUFFIX="-cooled"
POOL_ALIAS="surplus-bulk"
# provider_name:min_discount_pct:floor_price_multiplier
TIERS=(
  "surplus-bulk:99:0.01"
  "surplus-bulk-min98:98:0.02"
  "surplus-bulk-min97:97:0.03"
  "surplus-bulk-min96:96:0.04"
)
DRY_RUN=0
DETAIL_CACHE_DIR=""

cleanup() {
  if [ -n "$DETAIL_CACHE_DIR" ]; then
    "$RM" -rf "$DETAIL_CACHE_DIR"
  fi
}
trap cleanup EXIT

usage() {
  "$CAT" <<'EOF'
Usage: cliproxy-sync-surplus-models [--dry-run]

Poll the Surplus markets API once and sync eligible coding models (>=10 healthy
sellers, >=3 live healthy available trusted offers at the tier's discount floor,
agent-blended 93% prefix-cache price <= $1.20 / 1B and market-real blended
<= $3.50 / 1B) across floor providers:
  - surplus-bulk       (>=99% discount; skips models managed in
                        surplus-bulk-cooled and prunes duplicates)
  - surplus-bulk-min98 (>=98% discount, floor evaluated at 2% of list)
  - surplus-bulk-min97 (>=97% discount, floor evaluated at 3% of list)
  - surplus-bulk-min96 (>=96% discount, floor evaluated at 4% of list)
  - surplus-bulk-untrusted-min97 and -min96 (floor evaluated at 3% and 4% of
    list, because the route buys any offer down to the floor)

Options:
  --dry-run   Print eligible models and pending changes without calling PATCH.
  -h, --help  Show this help message.

Environment:
  CLIPROXY_MANAGEMENT_URL          Override the management API base URL.
  CLIPROXY_MANAGEMENT_PASSWORD     Management API bearer token (or CLIPROXY_MANAGEMENT_KEY).
  CLIPROXY_SURPLUS_MARKETS_URL     Override the Surplus markets endpoint.
  CLIPROXY_SURPLUS_MIN_FLOOR_OFFERS Minimum live healthy offers at the tier floor (default: 3).
  SURPLUS_REMOVE_MISS_THRESHOLD    Consecutive misses required before removing an untrusted model (default: 3).
  CLIPROXY_SURPLUS_MISS_STATE_FILE Override the miss-tracking state file path.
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
MIN_HEALTHY_FLOOR_OFFERS="${CLIPROXY_SURPLUS_MIN_FLOOR_OFFERS:-3}"
REMOVE_MISS_THRESHOLD="${SURPLUS_REMOVE_MISS_THRESHOLD:-3}"
MISS_STATE_FILE="${CLIPROXY_SURPLUS_MISS_STATE_FILE:-${XDG_CACHE_HOME:-${HOME}/.cache}/cliproxyapi/surplus-model-misses.json}"
PI_MODELS_FILE="${CLIPROXY_SYNC_PI_MODELS_FILE:-${HOME}/.pi/agent/models.json}"
OPENCODE_CONFIG_FILE="${CLIPROXY_SYNC_OPENCODE_CONFIG_FILE:-${HOME}/.config/opencode/opencode.jsonc}"
CLIPROXY_CONFIG_FILE="${CLIPROXY_SYNC_CONFIG_FILE:-${HOME}/.cli-proxy-api/config.yaml}"

case "$MIN_HEALTHY_FLOOR_OFFERS" in
'' | *[!0-9]*)
  die "CLIPROXY_SURPLUS_MIN_FLOOR_OFFERS must be a non-negative integer: $MIN_HEALTHY_FLOOR_OFFERS"
  ;;
esac

case "$REMOVE_MISS_THRESHOLD" in
'' | *[!0-9]*)
  die "SURPLUS_REMOVE_MISS_THRESHOLD must be a positive integer: $REMOVE_MISS_THRESHOLD"
  ;;
esac
if [ "$REMOVE_MISS_THRESHOLD" -lt 1 ]; then
  die "SURPLUS_REMOVE_MISS_THRESHOLD must be a positive integer: $REMOVE_MISS_THRESHOLD"
fi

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

fetch_markets() {
  local attempt markets
  for attempt in 1 2 3; do
    # Buffered so a dropped transfer never leaks a partial body into the result.
    if markets="$("$CURL" -sS --fail --compressed --max-time 15 "$SURPLUS_MARKETS_URL")"; then
      printf '%s\n' "$markets"
      return 0
    fi
    [ "$attempt" -eq 3 ] || "$SLEEP" 2
  done
  die "failed to fetch Surplus markets from $SURPLUS_MARKETS_URL after $attempt attempts"
}

# Download each model's market detail at most once per run. Encoding every name
# in one jq call, and never starting jq per model, matters: this runs every two
# minutes on every host, and each start costs tens of milliseconds of CPU.
fetch_market_details() {
  local models="$1" model encoded cache_file
  while IFS=$'\t' read -r model encoded; do
    [ -n "$model" ] || continue
    cache_file="${DETAIL_CACHE_DIR}/details/${encoded}.json"
    [ ! -e "$cache_file" ] || continue
    if "$CURL" -sS --fail --max-time 15 "${SURPLUS_MARKETS_URL%/}/${encoded}" >"${DETAIL_CACHE_DIR}/detail.part" 2>/dev/null; then
      # Terminates the last line, so jq never joins it to the next file.
      printf '\n' >>"${DETAIL_CACHE_DIR}/detail.part"
      "$MV" -f "${DETAIL_CACHE_DIR}/detail.part" "$cache_file"
    fi
  done < <("$JQ" -r '.[] | select(. != "") | [., @uri] | @tsv' <<<"$models")
}

# Print {model: count} of live healthy available offers at or above min_disc.
# Models in capped_models count only offers below min_disc + 1. The count is
# null when the detail cannot be fetched, parsed, or lists no offers array.
healthy_floor_offer_counts() {
  local models="$1" min_disc="$2" capped_models="$3" trusted_only="$4"
  local -a detail_files
  fetch_market_details "$models"
  detail_files=("${DETAIL_CACHE_DIR}/details/"*.json)
  # An unmatched glob stays literal; /dev/null keeps jq off standard input.
  [ -e "${detail_files[0]}" ] || detail_files=(/dev/null)
  "$JQ" -Rnc \
    --argjson models "$models" \
    --argjson min_disc "$min_disc" \
    --argjson capped "$capped_models" \
    --argjson trusted_only "$trusted_only" '
    (reduce inputs as $line ({};
      .[input_filename | split("/") | last | rtrimstr(".json")] += $line
    )) as $details |
    reduce ($models[] | select(. != "")) as $model ({};
      (try ($details[$model | @uri] | fromjson | .offers) catch null) as $offers |
      .[$model] = (
        if ($offers | type) == "array" then
          (($capped | index($model)) != null) as $is_capped |
          try ([
            $offers[]
            | select(
                (.discount_pct // 0) >= $min_disc
                and (($is_capped | not) or (.discount_pct // 0) < ($min_disc + 1))
                and .healthy == true
                and .available == true
                and ($trusted_only == 0 or .trusted == true)
              )
          ] | length) catch null
        else
          null
        end
      )
    )
  ' "${detail_files[@]}"
}

filter_untrusted_healthy_floor_models() {
  local candidates="$1" min_disc="$2"
  local counts="{}" required=0

  if [ "$MIN_HEALTHY_FLOOR_OFFERS" -gt 0 ]; then
    required=1
    counts="$(healthy_floor_offer_counts "$candidates" "$min_disc" "[]" 0)"
  fi
  "$JQ" -c --argjson candidates "$candidates" --argjson required "$required" '
    . as $counts |
    ($candidates | map(select(. != ""))) as $models |
    {
      admitted: [$models[] | select(($counts[.] // 0) >= $required)],
      skipped: [$models[] | select((($counts[.] // 0) >= $required) | not)]
    }
  ' <<<"$counts"
}

read_miss_state() {
  if [ -f "$MISS_STATE_FILE" ] && [ -r "$MISS_STATE_FILE" ]; then
    "$JQ" -c 'if type == "object" then . else {} end' "$MISS_STATE_FILE" 2>/dev/null || echo '{}'
    return 0
  fi
  echo '{}'
}

write_miss_state() {
  local state_json="$1" state_dir tmp_file
  state_dir="$("$DIRNAME" "$MISS_STATE_FILE")"
  "$MKDIR" -p "$state_dir"
  tmp_file="$("$MKTEMP" "${state_dir}/.surplus-model-misses.json.XXXXXX")"
  if printf '%s\n' "$state_json" >"$tmp_file"; then
    "$MV" -f "$tmp_file" "$MISS_STATE_FILE"
  else
    "$RM" -f "$tmp_file"
    return 1
  fi
}

classify_untrusted_floor_models() {
  local provider="$1" markets_file="$2" min_disc="$3"
  local partition counts

  partition="$("$JQ" -c --slurpfile markets_doc "$markets_file" --argjson min_disc "$min_disc" '
    def finite_nonneg:
      (type == "number") and (isnan | not) and (isinfinite | not) and . >= 0;
    ($markets_doc[0]) as $raw |
    ((if ($raw | type) == "object" then $raw.markets else $raw end) // []) as $mlist |
    (reduce $mlist[] as $m ({}; if ($m.model // "") != "" then .[$m.model] = $m else . end)) as $by_id |
    ([.models[]? | select((.alias // "") == ("untrusted/" + (.name // ""))) | .name] | unique) as $existing |
    {
      existing: $existing,
      below_floor: [
        $existing[] as $id |
        ($by_id[$id] // null) as $m |
        select($m != null) |
        (if ($m | has("best_live_discount_pct")) then ($m.best_live_discount_pct // -1) else ($m.best_discount_pct // $m.best_offer_discount_pct // $m.best_trusted_offer_discount_pct // -1) end) as $disc |
        select((($disc | finite_nonneg) and $disc >= $min_disc and $disc <= 100) | not) |
        $id
      ],
      at_floor: [
        $existing[] as $id |
        ($by_id[$id] // null) as $m |
        select($m != null) |
        (if ($m | has("best_live_discount_pct")) then ($m.best_live_discount_pct // -1) else ($m.best_discount_pct // $m.best_offer_discount_pct // $m.best_trusted_offer_discount_pct // -1) end) as $disc |
        select(($disc | finite_nonneg) and $disc >= $min_disc and $disc <= 100) |
        $id
      ]
    }
  ' <<<"$provider")"

  counts="null"
  if [ "$MIN_HEALTHY_FLOOR_OFFERS" -gt 0 ]; then
    counts="$(healthy_floor_offer_counts "$("$JQ" -c '.at_floor' <<<"$partition")" "$min_disc" "[]" 0)"
  fi

  # A model whose detail is unknown (null count) is neither stale nor healthy.
  "$JQ" -c --argjson counts "$counts" '
    {
      existing: .existing,
      stale: ((.below_floor + [.at_floor[] | select($counts != null and $counts[.] == 0)]) | unique),
      healthy: ([.at_floor[] | select($counts == null or ($counts[.] // 0) >= 1)] | unique)
    }
  ' <<<"$partition"
}

apply_removal_hysteresis() {
  local prev_state="$1" provider_name="$2" existing="$3" stale_candidates="$4" healthy_models="$5" added_models="$6" threshold="$7"
  "$JQ" -nc \
    --argjson prev_state "$prev_state" \
    --arg provider "$provider_name" \
    --argjson existing "$existing" \
    --argjson stale_candidates "$stale_candidates" \
    --argjson healthy_models "$healthy_models" \
    --argjson added_models "$added_models" \
    --argjson threshold "$threshold" '
    (($prev_state[$provider] // {}) | if type == "object" then . else {} end) as $tier_prev |
    (
      reduce ($tier_prev | keys_unsorted[]) as $m ({};
        if (($existing | index($m)) != null)
           and (($stale_candidates | index($m)) == null)
           and (($healthy_models | index($m)) == null)
           and (($added_models | index($m)) == null)
           and (($tier_prev[$m] | type) == "number")
           and (($tier_prev[$m] | floor) >= 1)
        then
          .[$m] = ($tier_prev[$m] | floor)
        else
          .
        end
      )
    ) as $carried |
    (
      reduce $stale_candidates[] as $m ({confirmed: [], retained: [], tier_next: $carried};
        ((($tier_prev[$m] // 0) | if (type == "number" and . >= 0) then floor else 0 end) + 1) as $count |
        if $count >= $threshold then
          .confirmed += [$m]
        else
          .retained += [{model: $m, misses: $count}] |
          .tier_next[$m] = $count
        end
      )
    ) as $result |
    (
      if ($result.tier_next | length) > 0 then
        $prev_state + {($provider): $result.tier_next}
      else
        $prev_state | del(.[$provider])
      end
    ) as $next_state |
    {
      confirmed_stale: ($result.confirmed | unique),
      retained: ($result.retained | sort_by(.model)),
      next_state: $next_state
    }
  '
}

filter_healthy_floor_models() {
  local candidates="$1" min_disc="$2" upper_managed="${3:-[]}"
  local counts="{}"

  if [ "$min_disc" -ge 99 ]; then
    upper_managed="[]"
  fi
  if [ "$MIN_HEALTHY_FLOOR_OFFERS" -gt 0 ]; then
    counts="$(healthy_floor_offer_counts "$candidates" "$min_disc" "$upper_managed" 1)"
  fi
  "$JQ" -c --argjson candidates "$candidates" --argjson required "$MIN_HEALTHY_FLOOR_OFFERS" '
    . as $counts |
    ($candidates | map(select(. != ""))) as $models |
    {
      admitted: [$models[] | select(($counts[.] // 0) >= $required)],
      skipped: [$models[] | select((($counts[.] // 0) >= $required) | not)]
    }
  ' <<<"$counts"
}

eligible_models_for_tier() {
  local markets="$1" min_disc="$2" multiplier="$3"
  "$JQ" -c \
    --argjson min_disc "$min_disc" \
    --argjson multiplier "$multiplier" '
    def finite_nonneg:
      (type == "number") and (isnan | not) and (isinfinite | not) and . >= 0;
    def blended_99_1($in; $cr; $out; $cache_share):
      (0.99 - $cache_share) * $in + $cache_share * $cr + 0.01 * $out;
    def agent_share($in; $cr; $live_rate):
      if $cr > $in then
        (if ($live_rate * 0.99) > 0.93 then ($live_rate * 0.99) else 0.93 end)
      else
        0.93
      end;
    def market_rate($in; $cr; $live_rate):
      if $cr > $in then
        $live_rate
      elif $live_rate > 0.95 then
        0.95
      else
        $live_rate
      end;
    (if type == "object" then .markets else . end) // []
    | [
        .[]
        | select((.best_trusted_offer_discount_pct | finite_nonneg) and .best_trusted_offer_discount_pct >= $min_disc and .best_trusted_offer_discount_pct <= 100)
        | select((.healthy_seller_count // 0) >= 10)
        | select(
            ((.providers | type) != "array")
            or ([.providers[] | select((.trusted == true or (has("trusted") | not)) and (.best_discount_pct // 0) >= $min_disc and (.healthy_seller_count // 0) > 0)] | length) > 0
          )
        | select((.best_input_per_1m | finite_nonneg) and (.best_output_per_1m | finite_nonneg))
        | .best_input_per_1m as $best_in
        | .best_output_per_1m as $best_out
        | (if has("best_cache_read_per_1m") and .best_cache_read_per_1m != null then .best_cache_read_per_1m else $best_in end) as $best_cr
        | select($best_cr | finite_nonneg)
        | (if has("cache_hit_rate_pct") and .cache_hit_rate_pct != null then
            (if (.cache_hit_rate_pct | finite_nonneg) and .cache_hit_rate_pct <= 100 then (.cache_hit_rate_pct / 100) else -1 end)
          else 0.5 end) as $live_rate
        | select(($live_rate | finite_nonneg) and $live_rate <= 1)
        | select(
            blended_99_1($best_in; $best_cr; $best_out; agent_share($best_in; $best_cr; $live_rate)) <= 1200
            and blended_99_1($best_in; $best_cr; $best_out; 0.99 * market_rate($best_in; $best_cr; $live_rate)) <= 3500
          )
        | select(
            if $min_disc >= 99 then
              true
            else
              (.direct_input_per_1m | finite_nonneg)
              and (.direct_output_per_1m | finite_nonneg)
              and (
                (.direct_input_per_1m * $multiplier) as $floor_in
                | (.direct_output_per_1m * $multiplier) as $floor_out
                | (if $best_in > 0 then ($floor_in * ($best_cr / $best_in)) elif $best_cr == 0 then 0 else $floor_in end) as $floor_cr
                | ($floor_cr | finite_nonneg)
                  and blended_99_1($floor_in; $floor_cr; $floor_out; agent_share($floor_in; $floor_cr; $live_rate)) <= 1200
              )
            end
          )
        | select((.model // "") | test("^(qwen|gemma-[34]|gemini-|openai-gpt-oss|nvidia-nemotron|mistral|ministral|deepseek|devstral|kimi|glm|palmyra|minimax|hy4)"; "i"))
        | select((.model // "") == "palmyra-vision-7b" or ((.model // "") | test("(image|video|t2v|i2v|vision|\\bvl\\b|uncensored|embed|tts|asr|audio|speech|whisper|realtime|e2ee|thinking-only)"; "i") | not))
        | .model
      ]
    | unique
  ' <<<"$markets"
}

eligible_untrusted_tier_models() {
  local markets="$1" min_disc="$2"
  "$JQ" -c --argjson min_disc "$min_disc" '
    def finite_nonneg:
      (type == "number") and (isnan | not) and (isinfinite | not) and . >= 0;
    def blended_99_1($in; $cr; $out; $cache_share):
      (0.99 - $cache_share) * $in + $cache_share * $cr + 0.01 * $out;
    def agent_share($in; $cr; $live_rate):
      if $cr > $in then
        (if ($live_rate * 0.99) > 0.93 then ($live_rate * 0.99) else 0.93 end)
      else
        0.93
      end;
    def market_rate($in; $cr; $live_rate):
      if $cr > $in then
        $live_rate
      elif $live_rate > 0.95 then
        0.95
      else
        $live_rate
      end;
    (if type == "object" then .markets else . end) // []
    | [
        .[]
        | select((.model // "") != "")
        | (if has("best_live_discount_pct") then (.best_live_discount_pct // -1) else (.best_discount_pct // .best_offer_discount_pct // .best_trusted_offer_discount_pct // -1) end) as $disc
        | select(($disc | finite_nonneg) and $disc >= $min_disc and $disc <= 100)
        | select((.healthy_sellers // .healthy_seller_count // 0) >= 20)
        | select((.best_input_per_1m | finite_nonneg) and (.best_output_per_1m | finite_nonneg))
        | .best_input_per_1m as $best_in
        | .best_output_per_1m as $best_out
        | (if has("best_cache_read_per_1m") and .best_cache_read_per_1m != null then .best_cache_read_per_1m else $best_in end) as $best_cr
        | select($best_cr | finite_nonneg)
        | (if has("cache_hit_rate_pct") and .cache_hit_rate_pct != null then
            (if (.cache_hit_rate_pct | finite_nonneg) and .cache_hit_rate_pct <= 100 then (.cache_hit_rate_pct / 100) else -1 end)
          else 0.5 end) as $live_rate
        | select(($live_rate | finite_nonneg) and $live_rate <= 1)
        | select(
            blended_99_1($best_in; $best_cr; $best_out; agent_share($best_in; $best_cr; $live_rate)) <= 1200
            and blended_99_1($best_in; $best_cr; $best_out; 0.99 * market_rate($best_in; $best_cr; $live_rate)) <= 3500
          )
        | select(
            if $min_disc >= 98 then
              true
            else
              (.direct_input_per_1m | finite_nonneg)
              and (.direct_output_per_1m | finite_nonneg)
              and (
                ((100 - $min_disc) / 100) as $multiplier
                | (.direct_input_per_1m * $multiplier) as $floor_in
                | (.direct_output_per_1m * $multiplier) as $floor_out
                | (if $best_in > 0 then ($floor_in * ($best_cr / $best_in)) elif $best_cr == 0 then 0 else $floor_in end) as $floor_cr
                | ($floor_cr | finite_nonneg)
                  and blended_99_1($floor_in; $floor_cr; $floor_out; agent_share($floor_in; $floor_cr; $live_rate)) <= 1200
              )
            end
          )
        | select((.model // "") == "palmyra-vision-7b" or ((.model // "") | test("(image|video|t2v|i2v|vision|\\bvl\\b|uncensored|embed|tts|asr|audio|speech|whisper|realtime|e2ee|thinking-only|flux|dall-e|sora|veo|midjourney|moderation|rerank|transcribe)"; "i") | not))
        | .model
      ]
    | unique
  ' <<<"$markets"
}

ensure_untrusted_payload_filter() {
  local tmp_file
  [ -f "$CLIPROXY_CONFIG_FILE" ] || return 0
  [ -w "$CLIPROXY_CONFIG_FILE" ] || return 0
  if "$GREP" -Fq 'name: "untrusted/*"' "$CLIPROXY_CONFIG_FILE"; then
    return 0
  fi
  "$GREP" -Eq '^  filter:[[:space:]]*$' "$CLIPROXY_CONFIG_FILE" || return 0

  if [ "$DRY_RUN" = "1" ]; then
    echo "Dry run: would add payload.filter prompt_cache_key rule for untrusted/* in ${CLIPROXY_CONFIG_FILE}"
    return 0
  fi

  tmp_file="$("$MKTEMP" "$("$DIRNAME" "$CLIPROXY_CONFIG_FILE")/.config.yaml.XXXXXX")"
  if "$AWK" '
    {
      print
      if (!inserted && $0 ~ /^  filter:[[:space:]]*$/) {
        print "    - models:"
        print "        - name: \"untrusted/*\""
        print "          protocol: \"openai\""
        print "      params:"
        print "        - \"prompt_cache_key\""
        inserted = 1
      }
    }
  ' "$CLIPROXY_CONFIG_FILE" >"$tmp_file"; then
    "$CAT" "$tmp_file" >"$CLIPROXY_CONFIG_FILE"
    "$RM" -f "$tmp_file"
    echo "Added payload.filter prompt_cache_key rule for untrusted/* in ${CLIPROXY_CONFIG_FILE}"
  else
    "$RM" -f "$tmp_file"
    return 1
  fi
}

sync_untrusted_tier() {
  local provider_name="$1" min_disc="$2" markets_file="$3" eligible="$4" compat="$5"
  local provider eligible_count candidate_missing candidate_missing_count offer_check
  local missing missing_count skipped skipped_count floor_status existing stale_candidates healthy_models
  local prev_state hysteresis stale stale_count retained retained_count next_state patch_body

  provider="$("$JQ" -c --arg name "$provider_name" \
    'first(.["openai-compatibility"][]? | select(.name == $name)) // empty' <<<"$compat")"
  if [ -z "$provider" ]; then
    return 0
  fi

  ensure_untrusted_payload_filter

  eligible_count="$("$JQ" -r 'length' <<<"$eligible")"
  if [ "$DRY_RUN" = "1" ]; then
    echo "Eligible untrusted Surplus models for ${provider_name} (min${min_disc}, ${eligible_count}):"
    "$JQ" -r '.[] | "  - \(.)"' <<<"$eligible"
  fi

  candidate_missing="$("$JQ" -c --argjson eligible "$eligible" '
    ([.models[]? | select((.alias // "") == ("untrusted/" + (.name // ""))) | .name] | unique) as $existing
    | [$eligible[] | select(. as $id | ($existing | index($id)) == null)]
  ' <<<"$provider")"
  candidate_missing_count="$("$JQ" -r 'length' <<<"$candidate_missing")"

  missing="[]"
  skipped="[]"
  if [ "$candidate_missing_count" -gt 0 ]; then
    offer_check="$(filter_untrusted_healthy_floor_models "$candidate_missing" "$min_disc")"
    missing="$("$JQ" -c '.admitted' <<<"$offer_check")"
    skipped="$("$JQ" -c '.skipped' <<<"$offer_check")"
  fi
  missing_count="$("$JQ" -r 'length' <<<"$missing")"
  skipped_count="$("$JQ" -r 'length' <<<"$skipped")"

  floor_status="$(classify_untrusted_floor_models "$provider" "$markets_file" "$min_disc")"
  existing="$("$JQ" -c '.existing' <<<"$floor_status")"
  stale_candidates="$("$JQ" -c '.stale' <<<"$floor_status")"
  healthy_models="$("$JQ" -c '.healthy' <<<"$floor_status")"

  prev_state="$(read_miss_state)"
  hysteresis="$(apply_removal_hysteresis "$prev_state" "$provider_name" "$existing" "$stale_candidates" "$healthy_models" "$missing" "$REMOVE_MISS_THRESHOLD")"
  stale="$("$JQ" -c '.confirmed_stale' <<<"$hysteresis")"
  stale_count="$("$JQ" -r 'length' <<<"$stale")"
  retained="$("$JQ" -c '.retained' <<<"$hysteresis")"
  retained_count="$("$JQ" -r 'length' <<<"$retained")"
  next_state="$("$JQ" -c '.next_state' <<<"$hysteresis")"

  if [ "$skipped_count" -gt 0 ]; then
    echo "Skipped ${skipped_count} untrusted Surplus model(s) for ${provider_name} (<1 healthy >=${min_disc}% offers): $("$JQ" -r 'join(", ")' <<<"$skipped")"
  fi

  if [ "$retained_count" -gt 0 ]; then
    if [ "$DRY_RUN" = "1" ]; then
      echo "Dry run: would retain ${retained_count} untrusted Surplus model(s) in ${provider_name} (below ${REMOVE_MISS_THRESHOLD}-miss removal threshold): $("$JQ" -r --argjson t "$REMOVE_MISS_THRESHOLD" '[.[] | "\(.model) (\(.misses)/\($t))"] | join(", ")' <<<"$retained")"
    else
      echo "Retained ${retained_count} untrusted Surplus model(s) in ${provider_name} (below ${REMOVE_MISS_THRESHOLD}-miss removal threshold): $("$JQ" -r --argjson t "$REMOVE_MISS_THRESHOLD" '[.[] | "\(.model) (\(.misses)/\($t))"] | join(", ")' <<<"$retained")"
    fi
  fi

  if [ "$missing_count" -eq 0 ] && [ "$stale_count" -eq 0 ]; then
    if [ "$DRY_RUN" != "1" ] && [ "$next_state" != "$prev_state" ]; then
      write_miss_state "$next_state"
    fi
    if [ "$eligible_count" -gt 0 ] && [ "$skipped_count" -eq 0 ] && [ "$retained_count" -eq 0 ]; then
      echo "All ${eligible_count} eligible untrusted Surplus models are already advertised in ${provider_name}."
    fi
    return 0
  fi

  if [ "$DRY_RUN" = "1" ]; then
    if [ "$stale_count" -gt 0 ]; then
      echo "Dry run: would remove ${stale_count} stale untrusted model(s) from ${provider_name}:"
      "$JQ" -r '.[] | "  - untrusted/\(.)"' <<<"$stale"
    fi
    if [ "$missing_count" -gt 0 ]; then
      echo "Dry run: would add ${missing_count} untrusted model(s) to ${provider_name}:"
      "$JQ" -r '.[] | "  + untrusted/\(.)"' <<<"$missing"
    fi
    return 0
  fi

  patch_body="$("$JQ" -c --arg name "$provider_name" --argjson stale "$stale" --argjson missing "$missing" '
    (.models = (
      [(.models // [])[] | select(
        ((.alias // "") == ("untrusted/" + (.name // "")) and (.name as $id | ($stale | index($id)) != null)) | not
      )]
      + [$missing[] | {name: ., alias: ("untrusted/" + .), "force-mapping": true}]
    )) as $updated
    | {name: $name, value: $updated}
  ' <<<"$provider")"

  management PATCH /openai-compatibility "$patch_body" >/dev/null
  if [ "$next_state" != "$prev_state" ]; then
    write_miss_state "$next_state"
  fi
  if [ "$stale_count" -gt 0 ]; then
    echo "Removed ${stale_count} stale untrusted Surplus model(s) from ${provider_name}: $("$JQ" -r 'join(", ")' <<<"$stale")"
  fi
  if [ "$missing_count" -gt 0 ]; then
    echo "Added ${missing_count} untrusted Surplus model(s) to ${provider_name}: $("$JQ" -r 'join(", ")' <<<"$missing")"
  fi
}

sync_untrusted_provider() {
  local markets="$1" markets_file="$2" compat="$3"
  local eligible_min99 eligible_min98 eligible_min97 eligible_min96

  eligible_min99="$(eligible_untrusted_tier_models "$markets" 99)"
  sync_untrusted_tier "$UNTRUSTED_PROVIDER_NAME" 99 "$markets_file" "$eligible_min99" "$compat"

  eligible_min98="$(eligible_untrusted_tier_models "$markets" 98)"
  sync_untrusted_tier "$UNTRUSTED_MIN98_PROVIDER_NAME" 98 "$markets_file" "$eligible_min98" "$compat"

  eligible_min97="$(eligible_untrusted_tier_models "$markets" 97)"
  sync_untrusted_tier "$UNTRUSTED_MIN97_PROVIDER_NAME" 97 "$markets_file" "$eligible_min97" "$compat"

  eligible_min96="$(eligible_untrusted_tier_models "$markets" 96)"
  sync_untrusted_tier "$UNTRUSTED_MIN96_PROVIDER_NAME" 96 "$markets_file" "$eligible_min96" "$compat"
}

sync_pi_models_json() {
  local markets_file="$1" managed_models="$2"
  local missing missing_count tmp_file

  [ -f "$PI_MODELS_FILE" ] || return 0
  [ -w "$("$DIRNAME" "$PI_MODELS_FILE")" ] || return 0

  missing="$("$JQ" -c --argjson managed "$managed_models" '
    ([.providers.cliproxyapi.models[]?.id]) as $existing |
    [
      $managed[] |
      select(test("^(voxtral|whisper|tts|embed|flux)-"; "i") | not) |
      select(. as $id | ($existing | index($id)) == null)
    ] | unique
  ' "$PI_MODELS_FILE" 2>/dev/null)" || return 0

  missing_count="$("$JQ" -r 'length' <<<"$missing")"
  if [ "$missing_count" -eq 0 ]; then
    return 0
  fi

  if [ "$DRY_RUN" = "1" ]; then
    echo "Dry run: would sync ${missing_count} Surplus model(s) into ${PI_MODELS_FILE}:"
    "$JQ" -r '.[] | "  + \(.)"' <<<"$missing"
    return 0
  fi

  tmp_file="$("$MKTEMP" "$("$DIRNAME" "$PI_MODELS_FILE")/.models.json.XXXXXX")"
  if "$JQ" --argjson missing "$missing" --slurpfile markets_doc "$markets_file" '
    ($markets_doc[0]) as $markets |
    ((if ($markets | type) == "object" then $markets.markets else $markets end) // []) as $mlist |
    (reduce $mlist[] as $m ({}; if ($m.model // "") != "" then .[$m.model] = $m else . end)) as $by_id |
    .providers.cliproxyapi.models += [
      $missing[] as $id |
      ($by_id[$id] // {}) as $m |
      {
        id: $id,
        name: $id,
        api: "openai-completions",
        reasoning: false,
        input: ["text"],
        cost: {
          input: ((($m.direct_input_per_1m // 0) | tonumber) / 1000000),
          output: ((($m.direct_output_per_1m // 0) | tonumber) / 1000000),
          cacheRead: 0,
          cacheWrite: 0
        },
        contextWindow: 128000,
        maxTokens: 8192,
        compat: {
          supportsDeveloperRole: false,
          supportsReasoningEffort: false,
          supportsStore: false,
          maxTokensField: "max_tokens"
        }
      }
    ]
  ' "$PI_MODELS_FILE" >"$tmp_file"; then
    "$MV" -f "$tmp_file" "$PI_MODELS_FILE"
    echo "Synced ${missing_count} Surplus model(s) into ${PI_MODELS_FILE}: $("$JQ" -r 'join(", ")' <<<"$missing")"
  else
    "$RM" -f "$tmp_file"
    return 1
  fi
}

sync_opencode_config_jsonc() {
  local managed_models="$1"
  local clean_json missing missing_count tmp_file

  [ -f "$OPENCODE_CONFIG_FILE" ] || return 0
  [ -w "$("$DIRNAME" "$OPENCODE_CONFIG_FILE")" ] || return 0

  clean_json="$("$SED" '/^[[:space:]]*\/\//d' "$OPENCODE_CONFIG_FILE")"
  missing="$("$JQ" -c --argjson managed "$managed_models" '
    (.providers // {}) as $p |
    [
      $managed[] as $id |
      select($id | test("^(voxtral|whisper|tts|embed|flux)-"; "i") | not) |
      select(
        (($p.shunkakinoki.models // {}) | has($id) | not)
        or (($p.cliproxyapi.models // {}) | has($id) | not)
      ) |
      $id
    ] | unique
  ' <<<"$clean_json" 2>/dev/null)" || return 0

  missing_count="$("$JQ" -r 'length' <<<"$missing")"
  if [ "$missing_count" -eq 0 ]; then
    return 0
  fi

  if [ "$DRY_RUN" = "1" ]; then
    echo "Dry run: would sync ${missing_count} Surplus model(s) into ${OPENCODE_CONFIG_FILE}:"
    "$JQ" -r '.[] | "  + \(.)"' <<<"$missing"
    return 0
  fi

  tmp_file="$("$MKTEMP" "$("$DIRNAME" "$OPENCODE_CONFIG_FILE")/.opencode.jsonc.XXXXXX")"
  if "$JQ" --argjson missing "$missing" '
    reduce $missing[] as $id (.;
      if (.providers.shunkakinoki.models // null) != null and ((.providers.shunkakinoki.models | has($id)) | not) then
        .providers.shunkakinoki.models[$id] = {name: ($id + " (via CLIProxy)")}
      else . end
      | if (.providers.cliproxyapi.models // null) != null and ((.providers.cliproxyapi.models | has($id)) | not) then
        .providers.cliproxyapi.models[$id] = {name: ($id + " (via local CLIProxyAPI)")}
      else . end
    )
  ' <<<"$clean_json" >"$tmp_file"; then
    "$MV" -f "$tmp_file" "$OPENCODE_CONFIG_FILE"
    echo "Synced ${missing_count} Surplus model(s) into ${OPENCODE_CONFIG_FILE}: $("$JQ" -r 'join(", ")' <<<"$missing")"
  else
    "$RM" -f "$tmp_file"
    return 1
  fi
}

sync_harness_configs() {
  local markets_file="$1" managed_models="$2"
  sync_pi_models_json "$markets_file" "$managed_models"
  sync_opencode_config_jsonc "$managed_models"
}

main() {
  local markets markets_file compat="" tier provider_name cooled_name min_disc multiplier
  local eligible eligible_count provider cooled_models cooled_duplicates duplicate_count
  local candidate_missing candidate_missing_count offer_check missing missing_count skipped skipped_count
  local min99_managed="[]" upper_managed="[]"
  local patch_body
  local any_eligible=0 any_changed=0

  DETAIL_CACHE_DIR="$("$MKTEMP" -d)"
  "$MKDIR" -p "${DETAIL_CACHE_DIR}/details"
  markets="$(fetch_markets)"
  markets_file="${DETAIL_CACHE_DIR}/markets.json"
  printf '%s\n' "$markets" >"$markets_file"

  if [ -z "$MANAGEMENT_KEY" ]; then
    if [ "$DRY_RUN" = "1" ]; then
      for tier in "${TIERS[@]}"; do
        IFS=':' read -r provider_name min_disc multiplier <<<"$tier"
        eligible="$(eligible_models_for_tier "$markets" "$min_disc" "$multiplier")"
        eligible_count="$("$JQ" -r 'length' <<<"$eligible")"
        echo "Eligible Surplus models for ${provider_name} (min${min_disc}, ${eligible_count}):"
        "$JQ" -r '.[] | "  - \(.)"' <<<"$eligible"
      done
      echo "Dry run: CLIPROXY_MANAGEMENT_PASSWORD unset; skipping management API diff."
      return 0
    fi
    # Client/worker hosts without a local CLIProxyAPI management key still sync
    # eligible Surplus models into local harness configs (pi, opencode).
    min99_managed="$(eligible_models_for_tier "$markets" 99 0.01)"
    if [ "$min99_managed" != "[]" ]; then
      sync_harness_configs "$markets_file" "$min99_managed"
    fi
    return 0
  fi

  if ! compat="$(management GET /openai-compatibility 2>/dev/null)"; then
    # Local CLIProxyAPI management API unreachable (e.g. non-router host); fall
    # back to syncing local harness configs from live Surplus markets.
    min99_managed="$(eligible_models_for_tier "$markets" 99 0.01)"
    if [ "$min99_managed" != "[]" ]; then
      sync_harness_configs "$markets_file" "$min99_managed"
    fi
    return 0
  fi

  for tier in "${TIERS[@]}"; do
    IFS=':' read -r provider_name min_disc multiplier <<<"$tier"
    cooled_name="${provider_name}${COOLED_SUFFIX}"
    eligible="$(eligible_models_for_tier "$markets" "$min_disc" "$multiplier")"
    eligible_count="$("$JQ" -r 'length' <<<"$eligible")"

    if [ "$DRY_RUN" = "1" ]; then
      echo "Eligible Surplus models for ${provider_name} (min${min_disc}, ${eligible_count}):"
      "$JQ" -r '.[] | "  - \(.)"' <<<"$eligible"
    fi

    if [ "$eligible_count" -gt 0 ]; then
      any_eligible=1
    fi

    if [ -z "$compat" ]; then
      compat="$(management GET /openai-compatibility)" || exit 1
    fi

    provider="$("$JQ" -c --arg name "$provider_name" \
      'first(.["openai-compatibility"][]? | select(.name == $name)) // empty' <<<"$compat")"
    if [ -z "$provider" ]; then
      if [ "$provider_name" = "$PRIMARY_PROVIDER_NAME" ]; then
        die "provider '${provider_name}' not found in /openai-compatibility"
      fi
      continue
    fi

    cooled_models="$("$JQ" -c --arg name "$cooled_name" '
      [.["openai-compatibility"][]? | select(.name == $name) | .models[]?.name] | unique
    ' <<<"$compat")"

    cooled_duplicates="$("$JQ" -c --argjson cooled "$cooled_models" '
      [.models[]?.name | select(. as $id | ($cooled | index($id)) != null)] | unique
    ' <<<"$provider")"
    duplicate_count="$("$JQ" -r 'length' <<<"$cooled_duplicates")"

    candidate_missing="$("$JQ" -c --argjson eligible "$eligible" --argjson cooled "$cooled_models" '
      (([.models[]?.name] + $cooled) | unique) as $managed
      | [$eligible[] | select(. as $id | ($managed | index($id)) == null)]
    ' <<<"$provider")"
    candidate_missing_count="$("$JQ" -r 'length' <<<"$candidate_missing")"

    missing="[]"
    skipped="[]"
    if [ "$candidate_missing_count" -gt 0 ]; then
      offer_check="$(filter_healthy_floor_models "$candidate_missing" "$min_disc" "$upper_managed")"
      missing="$("$JQ" -c '.admitted' <<<"$offer_check")"
      skipped="$("$JQ" -c '.skipped' <<<"$offer_check")"
    fi
    upper_managed="$("$JQ" -c --argjson prev "$upper_managed" --argjson cooled "$cooled_models" --argjson added "$missing" '
      (($prev + [.models[]?.name] + $cooled + $added) | unique)
    ' <<<"$provider")"
    if [ "$min_disc" -eq 99 ]; then
      min99_managed="$upper_managed"
    fi
    missing_count="$("$JQ" -r 'length' <<<"$missing")"
    skipped_count="$("$JQ" -r 'length' <<<"$skipped")"

    if [ "$skipped_count" -gt 0 ]; then
      echo "Skipped ${skipped_count} Surplus model(s) for ${provider_name} (<${MIN_HEALTHY_FLOOR_OFFERS} healthy >=${min_disc}% offers): $("$JQ" -r 'join(", ")' <<<"$skipped")"
    fi

    if [ "$missing_count" -eq 0 ] && [ "$duplicate_count" -eq 0 ]; then
      if [ "$eligible_count" -gt 0 ] && [ "$skipped_count" -eq 0 ]; then
        echo "All ${eligible_count} eligible Surplus models are already advertised in ${provider_name}."
      fi
      continue
    fi

    if [ "$DRY_RUN" = "1" ]; then
      if [ "$duplicate_count" -gt 0 ]; then
        echo "Dry run: would remove ${duplicate_count} cooled duplicate model(s) from ${provider_name}:"
        "$JQ" -r '.[] | "  - \(.)"' <<<"$cooled_duplicates"
      fi
      if [ "$missing_count" -gt 0 ]; then
        echo "Dry run: would add ${missing_count} model(s) to ${provider_name}:"
        "$JQ" -r '.[] | "  + \(.)"' <<<"$missing"
      fi
      continue
    fi

    patch_body="$("$JQ" -c --arg name "$provider_name" --arg alias "$POOL_ALIAS" \
      --argjson duplicates "$cooled_duplicates" --argjson missing "$missing" '
      (.models = (
        [(.models // [])[] | select(.name as $id | ($duplicates | index($id)) == null)]
        + [$missing[] | {name: ., alias: $alias}, {name: ., alias: .}]
      )) as $updated
      | {name: $name, value: $updated}
    ' <<<"$provider")"

    management PATCH /openai-compatibility "$patch_body" >/dev/null
    any_changed=1
    if [ "$duplicate_count" -gt 0 ]; then
      echo "Removed ${duplicate_count} cooled duplicate model(s) from ${provider_name}: $("$JQ" -r 'join(", ")' <<<"$cooled_duplicates")"
    fi
    if [ "$missing_count" -gt 0 ]; then
      echo "Added ${missing_count} Surplus model(s) to ${provider_name}: $("$JQ" -r 'join(", ")' <<<"$missing")"
    fi
  done

  sync_untrusted_provider "$markets" "$markets_file" "$compat"

  if [ "$min99_managed" != "[]" ]; then
    sync_harness_configs "$markets_file" "$min99_managed"
  fi

  if [ "$any_eligible" -eq 0 ] && [ "$any_changed" -eq 0 ] && [ "$DRY_RUN" = "0" ]; then
    echo "No eligible Surplus models found; nothing to sync."
  fi
}

main
