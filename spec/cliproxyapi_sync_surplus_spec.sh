#!/usr/bin/env bash
# shellcheck disable=SC2329,SC2016

Describe 'cliproxyapi/sync-surplus-models.sh'
SCRIPT="$PWD/home-manager/services/cliproxyapi/scripts/sync-surplus-models.sh"

setup_sync() {
  unset CLIPROXY_MANAGEMENT_URL CLIPROXY_MANAGEMENT_PASSWORD CLIPROXY_MANAGEMENT_KEY CLIPROXY_SURPLUS_MARKETS_URL CLIPROXY_SURPLUS_MIN_FLOOR_OFFERS SURPLUS_REMOVE_MISS_THRESHOLD CLIPROXY_SURPLUS_MISS_STATE_FILE XDG_CACHE_HOME CLIPROXY_SYNC_CURL CLIPROXY_SYNC_JQ CLIPROXY_SYNC_GREP CLIPROXY_SYNC_AWK CLIPROXY_SYNC_SED CLIPROXY_SYNC_MKTEMP CLIPROXY_SYNC_MKDIR CLIPROXY_SYNC_DIRNAME CLIPROXY_SYNC_CAT CLIPROXY_SYNC_MV CLIPROXY_SYNC_RM CLIPROXY_SYNC_SLEEP
  TEMP_SYNC=$(mktemp -d)
  mkdir -p "$TEMP_SYNC/bin" "$TEMP_SYNC/dotfiles"
  printf '%s\n' 'CLIPROXY_MANAGEMENT_PASSWORD=test-management-key' >"$TEMP_SYNC/dotfiles/.env"
  sed -e "s|@jq@|jq|g" \
    -e "s|@curl@|$TEMP_SYNC/bin/curl|g" \
    -e "s|@grep@|grep|g" \
    -e "s|@awk@|awk|g" \
    -e "s|@sed@|sed|g" \
    -e "s|@mktemp@|mktemp|g" \
    -e "s|@mkdir@|mkdir|g" \
    -e "s|@dirname@|dirname|g" \
    -e "s|@cat@|cat|g" \
    -e "s|@mv@|mv|g" \
    -e "s|@rm@|rm|g" \
    -e "s|@sleep@|sleep|g" \
    -e "s|@management_url@|http://127.0.0.1:8317/v0/management|g" \
    "$SCRIPT" >"$TEMP_SYNC/sync-surplus-models.sh"

  cat >"$TEMP_SYNC/bin/curl" <<'STUB'
#!/usr/bin/env bash
method="GET" url="" body=""
while [ "$#" -gt 0 ]; do
  case "$1" in
  -X)
    method="$2"
    shift 2
    ;;
  http*)
    url="$1"
    shift
    ;;
  --data-binary)
    [ "${2:-}" = "@-" ] && body="$(cat)"
    shift 2
    ;;
  *)
    shift
    ;;
  esac
