#!/usr/bin/env bash
# shellcheck disable=SC2329,SC2016

Describe 'cliproxyapi/sync-surplus-models.sh'
SCRIPT="$PWD/home-manager/services/cliproxyapi/scripts/sync-surplus-models.sh"

setup_sync() {
  unset CLIPROXY_MANAGEMENT_URL CLIPROXY_MANAGEMENT_PASSWORD CLIPROXY_MANAGEMENT_KEY CLIPROXY_SURPLUS_MARKETS_URL CLIPROXY_SYNC_CURL CLIPROXY_SYNC_JQ
  TEMP_SYNC=$(mktemp -d)
  mkdir -p "$TEMP_SYNC/bin" "$TEMP_SYNC/dotfiles"
  printf '%s\n' 'CLIPROXY_MANAGEMENT_PASSWORD=test-management-key' >"$TEMP_SYNC/dotfiles/.env"
  sed -e "s|@jq@|jq|g" \
    -e "s|@curl@|$TEMP_SYNC/bin/curl|g" \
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
  cat <<'JSON'
{"markets":[
  {"model":"openai-gpt-oss-120b","best_trusted_offer_discount_pct":99.9,"healthy_seller_count":200,"best_input_per_1m":60,"best_output_per_1m":240,"direct_input_per_1m":35000,"direct_output_per_1m":100000},
  {"model":"glm-4.7-flash","best_trusted_offer_discount_pct":99.38,"healthy_seller_count":153,"best_input_per_1m":440,"best_output_per_1m":970,"direct_input_per_1m":70000,"direct_output_per_1m":400000},
  {"model":"qwen-3-8-27b","best_trusted_offer_discount_pct":99.98,"healthy_seller_count":239,"best_input_per_1m":35,"best_output_per_1m":396,"direct_input_per_1m":15000,"direct_output_per_1m":40000},
  {"model":"qwen3.6-27b","best_trusted_offer_discount_pct":99.5,"healthy_seller_count":50,"best_input_per_1m":500,"best_output_per_1m":1500,"direct_input_per_1m":60000,"direct_output_per_1m":200000},
  {"model":"qwen3-vl-32b","best_trusted_offer_discount_pct":99.9,"healthy_seller_count":80,"best_input_per_1m":50,"best_output_per_1m":100,"direct_input_per_1m":10000,"direct_output_per_1m":20000},
  {"model":"qwen3-uncensored-27b","best_trusted_offer_discount_pct":99.9,"healthy_seller_count":80,"best_input_per_1m":50,"best_output_per_1m":100,"direct_input_per_1m":10000,"direct_output_per_1m":20000},
  {"model":"qwen3-embedding-8b","best_trusted_offer_discount_pct":99.9,"healthy_seller_count":80,"best_input_per_1m":50,"best_output_per_1m":100,"direct_input_per_1m":10000,"direct_output_per_1m":20000},
  {"model":"deepseek-v3.2","best_trusted_offer_discount_pct":98.9,"healthy_seller_count":80,"best_input_per_1m":50,"best_output_per_1m":100,"direct_input_per_1m":30000,"direct_output_per_1m":80000},
  {"model":"kimi-k2.5","best_trusted_offer_discount_pct":99.5,"healthy_seller_count":5,"best_input_per_1m":50,"best_output_per_1m":100,"direct_input_per_1m":10000,"direct_output_per_1m":20000},
  {"model":"devstral-2-123b","best_trusted_offer_discount_pct":99.5,"healthy_seller_count":80,"best_input_per_1m":1100,"best_output_per_1m":1100,"direct_input_per_1m":10000,"direct_output_per_1m":20000},
  {"model":"venice-image-gen","best_trusted_offer_discount_pct":99.9,"healthy_seller_count":80,"best_input_per_1m":0,"best_output_per_1m":0,"direct_input_per_1m":1000,"direct_output_per_1m":1000}
]}
JSON
  ;;
*/openai-compatibility)
  if [ "$method" = "PATCH" ]; then
    echo '{"status":"ok"}'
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
  elif [ "${FAKE_ALL_PRESENT:-0}" = "1" ]; then
    cat <<'JSON'
{"openai-compatibility":[
  {"name":"surplus-bulk","base-url":"https://api.surplusintelligence.ai/min99/v1","models":[
    {"name":"openai-gpt-oss-120b","alias":"surplus-bulk"},
    {"name":"openai-gpt-oss-120b","alias":"openai-gpt-oss-120b"},
    {"name":"glm-4.7-flash","alias":"surplus-bulk"},
    {"name":"glm-4.7-flash","alias":"glm-4.7-flash"},
    {"name":"qwen-3-8-27b","alias":"surplus-bulk"},
    {"name":"qwen-3-8-27b","alias":"qwen-3-8-27b"},
    {"name":"qwen3.6-27b","alias":"surplus-bulk"},
    {"name":"qwen3.6-27b","alias":"qwen3.6-27b"}
  ]}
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
  chmod +x "$TEMP_SYNC/bin/curl"
  CURL_LOG="$TEMP_SYNC/curl.log"
  export CURL_LOG
}

cleanup_sync() {
  rm -rf "$TEMP_SYNC"
}

BeforeEach 'setup_sync'
AfterEach 'cleanup_sync'

It 'patches surplus-bulk with only missing eligible coding models'
When run bash -c 'HOME="$1" bash "$1/sync-surplus-models.sh"' _ "$TEMP_SYNC"
The status should be success
The output should include 'Added 3 Surplus model(s) to surplus-bulk: glm-4.7-flash, qwen-3-8-27b, qwen3.6-27b'
The contents of file "$CURL_LOG" should include 'PATCH http://127.0.0.1:8317/v0/management/openai-compatibility'
The contents of file "$CURL_LOG" should include '"base-url":"https://api.surplusintelligence.ai/min99/v1"'
The contents of file "$CURL_LOG" should include '"name":"glm-4.7-flash","alias":"surplus-bulk"'
The contents of file "$CURL_LOG" should include '"name":"glm-4.7-flash","alias":"glm-4.7-flash"'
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

It 'is an idempotent no-op when all eligible models are already advertised'
When run bash -c 'FAKE_ALL_PRESENT=1 HOME="$1" bash "$1/sync-surplus-models.sh"' _ "$TEMP_SYNC"
The status should be success
The output should include 'All 4 eligible Surplus models are already advertised in surplus-bulk.'
The contents of file "$CURL_LOG" should not include 'PATCH '
End

It 'reports eligible and pending models in --dry-run without calling PATCH'
When run bash -c 'HOME="$1" bash "$1/sync-surplus-models.sh" --dry-run' _ "$TEMP_SYNC"
The status should be success
The output should include 'Eligible Surplus models for surplus-bulk (min99, 4):'
The output should include 'Dry run: would add 3 model(s) to surplus-bulk:'
The output should include '+ glm-4.7-flash'
The output should include '+ qwen-3-8-27b'
The output should include '+ qwen3.6-27b'
The output should include 'Eligible Surplus models for surplus-bulk-min98 (min98, 3):'
The contents of file "$CURL_LOG" should not include 'PATCH '
End

It 'syncs price-capped models into lower floor tiers and keeps high-direct models min99-only'
When run bash -c 'FAKE_MULTI_FLOOR=1 HOME="$1" bash "$1/sync-surplus-models.sh"' _ "$TEMP_SYNC"
The status should be success
The output should include 'Added 3 Surplus model(s) to surplus-bulk: glm-4.7-flash, qwen-3-8-27b, qwen3.6-27b'
The output should include 'Added 2 Surplus model(s) to surplus-bulk-min98: deepseek-v3.2, qwen-3-8-27b'
The output should include 'Added 1 Surplus model(s) to surplus-bulk-min97: qwen-3-8-27b'
The output should include 'Added 1 Surplus model(s) to surplus-bulk-min96: qwen-3-8-27b'
The contents of file "$CURL_LOG" should include '"name":"surplus-bulk-min98"'
The contents of file "$CURL_LOG" should include '"base-url":"https://api.surplusintelligence.ai/min98/v1"'
The contents of file "$CURL_LOG" should include '"name":"deepseek-v3.2","alias":"surplus-bulk"'
The contents of file "$CURL_LOG" should include '"name":"deepseek-v3.2","alias":"deepseek-v3.2"'
The contents of file "$CURL_LOG" should include '"name":"surplus-bulk-min97"'
The contents of file "$CURL_LOG" should include '"name":"surplus-bulk-min96"'
End

It 'keeps high-direct-price models out of surplus-bulk-min98 PATCH payloads and fetches markets once'
When run bash -c '
  FAKE_MULTI_FLOOR=1 HOME="$1" bash "$1/sync-surplus-models.sh" >/dev/null
  markets_fetches=$(grep -c "^GET .*/api/markets$" "$CURL_LOG")
  min98_patch=$(grep "^BODY .*\"name\":\"surplus-bulk-min98\"" "$CURL_LOG" | sed "s/^BODY //")
  echo "markets_fetches=${markets_fetches}"
  echo "min98_has_deepseek=$(printf "%s" "$min98_patch" | jq -r "[.value.models[].name] | index(\"deepseek-v3.2\") != null")"
  echo "min98_has_qwen36=$(printf "%s" "$min98_patch" | jq -r "[.value.models[].name] | index(\"qwen3.6-27b\") != null")"
' _ "$TEMP_SYNC"
The status should be success
The output should include 'markets_fetches=1'
The output should include 'min98_has_deepseek=true'
The output should include 'min98_has_qwen36=false'
End
End