done
printf '%s %s\n' "$method" "$url" >>"$CURL_LOG"
[ -z "$body" ] || printf 'BODY %s\n' "$body" >>"$CURL_LOG"
case "$url" in
*/api/markets)
  if [ "$(grep -c '/api/markets$' "$CURL_LOG")" -le "${FAKE_MARKETS_DROPS:-0}" ]; then
    printf '{"markets":[{"model":"trunc'
    echo 'curl: (56) Recv failure: Connection reset by peer' >&2
    exit 56
  fi
  if [ "${FAKE_LARGE_MARKETS:-0}" = "1" ]; then
    jq -nc '
      {
        markets: (
          [
            {"model":"openai-gpt-oss-120b","best_trusted_offer_discount_pct":99.9,"healthy_seller_count":200,"best_input_per_1m":60,"best_output_per_1m":240,"direct_input_per_1m":35000,"direct_output_per_1m":100000},
            {"model":"qwen3.6-27b","best_trusted_offer_discount_pct":99.5,"healthy_seller_count":50,"best_cache_read_per_1m":452,"best_input_per_1m":1500,"best_output_per_1m":15000,"direct_input_per_1m":60000,"direct_output_per_1m":200000}
          ] + [
            range(0; 400) | {
              model: ("filler-model-" + tostring),
              best_trusted_offer_discount_pct: 50,
              healthy_seller_count: 1,
              best_input_per_1m: 99999,
              best_output_per_1m: 99999,
              direct_input_per_1m: 99999,
              direct_output_per_1m: 99999,
              padding: ("x" * 350)
            }
          ]
        )
      }
    '
  elif [ "${FAKE_COOLED_SCENARIO:-0}" = "1" ]; then
    cat <<'JSON'
{"markets":[
  {"model":"openai-gpt-oss-120b","best_trusted_offer_discount_pct":99.92,"healthy_seller_count":281,"best_input_per_1m":56,"best_output_per_1m":240,"direct_input_per_1m":70000,"direct_output_per_1m":300000},
  {"model":"nvidia-nemotron-3-nano-30b-a3b","best_trusted_offer_discount_pct":99.1,"healthy_seller_count":117,"best_input_per_1m":540,"best_output_per_1m":2160,"direct_input_per_1m":60000,"direct_output_per_1m":240000},
  {"model":"glm-4.7-flash","best_trusted_offer_discount_pct":99.1,"healthy_seller_count":135,"best_input_per_1m":540,"best_output_per_1m":3600,"direct_input_per_1m":60500,"direct_output_per_1m":400000},
  {"model":"qwen3-zero-offer","best_trusted_offer_discount_pct":99.1,"healthy_seller_count":80,"best_input_per_1m":100,"best_output_per_1m":200,"direct_input_per_1m":20000,"direct_output_per_1m":40000},
  {"model":"qwen3-thin-offer","best_trusted_offer_discount_pct":99.1,"healthy_seller_count":80,"best_input_per_1m":100,"best_output_per_1m":200,"direct_input_per_1m":20000,"direct_output_per_1m":40000},
  {"model":"qwen3-no-provider-ge99","best_trusted_offer_discount_pct":99.1,"healthy_seller_count":80,"best_input_per_1m":100,"best_output_per_1m":200,"direct_input_per_1m":20000,"direct_output_per_1m":40000,"providers":[{"provider":"bedrock","trusted":true,"best_discount_pct":86,"healthy_seller_count":80}]},
  {"model":"qwen3-untrusted-provider-ge99","best_trusted_offer_discount_pct":99.1,"healthy_seller_count":80,"best_input_per_1m":100,"best_output_per_1m":200,"direct_input_per_1m":20000,"direct_output_per_1m":40000,"providers":[{"provider":"synap","trusted":false,"best_discount_pct":99.5,"healthy_seller_count":80}]},
  {"model":"qwen3-liquid-new","best_trusted_offer_discount_pct":99.5,"healthy_seller_count":90,"best_input_per_1m":100,"best_output_per_1m":200,"direct_input_per_1m":20000,"direct_output_per_1m":40000,"providers":[{"provider":"groq","trusted":true,"best_discount_pct":99.5,"healthy_seller_count":40}]}
]}
JSON
  elif [ "${FAKE_UNTRUSTED_PRUNE_SCENARIO:-0}" = "1" ]; then
    cat <<'JSON'
{"markets":[
  {"model":"openai-gpt-oss-120b","best_live_discount_pct":99.9,"best_trusted_offer_discount_pct":99.9,"healthy_seller_count":200,"best_input_per_1m":60,"best_output_per_1m":240,"direct_input_per_1m":35000,"direct_output_per_1m":100000},
  {"model":"deepseek-v4.1-flash","best_live_discount_pct":98.66,"best_discount_pct":99.99,"best_trusted_offer_discount_pct":83.8,"healthy_seller_count":532,"best_cache_read_per_1m":56,"best_input_per_1m":2809,"best_output_per_1m":10433,"cache_hit_rate_pct":89.7,"direct_input_per_1m":202500,"direct_output_per_1m":720000},
  {"model":"untrusted-dry-detail","best_live_discount_pct":99.2,"best_discount_pct":99.9,"best_trusted_offer_discount_pct":0,"healthy_seller_count":80,"best_cache_read_per_1m":50,"best_input_per_1m":500,"best_output_per_1m":1000,"direct_input_per_1m":62500,"direct_output_per_1m":125000},
  {"model":"untrusted-null-live","best_live_discount_pct":null,"best_discount_pct":99.99,"best_trusted_offer_discount_pct":0,"healthy_seller_count":80,"best_cache_read_per_1m":50,"best_input_per_1m":500,"best_output_per_1m":1000},
  {"model":"untrusted-detail-error","best_live_discount_pct":99.3,"best_discount_pct":99.9,"best_trusted_offer_discount_pct":0,"healthy_seller_count":80,"best_cache_read_per_1m":50,"best_input_per_1m":500,"best_output_per_1m":1000}
]}
JSON
  elif [ "${FAKE_UNTRUSTED_MIN98_SCENARIO:-0}" = "1" ]; then
    cat <<'JSON'
{"markets":[
  {"model":"openai-gpt-oss-120b","best_live_discount_pct":99.9,"best_trusted_offer_discount_pct":99.9,"healthy_seller_count":200,"best_input_per_1m":60,"best_output_per_1m":240,"direct_input_per_1m":35000,"direct_output_per_1m":100000},
  {"model":"gpt-6-luna","best_live_discount_pct":98.88,"best_trusted_offer_discount_pct":0,"healthy_seller_count":45,"best_cache_read_per_1m":112,"best_input_per_1m":1120,"best_output_per_1m":5600,"direct_input_per_1m":100000,"direct_output_per_1m":500000},
  {"model":"gemini-3-flash-preview","best_live_discount_pct":98.5,"best_trusted_offer_discount_pct":0,"healthy_seller_count":2200,"best_cache_read_per_1m":700,"best_input_per_1m":3500,"best_output_per_1m":19000,"cache_hit_rate_pct":80.0,"direct_input_per_1m":500000,"direct_output_per_1m":3000000},
  {"model":"gemini-3.1-flash-lite","best_live_discount_pct":98.21,"best_trusted_offer_discount_pct":0,"healthy_seller_count":1679,"best_cache_read_per_1m":447,"best_input_per_1m":4475,"best_output_per_1m":26850,"cache_hit_rate_pct":34.9,"direct_input_per_1m":250000,"direct_output_per_1m":1500000},
  {"model":"glm-5.3-flash","best_live_discount_pct":97.5,"best_trusted_offer_discount_pct":0,"healthy_seller_count":25,"best_cache_read_per_1m":13,"best_input_per_1m":65,"best_output_per_1m":217,"direct_input_per_1m":65000,"direct_output_per_1m":217000},
  {"model":"expensive-market-real","best_live_discount_pct":98.5,"best_trusted_offer_discount_pct":0,"healthy_seller_count":40,"best_cache_read_per_1m":50,"best_input_per_1m":7500,"best_output_per_1m":2000},
  {"model":"gemini-4-hydrogen","best_live_discount_pct":98.2,"best_trusted_offer_discount_pct":0,"healthy_seller_count":1898,"best_cache_read_per_1m":1350,"best_input_per_1m":27000,"best_output_per_1m":135000},
  {"model":"pricier-cache-read","best_live_discount_pct":98.5,"best_trusted_offer_discount_pct":0,"healthy_seller_count":40,"best_cache_read_per_1m":1350,"best_input_per_1m":500,"best_output_per_1m":500},
  {"model":"negative-price","best_live_discount_pct":98.5,"best_trusted_offer_discount_pct":0,"healthy_seller_count":40,"best_cache_read_per_1m":5,"best_input_per_1m":-10,"best_output_per_1m":10}
]}
JSON
  elif [ "${FAKE_UNTRUSTED_SCENARIO:-0}" = "1" ]; then
    cat <<'JSON'
{"markets":[
  {"model":"openai-gpt-oss-120b","best_live_discount_pct":99.9,"best_trusted_offer_discount_pct":99.9,"healthy_seller_count":200,"best_input_per_1m":60,"best_output_per_1m":240,"direct_input_per_1m":35000,"direct_output_per_1m":100000},
  {"model":"gpt-6-luna","best_live_discount_pct":99.2,"best_trusted_offer_discount_pct":0,"healthy_seller_count":45,"best_cache_read_per_1m":10,"best_input_per_1m":100,"best_output_per_1m":500,"direct_input_per_1m":100000,"direct_output_per_1m":500000},
  {"model":"glm-5.3-flash","best_live_discount_pct":96.5,"best_trusted_offer_discount_pct":0,"healthy_seller_count":25,"best_cache_read_per_1m":13,"best_input_per_1m":65,"best_output_per_1m":217,"direct_input_per_1m":65000,"direct_output_per_1m":217000},
  {"model":"claude-low-discount","best_live_discount_pct":95.9,"best_trusted_offer_discount_pct":0,"healthy_seller_count":80,"best_input_per_1m":50,"best_output_per_1m":100},
  {"model":"claude-thin-sellers","best_live_discount_pct":99.0,"best_trusted_offer_discount_pct":0,"healthy_seller_count":19,"best_input_per_1m":50,"best_output_per_1m":100},
  {"model":"claude-over-cap","best_live_discount_pct":99.0,"best_trusted_offer_discount_pct":0,"healthy_seller_count":80,"best_input_per_1m":1200,"best_output_per_1m":2000},
  {"model":"flux-image-untrusted","best_live_discount_pct":99.5,"best_trusted_offer_discount_pct":0,"healthy_seller_count":80,"best_input_per_1m":10,"best_output_per_1m":10}
]}
JSON
  else
    cat <<'JSON'
{"markets":[
  {"model":"openai-gpt-oss-120b","best_trusted_offer_discount_pct":99.9,"healthy_seller_count":200,"best_input_per_1m":60,"best_output_per_1m":240,"direct_input_per_1m":35000,"direct_output_per_1m":100000},
  {"model":"glm-4.7","best_trusted_offer_discount_pct":99.1,"healthy_seller_count":218,"best_cache_read_per_1m":648,"best_input_per_1m":3240,"best_output_per_1m":14175,"direct_input_per_1m":360000,"direct_output_per_1m":1575000},
  {"model":"glm-4.7-flash","best_trusted_offer_discount_pct":99.38,"healthy_seller_count":153,"best_input_per_1m":1300,"best_output_per_1m":1300,"direct_input_per_1m":70000,"direct_output_per_1m":400000},
  {"model":"qwen-3-8-27b","best_trusted_offer_discount_pct":99.98,"healthy_seller_count":239,"best_cache_read_per_1m":8,"best_input_per_1m":35,"best_output_per_1m":396,"direct_input_per_1m":200000,"direct_output_per_1m":1960000},
  {"model":"qwen3.6-27b","best_trusted_offer_discount_pct":99.5,"healthy_seller_count":50,"best_cache_read_per_1m":452,"best_input_per_1m":1500,"best_output_per_1m":15000,"direct_input_per_1m":60000,"direct_output_per_1m":200000},
  {"model":"palmyra-vision-7b","best_trusted_offer_discount_pct":99.1,"healthy_seller_count":76,"best_cache_read_per_1m":203,"best_input_per_1m":1350,"best_output_per_1m":5400,"direct_input_per_1m":150000,"direct_output_per_1m":600000},
  {"model":"gpt-6-luna","best_trusted_offer_discount_pct":99.5,"healthy_seller_count":80,"best_cache_read_per_1m":10,"best_input_per_1m":100,"best_output_per_1m":500,"direct_input_per_1m":10000,"direct_output_per_1m":50000},
  {"model":"qwen3-vl-32b","best_trusted_offer_discount_pct":99.9,"healthy_seller_count":80,"best_input_per_1m":50,"best_output_per_1m":100,"direct_input_per_1m":10000,"direct_output_per_1m":20000},
  {"model":"qwen3-uncensored-27b","best_trusted_offer_discount_pct":99.9,"healthy_seller_count":80,"best_input_per_1m":50,"best_output_per_1m":100,"direct_input_per_1m":10000,"direct_output_per_1m":20000},
  {"model":"qwen3-embedding-8b","best_trusted_offer_discount_pct":99.9,"healthy_seller_count":80,"best_input_per_1m":50,"best_output_per_1m":100,"direct_input_per_1m":10000,"direct_output_per_1m":20000},
  {"model":"deepseek-v3.2","best_trusted_offer_discount_pct":98.9,"healthy_seller_count":80,"best_input_per_1m":50,"best_output_per_1m":100,"direct_input_per_1m":30000,"direct_output_per_1m":80000},
  {"model":"gemma-4-e2b","best_trusted_offer_discount_pct":97.6,"healthy_seller_count":80,"best_input_per_1m":50,"best_output_per_1m":100,"direct_input_per_1m":20000,"direct_output_per_1m":60000},
  {"model":"kimi-k2.5","best_trusted_offer_discount_pct":99.5,"healthy_seller_count":5,"best_input_per_1m":50,"best_output_per_1m":100,"direct_input_per_1m":10000,"direct_output_per_1m":20000},
  {"model":"devstral-2-123b","best_trusted_offer_discount_pct":99.5,"healthy_seller_count":80,"best_input_per_1m":1300,"best_output_per_1m":1300,"direct_input_per_1m":10000,"direct_output_per_1m":20000},
  {"model":"venice-image-gen","best_trusted_offer_discount_pct":99.9,"healthy_seller_count":80,"best_input_per_1m":0,"best_output_per_1m":0,"direct_input_per_1m":1000,"direct_output_per_1m":1000}
]}
JSON
  fi
  ;;
*/api/markets/qwen3-zero-offer)
  cat <<'JSON'
{"offers":[
  {"discount_pct":99.5,"healthy":false,"available":false,"trusted":true},
  {"discount_pct":99.1,"healthy":false,"available":true,"trusted":true},
  {"discount_pct":86.0,"healthy":true,"available":true,"trusted":true}
]}
JSON
  ;;
*/api/markets/qwen3-thin-offer)
  cat <<'JSON'
{"offers":[
  {"discount_pct":99.1,"healthy":true,"available":true,"trusted":true},
  {"discount_pct":99.2,"healthy":true,"available":true,"trusted":true},
  {"discount_pct":99.3,"healthy":true,"available":true,"trusted":false},
  {"discount_pct":99.4,"healthy":true,"available":false,"trusted":true}
]}
JSON
  ;;
*/api/markets/deepseek-v3.2)
  cat <<'JSON'
{"offers":[
  {"discount_pct":98.9,"healthy":true,"available":true,"trusted":true},
  {"discount_pct":98.5,"healthy":true,"available":true,"trusted":true},
  {"discount_pct":98.1,"healthy":true,"available":true,"trusted":true}
]}
JSON
  ;;
*/api/markets/gemma-4-e2b)
  cat <<'JSON'
{"offers":[
  {"discount_pct":97.6,"healthy":true,"available":true,"trusted":true},
  {"discount_pct":97.4,"healthy":true,"available":true,"trusted":true},
  {"discount_pct":97.1,"healthy":true,"available":true,"trusted":true}
]}
JSON
  ;;
*/api/markets/untrusted-dry-detail)
  cat <<'JSON'
{"offers":[
  {"discount_pct":99.2,"healthy":false,"available":false,"trusted":false},
  {"discount_pct":98.5,"healthy":true,"available":true,"trusted":false}
]}
JSON
  ;;
*/api/markets/untrusted-detail-error)
  exit 22
  ;;
*/api/markets/deepseek-v4.1-flash)
  cat <<'JSON'
{"offers":[
  {"discount_pct":98.66,"healthy":true,"available":true,"trusted":false}
]}
JSON
  ;;
*/api/markets/*)
  cat <<'JSON'
{"offers":[
  {"discount_pct":99.9,"healthy":true,"available":true,"trusted":true},
  {"discount_pct":99.5,"healthy":true,"available":true,"trusted":true},
  {"discount_pct":99.1,"healthy":true,"available":true,"trusted":true}
]}
JSON
  ;;
*/openai-compatibility)
  if [ "$method" = "PATCH" ]; then
    echo '{"status":"ok"}'
  elif [ "${FAKE_COOLED_DUPLICATES:-0}" = "1" ]; then
    cat <<'JSON'
{"openai-compatibility":[
  {"name":"surplus-bulk","base-url":"https://api.surplusintelligence.ai/min99/v1","models":[
    {"name":"openai-gpt-oss-120b","alias":"surplus-bulk"},
    {"name":"openai-gpt-oss-120b","alias":"openai-gpt-oss-120b"},
    {"name":"qwen3-235b-a22b-2507","alias":"surplus-bulk"},
    {"name":"qwen3-235b-a22b-2507","alias":"qwen3-235b-a22b-2507"},
    {"name":"glm-4.7-flash","alias":"surplus-bulk"},
    {"name":"glm-4.7-flash","alias":"glm-4.7-flash"},
    {"name":"nvidia-nemotron-3-nano-30b-a3b","alias":"surplus-bulk"},
    {"name":"nvidia-nemotron-3-nano-30b-a3b","alias":"nvidia-nemotron-3-nano-30b-a3b"}
  ]},
  {"name":"surplus-bulk-cooled","base-url":"https://api.surplusintelligence.ai/min99/v1","models":[
    {"name":"glm-4.7-flash","alias":"surplus-bulk"},
    {"name":"glm-4.7-flash","alias":"glm-4.7-flash"},
    {"name":"nvidia-nemotron-3-nano-30b-a3b","alias":"surplus-bulk"},
    {"name":"nvidia-nemotron-3-nano-30b-a3b","alias":"nvidia-nemotron-3-nano-30b-a3b"}
  ]},
  {"name":"surplus-bulk-min98","base-url":"https://api.surplusintelligence.ai/min98/v1","models":[
    {"name":"openai-gpt-oss-120b","alias":"surplus-bulk"},
    {"name":"openai-gpt-oss-120b","alias":"openai-gpt-oss-120b"},
    {"name":"glm-4.7","alias":"surplus-bulk"},
    {"name":"glm-4.7","alias":"glm-4.7"},
    {"name":"glm-4.7-flash","alias":"surplus-bulk"},
    {"name":"glm-4.7-flash","alias":"glm-4.7-flash"},
    {"name":"nvidia-nemotron-3-nano-30b-a3b","alias":"surplus-bulk"},
    {"name":"nvidia-nemotron-3-nano-30b-a3b","alias":"nvidia-nemotron-3-nano-30b-a3b"}
  ]}
]}
JSON
  elif [ "${FAKE_COOLED_CLEAN:-0}" = "1" ]; then
    cat <<'JSON'
{"openai-compatibility":[
  {"name":"surplus-bulk","base-url":"https://api.surplusintelligence.ai/min99/v1","models":[
    {"name":"openai-gpt-oss-120b","alias":"surplus-bulk"},
    {"name":"openai-gpt-oss-120b","alias":"openai-gpt-oss-120b"},
    {"name":"qwen3-liquid-new","alias":"surplus-bulk"},
    {"name":"qwen3-liquid-new","alias":"qwen3-liquid-new"}
  ]},
  {"name":"surplus-bulk-cooled","base-url":"https://api.surplusintelligence.ai/min99/v1","models":[
    {"name":"glm-4.7-flash","alias":"surplus-bulk"},
    {"name":"glm-4.7-flash","alias":"glm-4.7-flash"},
    {"name":"nvidia-nemotron-3-nano-30b-a3b","alias":"surplus-bulk"},
    {"name":"nvidia-nemotron-3-nano-30b-a3b","alias":"nvidia-nemotron-3-nano-30b-a3b"}
  ]}
]}
JSON
  elif [ "${FAKE_MULTI_FLOOR:-0}" = "1" ]; then
    cat <<'JSON'
{"openai-compatibility":[
  {"name":"surplus-bulk","base-url":"https://api.surplusintelligence.ai/min99/v1","models":[
    {"name":"openai-gpt-oss-120b","alias":"surplus-bulk"},
    {"name":"openai-gpt-oss-120b","alias":"openai-gpt-oss-120b"}
  ]},
  {"name":"surplus-bulk-min98","base-url":"https://api.surplusintelligence.ai/min98/v1","models":[
    {"name":"openai-gpt-oss-120b","alias":"surplus-bulk"},
    {"name":"openai-gpt-oss-120b","alias":"openai-gpt-oss-120b"}
  ]},
  {"name":"surplus-bulk-min97","base-url":"https://api.surplusintelligence.ai/min97/v1","models":[]},
  {"name":"surplus-bulk-min96","base-url":"https://api.surplusintelligence.ai/min96/v1","models":[]}
]}
JSON
  elif [ "${FAKE_UNTRUSTED_PRUNE_SCENARIO:-0}" = "1" ]; then
    cat <<'JSON'
{"openai-compatibility":[
  {"name":"surplus-bulk","base-url":"https://api.surplusintelligence.ai/min99/v1","models":[
    {"name":"openai-gpt-oss-120b","alias":"surplus-bulk"},
    {"name":"openai-gpt-oss-120b","alias":"openai-gpt-oss-120b"}
  ]},
  {"name":"surplus-bulk-untrusted","base-url":"https://api.surplusintelligence.ai/min99/v1","models":[
    {"name":"openai-gpt-oss-120b","alias":"untrusted/openai-gpt-oss-120b","force-mapping":true},
    {"name":"deepseek-v4.1-flash","alias":"untrusted/deepseek-v4.1-flash","force-mapping":true},
    {"name":"untrusted-dry-detail","alias":"untrusted/untrusted-dry-detail","force-mapping":true},
    {"name":"untrusted-null-live","alias":"untrusted/untrusted-null-live","force-mapping":true},
    {"name":"untrusted-detail-error","alias":"untrusted/untrusted-detail-error","force-mapping":true}
  ]},
  {"name":"surplus-bulk-untrusted-min98","base-url":"https://api.surplusintelligence.ai/min98/v1","models":[
    {"name":"openai-gpt-oss-120b","alias":"untrusted/openai-gpt-oss-120b","force-mapping":true},
    {"name":"deepseek-v4.1-flash","alias":"untrusted/deepseek-v4.1-flash","force-mapping":true}
  ]},
  {"name":"surplus-bulk-untrusted-min97","base-url":"https://api.surplusintelligence.ai/min97/v1","models":[
    {"name":"openai-gpt-oss-120b","alias":"untrusted/openai-gpt-oss-120b","force-mapping":true}
  ]}
]}
JSON
  elif [ "${FAKE_UNTRUSTED_MIN98_SCENARIO:-0}" = "1" ]; then
    cat <<'JSON'
{"openai-compatibility":[
  {"name":"surplus-bulk","base-url":"https://api.surplusintelligence.ai/min99/v1","models":[
    {"name":"openai-gpt-oss-120b","alias":"surplus-bulk"},
    {"name":"openai-gpt-oss-120b","alias":"openai-gpt-oss-120b"}
  ]},
  {"name":"surplus-bulk-untrusted","base-url":"https://api.surplusintelligence.ai/min99/v1","models":[
    {"name":"openai-gpt-oss-120b","alias":"untrusted/openai-gpt-oss-120b","force-mapping":true},
    {"name":"gpt-6-luna","alias":"untrusted/gpt-6-luna","force-mapping":true}
  ]},
  {"name":"surplus-bulk-untrusted-min98","base-url":"https://api.surplusintelligence.ai/min98/v1","models":[
    {"name":"openai-gpt-oss-120b","alias":"untrusted/openai-gpt-oss-120b","force-mapping":true}
  ]},
  {"name":"surplus-bulk-untrusted-min97","base-url":"https://api.surplusintelligence.ai/min97/v1","models":[
    {"name":"openai-gpt-oss-120b","alias":"untrusted/openai-gpt-oss-120b","force-mapping":true}
  ]}
]}
JSON
  elif [ "${FAKE_UNTRUSTED_SCENARIO:-0}" = "1" ]; then
    cat <<'JSON'
{"openai-compatibility":[
  {"name":"surplus-bulk","base-url":"https://api.surplusintelligence.ai/min99/v1","models":[
    {"name":"openai-gpt-oss-120b","alias":"surplus-bulk"},
    {"name":"openai-gpt-oss-120b","alias":"openai-gpt-oss-120b"}
  ]},
  {"name":"surplus-bulk-untrusted","base-url":"https://api.surplusintelligence.ai/min99/v1","models":[
    {"name":"openai-gpt-oss-120b","alias":"untrusted/openai-gpt-oss-120b","force-mapping":true}
  ]}
]}
JSON
  elif [ "${FAKE_ALL_PRESENT:-0}" = "1" ]; then
    cat <<'JSON'
{"openai-compatibility":[
  {"name":"surplus-bulk","base-url":"https://api.surplusintelligence.ai/min99/v1","models":[
    {"name":"openai-gpt-oss-120b","alias":"surplus-bulk"},
    {"name":"openai-gpt-oss-120b","alias":"openai-gpt-oss-120b"},
    {"name":"glm-4.7","alias":"surplus-bulk"},
    {"name":"glm-4.7","alias":"glm-4.7"},
    {"name":"glm-4.7-flash","alias":"surplus-bulk"},
    {"name":"glm-4.7-flash","alias":"glm-4.7-flash"},
    {"name":"qwen-3-8-27b","alias":"surplus-bulk"},
    {"name":"qwen-3-8-27b","alias":"qwen-3-8-27b"},
    {"name":"qwen3.6-27b","alias":"surplus-bulk"},
    {"name":"qwen3.6-27b","alias":"qwen3.6-27b"},
    {"name":"palmyra-vision-7b","alias":"surplus-bulk"},
    {"name":"palmyra-vision-7b","alias":"palmyra-vision-7b"}
  ]}
]}
JSON
  elif [ "${FAKE_UNTRUSTED_SCENARIO:-0}" = "1" ]; then
    cat <<'JSON'
{"markets":[
  {"model":"openai-gpt-oss-120b","best_live_discount_pct":99.9,"best_trusted_offer_discount_pct":99.9,"healthy_seller_count":200,"best_input_per_1m":60,"best_output_per_1m":240,"direct_input_per_1m":35000,"direct_output_per_1m":100000},
  {"model":"gpt-6-luna","best_live_discount_pct":99.2,"best_trusted_offer_discount_pct":0,"healthy_seller_count":45,"best_cache_read_per_1m":10,"best_input_per_1m":100,"best_output_per_1m":500,"direct_input_per_1m":100000,"direct_output_per_1m":500000},
  {"model":"glm-5.3-flash","best_live_discount_pct":96.5,"best_trusted_offer_discount_pct":0,"healthy_seller_count":25,"best_cache_read_per_1m":13,"best_input_per_1m":65,"best_output_per_1m":217,"direct_input_per_1m":65000,"direct_output_per_1m":217000},
  {"model":"claude-low-discount","best_live_discount_pct":95.9,"best_trusted_offer_discount_pct":0,"healthy_seller_count":80,"best_input_per_1m":50,"best_output_per_1m":100},
  {"model":"claude-thin-sellers","best_live_discount_pct":99.0,"best_trusted_offer_discount_pct":0,"healthy_seller_count":19,"best_input_per_1m":50,"best_output_per_1m":100},
  {"model":"claude-over-cap","best_live_discount_pct":99.0,"best_trusted_offer_discount_pct":0,"healthy_seller_count":80,"best_input_per_1m":1200,"best_output_per_1m":2000},
  {"model":"flux-image-untrusted","best_live_discount_pct":99.5,"best_trusted_offer_discount_pct":0,"healthy_seller_count":80,"best_input_per_1m":10,"best_output_per_1m":10}
]}
JSON
  else
    cat <<'JSON'
{"openai-compatibility":[
  {"name":"surplus-bulk","base-url":"https://api.surplusintelligence.ai/min99/v1","models":[
    {"name":"openai-gpt-oss-120b","alias":"surplus-bulk"},
    {"name":"openai-gpt-oss-120b","alias":"openai-gpt-oss-120b"}
  ]}
]}
JSON
  fi
  ;;
esac
STUB
  printf '#!/usr/bin/env bash\n' >"$TEMP_SYNC/bin/sleep"
  chmod +x "$TEMP_SYNC/bin/curl" "$TEMP_SYNC/bin/sleep"
  CURL_LOG="$TEMP_SYNC/curl.log"
  export CURL_LOG
}

cleanup_sync() {
  rm -rf "$TEMP_SYNC"
}

BeforeEach 'setup_sync'
AfterEach 'cleanup_sync'

It 'patches surplus-bulk with only missing eligible coding models under the /min99 worst-case cap'
When run bash -c 'HOME="$1" bash "$1/sync-surplus-models.sh"' _ "$TEMP_SYNC"
The status should be success
The output should include 'Added 4 Surplus model(s) to surplus-bulk: glm-4.7, palmyra-vision-7b, qwen-3-8-27b, qwen3.6-27b'
The contents of file "$CURL_LOG" should include 'PATCH http://127.0.0.1:8317/v0/management/openai-compatibility'
The contents of file "$CURL_LOG" should include '"base-url":"https://api.surplusintelligence.ai/min99/v1"'
The contents of file "$CURL_LOG" should include '"name":"glm-4.7","alias":"surplus-bulk"'
The contents of file "$CURL_LOG" should include '"name":"glm-4.7","alias":"glm-4.7"'
The contents of file "$CURL_LOG" should not include 'glm-4.7-flash'
The contents of file "$CURL_LOG" should not include 'gpt-6-luna'
The contents of file "$CURL_LOG" should include '"name":"palmyra-vision-7b","alias":"surplus-bulk"'
The contents of file "$CURL_LOG" should include '"name":"palmyra-vision-7b","alias":"palmyra-vision-7b"'
The contents of file "$CURL_LOG" should include '"name":"qwen-3-8-27b","alias":"surplus-bulk"'
The contents of file "$CURL_LOG" should include '"name":"qwen-3-8-27b","alias":"qwen-3-8-27b"'
The contents of file "$CURL_LOG" should include '"name":"qwen3.6-27b","alias":"surplus-bulk"'
The contents of file "$CURL_LOG" should include '"name":"qwen3.6-27b","alias":"qwen3.6-27b"'
The contents of file "$CURL_LOG" should not include 'qwen3-vl-32b'
The contents of file "$CURL_LOG" should not include 'qwen3-uncensored-27b'
The contents of file "$CURL_LOG" should not include 'qwen3-embedding-8b'
The contents of file "$CURL_LOG" should not include 'deepseek-v3.2'
The contents of file "$CURL_LOG" should not include 'kimi-k2.5'
The contents of file "$CURL_LOG" should not include 'devstral-2-123b'
End

It 'recovers when one markets download drops mid-body'
When run bash -c '
  FAKE_MARKETS_DROPS=1 PATH="$1/bin:$PATH" HOME="$1" bash "$1/sync-surplus-models.sh" || exit 1
  echo "markets_fetches=$(grep -c "/api/markets$" "$CURL_LOG")"
' _ "$TEMP_SYNC"
The status should be success
The output should include 'Added 4 Surplus model(s) to surplus-bulk: glm-4.7, palmyra-vision-7b, qwen-3-8-27b, qwen3.6-27b'
The output should include 'markets_fetches=2'
The stderr should include 'Connection reset by peer'
End

It 'fails after three attempts without touching the management API when markets stay unreachable'
When run bash -c '
  FAKE_MARKETS_DROPS=99 PATH="$1/bin:$PATH" HOME="$1" bash "$1/sync-surplus-models.sh"
  status=$?
  echo "markets_fetches=$(grep -c "/api/markets$" "$CURL_LOG")"
  exit "$status"
' _ "$TEMP_SYNC"
The status should equal 1
The output should equal 'markets_fetches=3'
The stderr should include 'failed to fetch Surplus markets from https://api.surplusintelligence.ai/api/markets after 3 attempts'
The contents of file "$CURL_LOG" should not include 'openai-compatibility'
End

It 'is an idempotent no-op that keeps already-advertised over-cap models'
When run bash -c 'FAKE_ALL_PRESENT=1 HOME="$1" bash "$1/sync-surplus-models.sh"' _ "$TEMP_SYNC"
The status should be success
The output should include 'All 5 eligible Surplus models are already advertised in surplus-bulk.'
The contents of file "$CURL_LOG" should not include 'PATCH '
End

It 'reports eligible and pending models in --dry-run without calling PATCH'
When run bash -c 'HOME="$1" bash "$1/sync-surplus-models.sh" --dry-run' _ "$TEMP_SYNC"
The status should be success
The output should include 'Eligible Surplus models for surplus-bulk (min99, 5):'
The output should include 'Dry run: would add 4 model(s) to surplus-bulk:'
The output should not include 'glm-4.7-flash'
The output should include '+ glm-4.7'
The output should include '+ palmyra-vision-7b'
The output should include '+ qwen-3-8-27b'
The output should include '+ qwen3.6-27b'
The output should include 'Eligible Surplus models for surplus-bulk-min98 (min98, 4):'
The output should include 'Eligible Surplus models for surplus-bulk-min97 (min97, 5):'
The contents of file "$CURL_LOG" should not include 'PATCH '
End

It 'syncs price-capped models into /min98 and /min97 only with incremental offers and keeps high-direct models min99-only'
When run bash -c 'FAKE_MULTI_FLOOR=1 HOME="$1" bash "$1/sync-surplus-models.sh"' _ "$TEMP_SYNC"
The status should be success
The output should include 'Added 4 Surplus model(s) to surplus-bulk: glm-4.7, palmyra-vision-7b, qwen-3-8-27b, qwen3.6-27b'
The output should include 'Added 1 Surplus model(s) to surplus-bulk-min98: deepseek-v3.2'
The output should include 'Added 1 Surplus model(s) to surplus-bulk-min97: gemma-4-e2b'
The output should not include 'min95'
The contents of file "$CURL_LOG" should not include '"name":"surplus-bulk-min95"'
The contents of file "$CURL_LOG" should include '"name":"surplus-bulk-min98"'
The contents of file "$CURL_LOG" should include '"base-url":"https://api.surplusintelligence.ai/min98/v1"'
The contents of file "$CURL_LOG" should include '"name":"deepseek-v3.2","alias":"surplus-bulk"'
The contents of file "$CURL_LOG" should include '"name":"deepseek-v3.2","alias":"deepseek-v3.2"'
The contents of file "$CURL_LOG" should include '"name":"surplus-bulk-min97"'
The contents of file "$CURL_LOG" should include '"base-url":"https://api.surplusintelligence.ai/min97/v1"'
The contents of file "$CURL_LOG" should include '"name":"gemma-4-e2b","alias":"surplus-bulk"'
The contents of file "$CURL_LOG" should include '"name":"gemma-4-e2b","alias":"gemma-4-e2b"'
End

It 'keeps high-direct-price and identical-pool /min99 models out of surplus-bulk-min98 PATCH payloads and fetches markets once'
When run bash -c '
  FAKE_MULTI_FLOOR=1 HOME="$1" bash "$1/sync-surplus-models.sh" >/dev/null
  markets_fetches=$(grep -c "^GET .*/api/markets$" "$CURL_LOG")
  min98_patch=$(grep "^BODY .*\"name\":\"surplus-bulk-min98\"" "$CURL_LOG" | sed "s/^BODY //")
  echo "markets_fetches=${markets_fetches}"
  echo "min98_has_deepseek=$(printf "%s" "$min98_patch" | jq -r "[.value.models[].name] | index(\"deepseek-v3.2\") != null")"
  echo "min98_has_qwen36=$(printf "%s" "$min98_patch" | jq -r "[.value.models[].name] | index(\"qwen3.6-27b\") != null")"
  echo "min98_has_qwen27b=$(printf "%s" "$min98_patch" | jq -r "[.value.models[].name] | index(\"qwen-3-8-27b\") != null")"
' _ "$TEMP_SYNC"
The status should be success
The output should include 'markets_fetches=1'
The output should include 'min98_has_deepseek=true'
The output should include 'min98_has_qwen36=false'
The output should include 'min98_has_qwen27b=false'
End

It 'skips cooled models and 0/thin-offer models, prunes cooled duplicates, and avoids redundant min98 duplication'
When run bash -c '
  FAKE_COOLED_SCENARIO=1 FAKE_COOLED_DUPLICATES=1 HOME="$1" bash "$1/sync-surplus-models.sh" || exit 1
  bulk_patch=$(grep "^BODY .*\"name\":\"surplus-bulk\"" "$CURL_LOG" | sed "s/^BODY //")
  min98_patch=$(grep "^BODY .*\"name\":\"surplus-bulk-min98\"" "$CURL_LOG" | sed "s/^BODY //" || true)
  echo "bulk_has_gpt_oss_120b=$(printf "%s" "$bulk_patch" | jq -r "[.value.models[].name] | index(\"openai-gpt-oss-120b\") != null")"
  echo "bulk_has_qwen235b=$(printf "%s" "$bulk_patch" | jq -r "[.value.models[].name] | index(\"qwen3-235b-a22b-2507\") != null")"
  echo "bulk_has_liquid_new=$(printf "%s" "$bulk_patch" | jq -r "[.value.models[].name] | index(\"qwen3-liquid-new\") != null")"
  echo "bulk_has_glm47=$(printf "%s" "$bulk_patch" | jq -r "[.value.models[].name] | index(\"glm-4.7-flash\") != null")"
  echo "bulk_has_nemotron30b=$(printf "%s" "$bulk_patch" | jq -r "[.value.models[].name] | index(\"nvidia-nemotron-3-nano-30b-a3b\") != null")"
  echo "bulk_has_zero_offer=$(printf "%s" "$bulk_patch" | jq -r "[.value.models[].name] | index(\"qwen3-zero-offer\") != null")"
  echo "bulk_has_thin_offer=$(printf "%s" "$bulk_patch" | jq -r "[.value.models[].name] | index(\"qwen3-thin-offer\") != null")"
  echo "bulk_has_no_provider=$(printf "%s" "$bulk_patch" | jq -r "[.value.models[].name] | index(\"qwen3-no-provider-ge99\") != null")"
  echo "bulk_has_untrusted_provider=$(printf "%s" "$bulk_patch" | jq -r "[.value.models[].name] | index(\"qwen3-untrusted-provider-ge99\") != null")"
  echo "min98_patched=$([ -n "$min98_patch" ] && echo true || echo false)"
' _ "$TEMP_SYNC"
The status should be success
The output should include 'Removed 2 cooled duplicate model(s) from surplus-bulk: glm-4.7-flash, nvidia-nemotron-3-nano-30b-a3b'
The output should include 'Added 1 Surplus model(s) to surplus-bulk: qwen3-liquid-new'
The output should include 'Skipped 2 Surplus model(s) for surplus-bulk (<3 healthy >=99% offers): qwen3-thin-offer, qwen3-zero-offer'
The output should include 'Skipped 3 Surplus model(s) for surplus-bulk-min98 (<3 healthy >=98% offers): qwen3-liquid-new, qwen3-thin-offer, qwen3-zero-offer'
The output should include 'bulk_has_gpt_oss_120b=true'
The output should include 'bulk_has_qwen235b=true'
The output should include 'bulk_has_liquid_new=true'
The output should include 'bulk_has_glm47=false'
The output should include 'bulk_has_nemotron30b=false'
The output should include 'bulk_has_zero_offer=false'
The output should include 'bulk_has_thin_offer=false'
The output should include 'bulk_has_no_provider=false'
The output should include 'bulk_has_untrusted_provider=false'
The output should include 'min98_patched=false'
End

It 'does not re-add cooled models or patch when surplus-bulk is already clean'
When run bash -c 'FAKE_COOLED_SCENARIO=1 FAKE_COOLED_CLEAN=1 HOME="$1" bash "$1/sync-surplus-models.sh"' _ "$TEMP_SYNC"
The status should be success
The output should include 'Skipped 2 Surplus model(s) for surplus-bulk (<3 healthy >=99% offers): qwen3-thin-offer, qwen3-zero-offer'
The contents of file "$CURL_LOG" should not include 'PATCH '
The contents of file "$CURL_LOG" should not include '/api/markets/glm-4.7-flash'
The contents of file "$CURL_LOG" should not include '/api/markets/nvidia-nemotron-3-nano-30b-a3b'
End

It 'reports cooled duplicate removals in --dry-run without calling PATCH'
When run bash -c 'FAKE_COOLED_SCENARIO=1 FAKE_COOLED_DUPLICATES=1 HOME="$1" bash "$1/sync-surplus-models.sh" --dry-run' _ "$TEMP_SYNC"
The status should be success
The output should include 'Dry run: would remove 2 cooled duplicate model(s) from surplus-bulk:'
The output should include '- glm-4.7-flash'
The output should include '- nvidia-nemotron-3-nano-30b-a3b'
The output should include 'Dry run: would add 1 model(s) to surplus-bulk:'
The output should include '+ qwen3-liquid-new'
The contents of file "$CURL_LOG" should not include 'PATCH '
End

It 'skips per-model offer depth checks when CLIPROXY_SURPLUS_MIN_FLOOR_OFFERS is 0'
When run bash -c 'CLIPROXY_SURPLUS_MIN_FLOOR_OFFERS=0 FAKE_COOLED_SCENARIO=1 FAKE_COOLED_CLEAN=1 HOME="$1" bash "$1/sync-surplus-models.sh"' _ "$TEMP_SYNC"
The status should be success
The output should include 'Added 2 Surplus model(s) to surplus-bulk: qwen3-thin-offer, qwen3-zero-offer'
The contents of file "$CURL_LOG" should not include '/api/markets/qwen3-zero-offer'
The contents of file "$CURL_LOG" should not include '/api/markets/qwen3-thin-offer'
End

It 'rejects non-integer CLIPROXY_SURPLUS_MIN_FLOOR_OFFERS values'
When run bash -c 'CLIPROXY_SURPLUS_MIN_FLOOR_OFFERS=abc HOME="$1" bash "$1/sync-surplus-models.sh"' _ "$TEMP_SYNC"
The status should be failure
The stderr should include 'CLIPROXY_SURPLUS_MIN_FLOOR_OFFERS must be a non-negative integer: abc'
End

It 'syncs newly discovered Surplus models into writable pi models.json and opencode.jsonc with direct market rates and stays idempotent'
When run bash -c '
  mkdir -p "$1/.pi/agent" "$1/.config/opencode"
  cat >"$1/.pi/agent/models.json" <<JSON
{"providers":{"cliproxyapi":{"models":[{"id":"openai-gpt-oss-120b","name":"GPT OSS 120B"}]}}}
JSON
  cat >"$1/.config/opencode/opencode.jsonc" <<JSON
{
  // comment line
  "providers": {
    "shunkakinoki": { "models": { "openai-gpt-oss-120b": { "name": "GPT OSS 120B" } } },
    "cliproxyapi": { "models": { "openai-gpt-oss-120b": { "name": "GPT OSS 120B" } } }
  }
}
JSON
  HOME="$1" bash "$1/sync-surplus-models.sh"
  jq -r "[.providers.cliproxyapi.models[].id] | sort | join(\",\")" "$1/.pi/agent/models.json"
  jq -r ".providers.cliproxyapi.models[] | select(.id == \"qwen3.6-27b\") | \"\(.cost.input),\(.cost.output)\"" "$1/.pi/agent/models.json"
  jq -r "[.providers.shunkakinoki.models | keys[]] | sort | join(\",\")" "$1/.config/opencode/opencode.jsonc"
  echo "---second-run---"
  out2=$(FAKE_ALREADY_SYNCED=1 HOME="$1" bash "$1/sync-surplus-models.sh")
  printf "second_sync_count=%s\n" "$(grep -c "Synced " <<<"$out2" || true)"
' _ "$TEMP_SYNC"
The status should be success
The output should include 'Synced 4 Surplus model(s) into'
The output should include 'glm-4.7,openai-gpt-oss-120b,palmyra-vision-7b,qwen-3-8-27b,qwen3.6-27b'
The output should include '0.06,0.2'
The output should include 'second_sync_count=0'
End

It 'syncs local pi and opencode configs on non-management hosts when CLIPROXY_MANAGEMENT_PASSWORD is unset'
When run bash -c '
  rm -f "$1/dotfiles/.env"
  mkdir -p "$1/.pi/agent" "$1/.config/opencode"
  cat >"$1/.pi/agent/models.json" <<JSON
{"providers":{"cliproxyapi":{"models":[{"id":"openai-gpt-oss-120b","name":"GPT OSS 120B"}]}}}
JSON
  cat >"$1/.config/opencode/opencode.jsonc" <<JSON
{"providers":{"shunkakinoki":{"models":{"openai-gpt-oss-120b":{"name":"GPT OSS 120B"}}},"cliproxyapi":{"models":{"openai-gpt-oss-120b":{"name":"GPT OSS 120B"}}}}}
JSON
  HOME="$1" bash "$1/sync-surplus-models.sh"
  jq -r "[.providers.cliproxyapi.models[].id] | sort | join(\",\")" "$1/.pi/agent/models.json"
  jq -r "[.providers.shunkakinoki.models | keys[]] | sort | join(\",\")" "$1/.config/opencode/opencode.jsonc"
' _ "$TEMP_SYNC"
The status should be success
The output should include 'glm-4.7,openai-gpt-oss-120b,palmyra-vision-7b,qwen-3-8-27b,qwen3.6-27b'
The contents of file "$CURL_LOG" should not include 'PATCH '
End

It 'auto-refreshes surplus-bulk-untrusted for qualifying <= $1.20/1B untrusted LLMs and ensures payload.filter covers untrusted/*'
When run bash -c '
  mkdir -p "$1/.cli-proxy-api"
  cat >"$1/.cli-proxy-api/config.yaml" <<YAML
payload:
  filter:
    - models:
        - name: "openai-gpt-oss-120b"
          protocol: "openai"
      params:
        - "prompt_cache_key"
YAML
  FAKE_UNTRUSTED_SCENARIO=1 HOME="$1" bash "$1/sync-surplus-models.sh" || exit 1
  untrusted_patch=$(grep "^BODY .*\"name\":\"surplus-bulk-untrusted\"" "$CURL_LOG" | sed "s/^BODY //")
  echo "has_gpt6=$(printf "%s" "$untrusted_patch" | jq -r "[.value.models[] | select(.name == \"gpt-6-luna\" and .alias == \"untrusted/gpt-6-luna\" and .[\"force-mapping\"] == true)] | length")"
  echo "has_glm53=$(printf "%s" "$untrusted_patch" | jq -r "[.value.models[] | select(.name == \"glm-5.3-flash\" and .alias == \"untrusted/glm-5.3-flash\" and .[\"force-mapping\"] == true)] | length")"
  echo "has_low_disc=$(printf "%s" "$untrusted_patch" | jq -r "[.value.models[].name] | index(\"claude-low-discount\") != null")"
  echo "has_thin=$(printf "%s" "$untrusted_patch" | jq -r "[.value.models[].name] | index(\"claude-thin-sellers\") != null")"
  echo "has_over_cap=$(printf "%s" "$untrusted_patch" | jq -r "[.value.models[].name] | index(\"claude-over-cap\") != null")"
  echo "has_flux=$(printf "%s" "$untrusted_patch" | jq -r "[.value.models[].name] | index(\"flux-image-untrusted\") != null")"
  grep -Fq "name: \"untrusted/*\"" "$1/.cli-proxy-api/config.yaml" && echo "filter_present=true"
' _ "$TEMP_SYNC"
The status should be success
The output should include 'Added 1 untrusted Surplus model(s) to surplus-bulk-untrusted: gpt-6-luna'
The output should include 'Added payload.filter prompt_cache_key rule for untrusted/*'
The output should include 'has_gpt6=1'
The output should include 'has_glm53=0'
The output should include 'has_low_disc=false'
The output should include 'has_thin=false'
The output should include 'has_over_cap=false'
The output should include 'has_flux=false'
The output should include 'filter_present=true'
End

It 'reports pending surplus-bulk-untrusted additions in --dry-run without calling PATCH or editing config.yaml'
When run bash -c '
  mkdir -p "$1/.cli-proxy-api"
  cat >"$1/.cli-proxy-api/config.yaml" <<YAML
payload:
  filter:
    - models:
        - name: "openai-gpt-oss-120b"
          protocol: "openai"
      params:
        - "prompt_cache_key"
YAML
  FAKE_UNTRUSTED_SCENARIO=1 HOME="$1" bash "$1/sync-surplus-models.sh" --dry-run || exit 1
  ! grep -Fq "name: \"untrusted/*\"" "$1/.cli-proxy-api/config.yaml" && echo "config_untouched=true"
' _ "$TEMP_SYNC"
The status should be success
The output should include 'Dry run: would add payload.filter prompt_cache_key rule for untrusted/*'
The output should include 'Dry run: would add 1 untrusted model(s) to surplus-bulk-untrusted:'
The output should include '+ untrusted/gpt-6-luna'
The output should not include '+ untrusted/glm-5.3-flash'
The output should include 'config_untouched=true'
The contents of file "$CURL_LOG" should not include 'PATCH '
End

It 'syncs surplus-bulk-untrusted-min98 and min97 under 93% agent-blended <= $1.20/1B and market-real <= $3.50/1B'
When run bash -c '
  mkdir -p "$1/.cli-proxy-api"
  cat >"$1/.cli-proxy-api/config.yaml" <<YAML
payload:
  filter:
    - models:
        - name: "untrusted/*"
          protocol: "openai"
      params:
        - "prompt_cache_key"
YAML
  FAKE_UNTRUSTED_MIN98_SCENARIO=1 SURPLUS_REMOVE_MISS_THRESHOLD=1 HOME="$1" bash "$1/sync-surplus-models.sh" || exit 1
  min99_patch=$(grep "^BODY .*\"name\":\"surplus-bulk-untrusted\"" "$CURL_LOG" | sed "s/^BODY //")
  min98_patch=$(grep "^BODY .*\"name\":\"surplus-bulk-untrusted-min98\"" "$CURL_LOG" | sed "s/^BODY //")
  min97_patch=$(grep "^BODY .*\"name\":\"surplus-bulk-untrusted-min97\"" "$CURL_LOG" | sed "s/^BODY //")
  echo "min99_has_gpt6=$(printf "%s" "$min99_patch" | jq -r "[.value.models[].name] | index(\"gpt-6-luna\") != null")"
  echo "min98_has_gpt6=$(printf "%s" "$min98_patch" | jq -r "[.value.models[] | select(.name == \"gpt-6-luna\" and .alias == \"untrusted/gpt-6-luna\" and .[\"force-mapping\"] == true)] | length")"
  echo "min98_has_gemini_flash=$(printf "%s" "$min98_patch" | jq -r "[.value.models[].name] | index(\"gemini-3-flash-preview\") != null")"
  echo "min98_has_gemini_lite=$(printf "%s" "$min98_patch" | jq -r "[.value.models[].name] | index(\"gemini-3.1-flash-lite\") != null")"
  echo "min98_has_glm53=$(printf "%s" "$min98_patch" | jq -r "[.value.models[].name] | index(\"glm-5.3-flash\") != null")"
  echo "min98_has_market_real=$(printf "%s" "$min98_patch" | jq -r "[.value.models[].name] | index(\"expensive-market-real\") != null")"
  echo "min98_has_hydrogen=$(printf "%s" "$min98_patch" | jq -r "[.value.models[].name] | index(\"gemini-4-hydrogen\") != null")"
  echo "min98_has_pricier_cr=$(printf "%s" "$min98_patch" | jq -r "[.value.models[].name] | index(\"pricier-cache-read\") != null")"
  echo "min98_has_negative=$(printf "%s" "$min98_patch" | jq -r "[.value.models[].name] | index(\"negative-price\") != null")"
  echo "min97_has_glm53=$(printf "%s" "$min97_patch" | jq -r "[.value.models[].name] | index(\"glm-5.3-flash\") != null")"
' _ "$TEMP_SYNC"
The status should be success
The output should include 'Removed 1 stale untrusted Surplus model(s) from surplus-bulk-untrusted: gpt-6-luna'
The output should include 'Added 3 untrusted Surplus model(s) to surplus-bulk-untrusted-min98: gemini-3-flash-preview, gemini-3.1-flash-lite, gpt-6-luna'
The output should include 'Added 2 untrusted Surplus model(s) to surplus-bulk-untrusted-min97: glm-5.3-flash, gpt-6-luna'
The output should include 'min99_has_gpt6=false'
The output should include 'min98_has_gpt6=1'
The output should include 'min98_has_gemini_flash=true'
The output should include 'min98_has_gemini_lite=true'
The output should include 'min98_has_glm53=false'
The output should include 'min98_has_market_real=false'
The output should include 'min98_has_hydrogen=false'
The output should include 'min98_has_pricier_cr=false'
The output should include 'min98_has_negative=false'
The output should include 'min97_has_glm53=true'
End

It 'prunes untrusted models without live healthy floor sellers while keeping models on lower tiers and failing open on detail errors'
When run bash -c '
  mkdir -p "$1/.cli-proxy-api"
  cat >"$1/.cli-proxy-api/config.yaml" <<YAML
payload:
  filter:
    - models:
        - name: "untrusted/*"
          protocol: "openai"
      params:
        - "prompt_cache_key"
YAML
  FAKE_UNTRUSTED_PRUNE_SCENARIO=1 SURPLUS_REMOVE_MISS_THRESHOLD=1 HOME="$1" bash "$1/sync-surplus-models.sh" || exit 1
  min99_patch=$(grep "^BODY .*\"name\":\"surplus-bulk-untrusted\"" "$CURL_LOG" | sed "s/^BODY //")
  min98_patch=$(grep "^BODY .*\"name\":\"surplus-bulk-untrusted-min98\"" "$CURL_LOG" | sed "s/^BODY //")
  min97_patch=$(grep "^BODY .*\"name\":\"surplus-bulk-untrusted-min97\"" "$CURL_LOG" | sed "s/^BODY //")
  echo "min99_has_gpt_oss=$(printf "%s" "$min99_patch" | jq -r "[.value.models[].name] | index(\"openai-gpt-oss-120b\") != null")"
  echo "min99_has_deepseek=$(printf "%s" "$min99_patch" | jq -r "[.value.models[].name] | index(\"deepseek-v4.1-flash\") != null")"
  echo "min99_has_dry_detail=$(printf "%s" "$min99_patch" | jq -r "[.value.models[].name] | index(\"untrusted-dry-detail\") != null")"
  echo "min99_has_null_live=$(printf "%s" "$min99_patch" | jq -r "[.value.models[].name] | index(\"untrusted-null-live\") != null")"
  echo "min99_has_detail_err=$(printf "%s" "$min99_patch" | jq -r "[.value.models[].name] | index(\"untrusted-detail-error\") != null")"
  echo "min98_has_deepseek=$(printf "%s" "$min98_patch" | jq -r "[.value.models[].name] | index(\"deepseek-v4.1-flash\") != null")"
  echo "min98_has_dry_detail=$(printf "%s" "$min98_patch" | jq -r "[.value.models[].name] | index(\"untrusted-dry-detail\") != null")"
  echo "min98_has_detail_err=$(printf "%s" "$min98_patch" | jq -r "[.value.models[].name] | index(\"untrusted-detail-error\") != null")"
  echo "min97_has_deepseek=$(printf "%s" "$min97_patch" | jq -r "[.value.models[].name] | index(\"deepseek-v4.1-flash\") != null")"
' _ "$TEMP_SYNC"
The status should be success
The output should include 'Removed 3 stale untrusted Surplus model(s) from surplus-bulk-untrusted: deepseek-v4.1-flash, untrusted-dry-detail, untrusted-null-live'
The output should include 'Skipped 1 untrusted Surplus model(s) for surplus-bulk-untrusted-min98 (<1 healthy >=98% offers): untrusted-detail-error'
The output should include 'Added 1 untrusted Surplus model(s) to surplus-bulk-untrusted-min98: untrusted-dry-detail'
The output should include 'Added 2 untrusted Surplus model(s) to surplus-bulk-untrusted-min97: deepseek-v4.1-flash, untrusted-dry-detail'
The output should include 'min99_has_gpt_oss=true'
The output should include 'min99_has_deepseek=false'
The output should include 'min99_has_dry_detail=false'
The output should include 'min99_has_null_live=false'
The output should include 'min99_has_detail_err=true'
The output should include 'min98_has_deepseek=true'
The output should include 'min98_has_dry_detail=true'
The output should include 'min98_has_detail_err=false'
The output should include 'min97_has_deepseek=true'
End

It 'runs ensure_untrusted_payload_filter with an empty PATH when binary paths are explicitly resolved'
When run bash -c '
  mkdir -p "$1/.cli-proxy-api"
  cat >"$1/.cli-proxy-api/config.yaml" <<YAML
payload:
  filter:
    - models:
        - name: "openai-gpt-oss-120b"
          protocol: "openai"
      params:
        - "prompt_cache_key"
YAML
  bash_bin="$(command -v bash)"
  jq_bin="$(command -v jq)"
  grep_bin="$(command -v grep)"
  awk_bin="$(command -v awk)"
  sed_bin="$(command -v sed)"
  mktemp_bin="$(command -v mktemp)"
  mkdir_bin="$(command -v mkdir)"
  dirname_bin="$(command -v dirname)"
  cat_bin="$(command -v cat)"
  mv_bin="$(command -v mv)"
  rm_bin="$(command -v rm)"
  sleep_bin="$1/bin/sleep"
  cat >"$1/bin/curl-abs" <<WRAP
#!${bash_bin}
PATH="${PATH}" exec "$1/bin/curl" "\$@"
WRAP
  chmod +x "$1/bin/curl-abs"
  PATH="" \
    CLIPROXY_SYNC_JQ="$jq_bin" \
    CLIPROXY_SYNC_CURL="$1/bin/curl-abs" \
    CLIPROXY_SYNC_GREP="$grep_bin" \
    CLIPROXY_SYNC_AWK="$awk_bin" \
    CLIPROXY_SYNC_SED="$sed_bin" \
    CLIPROXY_SYNC_MKTEMP="$mktemp_bin" \
    CLIPROXY_SYNC_MKDIR="$mkdir_bin" \
    CLIPROXY_SYNC_DIRNAME="$dirname_bin" \
    CLIPROXY_SYNC_CAT="$cat_bin" \
    CLIPROXY_SYNC_MV="$mv_bin" \
    CLIPROXY_SYNC_RM="$rm_bin" \
    CLIPROXY_SYNC_SLEEP="$sleep_bin" \
    FAKE_UNTRUSTED_SCENARIO=1 \
    HOME="$1" \
    "$bash_bin" "$1/sync-surplus-models.sh" || exit 1
  "$grep_bin" -Fq "name: \"untrusted/*\"" "$1/.cli-proxy-api/config.yaml" && echo "filter_present=true"
' _ "$TEMP_SYNC"
The status should be success
The output should include 'Added payload.filter prompt_cache_key rule for untrusted/*'
The output should include 'filter_present=true'
End

It 'syncs pi and opencode configs without hitting MAX_ARG_STRLEN when markets JSON exceeds 150 KiB'
When run bash -c '
  mkdir -p "$1/.pi/agent" "$1/.config/opencode"
  cat >"$1/.pi/agent/models.json" <<JSON
{"providers":{"cliproxyapi":{"models":[{"id":"openai-gpt-oss-120b","name":"GPT OSS 120B"}]}}}
JSON
  cat >"$1/.config/opencode/opencode.jsonc" <<JSON
{"providers":{"shunkakinoki":{"models":{"openai-gpt-oss-120b":{"name":"GPT OSS 120B"}}},"cliproxyapi":{"models":{"openai-gpt-oss-120b":{"name":"GPT OSS 120B"}}}}}
JSON
  payload_bytes=$(FAKE_LARGE_MARKETS=1 "$1/bin/curl" "https://api.surplusintelligence.ai/api/markets" | wc -c | tr -d " ")
  [ "$payload_bytes" -gt 153600 ] || { echo "payload too small: $payload_bytes"; exit 1; }
  FAKE_LARGE_MARKETS=1 HOME="$1" bash "$1/sync-surplus-models.sh"
  jq -r "[.providers.cliproxyapi.models[].id] | sort | join(\",\")" "$1/.pi/agent/models.json"
  jq -r ".providers.cliproxyapi.models[] | select(.id == \"qwen3.6-27b\") | \"\(.cost.input),\(.cost.output)\"" "$1/.pi/agent/models.json"
  jq -r "[.providers.shunkakinoki.models | keys[]] | sort | join(\",\")" "$1/.config/opencode/opencode.jsonc"
' _ "$TEMP_SYNC"
The status should be success
The output should include "Synced 1 Surplus model(s) into $TEMP_SYNC/.pi/agent/models.json: qwen3.6-27b"
The output should include "Synced 1 Surplus model(s) into $TEMP_SYNC/.config/opencode/opencode.jsonc: qwen3.6-27b"
The output should include 'openai-gpt-oss-120b,qwen3.6-27b'
The output should include '0.06,0.2'
End

It 'retains untrusted models for 1-2 consecutive misses, removes on the 3rd miss, and still adds newly eligible models immediately'
When run bash -c '
  mkdir -p "$1/.cli-proxy-api"
  cat >"$1/.cli-proxy-api/config.yaml" <<YAML
payload:
  filter:
    - models:
        - name: "untrusted/*"
          protocol: "openai"
      params:
        - "prompt_cache_key"
YAML
  state_file="$1/.cache/cliproxyapi/surplus-model-misses.json"
  echo "=== tick1 ==="
  FAKE_UNTRUSTED_MIN98_SCENARIO=1 HOME="$1" bash "$1/sync-surplus-models.sh" || exit 1
  echo "tick1_min99_patched=$(grep -c "^BODY .*\"name\":\"surplus-bulk-untrusted\"" "$CURL_LOG" || true)"
  echo "tick1_min98_patched=$(grep -c "^BODY .*\"name\":\"surplus-bulk-untrusted-min98\"" "$CURL_LOG" || true)"
  echo "tick1_state=$(jq -c . "$state_file")"
  : >"$CURL_LOG"
  echo "=== tick2 ==="
  FAKE_UNTRUSTED_MIN98_SCENARIO=1 HOME="$1" bash "$1/sync-surplus-models.sh" || exit 1
  echo "tick2_min99_patched=$(grep -c "^BODY .*\"name\":\"surplus-bulk-untrusted\"" "$CURL_LOG" || true)"
  echo "tick2_state=$(jq -c . "$state_file")"
  : >"$CURL_LOG"
  echo "=== tick3 ==="
  FAKE_UNTRUSTED_MIN98_SCENARIO=1 HOME="$1" bash "$1/sync-surplus-models.sh" || exit 1
  min99_patch=$(grep "^BODY .*\"name\":\"surplus-bulk-untrusted\"" "$CURL_LOG" | sed "s/^BODY //")
  echo "tick3_min99_has_gpt6=$(printf "%s" "$min99_patch" | jq -r "[.value.models[].name] | index(\"gpt-6-luna\") != null")"
  echo "tick3_state=$(jq -c . "$state_file")"
' _ "$TEMP_SYNC"
The status should be success
The output should include 'Retained 1 untrusted Surplus model(s) in surplus-bulk-untrusted (below 3-miss removal threshold): gpt-6-luna (1/3)'
The output should include 'Added 3 untrusted Surplus model(s) to surplus-bulk-untrusted-min98: gemini-3-flash-preview, gemini-3.1-flash-lite, gpt-6-luna'
The output should include 'tick1_min99_patched=0'
The output should include 'tick1_min98_patched=1'
The output should include 'tick1_state={"surplus-bulk-untrusted":{"gpt-6-luna":1}}'
The output should include 'Retained 1 untrusted Surplus model(s) in surplus-bulk-untrusted (below 3-miss removal threshold): gpt-6-luna (2/3)'
The output should include 'tick2_min99_patched=0'
The output should include 'tick2_state={"surplus-bulk-untrusted":{"gpt-6-luna":2}}'
The output should include 'Removed 1 stale untrusted Surplus model(s) from surplus-bulk-untrusted: gpt-6-luna'
The output should include 'tick3_min99_has_gpt6=false'
The output should include 'tick3_state={}'
End

It 'resets miss count to 0 when a model recovers so a later transient miss does not trigger immediate removal'
When run bash -c '
  mkdir -p "$1/.cli-proxy-api" "$1/.cache/cliproxyapi"
  cat >"$1/.cli-proxy-api/config.yaml" <<YAML
payload:
  filter:
    - models:
        - name: "untrusted/*"
          protocol: "openai"
      params:
        - "prompt_cache_key"
YAML
  state_file="$1/.cache/cliproxyapi/surplus-model-misses.json"
  # Tick 1 and 2: gpt-6-luna misses min99 (reaches 2/3)
  FAKE_UNTRUSTED_MIN98_SCENARIO=1 HOME="$1" bash "$1/sync-surplus-models.sh" >/dev/null || exit 1
  FAKE_UNTRUSTED_MIN98_SCENARIO=1 HOME="$1" bash "$1/sync-surplus-models.sh" >/dev/null || exit 1
  echo "before_recovery=$(jq -c . "$state_file")"
  # Tick 3: gpt-6-luna recovers on min99 (99.2% live discount) -> miss count resets
  cat >"$1/bin/curl" <<STUB
#!/usr/bin/env bash
method="GET" url=""
while [ "\$#" -gt 0 ]; do
  case "\$1" in
  -X) method="\$2"; shift 2 ;;
  http*) url="\$1"; shift ;;
  --data-binary) shift 2 ;;
  *) shift ;;
  esac
done
printf "%s %s\n" "\$method" "\$url" >>"$CURL_LOG"
case "\$url" in
*/api/markets)
  echo '\''{"markets":[{"model":"openai-gpt-oss-120b","best_live_discount_pct":99.9,"best_trusted_offer_discount_pct":99.9,"healthy_seller_count":200,"best_input_per_1m":60,"best_output_per_1m":240,"direct_input_per_1m":35000,"direct_output_per_1m":100000},{"model":"gpt-6-luna","best_live_discount_pct":99.2,"best_trusted_offer_discount_pct":0,"healthy_seller_count":45,"best_cache_read_per_1m":10,"best_input_per_1m":100,"best_output_per_1m":500}]}'\''
  ;;
*/api/markets/*)
  echo '\''{"offers":[{"discount_pct":99.5,"healthy":true,"available":true,"trusted":false}]}'\''
  ;;
*/openai-compatibility)
  if [ "\$method" = "PATCH" ]; then
    echo '\''{"status":"ok"}'\''
  else
    echo '\''{"openai-compatibility":[{"name":"surplus-bulk","base-url":"https://api.surplusintelligence.ai/min99/v1","models":[{"name":"openai-gpt-oss-120b","alias":"surplus-bulk"},{"name":"openai-gpt-oss-120b","alias":"openai-gpt-oss-120b"}]},{"name":"surplus-bulk-untrusted","base-url":"https://api.surplusintelligence.ai/min99/v1","models":[{"name":"openai-gpt-oss-120b","alias":"untrusted/openai-gpt-oss-120b","force-mapping":true},{"name":"gpt-6-luna","alias":"untrusted/gpt-6-luna","force-mapping":true}]}]}'\''
  fi
  ;;
esac
STUB
  chmod +x "$1/bin/curl"
  : >"$CURL_LOG"
  HOME="$1" bash "$1/sync-surplus-models.sh" || exit 1
  echo "after_recovery=$(jq -c . "$state_file")"
  echo "recovery_patches=$(grep -c "^PATCH " "$CURL_LOG" || true)"
  # Tick 4: gpt-6-luna misses again -> starts back at 1/3, not removed
  cat >"$1/bin/curl" <<STUB
#!/usr/bin/env bash
method="GET" url=""
while [ "\$#" -gt 0 ]; do
  case "\$1" in
  -X) method="\$2"; shift 2 ;;
  http*) url="\$1"; shift ;;
  --data-binary) shift 2 ;;
  *) shift ;;
  esac
done
printf "%s %s\n" "\$method" "\$url" >>"$CURL_LOG"
case "\$url" in
*/api/markets)
  echo '\''{"markets":[{"model":"openai-gpt-oss-120b","best_live_discount_pct":99.9,"best_trusted_offer_discount_pct":99.9,"healthy_seller_count":200,"best_input_per_1m":60,"best_output_per_1m":240,"direct_input_per_1m":35000,"direct_output_per_1m":100000},{"model":"gpt-6-luna","best_live_discount_pct":98.5,"best_trusted_offer_discount_pct":0,"healthy_seller_count":45,"best_cache_read_per_1m":10,"best_input_per_1m":100,"best_output_per_1m":500}]}'\''
  ;;
*/api/markets/*)
  echo '\''{"offers":[{"discount_pct":99.5,"healthy":true,"available":true,"trusted":false}]}'\''
  ;;
*/openai-compatibility)
  if [ "\$method" = "PATCH" ]; then
    echo '\''{"status":"ok"}'\''
  else
    echo '\''{"openai-compatibility":[{"name":"surplus-bulk","base-url":"https://api.surplusintelligence.ai/min99/v1","models":[{"name":"openai-gpt-oss-120b","alias":"surplus-bulk"},{"name":"openai-gpt-oss-120b","alias":"openai-gpt-oss-120b"}]},{"name":"surplus-bulk-untrusted","base-url":"https://api.surplusintelligence.ai/min99/v1","models":[{"name":"openai-gpt-oss-120b","alias":"untrusted/openai-gpt-oss-120b","force-mapping":true},{"name":"gpt-6-luna","alias":"untrusted/gpt-6-luna","force-mapping":true}]}]}'\''
  fi
  ;;
esac
STUB
  chmod +x "$1/bin/curl"
  : >"$CURL_LOG"
  HOME="$1" bash "$1/sync-surplus-models.sh" || exit 1
  echo "after_new_miss=$(jq -c . "$state_file")"
  echo "new_miss_patches=$(grep -c "^PATCH " "$CURL_LOG" || true)"
' _ "$TEMP_SYNC"
The status should be success
The output should include 'before_recovery={"surplus-bulk-untrusted":{"gpt-6-luna":2}}'
The output should include 'after_recovery={}'
The output should include 'recovery_patches=0'
The output should include 'Retained 1 untrusted Surplus model(s) in surplus-bulk-untrusted (below 3-miss removal threshold): gpt-6-luna (1/3)'
The output should include 'after_new_miss={"surplus-bulk-untrusted":{"gpt-6-luna":1}}'
The output should include 'new_miss_patches=0'
End

It 'does not mutate the miss state file in --dry-run'
When run bash -c '
  mkdir -p "$1/.cli-proxy-api" "$1/.cache/cliproxyapi"
  cat >"$1/.cli-proxy-api/config.yaml" <<YAML
payload:
  filter:
    - models:
        - name: "untrusted/*"
          protocol: "openai"
      params:
        - "prompt_cache_key"
YAML
  state_file="$1/.cache/cliproxyapi/surplus-model-misses.json"
  printf "%s\n" "{\"surplus-bulk-untrusted\":{\"gpt-6-luna\":1}}" >"$state_file"
  FAKE_UNTRUSTED_MIN98_SCENARIO=1 HOME="$1" bash "$1/sync-surplus-models.sh" --dry-run || exit 1
  echo "state_after_dry_run=$(jq -c . "$state_file")"
' _ "$TEMP_SYNC"
The status should be success
The output should include 'Dry run: would retain 1 untrusted Surplus model(s) in surplus-bulk-untrusted (below 3-miss removal threshold): gpt-6-luna (2/3)'
The output should include 'state_after_dry_run={"surplus-bulk-untrusted":{"gpt-6-luna":1}}'
The contents of file "$CURL_LOG" should not include 'PATCH '
End

It 'rejects non-positive SURPLUS_REMOVE_MISS_THRESHOLD values'
When run bash -c 'SURPLUS_REMOVE_MISS_THRESHOLD=0 HOME="$1" bash "$1/sync-surplus-models.sh"' _ "$TEMP_SYNC"
The status should be failure
The stderr should include 'SURPLUS_REMOVE_MISS_THRESHOLD must be a positive integer: 0'
End
End
