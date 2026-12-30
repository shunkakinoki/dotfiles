#!/usr/bin/env bash
# shellcheck disable=SC2329,SC2016

Describe 'cliproxyapi/start.sh'
SCRIPT="$PWD/home-manager/services/cliproxyapi/scripts/start.sh"

Describe 'configuration handling'
setup() {
  TEMP_HOME=$(mktemp -d)
  mkdir -p "$TEMP_HOME/.cli-proxy-api"
  mkdir -p "$TEMP_HOME/dotfiles"

  # Create template config
  cat >"$TEMP_HOME/.cli-proxy-api/config.template.yaml" <<'YAML'
api_key: __OPENROUTER_API_KEY__
openai_api_key: __OPENAI_API_KEY__
qwen_api_key: __QWEN_API_KEY__
aliyun_token_plan_api_key: __ALIYUN_TOKEN_PLAN_API_KEY__
verboo_api_key: __VERBOO_API_KEY__
surplus_api_key: __SURPLUS_API_KEY__
surplus_deepseek_api_key: __SURPLUS_DEEPSEEK_API_KEY__
management_password: __CLIPROXY_MANAGEMENT_PASSWORD__
YAML

  # Create .env file
  cat >"$TEMP_HOME/dotfiles/.env" <<'ENV'
OPENROUTER_API_KEY=test_openrouter_key
OPENAI_API_KEY=test_openai_key
QWEN_API_KEY=test_qwen_key
ALIYUN_TOKEN_PLAN_API_KEY=test_token_plan_key
VERBOO_API_KEY=test_verboo_key
SURPLUS_API_KEY=test_surplus_key
SURPLUS_DEEPSEEK_API_KEY=test_surplus_deepseek_key
CLIPROXY_MANAGEMENT_PASSWORD=test_mgmt_password
ENV
}

cleanup() {
  rm -rf "$TEMP_HOME"
}

Before 'setup'
After 'cleanup'

It 'sources .env file when present'
# Create a script that tests env sourcing
cat >"$TEMP_HOME/test_env.sh" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
ENV_FILE="$HOME/dotfiles/.env"
if [ -f "$ENV_FILE" ]; then
  set -a
  source "$ENV_FILE"
  set +a
fi
echo "OPENROUTER_API_KEY=$OPENROUTER_API_KEY"
EOF
chmod +x "$TEMP_HOME/test_env.sh"

When run bash -c "HOME='$TEMP_HOME' bash '$TEMP_HOME/test_env.sh'"
The output should include 'OPENROUTER_API_KEY=test_openrouter_key'
The status should be success
End

It 'generates config from template'
# Create a simplified test script
cat >"$TEMP_HOME/test_config.sh" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
CONFIG_DIR="$HOME/.cli-proxy-api"
TEMPLATE="$CONFIG_DIR/config.template.yaml"
CONFIG="$CONFIG_DIR/config.yaml"

OPENROUTER_API_KEY="test_key"
OPENAI_API_KEY="test_openai_key"
QWEN_API_KEY="test_qwen_key"
ALIYUN_TOKEN_PLAN_API_KEY="test_token_plan_key"
VERBOO_API_KEY="test_verboo_key"
SURPLUS_API_KEY="test_surplus_key"
SURPLUS_DEEPSEEK_API_KEY="test_surplus_deepseek_key"
CLIPROXY_MANAGEMENT_PASSWORD="test_pass"

if [ -f "$TEMPLATE" ]; then
  sed -e "s|__OPENROUTER_API_KEY__|${OPENROUTER_API_KEY:-}|g" \
    -e "s|__OPENAI_API_KEY__|${OPENAI_API_KEY:-}|g" \
    -e "s|__QWEN_API_KEY__|${QWEN_API_KEY:-}|g" \
    -e "s|__ALIYUN_TOKEN_PLAN_API_KEY__|${ALIYUN_TOKEN_PLAN_API_KEY:-}|g" \
    -e "s|__VERBOO_API_KEY__|${VERBOO_API_KEY:-}|g" \
    -e "s|__SURPLUS_API_KEY__|${SURPLUS_API_KEY:-}|g" \
    -e "s|__SURPLUS_DEEPSEEK_API_KEY__|${SURPLUS_DEEPSEEK_API_KEY:-}|g" \
    -e "s|__CLIPROXY_MANAGEMENT_PASSWORD__|${CLIPROXY_MANAGEMENT_PASSWORD:-}|g" \
    "$TEMPLATE" >"$CONFIG"
fi
cat "$CONFIG"
EOF
chmod +x "$TEMP_HOME/test_config.sh"

When run bash -c "HOME='$TEMP_HOME' bash '$TEMP_HOME/test_config.sh'"
The output should include 'api_key: test_key'
The output should include 'openai_api_key: test_openai_key'
The output should include 'qwen_api_key: test_qwen_key'
The output should include 'aliyun_token_plan_api_key: test_token_plan_key'
The output should include 'verboo_api_key: test_verboo_key'
The output should include 'surplus_api_key: test_surplus_key'
The output should include 'surplus_deepseek_api_key: test_surplus_deepseek_key'
The output should include 'management_password: test_pass'
The status should be success
End
End

Describe 'platform-specific api-keys handling'
setup_apikeys() {
  TEMP_HOME=$(mktemp -d)
  mkdir -p "$TEMP_HOME/.cli-proxy-api"

  # Create template config with commented api-keys
  cat >"$TEMP_HOME/.cli-proxy-api/config.template.yaml" <<'YAML'
port: 8317
# API keys for client authentication (optional - leave commented for open access)
# api-keys:
#   - "__CLIPROXY_API_KEY__"
debug: true
YAML
}

cleanup_apikeys() {
  rm -rf "$TEMP_HOME"
}

Before 'setup_apikeys'
After 'cleanup_apikeys'

It 'uncomments api-keys section when CLIPROXY_API_KEY is set'
# Create test script that simulates the render
cat >"$TEMP_HOME/test_linux_apikeys.sh" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
CONFIG_DIR="$HOME/.cli-proxy-api"
TEMPLATE="$CONFIG_DIR/config.template.yaml"
CONFIG="$CONFIG_DIR/config.yaml"
CLIPROXY_API_KEY="my_secret_key"

# Copy template to config
cp "$TEMPLATE" "$CONFIG"

# Use temp file approach for cross-platform sed -i compatibility
sed \
  -e "s|^# api-keys:|api-keys:|" \
  -e "s|^#   - \"__CLIPROXY_API_KEY__\"|  - \"${CLIPROXY_API_KEY:-}\"|" \
  "$CONFIG" > "$CONFIG.tmp" && mv "$CONFIG.tmp" "$CONFIG"

cat "$CONFIG"
EOF
chmod +x "$TEMP_HOME/test_linux_apikeys.sh"

When run bash -c "HOME='$TEMP_HOME' bash '$TEMP_HOME/test_linux_apikeys.sh'"
The output should include 'api-keys:'
The output should include '  - "my_secret_key"'
The output should not include '# api-keys:'
The status should be success
End

It 'script uncomments api-keys on every platform without exposing key in argv'
When run bash -c "sed -n '/^render_secret_placeholders() {/,/^}/p' '$SCRIPT'"
# shellcheck disable=SC2016
The output should include 'ENVIRON["CLIPROXY_API_KEY"]'
The output should not include 'uname'
The output should include 'if (line == "# api-keys:")'
The output should include 'line = "api-keys:"'
End

render_client_keys() {
  bash -c '
    source <(sed -n "/^render_secret_placeholders() {/,/^}/p" "$1" | sed "s|@awk@|awk|g")
    CLIPROXY_API_KEY="$2" CLIPROXY_API_KEY_PREVIOUS="$3" render_secret_placeholders <"$4"
  ' _ "$SCRIPT" "$1" "$2" "$TEMP_HOME/.cli-proxy-api/config.template.yaml"
}

It 'accepts the previous client key next to the current one during a rotation'
When call render_client_keys new-key old-key
The output should include 'api-keys:
  - "new-key"
  - "old-key"
debug: true'
End

It 'lists one client key when the previous key is unset or unchanged'
unset_and_unchanged() {
  render_client_keys new-key ""
  render_client_keys new-key new-key
}
When call unset_and_unchanged
The output should equal 'port: 8317
# API keys for client authentication (optional - leave commented for open access)
api-keys:
  - "new-key"
debug: true
port: 8317
# API keys for client authentication (optional - leave commented for open access)
api-keys:
  - "new-key"
debug: true'
End

It 'keeps api-keys commented when CLIPROXY_API_KEY is empty'
# Create test script that simulates the render with an empty key
cat >"$TEMP_HOME/test_linux_empty_apikey.sh" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
CONFIG_DIR="$HOME/.cli-proxy-api"
TEMPLATE="$CONFIG_DIR/config.template.yaml"
CONFIG="$CONFIG_DIR/config.yaml"
CLIPROXY_API_KEY=""

# Copy template to config
cp "$TEMPLATE" "$CONFIG"

if [ -n "${CLIPROXY_API_KEY:-}" ]; then
  sed \
    -e "s|^# api-keys:|api-keys:|" \
    -e "s|^#   - \"__CLIPROXY_API_KEY__\"|  - \"${CLIPROXY_API_KEY}\"|" \
    "$CONFIG" > "$CONFIG.tmp" && mv "$CONFIG.tmp" "$CONFIG"
fi

cat "$CONFIG"
EOF
chmod +x "$TEMP_HOME/test_linux_empty_apikey.sh"

When run bash -c "HOME='$TEMP_HOME' bash '$TEMP_HOME/test_linux_empty_apikey.sh'"
The output should include '# api-keys:'
The output should include '#   - "__CLIPROXY_API_KEY__"'
The status should be success
End
End

Describe 'binary detection logic'
It 'checks /opt/homebrew/bin/cliproxyapi first'
When run bash -c "grep -A 2 'if.*-x.*/opt/homebrew/bin/cliproxyapi' '$SCRIPT'"
The output should include '/opt/homebrew/bin/cliproxyapi'
End

It 'checks /usr/local/bin/cliproxyapi as fallback'
When run bash -c "grep '/usr/local/bin/cliproxyapi' '$SCRIPT'"
The output should include '/usr/local/bin/cliproxyapi'
End

It 'shows error message when binary not found'
When run bash -c "grep 'cliproxyapi not found' '$SCRIPT'"
The output should include 'cliproxyapi not found'
End

It 'exits with error when binary not found'
When run bash -c "grep 'exit 1' '$SCRIPT'"
The output should include 'exit 1'
End
End

Describe 'Alibaba Cloud Token Plan provider'
It 'hydrates the dedicated environment key into the runtime config'
When run bash -c "grep '__ALIYUN_TOKEN_PLAN_API_KEY__.*ALIYUN_TOKEN_PLAN_API_KEY' '$SCRIPT'"
The output should include '__ALIYUN_TOKEN_PLAN_API_KEY__'
The output should include 'ALIYUN_TOKEN_PLAN_API_KEY'
The status should be success
End

It 'declares a dedicated prefixed upstream and secret placeholder'
When run bash -c "sed -n '/name: \"aliyun\"/,/name: \"opencode\"/p' '$PWD/config/cliproxyapi/config.template.yaml'"
The output should include 'prefix: "aliyun"'
The output should include 'base-url: "https://token-plan.ap-southeast-1.maas.aliyuncs.com/compatible-mode/v1"'
The output should include 'api-key: "__ALIYUN_TOKEN_PLAN_API_KEY__"'
The output should include 'priority: 200'
The output should not include 'name: "qwen3.6-plus"'
The output should include 'name: "deepseek-v4-flash-0731"'
The output should include 'alias: "deepseek-v4.1-flash"'
The output should not include 'name: "qwen3.8-max"'
The output should not include 'name: "glm-5.2"'
The status should be success
End
End

Describe 'Morph DeepSeek provider'
It 'hydrates the dedicated environment key into the runtime config'
When run bash -c "grep '__MORPH_API_KEY__.*MORPH_API_KEY' '$SCRIPT'"
The output should include '__MORPH_API_KEY__'
The output should include 'MORPH_API_KEY'
The status should be success
End
End

Describe 'Verboo DeepSeek provider'
It 'hydrates the dedicated environment key into the runtime config'
When run bash -c "grep '__VERBOO_API_KEY__.*VERBOO_API_KEY' '$SCRIPT'"
The output should include '__VERBOO_API_KEY__'
The output should include 'VERBOO_API_KEY'
The status should be success
End

It 'declares the OpenAI-compatible DeepSeek fallback upstream'
When run bash -c "sed -n '/name: \"verboo\"/,/name: \"openai\"/p' '$PWD/config/cliproxyapi/config.template.yaml'"
The output should include 'priority: 150'
The output should include 'base-url: "https://code.verboo.ai/router/v1"'
The output should include 'api-key: "__VERBOO_API_KEY__"'
The output should include 'name: "deepseek-v4-flash-0731"'
The output should include 'alias: "deepseek-v4.1-flash"'
The status should be success
End
End

Describe 'Command Code provider'
It 'hydrates the dedicated environment key into the runtime config'
When run bash -c "grep '__COMMANDCODE_API_KEY__.*COMMANDCODE_API_KEY' '$SCRIPT'"
The output should include '__COMMANDCODE_API_KEY__'
The output should include 'COMMANDCODE_API_KEY'
The status should be success
End

It 'declares the OpenAI-compatible DeepSeek fallback upstream'
When run bash -c "sed -n '/name: \"commandcode\"/,/name: \"openai\"/p' '$PWD/config/cliproxyapi/config.template.yaml'"
The output should include 'priority: 150'
The output should include 'base-url: "https://api.commandcode.ai/provider/v1"'
The output should include 'api-key: "__COMMANDCODE_API_KEY__"'
The output should include 'name: "deepseek-v4-flash-0731"'
The output should include 'alias: "deepseek-v4.1-flash"'
The status should be success
End
End

Describe 'Surplus Intelligence marketplace provider'
It 'hydrates the dedicated Surplus key pools into the runtime config'
When run bash -c "grep 'render_api_key_entries __SURPLUS_.*_API_KEY_ENTRIES__' '$SCRIPT'"
The output should include '__SURPLUS_BULK_API_KEY_ENTRIES__'
The output should include '__SURPLUS_BULK_PRIMARY_API_KEY_ENTRIES__'
The output should include '__SURPLUS_BULK_MIN98_API_KEY_ENTRIES__'
The output should include '__SURPLUS_BULK_MIN97_API_KEY_ENTRIES__'
The output should include '__SURPLUS_BULK_MIN96_API_KEY_ENTRIES__'
The output should include 'SURPLUS_BULK_API_KEYS'
The output should include '__SURPLUS_DEEPSEEK_API_KEY_ENTRIES__'
The output should include 'SURPLUS_DEEPSEEK_API_KEYS'
The output should include '__SURPLUS_UNTRUSTED_API_KEY_ENTRIES__'
The output should include '__SURPLUS_UNTRUSTED_MIN98_API_KEY_ENTRIES__'
The output should include '__SURPLUS_UNTRUSTED_MIN97_API_KEY_ENTRIES__'
The output should include '__SURPLUS_UNTRUSTED_MIN96_API_KEY_ENTRIES__'
The output should include 'SURPLUS_UNTRUSTED_API_KEYS'
The status should be success
End

It 'hydrates the shared Surplus key into the general Surplus route'
When run bash -c "grep '__SURPLUS_API_KEY__.*SURPLUS_API_KEY' '$SCRIPT'"
The output should include '__SURPLUS_API_KEY__'
The output should include 'SURPLUS_API_KEY'
The status should be success
End

It 'falls back to the shared Surplus key for older dotenv files'
When run bash -c "grep 'SURPLUS_DEEPSEEK_API_KEY:-.*SURPLUS_API_KEY' '$SCRIPT'"
The output should include 'SURPLUS_API_KEY'
The status should be success
End

Describe 'OpenRouter preset provider'
It 'declares the dedicated priority route and environment key'
When run bash -c "sed -n '/name: \"openrouter-presets\"/,/name: \"verboo\"/p' '$PWD/config/cliproxyapi/config.template.yaml'"
The output should include 'priority: 200'
The output should include 'api-key: "__OPENROUTER_BYOK_API_KEY__"'
The output should include 'name: "@preset/gpt-6-luna"'
The output should include 'alias: "gpt-6-luna"'
The status should be success
End

It 'hydrates the dedicated Luna key into the runtime config'
When run bash -c "grep '__OPENROUTER_BYOK_API_KEY__.*OPENROUTER_BYOK_API_KEY' '$SCRIPT'"
The output should include '__OPENROUTER_BYOK_API_KEY__'
The output should include 'OPENROUTER_BYOK_API_KEY'
The status should be success
End

It 'routes Claude Haiku 5.5 through the dedicated OpenRouter preset route'
When run bash -c "sed -n '/name: \"openrouter-presets\"/,/name: \"verboo\"/p' '$PWD/config/cliproxyapi/config.template.yaml'"
The output should include 'name: "@preset/anthropic/claude-haiku-5.5"'
The output should include 'alias: "claude-haiku-5-5"'
The status should be success
End
End

It 'renders a key with a trailing newline and metacharacters intact via ENVIRON'
When run bash -c "source <(sed -n '/^render_secret_placeholders() {/,/^}/p' '$SCRIPT' | sed 's|@awk@|awk|g'); OPENROUTER_API_KEY=\$'ab|c&d\\\\\\\\e\\n' render_secret_placeholders <<<'api-key: \"__OPENROUTER_API_KEY__\"'"
The output should equal 'api-key: "ab|c&d\\e"'
The status should be success
End

It 'declares the OpenAI-compatible primary DeepSeek upstream with an Option-1 /min99 floor and no /min95 tier'
When run bash -c '
  ! grep -Fq '\''name: "surplus-deepseek-min95"'\'' "$PWD/config/cliproxyapi/config.template.yaml" &&
  min99=$(sed -n '\''/name: "surplus-deepseek"/,/name: "nvidia"/p'\'' "$PWD/config/cliproxyapi/config.template.yaml") &&
  grep -Fq "priority: 301" <<<"$min99" &&
  grep -Fq "prefix: \"surplus\"" <<<"$min99" &&
  grep -Fq "base-url: \"https://api.surplusintelligence.ai/min99/v1\"" <<<"$min99" &&
  grep -Fq "api-key-entries: __SURPLUS_DEEPSEEK_API_KEY_ENTRIES__" <<<"$min99" &&
  grep -Fq "name: \"deepseek-v4.1-flash-1214\"" <<<"$min99" &&
  grep -Fq "name: \"deepseek-v4-flash\"" <<<"$min99" &&
  ! grep -Fq "name: \"deepseek-v4.1-flash\"" <<<"$min99" &&
  ! grep -Fq "name: \"deepseek-v4.1-flash-1017\"" <<<"$min99" &&
  grep -Fq "alias: \"deepseek-v4.1-flash\"" <<<"$min99" &&
  grep -Fq "alias: \"deepseek-v4.1-flash-1017\"" <<<"$min99" &&
  grep -Fq "alias: \"deepseek-v4-flash\"" <<<"$min99"
'
The status should be success
End

It 'declares the Surplus /min99 bulk pool without unfloored spillover'
When run bash -c '
  bulk99=$(sed -n '\''/name: "surplus-bulk"/,/name: "surplus-bulk-min98"/p'\'' "$PWD/config/cliproxyapi/config.template.yaml")
  surplus=$(sed -n '\''/name: "surplus"/,/name: "openrouter-free"/p'\'' "$PWD/config/cliproxyapi/config.template.yaml")
  grep -Fq "priority: 305" <<<"$bulk99" &&
  grep -Fq "base-url: \"https://api.surplusintelligence.ai/min99/v1\"" <<<"$bulk99" &&
  grep -Fq "disable-cooling: false" <<<"$bulk99" &&
  grep -Fq "request-retry: 0" <<<"$bulk99" &&
  grep -Fq "api-key-entries: __SURPLUS_BULK_PRIMARY_API_KEY_ENTRIES__" <<<"$bulk99" &&
  ! grep -Fq '\''name: "surplus-bulk-min95"'\'' "$PWD/config/cliproxyapi/config.template.yaml" &&
  for model in openai-gpt-oss-120b openai-gpt-oss-20b openai-gpt-oss-safeguard-20b gemma-4-31b gemma-4-31b-it gemma-4-26b-a4b-it qwen3-235b-a22b-2507 qwen3-next-80b-a3b-instruct nvidia-nemotron-3-super-120b; do
    printf "%s\n" "$bulk99" | grep -A 1 "name: \"$model\"" | grep -Fq "alias: \"surplus-bulk\"" || exit 1
  done &&
  for model in gpt-6-luna gpt-5.6-luna deepseek-v4.1-flash-1017 glm-5.3-flash qwen3-coder-30b-a3b-instruct; do
    printf "%s\n" "$bulk99" | grep -A 1 "name: \"$model\"" | grep -Fq "alias: \"$model\"" || exit 1
  done &&
  ! grep -Fq "name: \"deepseek-v4.1-flash\"" <<<"$bulk99" &&
  ! grep -Fq "alias: \"surplus-bulk\"" <<<"$surplus"
'
The status should be success
End

# Over-cap /min99 pools kept routable by operator decision. The cap check warns
# on these; any other over-cap route fails.
surplus_known_over_cap_min99() {
  echo "gemma-4-31b gemma-4-31b-it gemma-4-26b-a4b-it nvidia-nemotron-3-super-120b voxtral-small-24b-2507 openai-gpt-oss-safeguard-20b qwen3-32b ministral-3-8b-instruct qwen3-235b-a22b-2507 qwen3-coder-next qwen3-next-80b-a3b-instruct deepseek-v3.2 qwen-3-8-27b nvidia-nemotron-nano-12b-v2 openai-gpt-oss-safeguard-120b palmyra-vision-7b qwen3.6-27b minimax-m2 minimax-m2.5 gpt-6-luna gpt-5.6-luna deepseek-v4.1-flash-1017 deepseek-v4.1-flash-1214 gemini-3-6-flash gemini-3-5-flash-lite gemini-3.1-flash-lite gemini-3-flash-preview glm-5.3 kimi-k2.5 kimi-k2-thinking glm-5.4 glm-4.5-air deepseek-v3.1 qwen3-coder qwen3-coder-30b-a3b-instruct devstral-2-123b magistral-small-2509 ministral-3-14b-instruct glm-5 glm-4.7"
}

# Approved /min98 step-downs whose agent-blended cost (98% input at 50% cache
# read + 2% output) is <= $1.00 / 1B and 0%-cache (98/2) cost is <= $1.50 / 1B
# even though the strict 90/10 0%-cache formula exceeds $1.00 / 1B, plus
# operator-approved exact-name trusted Surplus step-downs (gpt-6-luna,
# gpt-5.6-luna, deepseek-v4.1-flash-1017).
surplus_known_over_cap_min98() {
  echo "openai-gpt-oss-120b nvidia-nemotron-nano-9b-v2 glm-4.7-flash nvidia-nemotron-3-nano-30b-a3b hy4-flash nvidia-nemotron-3-5-lightning-30b-a3b glm-5.3-flash gpt-6-luna gpt-5.6-luna deepseek-v4.1-flash-1017 deepseek-v4.1-flash-1214 glm-4.7 gemini-3.1-flash-lite gemma-4-26b-a4b-it gemma-4-31b-it qwen3-235b-a22b-2507 gemma-3-27b-it openai-gpt-oss-safeguard-20b"
}

# Approved /min97 step-downs whose agent-blended cost (98% input at 50% cache
# read + 2% output) is <= $1.00 / 1B and 0%-cache (98/2) cost is <= $1.50 / 1B
# even though the strict 90/10 0%-cache formula exceeds $1.00 / 1B, plus
# operator-approved exact-name trusted Luna step-downs.
surplus_known_over_cap_min97() {
  echo "openai-gpt-oss-20b gemma-4-e2b mistral-5-nano gpt-6-luna gpt-5.6-luna deepseek-v4.1-flash-1214 glm-4.7-flash gemma-4-26b-a4b-it gemma-4-31b-it qwen3-235b-a22b-2507 gemma-3-27b-it openai-gpt-oss-safeguard-20b"
}

check_surplus_bulk_cost_cap() {
  local config_path="${1:-config/cliproxyapi/config.template.yaml}"
  KNOWN_OVER_CAP_MIN99="$(surplus_known_over_cap_min99)" KNOWN_OVER_CAP_MIN98="$(surplus_known_over_cap_min98)" KNOWN_OVER_CAP_MIN97="$(surplus_known_over_cap_min97)" ruby -ryaml -rjson - "$config_path" <<'RUBY'
known_over_cap_min99 = ENV.fetch("KNOWN_OVER_CAP_MIN99").split
known_over_cap_min98 = ENV.fetch("KNOWN_OVER_CAP_MIN98").split
known_over_cap_min97 = ENV.fetch("KNOWN_OVER_CAP_MIN97").split
pricing = JSON.parse(File.read("config/tokscale/custom-pricing.json")).fetch("models")
doc = YAML.safe_load(File.read(ARGV.fetch(0)), aliases: true)
# Generic surplus-bulk pool must never include over-cap models, and Boundless-owned deepseek-v4.1-flash stays off trusted Surplus bulk.
banned_pool = %w[
  gemini-3-flash-preview devstral-2-123b gemini-3-5-flash-lite
  qwen3-coder gemini-3.1-flash-lite gpt-5.6-luna gpt-6-luna gemini-3.8-flash gemini-3-6-flash
  glm-5.4 glm-5.3 glm-5 glm-4.7 glm-4.5-air kimi-k2.5 kimi-k2-thinking
  deepseek-v3.1 deepseek-v4.1-flash-1017 deepseek-v4.1-flash deepseek-v4.1-flash-1214
  magistral-small-2509 ministral-3-14b-instruct
]
trusted_stepdown_exact = {
  98 => %w[gpt-6-luna gpt-5.6-luna deepseek-v4.1-flash-1017 deepseek-v4.1-flash-1214 glm-4.7 glm-4.7-flash gemini-3.1-flash-lite gemma-4-26b-a4b-it gemma-4-31b-it qwen3-235b-a22b-2507 gemma-3-27b-it openai-gpt-oss-safeguard-20b],
  97 => %w[gpt-6-luna gpt-5.6-luna deepseek-v4.1-flash-1214 glm-4.7-flash gemma-4-26b-a4b-it gemma-4-31b-it qwen3-235b-a22b-2507 gemma-3-27b-it openai-gpt-oss-safeguard-20b],
}
checked = 0
warned = {}
doc.fetch("openai-compatibility").each do |provider|
  name = provider.fetch("name")
  next unless name.start_with?("surplus-bulk", "surplus-deepseek")
  next if name.start_with?("surplus-bulk-untrusted")
  next if provider["disabled"] == true
  url = provider.fetch("base-url")
  match = url.match(%r{/min(\d+)/v1/?$})
  abort "missing /min<N>/v1 floor on #{name}: #{url}" unless match
  min_pct = match[1].to_i
  abort "unsupported Surplus floor /min#{min_pct} on #{name}; only /min99, /min98, /min97, and /min96 are allowed" unless [96, 97, 98, 99].include?(min_pct)
  scale = (100 - min_pct) * 10.0
  provider.fetch("models").each do |model|
    upstream = model.fetch("name")
    alias_id = model["alias"] || upstream
    abort "Boundless-owned deepseek-v4.1-flash must not route in #{name}" if name.start_with?("surplus-bulk") && (upstream == "deepseek-v4.1-flash" || alias_id == "deepseek-v4.1-flash")
    abort "over-cap model #{upstream} routed under generic surplus-bulk alias in #{name}" if alias_id == "surplus-bulk" && banned_pool.include?(upstream)
    checked += 1
    rate = pricing[upstream]
    abort "missing pricing for #{upstream} in config/tokscale/custom-pricing.json (referenced by #{name})" unless rate
    in_per_1m = rate.fetch("input_cost_per_million_tokens").to_f
    out_per_1m = rate.fetch("output_cost_per_million_tokens").to_f
    cache_read_per_1m = rate.fetch("cache_read_input_token_cost_per_million_tokens", in_per_1m).to_f
    worst_case_usd_per_1b = (((0.9 * in_per_1m) + (0.1 * out_per_1m)) * scale).round(6)
    agent_blended_usd_per_1b = (((0.98 * (0.5 * in_per_1m + 0.5 * cache_read_per_1m)) + (0.02 * out_per_1m)) * scale).round(6)
    zero_cache_98_2_usd_per_1b = (((0.98 * in_per_1m) + (0.02 * out_per_1m)) * scale).round(6)
    if [96, 97, 98].include?(min_pct)
      next if alias_id == upstream && trusted_stepdown_exact.fetch(min_pct, []).include?(upstream)
      if agent_blended_usd_per_1b > 1.00 || zero_cache_98_2_usd_per_1b > 1.50
        abort format(
          "worst-case cost cap exceeded in %s: %s (alias=%s) at /min%d = $%.3f / 1B (blended=$%.3f, 0%%-cache=$%.3f)",
          name, upstream, alias_id, min_pct, worst_case_usd_per_1b, agent_blended_usd_per_1b, zero_cache_98_2_usd_per_1b
        )
      end
      next if worst_case_usd_per_1b <= 1.00
      next if min_pct == 98 && known_over_cap_min98.include?(upstream)
      next if min_pct == 97 && known_over_cap_min97.include?(upstream)
    end
    next if worst_case_usd_per_1b <= 1.00
    if min_pct == 99 && known_over_cap_min99.include?(upstream)
      unless warned[upstream]
        warn format("warning: known over-cap /min99 pool %s = $%.3f / 1B (> $1.00 / 1B)", upstream, worst_case_usd_per_1b)
        warned[upstream] = true
      end
      next
    end
    abort format(
      "worst-case cost cap exceeded in %s: %s (alias=%s) at /min%d = $%.3f / 1B (> $1.00 / 1B)",
      name, upstream, alias_id, min_pct, worst_case_usd_per_1b
    )
  end
end
abort "no surplus-bulk routes checked" if checked.zero?
missing_known = known_over_cap_min99 - warned.keys
abort "known over-cap /min99 pools no longer routed or now under cap: #{missing_known}" unless missing_known.empty?
RUBY
}

It 'enforces the 90/10 worst-case <= $1.00 / 1B cap across Surplus bulk tiers and warns on named /min99 exceptions'
When call check_surplus_bulk_cost_cap
The status should be success
The output should be blank
The stderr should include 'warning: known over-cap /min99 pool gemma-4-31b-it'
The stderr should include 'warning: known over-cap /min99 pool gemma-4-31b ='
The stderr should include 'warning: known over-cap /min99 pool gemma-4-26b-a4b-it'
The stderr should not include 'openai-gpt-oss-20b'
End

It 'rejects any Surplus /min98 route exceeding the $1.00 / 1B worst-case cap, even for named /min99 exceptions'
check_worst_case_rejection() {
  local tmp_cfg rc=0
  tmp_cfg=$(mktemp)
  cat >"$tmp_cfg" <<'YAML'
openai-compatibility:
  - name: "surplus-bulk-min98"
    base-url: "https://api.surplusintelligence.ai/min98/v1"
    models:
      - name: "nvidia-nemotron-3-super-120b"
        alias: "nvidia-nemotron-3-super-120b"
YAML
  check_surplus_bulk_cost_cap "$tmp_cfg" || rc=$?
  rm -f "$tmp_cfg"
  return "$rc"
}
When call check_worst_case_rejection
The status should be failure
The stderr should include 'worst-case cost cap exceeded'
The stderr should include 'nvidia-nemotron-3-super-120b'
End

It 'rejects new over-cap /min99, /min98, /min97 routes and Surplus floors below /min96'
check_new_violation_rejection() {
  local tmp_cfg rc1=0 rc2=0 rc3=0 rc4=0
  tmp_cfg=$(mktemp)
  cat >"$tmp_cfg" <<'YAML'
openai-compatibility:
  - name: "surplus-bulk"
    base-url: "https://api.surplusintelligence.ai/min99/v1"
    models:
      - name: "deepseek-v4-flash"
        alias: "surplus-bulk"
YAML
  check_surplus_bulk_cost_cap "$tmp_cfg" || rc1=$?
  cat >"$tmp_cfg" <<'YAML'
openai-compatibility:
  - name: "surplus-bulk-min98"
    base-url: "https://api.surplusintelligence.ai/min98/v1"
    models:
      - name: "gemma-3-12b-it"
        alias: "gemma-3-12b-it"
YAML
  check_surplus_bulk_cost_cap "$tmp_cfg" || rc2=$?
  cat >"$tmp_cfg" <<'YAML'
openai-compatibility:
  - name: "surplus-bulk-min97"
    base-url: "https://api.surplusintelligence.ai/min97/v1"
    models:
      - name: "openai-gpt-oss-120b"
        alias: "openai-gpt-oss-120b"
YAML
  check_surplus_bulk_cost_cap "$tmp_cfg" || rc3=$?
  cat >"$tmp_cfg" <<'YAML'
openai-compatibility:
  - name: "surplus-bulk-min95"
    base-url: "https://api.surplusintelligence.ai/min95/v1"
    models:
      - name: "openai-gpt-oss-20b"
        alias: "openai-gpt-oss-20b"
YAML
  check_surplus_bulk_cost_cap "$tmp_cfg" || rc4=$?
  rm -f "$tmp_cfg"
  [ "$rc1" -ne 0 ] && [ "$rc2" -ne 0 ] && [ "$rc3" -ne 0 ] && [ "$rc4" -ne 0 ]
}
When call check_new_violation_rejection
The status should be success
The stderr should include 'deepseek-v4-flash (alias=surplus-bulk) at /min99 = $1.440 / 1B'
The stderr should include 'gemma-3-12b-it (alias=gemma-3-12b-it) at /min98 = $1.500 / 1B'
The stderr should include 'openai-gpt-oss-120b (alias=openai-gpt-oss-120b) at /min97 = $2.790 / 1B'
The stderr should include 'unsupported Surplus floor /min95 on surplus-bulk-min95'
End

check_option1_executor_seal() {
  local config_path="${1:-config/cliproxyapi/config.template.yaml}"
  KNOWN_OVER_CAP_MIN99="$(surplus_known_over_cap_min99)" KNOWN_OVER_CAP_MIN98="$(surplus_known_over_cap_min98)" KNOWN_OVER_CAP_MIN97="$(surplus_known_over_cap_min97)" ruby -ryaml -rjson - "$config_path" <<'RUBY'
known_over_cap_min99 = ENV.fetch("KNOWN_OVER_CAP_MIN99").split
known_over_cap_min98 = ENV.fetch("KNOWN_OVER_CAP_MIN98").split
known_over_cap_min97 = ENV.fetch("KNOWN_OVER_CAP_MIN97").split
pricing = JSON.parse(File.read("config/tokscale/custom-pricing.json")).fetch("models")
doc = YAML.safe_load(File.read(ARGV.fetch(0)), aliases: true)
executor_models = %w[
  gpt-6-luna
  deepseek-v4.1-flash
  deepseek-v4.1-flash-1017
  deepseek-v4.1-flash-1214
  deepseek-v4-flash
  glm-5.3-flash
  qwen3-235b-a22b-2507
  qwen3-next-80b-a3b-instruct
  qwen3-coder-30b-a3b-instruct
  qwen3-coder-next
  nvidia-nemotron-3-super-120b
  openai-gpt-oss-120b
  openai-gpt-oss-20b
  openai-gpt-oss-safeguard-20b
  gemma-4-31b
  gemma-4-31b-it
  gemma-4-26b-a4b-it
  gemma-4-e2b
  mistral-5-nano
  mistral-5-flash
  hy4-flash
  nvidia-nemotron-3-5-lightning-30b-a3b
  surplus-bulk
]
doc.fetch("openai-compatibility").each do |provider|
  next if provider["disabled"] == true
  name = provider.fetch("name")
  url = provider.fetch("base-url").to_s
  models = provider.fetch("models", [])
  if url.include?("api.surplusintelligence.ai")
    match = url.match(%r{/min(\d+)/v1/?$})
    if match.nil?
      models.each do |m|
        upstream = m.fetch("name")
        alias_id = m["alias"] || upstream
        if executor_models.include?(upstream) || executor_models.include?(alias_id)
          abort "unfloored Surplus provider #{name} (#{url}) must not serve Option-1 executor model #{upstream} (alias=#{alias_id})"
        end
      end
    else
      min_pct = match[1].to_i
      scale = (100 - min_pct) * 10.0
      models.each do |m|
        upstream = m.fetch("name")
        alias_id = m["alias"] || upstream
        next if name.start_with?("surplus-bulk-untrusted") && alias_id.start_with?("untrusted/")
        next unless executor_models.include?(upstream) || executor_models.include?(alias_id)
        rate = pricing[upstream]
        abort "missing pricing for Option-1 executor model #{upstream} in #{name}" unless rate
        in_m = rate.fetch("input_cost_per_million_tokens").to_f
        out_m = rate.fetch("output_cost_per_million_tokens").to_f
        worst = (((0.9 * in_m) + (0.1 * out_m)) * scale).round(6)
        next if min_pct == 99 && known_over_cap_min99.include?(upstream)
        next if min_pct == 98 && known_over_cap_min98.include?(upstream)
        next if min_pct == 97 && known_over_cap_min97.include?(upstream)
        if worst > 1.00
          abort format("Option-1 floor violated on %s (/min%d): %s (alias=%s) worst=$%.3f/1B", name, min_pct, upstream, alias_id, worst)
        end
      end
    end
  end
  if (url == "__OPENROUTER_BASE_URL__" || url.include?("openrouter.ai")) && !name.start_with?("openrouter-free")
    if provider["prefix"] != "openrouter"
      abort "paid OpenRouter provider #{name} must require prefix: \"openrouter\" (got #{provider["prefix"].inspect})"
    end
    models.each do |m|
      upstream = m.fetch("name")
      alias_id = m["alias"] || upstream
      bare_upstream = upstream.sub(%r{^[^/]+/}, "")
      if alias_id.start_with?("claude-") || bare_upstream.start_with?("claude-") ||
         executor_models.include?(alias_id) || executor_models.include?(upstream) || executor_models.include?(bare_upstream)
        abort "paid OpenRouter provider #{name} must not serve unprefixed Claude or Option-1 executor model #{upstream} (alias=#{alias_id})"
      end
    end
    unless models.empty?
      abort "paid OpenRouter provider #{name} must keep models: [] so only explicit openrouter/-prefixed routes reach it (got #{models.inspect})"
    end
  end
end
RUBY
}

check_option1_executor_seal_all() {
  local surplus_tpl openrouter_tpl token
  check_option1_executor_seal config/cliproxyapi/config.template.yaml || return 1
  surplus_tpl=$(sed -n '/^  - name: "surplus"$/,/^  - name: /p' "$PWD/config/cliproxyapi/config.tpl.yaml")
  openrouter_tpl=$(sed -n '/^  - name: "openrouter"$/,/^  - name: /p' "$PWD/config/cliproxyapi/config.tpl.yaml")
  for token in __GPT_LUNA__ __GPT_OSS_120B__ __GEMMA_4_31B__ __GEMMA_4_31B_IT__ __DEEPSEEK_FLASH_UNVERSIONED__ deepseek-v4.1-flash deepseek-v4-flash __GLM_5_3_FLASH__ __QWEN_235B__ __QWEN3_NEXT_80B_A3B_INSTRUCT__ __QWEN3_CODER_30B_A3B_INSTRUCT__ __NVIDIA_NEMOTRON_3_SUPER_120B__; do
    if grep -Fq "$token" <<<"$surplus_tpl"; then
      echo "leak in config.tpl.yaml surplus: $token" >&2
      return 1
    fi
  done
  if ! grep -Fq 'prefix: "openrouter"' <<<"$openrouter_tpl"; then
    echo 'missing prefix: "openrouter" in config.tpl.yaml openrouter' >&2
    return 1
  fi
  if ! grep -Fq 'models: []' <<<"$openrouter_tpl"; then
    echo 'expected models: [] in config.tpl.yaml openrouter' >&2
    return 1
  fi
  for token in __CLAUDE_HAIKU_OPENROUTER__ claude-haiku claude-haiku-5-5 __GPT_LUNA_OPENROUTER__ __GPT_LUNA__ __GEMMA_4_31B_IT__ deepseek-v4.1-flash __GLM_5_3_FLASH__ __QWEN_235B__ __QWEN3_NEXT_80B_A3B_INSTRUCT__ __QWEN3_CODER_30B_A3B_INSTRUCT__ __NVIDIA_NEMOTRON_3_SUPER_120B__; do
    if grep -Fq "$token" <<<"$openrouter_tpl"; then
      echo "leak in config.tpl.yaml openrouter: $token" >&2
      return 1
    fi
  done
}

It 'seals unfloored Surplus /v1 and paid OpenRouter against all Option-1 executor models and unprefixed Claude aliases'
When call check_option1_executor_seal_all
The status should be success
The output should be blank
End

It 'rejects any unfloored Surplus /v1 or paid OpenRouter Option-1 executor or unprefixed Claude leak'
check_option1_seal_rejection() {
  local tmp_cfg rc1=0 rc2=0 rc3=0 rc4=0
  tmp_cfg=$(mktemp)
  cat >"$tmp_cfg" <<'YAML'
openai-compatibility:
  - name: "surplus"
    base-url: "https://api.surplusintelligence.ai/v1"
    models:
      - name: "gpt-6-luna"
        alias: "gpt-6-luna"
YAML
  check_option1_executor_seal "$tmp_cfg" || rc1=$?
  cat >"$tmp_cfg" <<'YAML'
openai-compatibility:
  - name: "openrouter"
    prefix: "openrouter"
    base-url: "https://openrouter.ai/api/v1"
    models:
      - name: "openai/gpt-6-luna"
        alias: "gpt-6-luna"
YAML
  check_option1_executor_seal "$tmp_cfg" || rc2=$?
  cat >"$tmp_cfg" <<'YAML'
openai-compatibility:
  - name: "openrouter"
    prefix: "openrouter"
    base-url: "https://openrouter.ai/api/v1"
    models:
      - name: "anthropic/claude-haiku-5.5"
        alias: "claude-haiku-5-5"
YAML
  check_option1_executor_seal "$tmp_cfg" || rc3=$?
  cat >"$tmp_cfg" <<'YAML'
openai-compatibility:
  - name: "openrouter"
    base-url: "https://openrouter.ai/api/v1"
    models: []
YAML
  check_option1_executor_seal "$tmp_cfg" || rc4=$?
  rm -f "$tmp_cfg"
  [ "$rc1" -ne 0 ] && [ "$rc2" -ne 0 ] && [ "$rc3" -ne 0 ] && [ "$rc4" -ne 0 ]
}
When call check_option1_seal_rejection
The status should be success
The stderr should include 'unfloored Surplus provider surplus'
The stderr should include 'paid OpenRouter provider openrouter must not serve unprefixed Claude or Option-1 executor model openai/gpt-6-luna'
The stderr should include 'paid OpenRouter provider openrouter must not serve unprefixed Claude or Option-1 executor model anthropic/claude-haiku-5.5'
The stderr should include 'paid OpenRouter provider openrouter must require prefix: "openrouter"'
End

check_bulk_routes() {
  ruby -ryaml -rjson - <<'RUBY'
bulk = JSON.parse(File.read("models.bulks.json")).values
abort "invalid bulk catalog" if bulk.empty? || bulk.any? { |id| !id.is_a?(String) || id.strip.empty? }
abort "EOL glm-5.3-flash must be removed from models.bulks.json" if bulk.include?("glm-5.3-flash")
core = JSON.parse(File.read("models.json"))
deepseek = [core.fetch("deepseek-flash"), "deepseek-v4.1-flash", "deepseek-v4-flash"]
min99_eligible = %w[
  openai-gpt-oss-120b qwen3-235b-a22b-2507 qwen3-coder-next
  qwen3-32b qwen3-next-80b-a3b-instruct nvidia-nemotron-3-super-120b
  nvidia-nemotron-3-nano-30b-a3b gemma-4-26b-a4b-it gemma-4-e2b
  openai-gpt-oss-20b openai-gpt-oss-safeguard-20b
  gemma-4-31b-it gemma-4-31b gemma-3-27b-it gemma-3-12b-it gemma-3-4b-it ministral-3-8b-instruct ministral-3-3b-instruct
  voxtral-small-24b-2507 nvidia-nemotron-nano-9b-v2 glm-4.7-flash
  deepseek-v3.2 qwen-3-8-27b nvidia-nemotron-nano-12b-v2 openai-gpt-oss-safeguard-120b palmyra-vision-7b
  qwen3.6-27b minimax-m2 minimax-m2.5
  mistral-5-nano mistral-5-flash hy4-flash nvidia-nemotron-3-5-lightning-30b-a3b
]
min98_eligible = %w[
  openai-gpt-oss-120b gemma-4-e2b mistral-5-nano openai-gpt-oss-20b hy4-flash nvidia-nemotron-3-5-lightning-30b-a3b gemma-3-4b-it nvidia-nemotron-nano-9b-v2 nvidia-nemotron-3-nano-30b-a3b glm-4.7-flash
]
min97_eligible = %w[
  gemma-4-e2b mistral-5-nano openai-gpt-oss-20b
]
isolated_coding = []
low_fallback = %w[openai-gpt-oss-120b openai-gpt-oss-20b]
high_medium_coding = %w[
  qwen3-235b-a22b-2507 qwen3-coder-next
  qwen3-next-80b-a3b-instruct nvidia-nemotron-3-super-120b qwen3-coder-30b-a3b-instruct
] + isolated_coding
free_ids = %w[
  surplus-bulk openai-gpt-oss-120b qwen3-235b-a22b-2507 nvidia-nemotron-3-nano-30b-a3b
  gemini-3.1-flash-lite gemma-4-26b-a4b-it glm-4.7-flash qwen3-coder-next glm-4.5-air deepseek-v3.1
  qwen3-coder devstral-2-123b gpt-5.6-luna qwen3-coder-30b-a3b-instruct
  qwen3-next-80b-a3b-instruct nvidia-nemotron-3-super-120b
  glm-5.4 gemini-3.8-flash gemini-3-6-flash gemini-3-5-flash-lite
  minimax-m2.5 kimi-k2-thinking glm-5.3
]
exact_routes = Hash.new { |h, key| h[key] = [] }
fallback_routes = Hash.new { |h, key| h[key] = [] }
pools = Hash.new { |h, key| h[key] = [] }
last = {}
exact_priorities = {}
max_fallback_priority = 0
free_tiers = {
  "openrouter-free" => "nvidia/nemotron-3-ultra-550b-a55b:free",
  "openrouter-free-2" => "nvidia/nemotron-3.5-super-vl:free",
  "openrouter-free-3" => "nvidia/nemotron-3.5-lightning:free",
  "openrouter-free-4" => "nvidia/nemotron-3-nano-omni-30b-a3b-reasoning:free",
}
bulk_spillover_tiers = %w[openrouter-free]
free_only_tiers = %w[openrouter-free-2 openrouter-free-3 openrouter-free-4]
disabled_by_name = {}
free_by_tier = Hash.new { |h, key| h[key] = [] }
openrouter_free_fallback_models = nil
providers = YAML.safe_load(File.read("config/cliproxyapi/config.template.yaml"), aliases: true)
providers.fetch("openai-compatibility").each do |provider|
  name = provider.fetch("name")
  disabled_by_name[name] = provider["disabled"] == true
  floor = provider.fetch("base-url")[%r{/(min\d+)/v1/?$}, 1]
  priority = provider["priority"]
  if name == "openrouter-free-fallback"
    openrouter_free_fallback_models = provider.fetch("models")
  end
  if %w[surplus-bulk surplus-bulk-cooled surplus-bulk-min98 surplus-bulk-min97 surplus-bulk-min96].include?(name)
    exact_priorities[name] = priority
  elsif name.start_with?("surplus-bulk") && name.include?("fallback")
    max_fallback_priority = [max_fallback_priority, priority].max
  end
  provider.fetch("models").each do |model|
    upstream = model.fetch("name")
    id = model["alias"] || upstream
    abort "EOL NVIDIA google/gemma-4-31b-it route still present in #{name}" if upstream == "google/gemma-4-31b-it"
    abort "EOL glm-5.3-flash route still present in #{name}" if name != "boundless" && !(%w[surplus-bulk surplus-bulk-min98].include?(name) && upstream == "glm-5.3-flash") && !(name.start_with?("surplus-bulk-untrusted") && id == "untrusted/glm-5.3-flash") && (upstream.include?("glm-5.3-flash") || id == "glm-5.3-flash")
    abort "active provider #{name} must not target upstream deepseek-v4.1-flash" if !disabled_by_name[name] && !(name.start_with?("surplus-bulk-untrusted") && id == "untrusted/deepseek-v4.1-flash") && upstream == "deepseek-v4.1-flash"
    abort "openrouter paid tier must not route openrouter/free: #{id}" if name == "openrouter" && upstream == "openrouter/free"
    free_by_tier[name] << id if free_tiers[name] == upstream
    next unless name.start_with?("surplus-bulk", "surplus-deepseek-bulk")
    next if name.start_with?("surplus-bulk-untrusted")
    abort "gpt-6-luna must not route through cross-model fallback #{name}" if name.include?("fallback") && (upstream == "gpt-6-luna" || id == "gpt-6-luna")
    abort "nvidia-nemotron-3-super-120b must be /min99-only; found #{floor} in #{name}" if upstream == "nvidia-nemotron-3-super-120b" && floor != "min99"
    if name.include?("fallback")
      abort "isolated coding pool #{id} must not enter cross-model fallback #{name}" if isolated_coding.include?(id)
      abort "self-alias in cross-model fallback #{name}: #{id}" if id == upstream
      abort "coding model #{id} must not hit /min95 fallback #{name}" if floor == "min95" && (high_medium_coding.include?(id) || deepseek.include?(id))
    end
    if (high_medium_coding.include?(id) && low_fallback.include?(upstream)) || (deepseek.include?(id) && upstream == "openai-gpt-oss-20b")
      abort "silent downgrade of coding model #{id} -> #{upstream} in #{name}"
    end
    if id == "surplus-bulk"
      pools[floor] << upstream
      next
    end
    if last[id] && (priority > last[id][0] || (priority == last[id][0] && name != last[id][1]))
      abort "priority: #{name} #{id}"
    end
    last[id] = [priority, name]
    if name.include?("fallback")
      fallback_routes[[floor, id]] << upstream
    else
      exact_routes[[floor, id]] << upstream
    end
  end
end
abort "exact step-down priorities wrong: #{exact_priorities}" unless exact_priorities == {
  "surplus-bulk" => 305,
  "surplus-bulk-cooled" => 305,
  "surplus-bulk-min98" => 304,
  "surplus-bulk-min97" => 303,
  "surplus-bulk-min96" => 302,
}
abort "cross-model fallback priority #{max_fallback_priority} must be strictly below surplus-bulk-min96 (302)" unless max_fallback_priority <= 295
expected_openrouter_free_fallback_aliases = %w[free]
expected_openrouter_free_fallback_models = expected_openrouter_free_fallback_aliases.map do |a|
  { "name" => "openrouter/free", "alias" => a }
end
abort "openrouter-free-fallback models mismatch, got #{openrouter_free_fallback_models.inspect}" unless openrouter_free_fallback_models == expected_openrouter_free_fallback_models
abort "openrouter-free-fallback must never route gpt-6-* or claude-*" if openrouter_free_fallback_models.any? { |m| m["alias"].start_with?("gpt-6-", "claude-") }
bulk_spillover_tiers.each do |tier|
  missing = (free_ids + deepseek) - free_by_tier[tier]
  abort "missing free routes on #{tier}: #{missing}" unless missing.empty?
  abort "gpt-6-luna must not route through #{tier}" if free_by_tier[tier].include?("gpt-6-luna")
end
free_only_tiers.each do |tier|
  abort "unexpected bulk spillover on #{tier}: #{free_by_tier[tier].inspect}" unless free_by_tier[tier] == ["priority:free", "free"]
end
%w[surplus-bulk-fallback surplus-deepseek openrouter-free openrouter-free-2 openrouter-free-4 aliyun verboo commandcode].each do |tier|
  abort "#{tier} must be disabled" unless disabled_by_name[tier]
end
%w[surplus-bulk-min98 surplus-bulk-min97 surplus-bulk-min96 openrouter-free-3].each do |tier|
  abort "#{tier} must stay enabled" if disabled_by_name[tier]
end
expected_pools = {
  "min99" => min99_eligible - %w[voxtral-small-24b-2507],
  "min98" => min98_eligible + %w[glm-5.3-flash],
  "min97" => min97_eligible,
}
expected_pools.each do |floor, expected|
  abort "#{floor} shared pool mismatch: extra=#{pools[floor] - expected} missing=#{expected - pools[floor]}" unless pools[floor].sort == expected.sort
end
abort "unexpected /min95 shared pool routes: #{pools["min95"]}" unless pools["min95"].empty?
(min99_eligible + deepseek).each do |id|
  %w[min99 min98 min97].each do |floor|
    exact = exact_routes[[floor, id]]
    fb = fallback_routes[[floor, id]]
    expected_exact =
      if id == "deepseek-v4.1-flash-1017" && %w[min99 min98].include?(floor)
        [id]
      elsif %w[gemma-4-26b-a4b-it glm-4.7-flash gemma-4-31b-it qwen3-235b-a22b-2507 gemma-3-27b-it openai-gpt-oss-safeguard-20b].include?(id) && %w[min99 min98 min97].include?(floor)
        [id]
      elsif deepseek.include?(id)
        []
      elsif (floor == "min99" && min99_eligible.include?(id)) ||
            (floor == "min98" && min98_eligible.include?(id)) ||
            (floor == "min97" && min97_eligible.include?(id))
        [id]
      else
        []
      end
    abort "#{floor} exact #{id}: #{exact} vs #{expected_exact}" unless exact == expected_exact
    expected_fb =
      if isolated_coding.include?(id)
        []
      elsif floor == "min99"
        if deepseek.include?(id)
          %w[openai-gpt-oss-120b]
        else
          %w[qwen3-235b-a22b-2507] - [id]
        end
      else
        []
      end
    abort "#{floor} fallback #{id}: #{fb} vs #{expected_fb}" unless fb == expected_fb
  end
end
RUBY
}

It 'orders same-model step-down ahead of cross-model fallbacks and blocks silent coding downgrades'
When call check_bulk_routes
The status should be success
The output should be blank
End

It 'keeps /min98, /min97, and /min96 below /min99 with unprefixed bulk aliases and no floors below /min96'
When run bash -c '
  min98=$(sed -n '\''/name: "surplus-bulk-min98"/,/^  - name:/p'\'' "$PWD/config/cliproxyapi/config.template.yaml" | grep -v '\''^[[:space:]]*#'\'')
  min97=$(sed -n '\''/name: "surplus-bulk-min97"/,/^  - name:/p'\'' "$PWD/config/cliproxyapi/config.template.yaml" | grep -v '\''^[[:space:]]*#'\'')
  min96=$(sed -n '\''/name: "surplus-bulk-min96"/,/^  - name:/p'\'' "$PWD/config/cliproxyapi/config.template.yaml" | grep -v '\''^[[:space:]]*#'\'')
  grep -Fq "priority: 304" <<<"$min98" &&
  ! grep -Fq "disabled: true" <<<"$min98" &&
  grep -Fq "base-url: \"https://api.surplusintelligence.ai/min98/v1\"" <<<"$min98" &&
  grep -Fq "support-prompt-cache-key: false" <<<"$min98" &&
  grep -Fq "api-key-entries: __SURPLUS_BULK_MIN98_API_KEY_ENTRIES__" <<<"$min98" &&
  ! grep -Fq "prefix:" <<<"$min98" &&
  grep -Fq "openai-gpt-oss-120b" <<<"$min98" &&
  grep -Fq "openai-gpt-oss-20b" <<<"$min98" &&
  grep -Fq "gemma-4-e2b" <<<"$min98" &&
  grep -Fq "mistral-5-nano" <<<"$min98" &&
  ! grep -Fq "mistral-5-flash" <<<"$min98" &&
  grep -Fq "\"hy4-flash\"" <<<"$min98" &&
  grep -Fq "\"nvidia-nemotron-3-5-lightning-30b-a3b\"" <<<"$min98" &&
  ! grep -Fq "\"deepseek-v4-flash\"" <<<"$min98" &&
  grep -Fq "glm-4.7-flash" <<<"$min98" &&
  grep -Fq "nvidia-nemotron-3-nano-30b-a3b" <<<"$min98" &&
  grep -Fq "gemma-3-4b-it" <<<"$min98" &&
  ! grep -Fq "nvidia-nemotron-3-super-120b" <<<"$min98" &&
  ! grep -Fq "\"gemma-4-31b\"" <<<"$min98" &&
  grep -Fq "gemma-4-26b-a4b-it" <<<"$min98" &&
  grep -Fq "gemma-4-31b-it" <<<"$min98" &&
  grep -Fq "qwen3-235b-a22b-2507" <<<"$min98" &&
  grep -Fq "gemma-3-27b-it" <<<"$min98" &&
  grep -Fq "openai-gpt-oss-safeguard-20b" <<<"$min98" &&
  grep -Fq "deepseek-v4.1-flash-1214" <<<"$min98" &&
  grep -Fq "priority: 303" <<<"$min97" &&
  ! grep -Fq "disabled: true" <<<"$min97" &&
  grep -Fq "base-url: \"https://api.surplusintelligence.ai/min97/v1\"" <<<"$min97" &&
  grep -Fq "support-prompt-cache-key: false" <<<"$min97" &&
  grep -Fq "api-key-entries: __SURPLUS_BULK_MIN97_API_KEY_ENTRIES__" <<<"$min97" &&
  ! grep -Fq "prefix:" <<<"$min97" &&
  grep -Fq "openai-gpt-oss-20b" <<<"$min97" &&
  grep -Fq "gemma-4-e2b" <<<"$min97" &&
  grep -Fq "mistral-5-nano" <<<"$min97" &&
  ! grep -Fq "mistral-5-flash" <<<"$min97" &&
  ! grep -Fq "\"hy4-flash\"" <<<"$min97" &&
  ! grep -Fq "\"nvidia-nemotron-3-5-lightning-30b-a3b\"" <<<"$min97" &&
  ! grep -Fq "\"deepseek-v4-flash\"" <<<"$min97" &&
  grep -Fq "gemma-4-26b-a4b-it" <<<"$min97" &&
  grep -Fq "gemma-4-31b-it" <<<"$min97" &&
  grep -Fq "qwen3-235b-a22b-2507" <<<"$min97" &&
  grep -Fq "gemma-3-27b-it" <<<"$min97" &&
  grep -Fq "openai-gpt-oss-safeguard-20b" <<<"$min97" &&
  grep -Fq "glm-4.7-flash" <<<"$min97" &&
  grep -Fq "deepseek-v4.1-flash-1214" <<<"$min97" &&
  ! grep -Fq "openai-gpt-oss-120b" <<<"$min97" &&
  grep -Fq "priority: 302" <<<"$min96" &&
  ! grep -Fq "disabled: true" <<<"$min96" &&
  grep -Fq "base-url: \"https://api.surplusintelligence.ai/min96/v1\"" <<<"$min96" &&
  grep -Fq "support-prompt-cache-key: false" <<<"$min96" &&
  grep -Fq "api-key-entries: __SURPLUS_BULK_MIN96_API_KEY_ENTRIES__" <<<"$min96" &&
  ! grep -Fq "prefix:" <<<"$min96" &&
  for file in config.tpl.yaml config.template.yaml; do
    ! grep -Eq "min9[0-5]/v1|surplus-bulk-min9[0-5]|surplus-bulk-min98-fallback|surplus-bulk-min97-fallback|surplus-bulk-min96-fallback" "$PWD/config/cliproxyapi/$file" || exit 1
  done
'
The status should be success
End

It 'binds every Surplus bulk tier to its bounded primary or per-tier key placeholder to prevent multi-key 404 amplification'
When run bash -c 'for file in config/cliproxyapi/config.tpl.yaml config/cliproxyapi/config.template.yaml; do
  for provider in surplus-bulk surplus-bulk-cooled surplus-bulk-fallback surplus-deepseek-bulk-fallback; do
    section=$(sed -n "/^  - name: \"$provider\"$/,/^  - name:/p" "$PWD/$file")
    grep -Fq "api-key-entries: __SURPLUS_BULK_PRIMARY_API_KEY_ENTRIES__" <<<"$section" || { echo "expected primary placeholder on $file $provider"; exit 1; }
  done
  section=$(sed -n '\''/^  - name: "surplus-bulk-min98"$/,/^  - name:/p'\'' "$PWD/$file")
  grep -Fq "api-key-entries: __SURPLUS_BULK_MIN98_API_KEY_ENTRIES__" <<<"$section" || { echo "expected min98 placeholder on $file surplus-bulk-min98"; exit 1; }
  section=$(sed -n '\''/^  - name: "surplus-bulk-min97"$/,/^  - name:/p'\'' "$PWD/$file")
  grep -Fq "api-key-entries: __SURPLUS_BULK_MIN97_API_KEY_ENTRIES__" <<<"$section" || { echo "expected min97 placeholder on $file surplus-bulk-min97"; exit 1; }
  section=$(sed -n '\''/^  - name: "surplus-bulk-min96"$/,/^  - name:/p'\'' "$PWD/$file")
  grep -Fq "api-key-entries: __SURPLUS_BULK_MIN96_API_KEY_ENTRIES__" <<<"$section" || { echo "expected min96 placeholder on $file surplus-bulk-min96"; exit 1; }
  section=$(sed -n '\''/^  - name: "surplus-bulk-untrusted-min98"$/,/^  - name:/p'\'' "$PWD/$file")
  grep -Fq "api-key-entries: __SURPLUS_UNTRUSTED_MIN98_API_KEY_ENTRIES__" <<<"$section" || { echo "expected untrusted min98 placeholder on $file surplus-bulk-untrusted-min98"; exit 1; }
  section=$(sed -n '\''/^  - name: "surplus-bulk-untrusted-min97"$/,/^  - name:/p'\'' "$PWD/$file")
  grep -Fq "api-key-entries: __SURPLUS_UNTRUSTED_MIN97_API_KEY_ENTRIES__" <<<"$section" || { echo "expected untrusted min97 placeholder on $file surplus-bulk-untrusted-min97"; exit 1; }
  section=$(sed -n '\''/^  - name: "surplus-bulk-untrusted-min96"$/,/^  - name:/p'\'' "$PWD/$file")
  grep -Fq "api-key-entries: __SURPLUS_UNTRUSTED_MIN96_API_KEY_ENTRIES__" <<<"$section" || { echo "expected untrusted min96 placeholder on $file surplus-bulk-untrusted-min96"; exit 1; }
done'
The status should be success
End

It 'strips prompt_cache_key on Surplus /min99 bulk models to prevent multi-seller 400 crashes'
When run bash -c '
  bulk99=$(sed -n '\''/name: "surplus-bulk"/,/name: "surplus-bulk-min98"/p'\'' "$PWD/config/cliproxyapi/config.template.yaml")
  filter=$(sed -n '\''/^  filter:/,/^# Optional payload configuration/p'\'' "$PWD/config/cliproxyapi/config.template.yaml")
  grep -Fq "support-prompt-cache-key: false" <<<"$bulk99" &&
  grep -Fq "\"prompt_cache_key\"" <<<"$filter" &&
  for model in openai-gpt-oss-120b gemini-3.1-flash-lite gemma-4-31b gemma-4-31b-it gemma-4-26b-a4b-it gemma-4-e2b mistral-5-nano mistral-5-flash hy4-flash nvidia-nemotron-3-5-lightning-30b-a3b gemini-3-flash-preview gemini-3.8-flash glm-5.3 qwen3-next-80b-a3b-instruct nvidia-nemotron-3-super-120b qwen3-coder-30b-a3b-instruct qwen3-32b gemma-3-27b-it ministral-3-3b-instruct openai-gpt-oss-20b openai-gpt-oss-safeguard-20b qwen3.6-27b gpt-5.6-luna gemini-3-5-flash-lite qwen3-coder devstral-2-123b; do
    grep -Fq "name: \"$model\"" <<<"$filter" || exit 1
  done
  grep -Fq "name: \"glm-5.3-flash\"" <<<"$filter" &&
  grep -Fq "name: \"qwen-3-8-27b\"" <<<"$filter"
'
The status should be success
End

It 'routes gemma-4-31b directly in surplus-bulk and strips prompt_cache_key'
check_direct_gemma_4_31b_surplus_bulk() {
  ruby -ryaml - "$PWD/config/cliproxyapi/config.template.yaml" <<'RUBY'
doc = YAML.safe_load(File.read(ARGV.fetch(0)), aliases: true)
by_name = doc.fetch("openai-compatibility").each_with_object({}) { |p, h| h[p.fetch("name")] = p }
bulk = by_name.fetch("surplus-bulk").fetch("models")
cooled = by_name.fetch("surplus-bulk-cooled").fetch("models")
abort "gemma-4-31b missing direct exact route in surplus-bulk" unless bulk.any? { |m| m["name"] == "gemma-4-31b" && m["alias"] == "gemma-4-31b" }
abort "gemma-4-31b missing surplus-bulk pool route in surplus-bulk" unless bulk.any? { |m| m["name"] == "gemma-4-31b" && m["alias"] == "surplus-bulk" }
abort "gemma-4-31b must not remain aliased in surplus-bulk-cooled" if cooled.any? { |m| m["name"] == "gemma-4-31b" || m["alias"] == "gemma-4-31b" }
abort "gemma-4-31b-it must stay wired to gemma-4-31b-it in surplus-bulk-cooled" unless cooled.any? { |m| m["name"] == "gemma-4-31b-it" && m["alias"] == "gemma-4-31b-it" }
filtered = doc.dig("payload", "filter").select do |rule|
  Array(rule["params"]).include?("prompt_cache_key")
end.flat_map do |rule|
  Array(rule["models"]).select { |m| m["protocol"] == "openai" }.map { |m| m["name"] }
end
abort "gemma-4-31b missing from payload.filter(prompt_cache_key)" unless filtered.include?("gemma-4-31b")
RUBY
}
When call check_direct_gemma_4_31b_surplus_bulk
The status should be success
The output should be blank
End

It 'includes every surplus-bulk and surplus-bulk-cooled model in payload.filter(prompt_cache_key)'
check_surplus_bulk_prompt_cache_key_filter() {
  ruby -ryaml - "$PWD/config/cliproxyapi/config.template.yaml" <<'RUBY'
doc = YAML.safe_load(File.read(ARGV.fetch(0)), aliases: true)
filtered = doc.dig("payload", "filter").select do |rule|
  Array(rule["params"]).include?("prompt_cache_key")
end.flat_map do |rule|
  Array(rule["models"]).select { |m| m["protocol"] == "openai" }.map { |m| m["name"] }
end.uniq
providers = doc.fetch("openai-compatibility").select do |p|
  %w[surplus-bulk surplus-bulk-cooled].include?(p["name"])
end
abort "missing surplus-bulk/surplus-bulk-cooled providers" unless providers.size == 2
missing = providers.flat_map do |p|
  Array(p["models"]).map { |m| m.fetch("name") }.uniq.reject { |name| filtered.include?(name) }.map { |name| "#{p["name"]}:#{name}" }
end
abort "surplus-bulk models missing from payload.filter(prompt_cache_key): #{missing.join(", ")}" unless missing.empty?
RUBY
}
When call check_surplus_bulk_prompt_cache_key_filter
The status should be success
The output should be blank
End

It 'keeps the shunkakinoki client namespace out of CLIProxy provider routing'
When run bash -c "if grep -q 'name: \"shunkakinoki-deepseek-alias\"' '$PWD/config/cliproxyapi/config.template.yaml'; then exit 1; fi"
The status should be success
End

It 'serves the uncensored DeepSeek Flash alias by its Surplus model id'
When run bash -c "sed -n '/name: \"surplus\"/,/name: \"openai\"/p' '$PWD/config/cliproxyapi/config.template.yaml'"
The output should include 'name: "deepseek-v4.1-flash-uncensored"'
The output should include 'name: "deepseek-v4-1-flash-1017-uncensored"'
The output should include 'alias: "deepseek-v4.1-flash-uncensored"'
The status should be success
End
End

Describe 'Ollama Cloud provider'
setup_ollama_pool() {
  TEMP_OLLAMA=$(mktemp -d)
  printf '%s\n' '  - name: "ollama-cloud"' '    api-key-entries: __OLLAMA_API_KEY_ENTRIES__' >"$TEMP_OLLAMA/template.yaml"
  sed -n '/^render_api_key_entries() {/,/^}/p' "$SCRIPT" >"$TEMP_OLLAMA/render.sh"
  cat >>"$TEMP_OLLAMA/render.sh" <<'BASH'
render_api_key_entries __OLLAMA_API_KEY_ENTRIES__ "${OLLAMA_API_KEYS:-},${OLLAMA_API_KEY:-}" <"$1"
BASH
}

cleanup_ollama_pool() {
  rm -rf "$TEMP_OLLAMA"
}

Before 'setup_ollama_pool'
After 'cleanup_ollama_pool'

It 'renders the key pool from both plural and singular keys'
When run cat "$SCRIPT"
The output should include 'render_api_key_entries __OLLAMA_API_KEY_ENTRIES__ "${OLLAMA_API_KEYS:-},${OLLAMA_API_KEY:-}"'
The output should not include '__OLLAMA_API_KEY__'
The status should be success
End

It 'renders each non-empty plural key once'
When run env OLLAMA_API_KEYS='first-key, second-key,first-key,' OLLAMA_API_KEY='' bash "$TEMP_OLLAMA/render.sh" "$TEMP_OLLAMA/template.yaml"
The output should include '      - api-key: "first-key"'
The output should include '      - api-key: "second-key"'
The output should not include '__OLLAMA_API_KEY_ENTRIES__'
The status should be success
End

It 'uses the singular key alone'
When run env OLLAMA_API_KEYS='' OLLAMA_API_KEY='single-key' bash "$TEMP_OLLAMA/render.sh" "$TEMP_OLLAMA/template.yaml"
The output should include '      - api-key: "single-key"'
The output should not include 'api-key-entries: []'
The status should be success
End

It 'merges singular and plural keys without duplicates'
When run env OLLAMA_API_KEYS='first-key,second-key' OLLAMA_API_KEY='first-key' bash -c "bash '$TEMP_OLLAMA/render.sh' '$TEMP_OLLAMA/template.yaml' | grep -c 'api-key: '"
The output should equal '2'
The status should be success
End

It 'merges a distinct singular key into the pool'
When run env OLLAMA_API_KEYS='first-key' OLLAMA_API_KEY='third-key' bash "$TEMP_OLLAMA/render.sh" "$TEMP_OLLAMA/template.yaml"
The output should include '      - api-key: "first-key"'
The output should include '      - api-key: "third-key"'
The status should be success
End

It 'renders an empty pool when no key is set'
When run env OLLAMA_API_KEYS='' OLLAMA_API_KEY='' bash "$TEMP_OLLAMA/render.sh" "$TEMP_OLLAMA/template.yaml"
The output should include 'api-key-entries: []'
The status should be success
End

It 'passes the provider name so mapped keys use their kamino tunnel'
When run cat "$SCRIPT"
The output should include '"${OLLAMA_API_KEYS:-},${OLLAMA_API_KEY:-}" ollama-cloud'
The status should be success
End

render_mapped_ollama_keys() {
  printf '%s\n' '[{"provider":"ollama-cloud","key_index":2,"host":"kamino2","port":1082},{"provider":"other","key_index":1,"host":"kamino1","port":1081},{"credential":"a.json","host":"kamino1","port":1081}]' >"$TEMP_OLLAMA/map.json"
  sed -n '/^render_api_key_entries() {/,/^}/p' "$SCRIPT" | sed 's|@jq@|jq|g' >"$TEMP_OLLAMA/mapped.sh"
  printf '%s\n' "KAMINO_MAPPING_FILE='$TEMP_OLLAMA/map.json'" 'render_api_key_entries __OLLAMA_API_KEY_ENTRIES__ "first-key,second-key" ollama-cloud <"$1"' >>"$TEMP_OLLAMA/mapped.sh"
  bash "$TEMP_OLLAMA/mapped.sh" "$TEMP_OLLAMA/template.yaml"
}

It 'adds the tunnel proxy-url to the mapped key and direct to the rest'
When call render_mapped_ollama_keys
The output should equal '  - name: "ollama-cloud"
    api-key-entries:
      - api-key: "first-key"
        proxy-url: "direct"
      - api-key: "second-key"
        proxy-url: "socks5://127.0.0.1:1082"'
The status should be success
End

render_with_invalid_mapping() {
  printf '%s\n' 'not json' >"$TEMP_OLLAMA/map.json"
  sed -n '/^render_api_key_entries() {/,/^}/p' "$SCRIPT" | sed 's|@jq@|jq|g' >"$TEMP_OLLAMA/mapped.sh"
  printf '%s\n' "KAMINO_MAPPING_FILE='$TEMP_OLLAMA/map.json'" 'render_api_key_entries __OLLAMA_API_KEY_ENTRIES__ "first-key" ollama-cloud <"$1"' >>"$TEMP_OLLAMA/mapped.sh"
  bash "$TEMP_OLLAMA/mapped.sh" "$TEMP_OLLAMA/template.yaml"
}

It 'fails instead of rendering keys without their tunnel on an invalid mapping'
When call render_with_invalid_mapping
The status should be failure
The output should equal ''
The stderr should include 'Invalid kamino tunnel mapping'
End

It 'declares the OpenAI-compatible fallback upstream without broken deepseek-v4.1-flash'
When run bash -c "sed -n '/name: \"ollama-cloud\"/,/name: \"aliyun\"/p' '$PWD/config/cliproxyapi/config.template.yaml'"
The output should include 'priority: 300'
The output should include 'base-url: "https://ollama.com/v1"'
The output should include 'api-key-entries: __OLLAMA_API_KEY_ENTRIES__'
The output should not include 'name: "deepseek-v4.1-flash"'
The output should include 'name: "minimax-m3.1-flash"'
The output should include 'alias: "minimax-m3.1-flash-free"'
The output should not include 'name: "minimax-m3"'
The output should not include 'name: "kimi-k3"'
The status should be success
End
End

Describe 'Kamino credential model policies'
It 'defines fail-closed Claude family exclusions'
When run bash -c "sed -n '/^model_policy_exclusions() {/,/^}/p' '$SCRIPT'"
The output should include "haiku)"
The output should include "'*opus*'"
The output should include "'*sonnet*'"
The output should include "'*fable*'"
The output should include 'Unknown Kamino model policy'
The status should be success
End

It 'applies exclusive mapped policies to OAuth auth files'
When run bash -c '
  temp=$(mktemp -d)
  trap "rm -rf \"$temp\"" EXIT
  sed -n "/^model_policy_exclusions() {/,/^}/p" "$1" | sed "s|@jq@|jq|g; s|@flock@|flock|g" >"$temp/functions.sh"
  sed -n "/^model_family_exclusion() {/,/^}/p" "$1" | sed "s|@jq@|jq|g; s|@flock@|flock|g" >>"$temp/functions.sh"
  sed -n "/^model_family_aliases() {/,/^}/p" "$1" | sed "s|@jq@|jq|g; s|@flock@|flock|g" >>"$temp/functions.sh"
  sed -n "/^apply_model_policies() {/,/^}/p" "$1" | sed "s|@jq@|jq|g; s|@flock@|flock|g" >>"$temp/functions.sh"
  mkdir -p "$temp/auth"
  printf "%s\n" "[{\"credential\":\"claude-haiku-a.json\",\"model_family\":\"Haiku\"},{\"credential\":\"claude-haiku-b.json\",\"model_family\":\"haiku\"}]" >"$temp/map.json"
  printf "%s\n" "{\"type\":\"claude\",\"excluded_models\":[\"*haiku*\"],\"fleet_model_policy\":\"shared-exclusions\",\"fleet_model_excluded_models\":[\"*haiku*\"],\"fleet_model_previous_excluded_models\":[]}" >"$temp/auth/claude-haiku-a.json"
  printf "%s\n" "{\"type\":\"claude\"}" >"$temp/auth/claude-haiku-b.json"
  printf "%s\n" "{\"type\":\"claude\"}" >"$temp/auth/claude-unassigned.json"
  KAMINO_MAPPING_FILE="$temp/map.json" PROXY_URL_LOCK_FILE="$temp/lock" bash -c "source \"$temp/functions.sh\"; apply_model_policies \"$temp/auth\""
  jq -r ".excluded_models | sort | join(\",\")" "$temp/auth/claude-haiku-a.json"
  jq -r ".excluded_models | sort | join(\",\")" "$temp/auth/claude-haiku-b.json"
  jq -r ".excluded_models | sort | join(\",\")" "$temp/auth/claude-unassigned.json"
  jq -c ".model_aliases" "$temp/auth/claude-haiku-a.json"
' _ "$SCRIPT"
The output should equal '*fable*,*opus*,*sonnet*
*fable*,*opus*,*sonnet*
*haiku*
[{"name":"claude-haiku-5-5","alias":"claude-haiku","fork":true}]'
The status should be success
End

It 'preserves original exclusions across repeated policy renders'
When run bash -c '
  temp=$(mktemp -d)
  trap "rm -rf \"$temp\"" EXIT
  sed -n "/^model_policy_exclusions() {/,/^}/p" "$1" | sed "s|@jq@|jq|g; s|@flock@|flock|g" >"$temp/functions.sh"
  sed -n "/^model_family_exclusion() {/,/^}/p" "$1" | sed "s|@jq@|jq|g; s|@flock@|flock|g" >>"$temp/functions.sh"
  sed -n "/^model_family_aliases() {/,/^}/p" "$1" | sed "s|@jq@|jq|g; s|@flock@|flock|g" >>"$temp/functions.sh"
  sed -n "/^apply_model_policies() {/,/^}/p" "$1" | sed "s|@jq@|jq|g; s|@flock@|flock|g" >>"$temp/functions.sh"
  mkdir -p "$temp/auth"
  printf "%s\n" "[{\"credential\":\"claude-haiku-a.json\",\"model_family\":\"haiku\"}]" >"$temp/map.json"
  printf "%s\n" "{\"type\":\"claude\",\"excluded_models\":[\"*opus*\"]}" >"$temp/auth/claude-unassigned.json"
  KAMINO_MAPPING_FILE="$temp/map.json" PROXY_URL_LOCK_FILE="$temp/lock" bash -c "source \"$temp/functions.sh\"; apply_model_policies \"$temp/auth\"; apply_model_policies \"$temp/auth\""
  jq -r ".excluded_models | sort | join(\",\")" "$temp/auth/claude-unassigned.json"
' _ "$SCRIPT"
The output should equal '*haiku*,*opus*'
The status should be success
End
End

Describe 'Kamino tunnel inventory'
It 'routes kamino8 without a model-family restriction'
When run jq -c '[.[] | select(.host == "kamino8")] | map({credential, port, has_model_family: has("model_family")})' kamino-tunnels.json
The output should equal '[{"credential":"claude-6a96d514-cop.93.mistier@icloud.com.json","port":1088,"has_model_family":false}]'
The status should be success
End
End

Describe 'Docker image handling'
It 'prioritizes the proxy container among Docker workloads'
When run bash -c "grep -q -- '--cpu-shares 262144' '$SCRIPT' && grep -q -- '--blkio-weight 1000' '$SCRIPT'"
The status should be success
End

It 'applies the intended weights to the actual systemd cgroup-v2 scope'
When run bash -c "grep -q 'systemctl set-property --runtime' '$SCRIPT' && grep -q 'CPUWeight=10000 IOWeight=10000' '$SCRIPT' && grep -q '^  apply_systemd_cgroup_weights$' '$SCRIPT'"
The status should be success
End

It 'supports a locally built canary image without pulling over it'
When run bash -c "sed -n '/CLIPROXYAPI_IMAGE/,/\"\$docker_image\" >\/dev\/null/p' '$SCRIPT'"
The output should include 'CLIPROXYAPI_IMAGE:-eceasy/cli-proxy-api:latest@sha256:'
The output should include 'CLIPROXYAPI_SKIP_PULL:-false'
The output should include '[ "${CLIPROXYAPI_SKIP_PULL:-false}" != "true" ]'
The output should include 'docker pull "$docker_image"'
The output should include '"$docker_image" >/dev/null'
The status should be success
End

It 'pins the default cliproxyapi Docker image by SHA256 digest'
When run grep -E 'CLIPROXYAPI_IMAGE:-eceasy/cli-proxy-api:latest@sha256:[0-9a-f]{64}' "$SCRIPT"
The output should include 'eceasy/cli-proxy-api:latest@sha256:'
The status should be success
End

It 'runs the container detached so it outlives a dockerd restart'
When run bash -c "grep -q 'docker run -d --rm' '$SCRIPT' && grep -q '^  supervise_container cliproxyapi &$' '$SCRIPT'"
The status should be success
End

It 'keeps supervising while dockerd is unreachable and stops once the container is gone'
When run bash -c '
  eval "$(sed -n "/^supervise_container() {/,/^}/p" "$1")"
  calls=0
  docker() {
    case "$1" in
      logs) calls=$((calls + 1)); echo "follow $calls" ;;
      info) [ "$calls" -ge 2 ] ;;
      inspect) echo false ;;
    esac
  }
  sleep() { :; }
  supervise_container cliproxyapi
' _ "$SCRIPT"
The status should equal 1
The output should equal "follow 1
follow 2"
End

It 'pulls default and custom images but skips a local canary'
When run bash -c '
  docker() { printf "pull %s\n" "$2"; }
  pull_block=$(sed -n '\''/    if \[ "${CLIPROXYAPI_SKIP_PULL:-false}" != "true" \]; then/,/    fi/p'\'' "$1")
  docker_image=eceasy/cli-proxy-api:latest
  CLIPROXYAPI_SKIP_PULL=false
  eval "$pull_block"
  docker_image=registry.example/cliproxyapi:test
  eval "$pull_block"
  docker_image=cliproxyapi:local-canary
  CLIPROXYAPI_SKIP_PULL=true
  eval "$pull_block"
' _ "$SCRIPT"
The output should include 'pull eceasy/cli-proxy-api:latest'
The output should include 'pull registry.example/cliproxyapi:test'
The output should not include 'pull cliproxyapi:local-canary'
The status should be success
End
End

Describe 'provider fallback routing'
It 'reserves Morph for the highest-priority uncensored DeepSeek route'
When run bash -c "sed -n '/name: \"morph-deepseek\"/,/name: \"boundless\"/p' '$PWD/config/cliproxyapi/config.template.yaml'"
The output should include 'priority: 304'
The output should include 'base-url: "https://api.morphllm.com/v1"'
The output should include 'api-key: "__MORPH_API_KEY__"'
The output should include 'name: "morph-dsv41flash-abliterated"'
The output should include 'alias: "deepseek-v4.1-flash-uncensored"'
The output should not include 'name: "morph-dsv41flash-1017"'
The output should not include 'name: "morph-dsv41flash"'
The output should not include 'alias: "deepseek-v4.1-flash"'
The output should include 'force-mapping: true'
The status should be success
End

It 'keeps provider selection sticky per client session'
When run bash -c "sed -n '/^routing:/,/^[a-z]/p' '$PWD/config/cliproxyapi/config.template.yaml'"
The output should include 'session-affinity: true'
The output should include 'session-affinity-ttl: "1h"'
The output should include 'strategy: "round-robin"'
The status should be success
End

It 'does not configure the retired GLM model on Z-AI'
When run bash -c "sed -n '/name: \"z-ai\"/,/name: \"kimi\"/p' '$PWD/config/cliproxyapi/config.template.yaml'"
The output should include 'priority: 50'
The output should include 'prefix: "z-ai"'
The output should include 'models: []'
The output should not include 'glm-4.7'
The status should be success
End

It 'does not route the retired GLM model through OpenRouter'
When run bash -c "sed -n '/^  - name: \"openrouter\"\$/,/^  - name: /p' '$PWD/config/cliproxyapi/config.template.yaml'"
The output should not include 'glm-4.7'
The output should not include '@preset/glm-4-7'
The status should be success
End

It 'keeps the native Claude Haiku 5.5 name beside its OAuth alias'
When run bash -c "sed -n '/^oauth-model-alias:/,/^oauth-excluded-models:/p' '$PWD/config/cliproxyapi/config.template.yaml'"
The output should include 'name: "claude-haiku-5-5"'
The output should include 'fork: true'
The status should be success
End

It 'excludes gpt-5.6-luna from Codex OAuth while keeping gpt-6-luna routable'
When run ruby -ryaml -e 'excluded = YAML.safe_load(File.read(ARGV[0]), aliases: true).fetch("oauth-excluded-models").fetch("codex"); %w[gpt-5.6-luna gpt-5.6-luna-* gpt-6-luna-*].each { |entry| abort "missing codex oauth exclusion: #{entry}" unless excluded.include?(entry) }; abort "gpt-6-luna must remain routable on Codex OAuth" if excluded.include?("gpt-6-luna")' "$PWD/config/cliproxyapi/config.template.yaml"
The status should be success
End

It 'restricts paid OpenRouter strictly to explicit openrouter/-prefixed routes without unprefixed Claude aliases'
When run bash -c "sed -n '/^  - name: \"openrouter\"$/,/^  - name: /p' '$PWD/config/cliproxyapi/config.template.yaml'"
The output should include 'priority: 100'
The output should include 'prefix: "openrouter"'
The output should include 'models: []'
The output should not include 'name: "anthropic/claude-haiku-5.5"'
The output should not include 'alias: "claude-haiku"'
The output should not include 'alias: "claude-haiku-5-5"'
The status should be success
End

It 'maps the free router to OpenClaw canonical model alias'
When run bash -c "sed -n '/name: \"openrouter\"/,/name: \"z-ai\"/p' '$PWD/config/cliproxyapi/config.template.yaml'"
The output should include 'name: "openrouter/free"'
The output should include 'alias: "free"'
The status should be success
End

It 'preserves the Morph then Surplus then Aliyun then Verboo then OpenRouter then OpenCode hop'
When run bash -c "awk '/name: \"morph-deepseek\"/{p=1} p&&/priority:/{print; exit}' '$PWD/config/cliproxyapi/config.template.yaml'; awk '/name: \"surplus-deepseek\"/{p=1} p&&/priority:/{print; exit}' '$PWD/config/cliproxyapi/config.template.yaml'; awk '/name: \"openrouter\"/{p=1} p&&/priority:/{print; exit}' '$PWD/config/cliproxyapi/config.template.yaml'; awk '/name: \"verboo\"/{p=1} p&&/priority:/{print; exit}' '$PWD/config/cliproxyapi/config.template.yaml'; awk '/name: \"aliyun\"/{p=1} p&&/priority:/{print; exit}' '$PWD/config/cliproxyapi/config.template.yaml'; awk '/name: \"opencode\"/{p=1} p&&/priority:/{print; exit}' '$PWD/config/cliproxyapi/config.template.yaml'"
The output should equal '    priority: 304
    priority: 301
    priority: 100
    priority: 150
    priority: 200
    priority: 90'
The status should be success
End

It 'lists providers in descending priority order'
When run bash -c "awk '/^openai-compatibility:/{p=1; next} p && /^# Official/{exit} p && /^  - name: /{print}' '$PWD/config/cliproxyapi/config.template.yaml' | sed 's/^  - name: //; s/\"//g'"
The output should equal 'morph-deepseek
boundless
opencode-campaign
surplus-bulk
surplus-bulk-cooled
surplus-bulk-min98
surplus-bulk-min97
surplus-bulk-min96
surplus-bulk-untrusted
surplus-bulk-untrusted-min98
surplus-bulk-untrusted-min97
surplus-bulk-untrusted-min96
surplus-bulk-fallback
surplus-deepseek
nvidia
opencode
ollama-cloud
aliyun
openrouter-presets
verboo
commandcode
surplus
morph-deepseek-fallback
surplus-deepseek-bulk-fallback
openrouter-free
openrouter-free-2
openrouter-free-3
openrouter-free-4
openrouter
nvidia-free-3
nvidia-free-4
nvidia-free-2
nvidia-free-5
openrouter-free-fallback
nvidia-free
z-ai
kimi
qwen
openai'
The status should be success
End

It 'preserves prompt cache keys for OpenRouter, Aliyun, and OpenCode'
When run bash -c "sed -n '/name: \"openrouter\"/,/name: \"z-ai\"/p' '$PWD/config/cliproxyapi/config.template.yaml'; sed -n '/name: \"aliyun\"/,/name: \"opencode\"/p' '$PWD/config/cliproxyapi/config.template.yaml'; sed -n '/name: \"opencode\"/,/name: \"openai\"/p' '$PWD/config/cliproxyapi/config.template.yaml'"
The output should include 'support-prompt-cache-key: true'
The status should be success
End

It 'forces OpenRouter Claude, OpenAI, and Gemini provider-only restrictions'
When run bash -c "sed -n '/^payload:/,/^  filter:/p' '$PWD/config/cliproxyapi/config.template.yaml'"
The output should include 'override-raw:'
The output should include 'name: "@preset/anthropic/*"'
The output should include 'name: "@preset/claude-*"'
The output should include 'name: "anthropic/*"'
The output should include 'name: "~anthropic/*"'
The output should include 'name: "@preset/openai/*"'
The output should include 'name: "@preset/gpt-*"'
The output should include 'name: "openai/*"'
The output should include 'name: "~openai/*"'
The output should include 'name: "@preset/google/gemini-*"'
The output should include 'name: "@preset/gemini-*"'
The output should include 'name: "google/gemini-*"'
The output should include 'name: "~google/gemini-*"'
The output should include 'provider.only'
The output should include '["anthropic"]'
The output should include '["openai"]'
The output should include '["google-ai-studio"]'
The output should include 'protocol: "openai"'
The output should not include 'name: "gpt-6-luna"'
The output should not include 'name: "claude-*"'
The output should not include 'name: "gemini-*"'
The status should be success
End

It 'keeps provider-only restrictions scoped in both maintained templates'
When run bash -c "for file in config/cliproxyapi/config.tpl.yaml config/cliproxyapi/config.template.yaml; do
  grep -Fq 'provider.only' \"\$file\" || exit 1
  grep -Fq '[\"anthropic\"]' \"\$file\" || exit 1
  grep -Fq '[\"openai\"]' \"\$file\" || exit 1
  grep -Fq '[\"google-ai-studio\"]' \"\$file\" || exit 1
  grep -Fq 'name: \"anthropic/*\"' \"\$file\" || exit 1
  grep -Fq 'name: \"openai/*\"' \"\$file\" || exit 1
  grep -Fq 'name: \"google/gemini-*\"' \"\$file\" || exit 1
  grep -Fq 'provider_order' \"\$file\" || exit 1
  grep -Fq 'name: \"gemma-4-26b-a4b-it\"' \"\$file\" || exit 1
  grep -Fq '[\"google\", \"bedrock\"]' \"\$file\" || exit 1
  ! grep -Fq 'cloudflare-workers-ai' \"\$file\" || exit 1
  grep -Fq '[\"groq\"]' \"\$file\" || exit 1
  grep -Fq 'name: \"deepseek-v4.1-flash-1214\"' \"\$file\" || exit 1
  grep -Fq '[\"venice\", \"neuralwatt\", \"openrouter\", \"reka\", \"inferhub\"]' \"\$file\" || exit 1
  grep -Fq 'name: \"openai-gpt-oss-120b\"' \"\$file\" || exit 1
  grep -Fq 'name: \"qwen3-coder-30b-a3b-instruct\"' \"\$file\" || exit 1
  grep -Fq 'name: \"nvidia-nemotron-3-super-120b\"' \"\$file\" || exit 1
  grep -Fq 'protocol: \"openai\"' \"\$file\" || exit 1
done
ruby -ryaml - config/cliproxyapi/config.template.yaml <<'RUBY'
doc = YAML.safe_load(File.read(ARGV.fetch(0)), aliases: true)
orders = {}
doc.dig('payload', 'override-raw').each do |rule|
  po = rule.dig('params', 'provider_order')
  next unless po
  Array(rule['models']).each { |m| orders[m['name']] = po }
end
abort \"unexpected gemma-4-26b-a4b-it provider_order: #{orders['gemma-4-26b-a4b-it']}\" unless orders['gemma-4-26b-a4b-it'] == '[\"google\", \"bedrock\"]'
abort \"unexpected qwen-3-8-27b provider_order: #{orders['qwen-3-8-27b']}\" unless orders['qwen-3-8-27b'] == '[\"groq\"]'
RUBY
echo ok"
The output should include 'ok'
The status should be success
End

It 'fails over model-unavailable 400s without retrying arbitrary 400s'
When run bash -c 'for provider in morph-deepseek surplus-deepseek opencode ollama-cloud aliyun verboo commandcode openrouter; do
  section=$(sed -n "/name: \"$provider\"/,/^  - name:/p" "$PWD/config/cliproxyapi/config.template.yaml")
  grep -Fq "status: 400" <<<"$section" || exit 1
  grep -Fq "Model is unavailable" <<<"$section" || exit 1
  action=continue-and-cooldown
  [ "$provider" != surplus-deepseek ] || action=continue
  grep -Fq "action: \"$action\"" <<<"$section" || exit 1
done
! grep -E "^[[:space:]]*retry_on_errors:.*400" "$PWD/config/opencode/opencode-fallback.jsonc"'
The status should be success
End

It 'retries Surplus deprecated-seller 400s without cooling down Surplus'
When run bash -c 'for file in config/cliproxyapi/config.tpl.yaml config/cliproxyapi/config.template.yaml; do
  for provider in surplus-bulk surplus-bulk-min98 surplus-bulk-min97 surplus-deepseek surplus; do
    section=$(sed -n "/name: \"$provider\"/,/^  - name:/p" "$PWD/$file")
    printf "%s\n" "$section" | grep -A8 "status: 400" | grep -Fq "is deprecated and no longer available" || exit 1
    printf "%s\n" "$section" | grep -A8 "status: 400" | grep -Fq "action: \"continue\"" || exit 1
  done
done'
The status should be success
End

It 'stops Surplus secret_masking_failed 500s without cooling down Surplus'
When run bash -c 'for file in config/cliproxyapi/config.tpl.yaml config/cliproxyapi/config.template.yaml; do
  for provider in surplus-bulk surplus-bulk-min98 surplus-bulk-min97 surplus-deepseek surplus; do
    section=$(sed -n "/name: \"$provider\"/,/^  - name:/p" "$PWD/$file")
    grep -Fq "status: 500" <<<"$section" || exit 1
    grep -Fq "secret_masking_failed" <<<"$section" || exit 1
    grep -Fq "action: \"stop\"" <<<"$section" || exit 1
  done
done'
The status should be success
End

It 'enables prompt cache keys on the Aliyun hop'
When run bash -c "sed -n '/name: \"aliyun\"/,/name: \"opencode\"/p' '$PWD/config/cliproxyapi/config.template.yaml'"
The output should include 'support-prompt-cache-key: true'
The status should be success
End

It 'enables prompt cache keys on the OpenCode hop'
When run bash -c "sed -n '/name: \"opencode\"/,/name: \"openai\"/p' '$PWD/config/cliproxyapi/config.template.yaml'"
The output should include 'support-prompt-cache-key: true'
The status should be success
End

It 'reloads the Linux service in place when the managed template changes'
When run bash -c "sed -n '/systemd.user.services.cliproxyapi =/,/systemd.user.paths.cliproxyapi-backup-auth =/p' '$PWD/home-manager/services/cliproxyapi/default.nix'"
The output should include 'X-SwitchMethod = "reload"'
The output should include 'X-Reload-Triggers'
The output should include 'ExecReload = "${pkgs.bash}/bin/bash ${startScript} render"'
The output should include 'config.home.file.".cli-proxy-api/config.template.yaml".source'
The status should be success
End

It 'reloads the Linux service when models.json changes and refreshes its catalog on a timer'
When run bash -c "sed -n '/X-Reload-Triggers = \[/,/\]/p; /systemd.user.timers.cliproxyapi-model-catalog =/,/^    };/p' '$PWD/home-manager/services/cliproxyapi/default.nix'"
The output should include '${claudeModels}'
The output should include 'Unit = "cliproxyapi-env-reload.service"'
The status should be success
End

It 'reloads instead of restarting from make switch'
When run bash -c "sed -n '/^systemctl-cliproxyapi:/,/^$/p' '$PWD/Makefile'"
The output should include 'systemctl --user reload-or-restart cliproxyapi.service'
The output should not include 'systemctl --user restart cliproxyapi.service'
The status should be success
End

It 'leaves the hourly backup to its timer during make switch'
When run bash -c "test -r '$PWD/Makefile' && ! grep -q 'cliproxyapi-backup' '$PWD/Makefile'"
The status should be success
End

It 'bounds retries, keeps cooldowns in memory, and caps log retention'
When run bash -c 'for file in config/cliproxyapi/config.tpl.yaml config/cliproxyapi/config.template.yaml; do
  grep -Fxq "debug: false" "$file" || exit 1
  grep -Fxq "logs-max-total-size-mb: 128" "$file" || exit 1
  grep -Fxq "error-logs-max-files: 20" "$file" || exit 1
  grep -Fxq "request-retry: 3" "$file" || exit 1
  grep -Fxq "max-retry-interval: 0" "$file" || exit 1
  grep -Fq "bootstrap-retries: 4" "$file" || exit 1
  grep -Fxq "save-cooldown-status: false" "$file" || exit 1
  grep -Fxq "transient-error-cooldown-seconds: -1" "$file" || exit 1
done'
The status should be success
End
End

Describe 'model catalog'
setup_catalog() {
  TEMP_HOME=$(mktemp -d)
  mkdir -p "$TEMP_HOME/.cli-proxy-api" "$TEMP_HOME/.config/cliproxyapi" "$TEMP_HOME/dotfiles"
  printf 'port: 8317\n' >"$TEMP_HOME/.cli-proxy-api/config.template.yaml"
  : >"$TEMP_HOME/dotfiles/.env"
  cat >"$TEMP_HOME/official.json" <<'JSON'
{
  "claude": [
    { "id": "claude-sonnet-4-20250514", "display_name": "Claude Sonnet 4" },
    { "id": "claude-sonnet-7-10", "display_name": "Claude Sonnet 7.10", "context_length": 1000000, "thinking": { "zero_allowed": true, "disable_type": "between_tools", "levels": ["low"] } },
    { "id": "claude-sonnet-7-9", "display_name": "Claude Sonnet 7.9", "context_length": 5 }
  ],
  "gemini": [{ "id": "gemini-test" }]
}
JSON
  printf '["claude-sonnet-7-11", "claude-unknown-1"]\n' >"$TEMP_HOME/.config/cliproxyapi/claude-models.json"
  sed -e 's|@objectstore_enabled@|false|' -e 's|@objectstore_prefix@||' -e 's|@aws@|false|g' \
    "$PWD/home-manager/services/cliproxyapi/scripts/common.sh" >"$TEMP_HOME/common.sh"
  sed -e "s|@common@|$TEMP_HOME/common.sh|" -e 's|@sed@|sed|g' -e 's|@awk@|awk|g' -e 's|@jq@|jq|g' \
    -e 's|@flock@|flock|g' -e 's|@aws@|false|g' "$SCRIPT" >"$TEMP_HOME/start.sh"
}
cleanup_catalog() { rm -rf "$TEMP_HOME"; }
render_catalog() {
  HOME="$TEMP_HOME" CLIPROXY_MODEL_CATALOG_URLS="file://$TEMP_HOME/official.json" bash "$TEMP_HOME/start.sh" render
}
Before 'setup_catalog'
After 'cleanup_catalog'

It 'adds a wanted Claude id that the official catalog lacks'
add_missing_id() {
  render_catalog || return
  sed -n 's|.*/\(model-catalog-[0-9]*\.json\)"$|\1|p' "$TEMP_HOME/.cli-proxy-api/config.yaml" >"$TEMP_HOME/name"
  jq -c '.claude[-1], (.claude | length), .gemini' "$TEMP_HOME/.cli-proxy-api/$(cat "$TEMP_HOME/name")"
}
When call add_missing_id
The line 1 of output should equal '{"id":"claude-sonnet-7-11","display_name":"Claude Sonnet 7.11","context_length":1000000,"thinking":{"zero_allowed":false,"levels":["low"]}}'
The line 2 of output should equal '4'
The line 3 of output should equal '[{"id":"gemini-test"}]'
The status should be success
End

It 'returns to the official catalog once it lists every id'
drop_override() {
  render_catalog || return
  printf '["claude-sonnet-7-10"]\n' >"$TEMP_HOME/.config/cliproxyapi/claude-models.json"
  render_catalog || return
  cat "$TEMP_HOME/.cli-proxy-api/config.yaml"
  find "$TEMP_HOME/.cli-proxy-api" -name 'model-catalog-*'
}
When call drop_override
The output should equal 'port: 8317'
The status should be success
End

It 'extends the last catalog when the official one is unreachable'
render_offline() {
  render_catalog || return
  rm "$TEMP_HOME/official.json"
  printf '["claude-sonnet-7-12"]\n' >"$TEMP_HOME/.config/cliproxyapi/claude-models.json"
  render_catalog || return
  jq -r '.claude[].id' "$TEMP_HOME"/.cli-proxy-api/model-catalog-*.json
}
When call render_offline
The output should include 'claude-sonnet-7-11'
The output should include 'claude-sonnet-7-12'
The status should be success
End

It 'keeps the default catalog when none was ever fetched'
render_without_catalog() {
  rm "$TEMP_HOME/official.json"
  render_catalog || return
  cat "$TEMP_HOME/.cli-proxy-api/config.yaml"
}
When call render_without_catalog
The output should equal 'port: 8317'
The error should include 'Could not fetch the CLIProxyAPI model catalog'
The status should be success
End
End

Describe 'render mode'
setup_render() {
  TEMP_HOME=$(mktemp -d)
  mkdir -p "$TEMP_HOME/.cli-proxy-api" "$TEMP_HOME/dotfiles"
  printf '%s\n' \
    'marker: __VERBOO_API_KEY__' \
    '  - name: "surplus-bulk"' \
    '    api-key-entries: __SURPLUS_BULK_API_KEY_ENTRIES__' \
    '  - name: "surplus-deepseek"' \
    '    api-key-entries: __SURPLUS_DEEPSEEK_API_KEY_ENTRIES__' \
    '  - name: "surplus"' \
    '    api-key-entries: __SURPLUS_API_KEY_ENTRIES__' \
    'surplus: __SURPLUS_API_KEY__' >"$TEMP_HOME/.cli-proxy-api/config.template.yaml"
  printf 'VERBOO_API_KEY=DUMMY_ONE\n' >"$TEMP_HOME/dotfiles/.env"
  sed -e 's|@objectstore_enabled@|false|' -e 's|@objectstore_prefix@||' -e 's|@aws@|false|g' \
    "$PWD/home-manager/services/cliproxyapi/scripts/common.sh" >"$TEMP_HOME/common.sh"
  sed -e "s|@common@|$TEMP_HOME/common.sh|" -e 's|@sed@|sed|g' -e 's|@awk@|awk|g' -e 's|@jq@|jq|g' \
    -e 's|@flock@|flock|g' -e 's|@aws@|false|g' "$SCRIPT" >"$TEMP_HOME/start.sh"
}
cleanup_render() { rm -rf "$TEMP_HOME"; }
Before 'setup_render'
After 'cleanup_render'

It 'rewrites the bind-mounted config in place and exits without starting the server'
When run bash -c '
  cd "$1"
  config="$1/.cli-proxy-api/config.yaml"
  env -u SURPLUS_DEEPSEEK_API_KEY -u SURPLUS_API_KEY HOME="$1" bash "$1/start.sh" render
  before=$(ls -i "$config" | cut -d" " -f1)
  printf "VERBOO_API_KEY=DUMMY_TWO\n" >"$1/dotfiles/.env"
  env -u SURPLUS_DEEPSEEK_API_KEY -u SURPLUS_API_KEY HOME="$1" bash "$1/start.sh" render
  after=$(ls -i "$config" | cut -d" " -f1)
  cat "$config"
  [ "$before" = "$after" ] && echo same-inode
  [ ! -e "$config.rendered" ] && echo no-temp-file
' _ "$TEMP_HOME"
The output should include 'marker: DUMMY_TWO'
The output should include 'same-inode'
The output should include 'no-temp-file'
The output should not include 'cliproxyapi not found'
The status should be success
End

It 'enforces 0600 permissions on rendered config.yaml, synced copies, and pre-existing 0644 files'
When run bash -c '
  cd "$1"
  mode_of() { stat -c "%a" "$1" 2>/dev/null || stat -f "%Lp" "$1"; }
  config="$1/.cli-proxy-api/config.yaml"
  objectstore="$1/.cli-proxy-api/objectstore/config/config.yaml"
  backup="$1/.cli-proxy-api/backup/config/config.yaml"
  umask 022
  env -u SURPLUS_DEEPSEEK_API_KEY -u SURPLUS_API_KEY HOME="$1" bash "$1/start.sh" render
  echo "initial=$(mode_of "$config") objectstore=$(mode_of "$objectstore") backup=$(mode_of "$backup")"
  before=$(ls -i "$config" | cut -d" " -f1)
  chmod 644 "$config"
  env -u SURPLUS_DEEPSEEK_API_KEY -u SURPLUS_API_KEY HOME="$1" bash "$1/start.sh" render
  after=$(ls -i "$config" | cut -d" " -f1)
  echo "tightened=$(mode_of "$config")"
  [ "$before" = "$after" ] && echo same-inode
' _ "$TEMP_HOME"
The output should include 'initial=600 objectstore=600 backup=600'
The output should include 'tightened=600'
The output should include 'same-inode'
The status should be success
End

It 'isolates SURPLUS_API_KEY out of surplus-deepseek when dedicated keys are configured'
When run bash -c '
  printf "%s\\n" "SURPLUS_BULK_API_KEY=BULK_SINGLE" "SURPLUS_DEEPSEEK_API_KEY=DS_SINGLE" "SURPLUS_API_KEY=SHARED" >"$1/dotfiles/.env"
  env -u SURPLUS_BULK_API_KEYS -u SURPLUS_BULK_API_KEY -u SURPLUS_DEEPSEEK_API_KEYS -u SURPLUS_DEEPSEEK_API_KEY -u SURPLUS_API_KEY HOME="$1" bash "$1/start.sh" render
  bulk=$(sed -n '\''/name: "surplus-bulk"/,/name: "surplus-deepseek"/p'\'' "$1/.cli-proxy-api/config.yaml")
  deepseek=$(sed -n '\''/name: "surplus-deepseek"/,/name: "surplus"/p'\'' "$1/.cli-proxy-api/config.yaml")
  shared=$(sed -n '\''/name: "surplus"/,/surplus:/p'\'' "$1/.cli-proxy-api/config.yaml")
  bulk_keys=$(printf "%s\n" "$bulk" | sed -n '\''s/^      - api-key: "\(.*\)"/\1/p'\'' | paste -sd, -)
  deepseek_keys=$(printf "%s\n" "$deepseek" | sed -n '\''s/^      - api-key: "\(.*\)"/\1/p'\'' | paste -sd, -)
  shared_keys=$(printf "%s\n" "$shared" | sed -n '\''s/^      - api-key: "\(.*\)"/\1/p'\'' | paste -sd, -)
  [ "$bulk_keys" = "BULK_SINGLE" ] &&
  [ "$deepseek_keys" = "DS_SINGLE,BULK_SINGLE" ] &&
  [ "$shared_keys" = "SHARED,BULK_SINGLE,DS_SINGLE" ] &&
  grep -Fq '\''surplus: SHARED'\'' "$1/.cli-proxy-api/config.yaml"
' _ "$TEMP_HOME"
The status should be success
End

It 'prefers plural Surplus key pools over singular keys per prefix without leaking SURPLUS_API_KEY into surplus-deepseek'
When run bash -c '
  printf "%s\\n" \
    "SURPLUS_BULK_API_KEYS=BULK_ONE,BULK_TWO" \
    "SURPLUS_BULK_API_KEY=BULK_IGNORED" \
    "SURPLUS_DEEPSEEK_API_KEYS=DS_ONE,DS_TWO" \
    "SURPLUS_DEEPSEEK_API_KEY=DS_IGNORED" \
    "SURPLUS_API_KEY=SHARED" >"$1/dotfiles/.env"
  env -u SURPLUS_BULK_API_KEYS -u SURPLUS_BULK_API_KEY -u SURPLUS_DEEPSEEK_API_KEYS -u SURPLUS_DEEPSEEK_API_KEY -u SURPLUS_API_KEY HOME="$1" bash "$1/start.sh" render
  bulk=$(sed -n '\''/name: "surplus-bulk"/,/name: "surplus-deepseek"/p'\'' "$1/.cli-proxy-api/config.yaml")
  deepseek=$(sed -n '\''/name: "surplus-deepseek"/,/name: "surplus"/p'\'' "$1/.cli-proxy-api/config.yaml")
  shared=$(sed -n '\''/name: "surplus"/,/surplus:/p'\'' "$1/.cli-proxy-api/config.yaml")
  bulk_keys=$(printf "%s\n" "$bulk" | sed -n '\''s/^      - api-key: "\(.*\)"/\1/p'\'' | paste -sd, -)
  deepseek_keys=$(printf "%s\n" "$deepseek" | sed -n '\''s/^      - api-key: "\(.*\)"/\1/p'\'' | paste -sd, -)
  shared_keys=$(printf "%s\n" "$shared" | sed -n '\''s/^      - api-key: "\(.*\)"/\1/p'\'' | paste -sd, -)
  [ "$bulk_keys" = "BULK_ONE,BULK_TWO" ] &&
  [ "$deepseek_keys" = "DS_ONE,DS_TWO,BULK_ONE,BULK_TWO" ] &&
  [ "$shared_keys" = "SHARED,BULK_ONE,BULK_TWO,DS_ONE,DS_TWO" ] &&
  ! grep -Fq '\''BULK_IGNORED'\'' "$1/.cli-proxy-api/config.yaml" &&
  ! grep -Fq '\''DS_IGNORED'\'' "$1/.cli-proxy-api/config.yaml"
' _ "$TEMP_HOME"
The status should be success
End

It 'falls back to the shared Surplus key when dedicated keys are absent'
When run bash -c '
  printf "%s\\n" "SURPLUS_API_KEY=SHARED" >"$1/dotfiles/.env"
  env -u SURPLUS_BULK_API_KEYS -u SURPLUS_BULK_API_KEY -u SURPLUS_DEEPSEEK_API_KEYS -u SURPLUS_DEEPSEEK_API_KEY -u SURPLUS_API_KEY HOME="$1" bash "$1/start.sh" render
  bulk=$(sed -n '\''/name: "surplus-bulk"/,/name: "surplus-deepseek"/p'\'' "$1/.cli-proxy-api/config.yaml")
  deepseek=$(sed -n '\''/name: "surplus-deepseek"/,/name: "surplus"/p'\'' "$1/.cli-proxy-api/config.yaml")
  printf "%s\n" "$bulk" | grep -Fq -- '\''- api-key: "SHARED"'\'' &&
  printf "%s\n" "$deepseek" | grep -Fq -- '\''- api-key: "SHARED"'\''
' _ "$TEMP_HOME"
The status should be success
End

It 'rotates and deduplicates dedicated Surplus accounts without appending SURPLUS_API_KEY to surplus-deepseek'
When run bash -c '
  printf "%s\\n" \
    "SURPLUS_API_KEYS=SHARED_1,SHARED_CSV" \
    "SURPLUS_API_KEY=SHARED_IGNORED" \
    "SURPLUS_API_KEY_ALT=SHARED_3" \
    "SURPLUS_API_KEY_2=SHARED_2" \
    "SURPLUS_BULK_API_KEY=BULK_1" \
    "SURPLUS_BULK_API_KEY_2=BULK_2" \
    "SURPLUS_BULK_API_KEY_DUP=BULK_1" \
    "SURPLUS_DEEPSEEK_API_KEY=DS_1" \
    "SURPLUS_DEEPSEEK_API_KEY_DUP=BULK_2" >"$1/dotfiles/.env"
  env -u SURPLUS_API_KEYS -u SURPLUS_API_KEY -u SURPLUS_BULK_API_KEYS -u SURPLUS_BULK_API_KEY -u SURPLUS_DEEPSEEK_API_KEYS -u SURPLUS_DEEPSEEK_API_KEY HOME="$1" bash "$1/start.sh" render
  bulk=$(sed -n '\''/name: "surplus-bulk"/,/name: "surplus-deepseek"/p'\'' "$1/.cli-proxy-api/config.yaml")
  deepseek=$(sed -n '\''/name: "surplus-deepseek"/,/name: "surplus"/p'\'' "$1/.cli-proxy-api/config.yaml")
  shared=$(sed -n '\''/name: "surplus"/,/surplus:/p'\'' "$1/.cli-proxy-api/config.yaml")
  shared_keys=$(printf "%s\n" "$shared" | sed -n '\''s/^      - api-key: "\(.*\)"/\1/p'\'' | paste -sd, -)
  bulk_keys=$(printf "%s\n" "$bulk" | sed -n '\''s/^      - api-key: "\(.*\)"/\1/p'\'' | paste -sd, -)
  deepseek_keys=$(printf "%s\n" "$deepseek" | sed -n '\''s/^      - api-key: "\(.*\)"/\1/p'\'' | paste -sd, -)
  [ "$bulk_keys" = "BULK_1,BULK_2" ] &&
  [ "$deepseek_keys" = "DS_1,BULK_2,BULK_1" ] &&
  [ "$shared_keys" = "SHARED_1,SHARED_CSV,SHARED_2,SHARED_3,BULK_1,BULK_2,DS_1" ] &&
  ! grep -Fq -- '\''- api-key: "SHARED_IGNORED"'\'' "$1/.cli-proxy-api/config.yaml"
' _ "$TEMP_HOME"
The status should be success
End

check_priority_free_render() {
  cp "$PWD/config/cliproxyapi/config.template.yaml" "$TEMP_HOME/.cli-proxy-api/config.template.yaml"
  printf '%s\n' 'OPENROUTER_API_KEY=free-test-key' >"$TEMP_HOME/dotfiles/.env"
  HOME="$TEMP_HOME" bash "$TEMP_HOME/start.sh" render || return
  python3 - "$TEMP_HOME/.cli-proxy-api/config.yaml" <<'PY'
import re
import sys

text = open(sys.argv[1]).read()
expected_tiers = [
    ("openrouter-free", 104, "nvidia/nemotron-3-ultra-550b-a55b:free"),
    ("openrouter-free-2", 103, "nvidia/nemotron-3.5-super-vl:free"),
    ("openrouter-free-3", 102, "nvidia/nemotron-3.5-lightning:free"),
    ("openrouter-free-4", 101, "nvidia/nemotron-3-nano-omni-30b-a3b-reasoning:free"),
]
for provider, prio, model in expected_tiers:
    block = re.search(rf'^  - name: "{re.escape(provider)}"\n(.*?)(?=^  - name: )', text, re.M | re.S).group(1)
    names = set(re.findall(r'^      - name: "([^"]+)"', block, re.M))
    aliases = re.findall(r'^        alias: "([^"]+)"', block, re.M)
    assert names == {model}, (provider, names)
    assert "priority:free" in aliases and "free" in aliases, (provider, aliases)
    assert f"priority: {prio}" in block, provider
    assert 'proxy-url: "direct"' in block, provider
    assert 'api-key: "free-test-key"' in block, provider
    assert f'name: "{model}"' in text.split("models: &priority-free-models", 1)[1].split("params:", 1)[0], model
    if provider in ("openrouter-free", "openrouter-free-2", "openrouter-free-4"):
        assert "    disabled: true" in block, provider
    else:
        assert "    disabled: true" not in block, provider
    if provider == "openrouter-free":
        assert "surplus-bulk" in aliases, provider
    else:
        assert aliases == ["priority:free", "free"], (provider, aliases)

fallback_block = re.search(r'^  - name: "openrouter-free-fallback"\n(.*?)(?=^  - name: )', text, re.M | re.S).group(1)
assert 'priority: 92' in fallback_block
assert 'alias: "priority:free"' not in fallback_block
assert set(re.findall(r'^      - name: "([^"]+)"', fallback_block, re.M)) == {"openrouter/free"}
assert re.findall(r'^        alias: "([^"]+)"', fallback_block, re.M) == ["free"]
assert not any(a.startswith(("gpt-6-", "claude-")) for a in re.findall(r'^        alias: "([^"]+)"', fallback_block, re.M))
assert 'status: 404' in fallback_block
assert 'stealth/union-alpha' not in text
assert 'minimax/minimax-m3.1-flash:free' not in text
assert text.count('alias: "priority:free"') == 4
assert '"provider.max_price.prompt": 0' in text
assert '"provider.max_price.completion": 0' in text
assert "models: *priority-free-models" in text
assert '- "models"' in text and '- "plugins"' in text
print("free-only alias and zero-price boundary verified")
PY
}

It 'caps render_api_key_entries to max_keys deduplicated entries and renders the bounded multi-account primary pool across all Surplus bulk tiers'
When run bash -c '
  source <(sed -n "/^render_api_key_entries() {/,/^}/p" "'"$SCRIPT"'" | sed "s|@jq@|jq|g; s|@awk@|awk|g")
  out1=$(render_api_key_entries __TEST_KEYS__ " , first-key , first-key , second-key , third-key " "" "" "" 1 <<<'\''    api-key-entries: __TEST_KEYS__'\'')
  keys1=$(printf "%s\n" "$out1" | sed -n '\''s/^      - api-key: "\(.*\)"/\1/p'\'' | paste -sd, -)
  [ "$keys1" = "first-key" ] || { echo "expected first-key, got $keys1"; exit 1; }
  out2=$(render_api_key_entries __TEST_KEYS__ "first-key,first-key,second-key,third-key" "" "" "" 2 <<<'\''    api-key-entries: __TEST_KEYS__'\'')
  keys2=$(printf "%s\n" "$out2" | sed -n '\''s/^      - api-key: "\(.*\)"/\1/p'\'' | paste -sd, -)
  [ "$keys2" = "first-key,second-key" ] || { echo "expected first-key,second-key, got $keys2"; exit 1; }

  cp -f "$PWD/config/cliproxyapi/config.template.yaml" "$1/.cli-proxy-api/config.template.yaml"
  printf "%s\n" "SURPLUS_BULK_API_KEYS=BULK_1,BULK_2,BULK_3,BULK_4,BULK_5" >"$1/dotfiles/.env"
  env -u SURPLUS_BULK_PRIMARY_MAX_KEYS -u SURPLUS_BULK_PRIMARY_API_KEYS -u SURPLUS_BULK_PRIMARY_API_KEY -u SURPLUS_BULK_MIN98_API_KEYS -u SURPLUS_BULK_MIN98_API_KEY -u SURPLUS_BULK_MIN97_API_KEYS -u SURPLUS_BULK_MIN97_API_KEY -u SURPLUS_BULK_API_KEYS -u SURPLUS_BULK_API_KEY -u SURPLUS_API_KEYS -u SURPLUS_API_KEY HOME="$1" bash "$1/start.sh" render || exit 1
  ruby -ryaml -e '\''
    doc = YAML.safe_load(File.read(ARGV[0]), aliases: true)
    by_name = doc.fetch("openai-compatibility").each_with_object({}) { |p, h| h[p.fetch("name")] = p }
    %w[surplus-bulk surplus-bulk-cooled surplus-bulk-min98 surplus-bulk-min97 surplus-bulk-fallback surplus-deepseek-bulk-fallback].each do |name|
      keys = by_name.fetch(name).fetch("api-key-entries").map { |e| e.fetch("api-key") }
      abort "#{name} expected [BULK_1, BULK_2, BULK_3], got #{keys.inspect}" unless keys == %w[BULK_1 BULK_2 BULK_3]
    end
  '\'' "$1/.cli-proxy-api/config.yaml" || exit 1
  ! grep -Fq "__SURPLUS_BULK_API_KEY_ENTRIES__" "$1/.cli-proxy-api/config.yaml" &&
  ! grep -Fq "__SURPLUS_BULK_PRIMARY_API_KEY_ENTRIES__" "$1/.cli-proxy-api/config.yaml" &&
  ! grep -Fq "__SURPLUS_BULK_MIN98_API_KEY_ENTRIES__" "$1/.cli-proxy-api/config.yaml" &&
  ! grep -Fq "__SURPLUS_BULK_MIN97_API_KEY_ENTRIES__" "$1/.cli-proxy-api/config.yaml" || exit 1

  printf "%s\n" "SURPLUS_BULK_API_KEYS=BULK_1,BULK_2,BULK_3,BULK_4" "SURPLUS_BULK_PRIMARY_MAX_KEYS=2" >"$1/dotfiles/.env"
  env -u SURPLUS_BULK_PRIMARY_MAX_KEYS -u SURPLUS_BULK_PRIMARY_API_KEYS -u SURPLUS_BULK_PRIMARY_API_KEY -u SURPLUS_BULK_API_KEYS -u SURPLUS_BULK_API_KEY -u SURPLUS_API_KEYS -u SURPLUS_API_KEY HOME="$1" bash "$1/start.sh" render || exit 1
  ruby -ryaml -e '\''
    doc = YAML.safe_load(File.read(ARGV[0]), aliases: true)
    by_name = doc.fetch("openai-compatibility").each_with_object({}) { |p, h| h[p.fetch("name")] = p }
    keys = by_name.fetch("surplus-bulk").fetch("api-key-entries").map { |e| e.fetch("api-key") }
    abort "expected [BULK_1, BULK_2], got #{keys.inspect}" unless keys == %w[BULK_1 BULK_2]
  '\'' "$1/.cli-proxy-api/config.yaml" || exit 1

  printf "%s\n" "SURPLUS_BULK_API_KEYS=BULK_1,BULK_2,BULK_3" "SURPLUS_BULK_PRIMARY_API_KEYS=ACCT1_KEY,ACCT2_KEY" "SURPLUS_BULK_PRIMARY_MAX_KEYS=2" >"$1/dotfiles/.env"
  env -u SURPLUS_BULK_PRIMARY_MAX_KEYS -u SURPLUS_BULK_PRIMARY_API_KEYS -u SURPLUS_BULK_PRIMARY_API_KEY -u SURPLUS_BULK_API_KEYS -u SURPLUS_BULK_API_KEY -u SURPLUS_API_KEYS -u SURPLUS_API_KEY HOME="$1" bash "$1/start.sh" render || exit 1
  ruby -ryaml -e '\''
    doc = YAML.safe_load(File.read(ARGV[0]), aliases: true)
    by_name = doc.fetch("openai-compatibility").each_with_object({}) { |p, h| h[p.fetch("name")] = p }
    keys = by_name.fetch("surplus-bulk").fetch("api-key-entries").map { |e| e.fetch("api-key") }
    abort "expected [ACCT1_KEY, ACCT2_KEY], got #{keys.inspect}" unless keys == %w[ACCT1_KEY ACCT2_KEY]
  '\'' "$1/.cli-proxy-api/config.yaml" || exit 1

  printf "%s\n" "SURPLUS_BULK_API_KEYS=BULK_1,BULK_2,BULK_3" "SURPLUS_BULK_PRIMARY_API_KEYS=\"   \"" "SURPLUS_BULK_PRIMARY_API_KEY=\"   \"" "SURPLUS_BULK_PRIMARY_API_KEY_1=\"   \"" >"$1/dotfiles/.env"
  env -u SURPLUS_BULK_PRIMARY_MAX_KEYS -u SURPLUS_BULK_PRIMARY_API_KEYS -u SURPLUS_BULK_PRIMARY_API_KEY -u SURPLUS_BULK_API_KEYS -u SURPLUS_BULK_API_KEY -u SURPLUS_API_KEYS -u SURPLUS_API_KEY HOME="$1" bash "$1/start.sh" render || exit 1
  ruby -ryaml -e '\''
    doc = YAML.safe_load(File.read(ARGV[0]), aliases: true)
    by_name = doc.fetch("openai-compatibility").each_with_object({}) { |p, h| h[p.fetch("name")] = p }
    keys = by_name.fetch("surplus-bulk").fetch("api-key-entries").map { |e| e.fetch("api-key") }
    abort "expected whitespace-only primary override to fall back to [BULK_1, BULK_2, BULK_3], got #{keys.inspect}" unless keys == %w[BULK_1 BULK_2 BULK_3]
  '\'' "$1/.cli-proxy-api/config.yaml" || exit 1

  printf "%s\n" "SURPLUS_BULK_API_KEYS=BULK_1,BULK_2,BULK_3" "SURPLUS_BULK_PRIMARY_API_KEYS=\" , \"" "SURPLUS_BULK_PRIMARY_API_KEY_1=ACCT1_KEY" >"$1/dotfiles/.env"
  env -u SURPLUS_BULK_PRIMARY_MAX_KEYS -u SURPLUS_BULK_PRIMARY_API_KEYS -u SURPLUS_BULK_PRIMARY_API_KEY -u SURPLUS_BULK_API_KEYS -u SURPLUS_BULK_API_KEY -u SURPLUS_API_KEYS -u SURPLUS_API_KEY HOME="$1" bash "$1/start.sh" render || exit 1
  ruby -ryaml -e '\''
    doc = YAML.safe_load(File.read(ARGV[0]), aliases: true)
    by_name = doc.fetch("openai-compatibility").each_with_object({}) { |p, h| h[p.fetch("name")] = p }
    keys = by_name.fetch("surplus-bulk").fetch("api-key-entries").map { |e| e.fetch("api-key") }
    abort "expected [ACCT1_KEY], got #{keys.inspect}" unless keys == %w[ACCT1_KEY]
  '\'' "$1/.cli-proxy-api/config.yaml" || exit 1

  printf "%s\n" "SURPLUS_BULK_API_KEYS=\" , , \"" "SURPLUS_API_KEYS=SHARED_1,SHARED_2" >"$1/dotfiles/.env"
  env -u SURPLUS_BULK_PRIMARY_MAX_KEYS -u SURPLUS_BULK_PRIMARY_API_KEYS -u SURPLUS_BULK_PRIMARY_API_KEY -u SURPLUS_BULK_API_KEYS -u SURPLUS_BULK_API_KEY -u SURPLUS_API_KEYS -u SURPLUS_API_KEY HOME="$1" bash "$1/start.sh" render || exit 1
  ruby -ryaml -e '\''
    doc = YAML.safe_load(File.read(ARGV[0]), aliases: true)
    by_name = doc.fetch("openai-compatibility").each_with_object({}) { |p, h| h[p.fetch("name")] = p }
    keys = by_name.fetch("surplus-bulk").fetch("api-key-entries").map { |e| e.fetch("api-key") }
    abort "expected comma-only SURPLUS_BULK_API_KEYS to fall back to [SHARED_1, SHARED_2], got #{keys.inspect}" unless keys == %w[SHARED_1 SHARED_2]
  '\'' "$1/.cli-proxy-api/config.yaml" || exit 1

  printf "%s\n" "SURPLUS_BULK_API_KEYS=\" , \"" "SURPLUS_API_KEY_1=SHARED_SUFFIX_1" >"$1/dotfiles/.env"
  env -u SURPLUS_BULK_PRIMARY_MAX_KEYS -u SURPLUS_BULK_PRIMARY_API_KEYS -u SURPLUS_BULK_PRIMARY_API_KEY -u SURPLUS_BULK_API_KEYS -u SURPLUS_BULK_API_KEY -u SURPLUS_API_KEYS -u SURPLUS_API_KEY HOME="$1" bash "$1/start.sh" render || exit 1
  ruby -ryaml -e '\''
    doc = YAML.safe_load(File.read(ARGV[0]), aliases: true)
    by_name = doc.fetch("openai-compatibility").each_with_object({}) { |p, h| h[p.fetch("name")] = p }
    keys = by_name.fetch("surplus-bulk").fetch("api-key-entries").map { |e| e.fetch("api-key") }
    abort "expected comma-only SURPLUS_BULK_API_KEYS to fall back to [SHARED_SUFFIX_1], got #{keys.inspect}" unless keys == %w[SHARED_SUFFIX_1]
  '\'' "$1/.cli-proxy-api/config.yaml" || exit 1

  for bad_max in 0 01 +1 abc " 2 " 1000 99999999999999999999; do
    printf "SURPLUS_BULK_PRIMARY_MAX_KEYS=\"%s\"\n" "${bad_max}" >"$1/dotfiles/.env"
    err_out=$(env -u SURPLUS_BULK_PRIMARY_MAX_KEYS -u SURPLUS_BULK_PRIMARY_API_KEYS -u SURPLUS_BULK_PRIMARY_API_KEY -u SURPLUS_BULK_API_KEYS -u SURPLUS_BULK_API_KEY -u SURPLUS_API_KEYS -u SURPLUS_API_KEY HOME="$1" bash "$1/start.sh" render 2>&1) && {
      echo "expected invalid SURPLUS_BULK_PRIMARY_MAX_KEYS=${bad_max} to fail" >&2
      exit 1
    }
    grep -Fq "SURPLUS_BULK_PRIMARY_MAX_KEYS must be a positive integer between 1 and 999" <<<"$err_out" || {
      echo "expected validation error for ${bad_max}, got: ${err_out}" >&2
      exit 1
    }
  done
' _ "$TEMP_HOME"
The status should be success
End

It 'renders a free-only alias with a zero-price guard and no generic router'
When call check_priority_free_render
The output should include 'free-only alias and zero-price boundary verified'
The status should be success
End

It 'renders the NVIDIA pool from NVIDIA_API_KEYS, NVIDIA_API_KEY, and BOT_ACCOUNT_*_NVIDIA_API_KEY without retired DeepSeek or EOL gemma-4-31b-it routes'
cp "$PWD/config/cliproxyapi/config.template.yaml" "$TEMP_HOME/.cli-proxy-api/config.template.yaml"
printf '%s\n' \
  'NVIDIA_API_KEYS="first-key, second-key,first-key,,"' \
  'NVIDIA_API_KEY=singular-key' \
  'BOT_ACCOUNT_2_NVIDIA_API_KEY=bot-key-2' \
  'BOT_ACCOUNT_1_NVIDIA_API_KEY=bot-key-1' \
  'BOT_ACCOUNT_3_NVIDIA_API_KEY=""' \
  'BOT_ACCOUNT_4_NVIDIA_API_KEY=first-key' \
  'BOT_ACCOUNT_1_OTHER_KEY=ignored-other-key' >"$TEMP_HOME/dotfiles/.env"
When run bash -c 'HOME="$1" bash "$1/start.sh" render && sed -n '\''/name: "nvidia"/,/name: "opencode"/p'\'' "$1/.cli-proxy-api/config.yaml"' _ "$TEMP_HOME"
The output should include 'priority: 120'
The output should include 'prefix: "nvidia"'
The output should include 'base-url: "https://integrate.api.nvidia.com/v1"'
The output should not include 'name: "deepseek-ai/deepseek-v4.1-flash"'
The output should not include 'name: "google/gemma-4-31b-it"'
The output should include 'models: []'
The output should include '      - api-key: "first-key"
        proxy-url: "direct"
      - api-key: "second-key"
        proxy-url: "direct"
      - api-key: "singular-key"
        proxy-url: "direct"
      - api-key: "bot-key-1"
        proxy-url: "direct"
      - api-key: "bot-key-2"
        proxy-url: "direct"'
The output should not include 'ignored-other-key'
The output should not include '__NVIDIA_API_KEY_ENTRIES__'
The status should be success
End

check_surplus_errors() {
  ruby -ryaml - <<'RUBY'
trusted_bulk_tiers = %w[
  surplus-bulk
  surplus-bulk-cooled
  surplus-bulk-min98
  surplus-bulk-min97
  surplus-bulk-min96
  surplus-bulk-fallback
]
bulk_dry_503_matches = %w[
  minimum_discount_supply_cooldown
  no_healthy_sellers
  no_healthy_trusted_sellers
  minimum_discount_not_met
]
supply_cooldown_503_matches = {
  "surplus-bulk" => bulk_dry_503_matches,
  "surplus-bulk-cooled" => bulk_dry_503_matches,
  "surplus-bulk-min98" => bulk_dry_503_matches,
  "surplus-bulk-min97" => bulk_dry_503_matches,
  "surplus-bulk-min96" => bulk_dry_503_matches,
  "surplus-bulk-fallback" => bulk_dry_503_matches,
  "surplus-bulk-untrusted" => bulk_dry_503_matches,
  "surplus-bulk-untrusted-min98" => bulk_dry_503_matches,
  "surplus-bulk-untrusted-min97" => bulk_dry_503_matches,
  "surplus-bulk-untrusted-min96" => bulk_dry_503_matches,
  "surplus-deepseek-bulk-fallback" => bulk_dry_503_matches,
}
%w[config.tpl.yaml config.template.yaml].each do |file|
  config = YAML.safe_load(File.read("config/cliproxyapi/#{file}"), aliases: true)
  config.fetch("openai-compatibility").each do |provider|
    name = provider.fetch("name")
    next unless name.start_with?("surplus")
    rules = provider.fetch("request-scoped-errors")
    cool = "continue-and-cooldown"
    rate_limit_429_action = trusted_bulk_tiers.include?(name) ? "continue" : cool
    expected = [[400, "request_rejected", "continue"], [400, "Organization has been restricted", "continue"],
                [402, nil, cool], [403, "model_not_in_key_scope", cool],
                [404, "model_not_found", cool], [404, "does not exist", cool],
                [404, "unknown model", cool], [404, "Invalid model", cool],
                [410, nil, cool], [429, nil, rate_limit_429_action],
                [404, "minimum_discount_not_met", "continue"], [404, "no_healthy_sellers", "continue"],
                [404, "no_healthy_trusted_sellers", "continue"],
                [404, nil, "continue"],
                [502, nil, "continue"],
                [503, nil, "continue"], [504, nil, "continue"]]
    transient_404_matches = %w[minimum_discount_not_met no_healthy_sellers no_healthy_trusted_sellers]
    if rules.any? { |r| r["status"] == 404 && %w[continue-and-cooldown stop-and-cooldown].include?(r["action"]) && (transient_404_matches.any? { |m| Array(r["match"]).include?(m) } || (r["match"].nil? && Array(r["match-regexr"]).include?(".*"))) }
      abort "#{file} #{name}: transient 404 supply errors must use action continue (never cooldown, which triggers 12h lockout)"
    end
    if supply_cooldown_503_matches.key?(name)
      allowed_503_matches = supply_cooldown_503_matches.fetch(name)
      allowed_503_matches.each { |m| expected << [503, m, cool] }
      supply_503_idx = rules.index { |r| r["status"] == 503 && r["match"] == allowed_503_matches && r["action"] == cool }
      gen_503_idx = rules.index { |r| r["status"] == 503 && r["match"].nil? && Array(r["match-regexr"]).include?(".*") && r["action"] == "continue" }
      abort "#{file} #{name}: expected 503 #{allowed_503_matches.join("/")} cooldown ahead of generic 503 continue" unless supply_503_idx && gen_503_idx && supply_503_idx < gen_503_idx
      if rules.any? { |r| r["status"] == 503 && r["action"] == cool && r["match"] != allowed_503_matches }
        abort "#{file} #{name}: only 503 #{allowed_503_matches.join("/")} may cool down"
      end
    elsif rules.any? { |r| r["status"] == 503 && r["action"] == cool }
      abort "#{file} #{name}: 503 must never cool down provider auth"
    end
    perm_404_idx = rules.index { |r| r["status"] == 404 && r.fetch("match", []).include?("model_not_found") && r["action"] == cool }
    gen_404_idx = rules.index { |r| r["status"] == 404 && r["match"].nil? && Array(r["match-regexr"]).include?(".*") && r["action"] == "continue" }
    abort "#{file} #{name}: expected permanent 404 cooldown ahead of generic 404 continue" unless perm_404_idx && gen_404_idx && perm_404_idx < gen_404_idx
    if name.include?("bulk") && name.include?("fallback")
      ["context_length_exceeded", "maximum context length", "max_tokens is too large"].each do |message|
        expected << [400, message, "continue"]
      end
    end
    expected.each do |status, message, action|
      rule = rules.find do |r|
        r["status"] == status &&
          (message ? r.fetch("match", []).include?(message) : (r["match"].nil? && Array(r["match-regexr"]).include?(".*")))
      end
      abort "#{file} #{name} #{status} #{message}: expected #{action}" unless rule && rule["action"] == action
    end
  end
  degraded_400 = [
    "Model is unavailable",
    "DEGRADED function cannot be invoked",
    "DEGRADED function",
  ]
  daily_cap_429 = [
    "free-models-per-day-high-balance",
    "Too Many Requests",
  ]
  content_filter_403 = [
    "Request blocked by content filter",
    "exceeds maximum size for content filtering",
  ]
  denied_403 = %w[PERMISSION_DENIED ACCESS_DENIED]
  active_free_openrouter = %w[openrouter-free-3 openrouter-free-fallback]
  %w[openrouter-free openrouter-free-2 openrouter-free-3 openrouter-free-4 openrouter-free-fallback].each do |name|
    provider = config.fetch("openai-compatibility").find { |p| p.fetch("name") == name }
    abort "#{file}: missing provider #{name}" unless provider
    is_active_free = active_free_openrouter.include?(name)
    if is_active_free
      abort "#{file} #{name}: expected explicit disable-cooling: true" unless provider["disable-cooling"] == true
    else
      abort "#{file} #{name}: cooling must stay enabled (disable-cooling must not be true)" if provider["disable-cooling"] == true
    end
    rules = provider.fetch("request-scoped-errors")
    r400 = rules.select { |r| r["status"] == 400 }
    expected_400_action = name == "openrouter-free-fallback" ? "continue" : "continue-and-cooldown"
    expected_400_matches = name == "openrouter-free-fallback" ? (degraded_400 + ["requires a non-empty 'tools' array"]) : degraded_400
    has_degraded_400 = r400.any? do |r|
      expected_400_matches.all? { |m| Array(r["match"]).include?(m) } &&
        r["action"] == expected_400_action
    end
    abort "#{file} #{name}: expected 400 DEGRADED function #{expected_400_action} rule" unless has_degraded_400
    if name == "openrouter-free-fallback" && r400.any? { |r| %w[continue-and-cooldown stop-and-cooldown].include?(r["action"]) }
      abort "#{file} #{name}: 400 must not cool down openrouter-free-fallback"
    end
    if r400.any? { |r| Array(r["match-regexr"]).include?(".*") || Array(r["match"]).any? { |m| ["Provider returned error", "context_length_exceeded"].include?(m) } }
      abort "#{file} #{name}: status 400 must stay surgical and preserve client-side validation errors"
    end
    expected_transient_action = is_active_free ? "continue" : "continue-and-cooldown"
    cap_429_idx = rules.index do |r|
      r["status"] == 429 &&
        daily_cap_429.all? { |m| Array(r["match"]).include?(m) } &&
        r["action"] == expected_transient_action
    end
    catchall_429_idx = rules.index do |r|
      r["status"] == 429 &&
        Array(r["match-regexr"]).include?(".*") &&
        r["action"] == expected_transient_action
    end
    abort "#{file} #{name}: expected explicit 429 daily-cap #{expected_transient_action} ahead of catch-all 429 #{expected_transient_action}" unless cap_429_idx && catchall_429_idx && cap_429_idx < catchall_429_idx
    if is_active_free
      has_401 = rules.any? { |r| r["status"] == 401 && Array(r["match-regexr"]).include?(".*") && r["action"] == "continue-and-cooldown" }
      has_402 = rules.any? { |r| r["status"] == 402 && Array(r["match-regexr"]).include?(".*") && r["action"] == "continue-and-cooldown" }
      has_502 = rules.any? { |r| r["status"] == 502 && Array(r["match-regexr"]).include?(".*") && r["action"] == "continue" }
      has_503 = rules.any? { |r| r["status"] == 503 && Array(r["match-regexr"]).include?(".*") && r["action"] == "continue" }
      abort "#{file} #{name}: expected permanent 401/402 continue-and-cooldown and transient 502/503 continue" unless has_401 && has_402 && has_502 && has_503
    end
    r403 = rules.select { |r| r["status"] == 403 }
    abort "#{file} #{name}: expected matcher-backed 403 rules" if r403.empty?
    if r403.any? { |r| Array(r["match"]).empty? && Array(r["match-regexr"]).empty? }
      abort "#{file} #{name}: bare status 403 rule without match/match-regexr is silently dropped by CLIProxyAPI"
    end
    cf_idx = rules.index do |r|
      r["status"] == 403 &&
        content_filter_403.all? { |m| Array(r["match"]).include?(m) } &&
        r["action"] == "stop"
    end
    catchall_idx = rules.index do |r|
      r["status"] == 403 &&
        Array(r["match-regexr"]).include?(".*") &&
        r["action"] == "continue"
    end
    abort "#{file} #{name}: expected content-filter 403 stop ahead of catch-all 403 continue" unless cf_idx && catchall_idx && cf_idx < catchall_idx
    if name == "openrouter-free-fallback"
      abort "#{file} #{name}: expected priority 92, got #{provider["priority"]}" unless provider["priority"] == 92
      r404 = rules.select { |r| r["status"] == 404 }
      has_404 = r404.any? { |r| Array(r["match-regexr"]).include?(".*") && r["action"] == "continue" }
      abort "#{file} #{name}: expected 404 continue (no cooldown) rule" unless has_404
      if r404.any? { |r| %w[continue-and-cooldown stop-and-cooldown].include?(r["action"]) }
        abort "#{file} #{name}: 404 must not cool down openrouter-free-fallback"
      end
      has_500 = rules.any? { |r| r["status"] == 500 && Array(r["match-regexr"]).include?(".*") && r["action"] == "continue" }
      has_529 = rules.any? { |r| r["status"] == 529 && Array(r["match-regexr"]).include?(".*") && r["action"] == "continue" }
      abort "#{file} #{name}: expected transient 500/529 continue rules" unless has_500 && has_529
      denied_idx = rules.index do |r|
        r["status"] == 403 &&
          r["match"] == denied_403 &&
          r["action"] == "continue"
      end
      abort "#{file} #{name}: expected 403 PERMISSION_DENIED/ACCESS_DENIED continue (no cooldown) between content-filter stop and catch-all continue" unless denied_idx && cf_idx < denied_idx && denied_idx < catchall_idx
    end
    if r403.any? { |r| %w[continue-and-cooldown stop-and-cooldown].include?(r["action"]) }
      abort "#{file} #{name}: 403 must never cool down openrouter-free provider auth"
    end
  end
  nvidia_free_expected = {
    "nvidia-free-3" => { priority: 96, model: "poolside/laguna-xs-2.1" },
    "nvidia-free-4" => { priority: 95, model: "thinkingmachines/inkling-2-small", disabled: true },
    "nvidia-free-2" => { priority: 94, model: "nvidia/nemotron-3-nano-omni-30b-a3b-reasoning" },
    "nvidia-free-5" => { priority: 93, model: "thinkingmachines/inkling-2-mini" },
    "nvidia-free" => { priority: 91, model: "qwen/qwen4-35b-a3b" },
  }
  nvidia_filter_params = %w[provider prompt_cache_key reasoning include_reasoning route transforms usage]
  safety_422 = ["input rejected by content safety screening", "content safety screening"]
  payload_filters = config.fetch("payload").fetch("filter")
  nvidia_free_expected.each do |name, spec|
    provider = config.fetch("openai-compatibility").find { |p| p.fetch("name") == name }
    abort "#{file}: missing provider #{name}" unless provider
    abort "#{file} #{name}: expected disabled: #{spec.fetch(:disabled, false)}" unless (provider["disabled"] == true) == spec.fetch(:disabled, false)
    abort "#{file} #{name}: expected priority #{spec[:priority]}, got #{provider["priority"]}" unless provider["priority"] == spec[:priority]
    abort "#{file} #{name}: expected direct NVIDIA NIM base-url" unless provider["base-url"] == "https://integrate.api.nvidia.com/v1"
    abort "#{file} #{name}: expected support-prompt-cache-key: false" unless provider["support-prompt-cache-key"] == false
    abort "#{file} #{name}: expected disable-cooling: true" unless provider["disable-cooling"] == true
    abort "#{file} #{name}: expected request-retry: 0" unless provider["request-retry"] == 0
    abort "#{file} #{name}: expected __NVIDIA_API_KEY_ENTRIES__" unless provider["api-key-entries"] == "__NVIDIA_API_KEY_ENTRIES__"
    models = provider.fetch("models")
    expected_models = [{ "name" => spec[:model], "alias" => "free" }]
    abort "#{file} #{name}: expected #{expected_models.inspect}, got #{models.inspect}" unless models == expected_models
    rules = provider.fetch("request-scoped-errors")
    has_degraded_400 = rules.any? { |r| r["status"] == 400 && degraded_400.all? { |m| Array(r["match"]).include?(m) } && r["action"] == "continue-and-cooldown" }
    abort "#{file} #{name}: expected 400 DEGRADED function continue-and-cooldown rule" unless has_degraded_400
    has_safety_422 = rules.any? { |r| r["status"] == 422 && safety_422.all? { |m| Array(r["match"]).include?(m) } && r["action"] == "continue" }
    abort "#{file} #{name}: expected 422 content-safety-screening continue (no cooldown) rule" unless has_safety_422
    has_401 = rules.any? { |r| r["status"] == 401 && Array(r["match-regexr"]).include?(".*") && r["action"] == "continue-and-cooldown" }
    has_402 = rules.any? { |r| r["status"] == 402 && Array(r["match-regexr"]).include?(".*") && r["action"] == "continue-and-cooldown" }
    has_429 = rules.any? { |r| r["status"] == 429 && Array(r["match-regexr"]).include?(".*") && r["action"] == "continue" }
    has_500 = rules.any? { |r| r["status"] == 500 && Array(r["match-regexr"]).include?(".*") && r["action"] == "continue" }
    has_502 = rules.any? { |r| r["status"] == 502 && Array(r["match-regexr"]).include?(".*") && r["action"] == "continue" }
    has_503 = rules.any? { |r| r["status"] == 503 && Array(r["match-regexr"]).include?(".*") && r["action"] == "continue" }
    has_504 = rules.any? { |r| r["status"] == 504 && Array(r["match-regexr"]).include?(".*") && r["action"] == "continue" }
    has_529 = rules.any? { |r| r["status"] == 529 && Array(r["match-regexr"]).include?(".*") && r["action"] == "continue" }
    abort "#{file} #{name}: expected permanent 401/402 continue-and-cooldown and transient 429/500/502/503/504/529 continue" unless has_401 && has_402 && has_429 && has_500 && has_502 && has_503 && has_504 && has_529
    has_filter = payload_filters.any? do |f|
      Array(f["models"]).any? { |m| m["name"] == spec[:model] && m["protocol"] == "openai" } &&
        nvidia_filter_params.all? { |p| Array(f["params"]).include?(p) }
    end
    abort "#{file} #{name}: expected payload.filter stripping #{nvidia_filter_params.join(", ")} for #{spec[:model]}" unless has_filter
  end
  %w[openrouter openrouter-presets].each do |name|
    provider = config.fetch("openai-compatibility").find { |p| p.fetch("name") == name }
    abort "#{file}: missing provider #{name}" unless provider
    rules = provider.fetch("request-scoped-errors")
    r403 = rules.select { |r| r["status"] == 403 }
    if r403.any? { |r| Array(r["match"]).empty? && Array(r["match-regexr"]).empty? }
      abort "#{file} #{name}: bare status 403 rule without match/match-regexr is silently dropped by CLIProxyAPI"
    end
    cf_idx = rules.index do |r|
      r["status"] == 403 &&
        content_filter_403.all? { |m| Array(r["match"]).include?(m) } &&
        r["action"] == "stop"
    end
    catchall_idx = rules.index do |r|
      r["status"] == 403 &&
        Array(r["match-regexr"]).include?(".*") &&
        r["action"] == "continue-and-cooldown"
    end
    abort "#{file} #{name}: expected content-filter 403 stop ahead of catch-all 403 cooldown" unless cf_idx && catchall_idx && cf_idx < catchall_idx
    r402 = rules.find { |r| r["status"] == 402 && r["match"].nil? && Array(r["match-regexr"]).include?(".*") }
    abort "#{file} #{name}: expected matcher-backed 402 continue-and-cooldown" unless r402 && r402["action"] == "continue-and-cooldown"
    spend_idx = rules.index do |r|
      r["status"] == 502 &&
        %w[enforced\ spend\ limit spend\ limit "code":402].all? { |m| r.fetch("match", []).include?(m) } &&
        r["action"] == "continue-and-cooldown"
    end
    gen_502_idx = rules.index { |r| r["status"] == 502 && r["match"].nil? && Array(r["match-regexr"]).include?(".*") && r["action"] == "continue-and-cooldown" }
    abort "#{file} #{name}: expected spend-limit 502 cooldown ahead of generic 502" unless spend_idx && gen_502_idx && spend_idx < gen_502_idx
  end
end
RUBY
}

check_no_matcherless_request_scoped_errors_and_free_spillover() {
  ruby -ryaml - <<'RUBY'
%w[config.tpl.yaml config.template.yaml].each do |file|
  config = YAML.safe_load(File.read("config/cliproxyapi/#{file}"), aliases: true)
  providers = config.fetch("openai-compatibility")
  by_name = providers.each_with_object({}) { |p, h| h[p.fetch("name")] = p }

  # Zero bare/matcherless request-scoped-errors rules anywhere in the config
  # (CLIProxyAPI sanitizeRequestScopedErrorRules silently drops rules lacking both match and match-regexr).
  total_rules = 0
  walk = ->(node, path) do
    case node
    when Hash
      if node.key?("request-scoped-errors")
        label = node["name"] ? "#{path} (#{node["name"]})" : path
        Array(node["request-scoped-errors"]).each_with_index do |rule, idx|
          total_rules += 1
          matches = Array(rule["match"]).map(&:to_s).reject(&:empty?)
          regexes = Array(rule["match-regexr"]).map(&:to_s).reject(&:empty?)
          if matches.empty? && regexes.empty?
            abort "#{file} #{label} request-scoped-errors[#{idx}] (status #{rule["status"]}): bare rule lacking both match and match-regexr"
          end
        end
      end
      node.each { |k, v| walk.call(v, "#{path}.#{k}") }
    when Array
      node.each_with_index { |v, i| walk.call(v, "#{path}[#{i}]") }
    end
  end
  walk.call(config, "$")
  abort "#{file}: expected request-scoped-errors rules to be validated" if total_rules == 0

  # Verify all 4 active surplus-bulk* tiers have matcher-backed 503/502/504 continue and 429 continue-and-cooldown rules.
  %w[surplus-bulk surplus-bulk-cooled surplus-bulk-min98 surplus-bulk-min97].each do |name|
    rules = by_name.fetch(name).fetch("request-scoped-errors")
    [502, 503, 504].each do |status|
      ok = rules.any? { |r| r["status"] == status && Array(r["match-regexr"]).include?(".*") && r["action"] == "continue" }
      abort "#{file} #{name}: expected matcher-backed #{status} continue rule" unless ok
    end
    ok_429 = rules.any? { |r| r["status"] == 429 && Array(r["match-regexr"]).include?(".*") && %w[continue continue-and-cooldown].include?(r["action"]) }
    abort "#{file} #{name}: expected matcher-backed 429 continue/continue-and-cooldown rule" unless ok_429
  end

  # Verify openrouter-free-fallback stays scoped strictly to `free` (no Surplus bulk spillover) below Surplus primary/step-down and the 4 primary NIM pools, and strictly above tail nvidia-free.
  fb = by_name.fetch("openrouter-free-fallback")
  abort "#{file}: openrouter-free-fallback must stay enabled" if fb["disabled"] == true
  fb_prio = fb.fetch("priority")
  %w[surplus-bulk surplus-bulk-cooled surplus-bulk-min98 surplus-bulk-min97 nvidia-free-3 nvidia-free-4 nvidia-free-2 nvidia-free-5].each do |higher|
    higher_prio = by_name.fetch(higher).fetch("priority")
    abort "#{file}: openrouter-free-fallback priority #{fb_prio} must be strictly below #{higher} (#{higher_prio})" unless fb_prio < higher_prio
  end
  tail_nim_prio = by_name.fetch("nvidia-free").fetch("priority")
  abort "#{file}: openrouter-free-fallback priority #{fb_prio} must be strictly above nvidia-free (#{tail_nim_prio})" unless fb_prio > tail_nim_prio
  models = fb.fetch("models")
  expected_models = [{ "name" => "openrouter/free", "alias" => "free" }]
  unless models == expected_models
    abort "#{file}: openrouter-free-fallback must stay scoped strictly to free (no Surplus bulk spillover), got #{models.inspect}"
  end
end
RUBY
}

It 'enforces matcher-backed request-scoped-errors across all providers and isolates openrouter-free-fallback to free only'
When call check_no_matcherless_request_scoped_errors_and_free_spillover
The status should be success
The output should be blank
End

It 'matches Surplus error codes and actions within the same retry rule'
When call check_surplus_errors
The status should be success
End

It 'avoids generic 502/503/504 blackouts and 12h 404 lockouts while cooling 503 supply-cooldown Surplus tiers and OpenRouter spend limits'
When run bash -c 'for file in config/cliproxyapi/config.tpl.yaml config/cliproxyapi/config.template.yaml; do
  for provider in surplus; do
    section=$(sed -n "/name: \"$provider\"/,/^  - name:/p" "$PWD/$file")
    grep -Fq "disable-cooling: false" <<<"$section" || { echo "missing disable-cooling: false in $file $provider"; exit 1; }
    grep -Fq "request-retry: 1" <<<"$section" || { echo "missing request-retry: 1 in $file $provider"; exit 1; }
    printf "%s\n" "$section" | grep -A2 "status: 402" | grep -Fq "action: \"continue-and-cooldown\"" || { echo "missing 402 rule in $file $provider"; exit 1; }
    printf "%s\n" "$section" | grep -A3 "status: 403" | grep -Fq "model_not_in_key_scope" || { echo "missing 403 scope match in $file $provider"; exit 1; }
    printf "%s\n" "$section" | grep -A3 "status: 403" | grep -Fq "action: \"continue-and-cooldown\"" || { echo "missing 403 rule in $file $provider"; exit 1; }
    printf "%s\n" "$section" | grep -A2 "status: 410" | grep -Fq "action: \"continue-and-cooldown\"" || { echo "missing 410 rule in $file $provider"; exit 1; }
    printf "%s\n" "$section" | grep -A2 "status: 429" | grep -Fq "action: \"continue-and-cooldown\"" || { echo "missing 429 rule in $file $provider"; exit 1; }
    printf "%s\n" "$section" | grep -A2 "status: 500" | grep -Fq "action: \"continue\"" || { echo "missing generic 500 continue in $file $provider"; exit 1; }
    printf "%s\n" "$section" | grep -A2 "status: 502" | grep -Fq "action: \"continue\"" || { echo "missing 502 continue in $file $provider"; exit 1; }
    printf "%s\n" "$section" | grep -A2 "status: 503" | grep -Fq "action: \"continue\"" || { echo "missing generic 503 continue in $file $provider"; exit 1; }
    if printf "%s\n" "$section" | grep -A4 "status: 503" | grep -Fq "continue-and-cooldown"; then echo "unexpected 503 cooldown in $file $provider"; exit 1; fi
    printf "%s\n" "$section" | grep -A2 "status: 504" | grep -Fq "action: \"continue\"" || { echo "missing 504 continue in $file $provider"; exit 1; }
  done
  for provider in surplus-bulk surplus-bulk-cooled surplus-bulk-min98 surplus-bulk-min97 surplus-bulk-fallback surplus-deepseek-bulk-fallback; do
    section=$(sed -n "/name: \"$provider\"/,/^  - name:/p" "$PWD/$file")
    grep -Fq "disable-cooling: false" <<<"$section" || { echo "missing disable-cooling: false in $file $provider"; exit 1; }
    grep -Fq "request-retry: 0" <<<"$section" || { echo "missing request-retry: 0 in $file $provider"; exit 1; }
    printf "%s\n" "$section" | grep -A2 "status: 402" | grep -Fq "action: \"continue-and-cooldown\"" || { echo "missing 402 rule in $file $provider"; exit 1; }
    printf "%s\n" "$section" | grep -A3 "status: 403" | grep -Fq "model_not_in_key_scope" || { echo "missing 403 scope match in $file $provider"; exit 1; }
    printf "%s\n" "$section" | grep -A3 "status: 403" | grep -Fq "action: \"continue-and-cooldown\"" || { echo "missing 403 rule in $file $provider"; exit 1; }
    printf "%s\n" "$section" | grep -A2 "status: 410" | grep -Fq "action: \"continue-and-cooldown\"" || { echo "missing 410 rule in $file $provider"; exit 1; }
    case "$provider" in
      surplus-deepseek-bulk-fallback)
        printf "%s\n" "$section" | grep -A2 "status: 429" | grep -Fq "action: \"continue-and-cooldown\"" || { echo "missing 429 rule in $file $provider"; exit 1; }
        ;;
      *)
        printf "%s\n" "$section" | grep -A2 "status: 429" | grep -Fq "action: \"continue\"" || { echo "missing 429 continue in $file $provider"; exit 1; }
        ;;
    esac
    printf "%s\n" "$section" | grep -A2 "status: 500" | grep -Fq "action: \"continue\"" || { echo "missing generic 500 continue in $file $provider"; exit 1; }
    printf "%s\n" "$section" | grep -A2 "status: 502" | grep -Fq "action: \"continue\"" || { echo "missing 502 continue in $file $provider"; exit 1; }
    printf "%s\n" "$section" | grep -A2 "status: 503" | grep -Fq "action: \"continue\"" || { echo "missing generic 503 continue in $file $provider"; exit 1; }
    printf "%s\n" "$section" | grep -A7 "status: 503" | grep -Fq "minimum_discount_supply_cooldown" || { echo "missing 503 supply cooldown match in $file $provider"; exit 1; }
    printf "%s\n" "$section" | grep -A7 "status: 503" | grep -Fq "action: \"continue-and-cooldown\"" || { echo "missing 503 supply cooldown action in $file $provider"; exit 1; }
    printf "%s\n" "$section" | grep -A2 "status: 504" | grep -Fq "action: \"continue\"" || { echo "missing 504 continue in $file $provider"; exit 1; }
  done
  for provider in surplus-deepseek; do
    section=$(sed -n "/name: \"$provider\"/,/^  - name:/p" "$PWD/$file")
    grep -Fq "disable-cooling: false" <<<"$section" || { echo "missing disable-cooling: false in $file $provider"; exit 1; }
    grep -Fq "request-retry: 0" <<<"$section" || { echo "missing request-retry: 0 in $file $provider"; exit 1; }
    printf "%s\n" "$section" | grep -A2 "status: 500" | grep -Fq "action: \"continue\"" || { echo "missing generic 500 continue in $file $provider"; exit 1; }
  done
  presets=$(sed -n "/name: \"openrouter-presets\"/,/^  - name:/p" "$PWD/$file")
  grep -Fq "disabled: true" <<<"$presets" || { echo "missing disabled: true in $file openrouter-presets"; exit 1; }
  or_free=$(sed -n "/name: \"openrouter-free\"/,/^  - name:/p" "$PWD/$file")
  grep -Fq "disabled: true" <<<"$or_free" || { echo "missing disabled: true in $file openrouter-free"; exit 1; }
  or_free2=$(sed -n "/name: \"openrouter-free-2\"/,/^  - name:/p" "$PWD/$file")
  grep -Fq "disabled: true" <<<"$or_free2" || { echo "missing disabled: true in $file openrouter-free-2"; exit 1; }
  or_free4=$(sed -n "/name: \"openrouter-free-4\"/,/^  - name:/p" "$PWD/$file")
  grep -Fq "disabled: true" <<<"$or_free4" || { echo "missing disabled: true in $file openrouter-free-4"; exit 1; }
  ds=$(sed -n "/name: \"surplus-deepseek\"/,/^  - name:/p" "$PWD/$file")
  grep -Fq "disabled: true" <<<"$ds" || { echo "missing disabled: true in $file surplus-deepseek"; exit 1; }
  bulk_min98=$(sed -n "/name: \"surplus-bulk-min98\"/,/^  - name:/p" "$PWD/$file")
  ! grep -Fq "disabled: true" <<<"$bulk_min98" || { echo "unexpected disabled: true in $file surplus-bulk-min98"; exit 1; }
  bulk_min97=$(sed -n "/name: \"surplus-bulk-min97\"/,/^  - name:/p" "$PWD/$file")
  ! grep -Fq "disabled: true" <<<"$bulk_min97" || { echo "unexpected disabled: true in $file surplus-bulk-min97"; exit 1; }
  bulk_fb=$(sed -n "/name: \"surplus-bulk-fallback\"/,/^  - name:/p" "$PWD/$file")
  grep -Fq "disabled: true" <<<"$bulk_fb" || { echo "missing disabled: true in $file surplus-bulk-fallback"; exit 1; }
  grep -Fq "request-retry: 0" <<<"$presets" || { echo "missing request-retry: 0 in $file openrouter-presets"; exit 1; }
  printf "%s\n" "$presets" | grep -A2 "status: 401" | grep -Fq "action: \"continue-and-cooldown\"" || { echo "missing 401 cooldown in $file openrouter-presets"; exit 1; }
  or_free_fb=$(sed -n "/name: \"openrouter-free-fallback\"/,/^  - name:/p" "$PWD/$file")
  printf "%s\n" "$or_free_fb" | grep -A6 "status: 400" | grep -Fq "action: \"continue\"" || { echo "missing 400 continue in $file openrouter-free-fallback"; exit 1; }
  ! printf "%s\n" "$or_free_fb" | grep -A6 "status: 400" | grep -Fq "continue-and-cooldown" || { echo "unexpected 400 cooldown in $file openrouter-free-fallback"; exit 1; }
  printf "%s\n" "$or_free_fb" | grep -A2 "status: 403" | grep -Fq "match-regexr: [\".*\"]" || { echo "missing 403 catch-all matcher in $file openrouter-free-fallback"; exit 1; }
  printf "%s\n" "$or_free_fb" | grep -A2 "status: 403" | grep -Fq "action: \"continue\"" || { echo "missing 403 continue in $file openrouter-free-fallback"; exit 1; }
  printf "%s\n" "$or_free_fb" | grep -A2 "status: 404" | grep -Fq "action: \"continue\"" || { echo "missing 404 continue in $file openrouter-free-fallback"; exit 1; }
  ! printf "%s\n" "$or_free_fb" | grep -A2 "status: 404" | grep -Fq "continue-and-cooldown" || { echo "unexpected 404 cooldown in $file openrouter-free-fallback"; exit 1; }
  printf "%s\n" "$or_free_fb" | grep -A2 "status: 500" | grep -Fq "action: \"continue\"" || { echo "missing 500 continue in $file openrouter-free-fallback"; exit 1; }
  printf "%s\n" "$or_free_fb" | grep -A2 "status: 529" | grep -Fq "action: \"continue\"" || { echo "missing 529 continue in $file openrouter-free-fallback"; exit 1; }
  for provider in openrouter-free openrouter-free-2 openrouter-free-3 openrouter-free-4 openrouter-free-fallback; do
    section=$(sed -n "/name: \"$provider\"/,/^  - name:/p" "$PWD/$file")
    printf "%s\n" "$section" | grep -A4 "status: 403" | grep -Fq "exceeds maximum size for content filtering" || { echo "missing 403 max-size match in $file $provider"; exit 1; }
    printf "%s\n" "$section" | grep -A2 "status: 403" | grep -Fq "match-regexr: [\".*\"]" || { echo "missing 403 catch-all matcher in $file $provider"; exit 1; }
    printf "%s\n" "$section" | grep -A2 "status: 403" | grep -Fq "action: \"continue\"" || { echo "missing 403 continue in $file $provider"; exit 1; }
  done
  for provider in openrouter-presets openrouter; do
    section=$(sed -n "/name: \"$provider\"/,/^  - name:/p" "$PWD/$file")
    printf "%s\n" "$section" | grep -A4 "status: 403" | grep -Fq "exceeds maximum size for content filtering" || { echo "missing 403 max-size match in $file $provider"; exit 1; }
    printf "%s\n" "$section" | grep -A2 "status: 403" | grep -Fq "match-regexr: [\".*\"]" || { echo "missing 403 catch-all matcher in $file $provider"; exit 1; }
    printf "%s\n" "$section" | grep -A2 "status: 403" | grep -Fq "action: \"continue-and-cooldown\"" || { echo "missing 403 cooldown in $file $provider"; exit 1; }
  done
  for provider in openrouter-presets openrouter-free openrouter-free-2 openrouter-free-3 openrouter-free-4 openrouter openrouter-free-fallback; do
    section=$(sed -n "/name: \"$provider\"/,/^  - name:/p" "$PWD/$file")
    printf "%s\n" "$section" | grep -A2 "status: 410" | grep -Fq "action: \"continue-and-cooldown\"" || { echo "missing 410 cooldown in $file $provider"; exit 1; }
    case "$provider" in
      openrouter-free-3|openrouter-free-fallback)
        printf "%s\n" "$section" | grep -A2 "status: 429" | grep -Fq "action: \"continue\"" || { echo "missing 429 continue in $file $provider"; exit 1; }
        printf "%s\n" "$section" | grep -A2 "status: 502" | grep -Fq "action: \"continue\"" || { echo "missing 502 continue in $file $provider"; exit 1; }
        ;;
      *)
        printf "%s\n" "$section" | grep -A2 "status: 429" | grep -Fq "action: \"continue-and-cooldown\"" || { echo "missing 429 cooldown in $file $provider"; exit 1; }
        printf "%s\n" "$section" | grep -A2 "status: 502" | grep -Fq "action: \"continue-and-cooldown\"" || { echo "missing 502 cooldown in $file $provider"; exit 1; }
        ;;
    esac
    printf "%s\n" "$section" | grep -A2 "status: 503" | grep -Fq "action: \"continue\"" || { echo "missing 503 continue in $file $provider"; exit 1; }
    printf "%s\n" "$section" | grep -A2 "status: 504" | grep -Fq "action: \"continue\"" || { echo "missing 504 continue in $file $provider"; exit 1; }
  done
done'
The status should be success
End

It 'fails over dead 401 tiers on verboo and commandcode and prefers IPv4 in cliproxyapi container'
When run bash -c 'for file in config/cliproxyapi/config.tpl.yaml config/cliproxyapi/config.template.yaml; do
  for provider in verboo commandcode; do
    section=$(sed -n "/name: \"$provider\"/,/^  - name:/p" "$PWD/$file")
    printf "%s\n" "$section" | grep -A2 "status: 401" | grep -Fq "action: \"continue-and-cooldown\"" || exit 1
  done
done
grep -Fq "GODEBUG=netdns=cgo" "$PWD/home-manager/services/cliproxyapi/scripts/start.sh"
grep -Fq "precedence ::ffff:0:0/96  100" "$PWD/home-manager/services/cliproxyapi/scripts/start.sh"'
The status should be success
End

It 'keeps unfloored Surplus isolated to uncensored DeepSeek without executor spillover and fails over dead 401/402/403 tiers'
When run bash -c 'for file in config/cliproxyapi/config.tpl.yaml config/cliproxyapi/config.template.yaml; do
  surplus=$(sed -n "/name: \"surplus\"/,/^  - name:/p" "$PWD/$file")
  ! grep -Fq "alias: \"deepseek-v4.1-flash\"" <<<"$surplus" || exit 1
  ! grep -Fq "alias: \"gpt-6-luna\"" <<<"$surplus" || exit 1
  ! grep -Fq "alias: \"openai-gpt-oss-120b\"" <<<"$surplus" || exit 1
  if printf "%s\n" "$surplus" | grep -A1 -E "name: \"(__DEEPSEEK_FLASH_UNCENSORED__|__DEEPSEEK_FLASH_UNCENSORED_SURPLUS__|deepseek-v4\\.1-flash-uncensored|deepseek-v4-1-flash-1017-uncensored)\"" | grep -Eq "alias: \"(__DEEPSEEK_FLASH__|deepseek-v4\\.1-flash-1017|deepseek-v4\\.1-flash|deepseek-v4-flash)\""; then exit 1; fi
  ollama=$(sed -n "/name: \"ollama-cloud\"/,/^  - name:/p" "$PWD/$file")
  printf "%s\n" "$ollama" | grep -A2 "status: 402" | grep -Fq "action: \"continue-and-cooldown\"" || exit 1
  aliyun=$(sed -n "/name: \"aliyun\"/,/^  - name:/p" "$PWD/$file")
  printf "%s\n" "$aliyun" | grep -A2 "status: 403" | grep -Fq "action: \"continue-and-cooldown\"" || exit 1
  opencode=$(sed -n "/name: \"opencode\"/,/^  - name:/p" "$PWD/$file")
  grep -Fq "disabled: true" <<<"$opencode" || exit 1
  printf "%s\n" "$opencode" | grep -A2 "status: 401" | grep -Fq "action: \"continue-and-cooldown\"" || exit 1
  ! grep -Fq "api_key_expired" <<<"$opencode" || exit 1
done'
The status should be success
End

It 'removes EOL NVIDIA google/gemma-4-31b-it and non-Boundless glm-5.3-flash routes'
When run bash -c '! grep -Fq "google/gemma-4-31b-it" "$PWD/config/cliproxyapi/config.tpl.yaml" && ! grep -Fq "google/gemma-4-31b-it" "$PWD/config/cliproxyapi/config.template.yaml" && ruby -ryaml -e "ARGV.each { |f| YAML.safe_load(File.read(f), aliases: true).fetch(\"openai-compatibility\").each { |p| next if p[\"name\"] == \"boundless\"; p.fetch(\"models\", []).each { |m| next if (%w[surplus-bulk surplus-bulk-min98].include?(p[\"name\"]) && m[\"name\"] == \"glm-5.3-flash\") || (p[\"name\"].start_with?(\"surplus-bulk-untrusted\") && m[\"alias\"] == \"untrusted/glm-5.3-flash\"); abort \"EOL glm-5.3-flash in #{f}:#{p[\"name\"]}\" if m[\"name\"].to_s.include?(\"glm-5.3-flash\") || m[\"alias\"].to_s.include?(\"glm-5.3-flash\") } } }" "$PWD/config/cliproxyapi/config.tpl.yaml" "$PWD/config/cliproxyapi/config.template.yaml"'
The status should be success
End

check_surplus_markets_and_stepdown() {
  ruby -ryaml - <<'RUBY'
min99_core = %w[
  nvidia-nemotron-3-super-120b
  qwen3-235b-a22b-2507 qwen3-next-80b-a3b-instruct
  openai-gpt-oss-20b openai-gpt-oss-120b openai-gpt-oss-safeguard-20b
  gemma-4-31b gemma-4-31b-it gemma-4-26b-a4b-it gemma-4-e2b
  mistral-5-nano mistral-5-flash hy4-flash nvidia-nemotron-3-5-lightning-30b-a3b
]
min98_core = %w[openai-gpt-oss-120b gemma-4-e2b mistral-5-nano openai-gpt-oss-20b hy4-flash nvidia-nemotron-3-5-lightning-30b-a3b gemma-3-4b-it nvidia-nemotron-nano-9b-v2 nvidia-nemotron-3-nano-30b-a3b glm-4.7-flash]
min97_core = %w[gemma-4-e2b mistral-5-nano openai-gpt-oss-20b]
removed_over_cap = %w[]
doc = YAML.safe_load(File.read("config/cliproxyapi/config.template.yaml"), aliases: true)
by_name = doc.fetch("openai-compatibility").each_with_object({}) { |p, h| h[p.fetch("name")] = p }
min99_liquid_models = by_name.fetch("surplus-bulk").fetch("models")
min99_cooled_models = by_name.fetch("surplus-bulk-cooled").fetch("models")
min99_models = min99_liquid_models + min99_cooled_models
min99_core.each do |id|
  abort "missing exact #{id} in surplus-bulk/surplus-bulk-cooled" unless min99_models.any? { |m| m["name"] == id && m["alias"] == id }
end
%w[qwen3-coder-next qwen3-next-80b-a3b-instruct nvidia-nemotron-3-super-120b nvidia-nemotron-3-nano-30b-a3b glm-4.7-flash gemma-4-31b-it].each do |id|
  abort "dry/demoted /min99 model #{id} must live in surplus-bulk-cooled" unless min99_cooled_models.any? { |m| m["name"] == id && m["alias"] == id }
  abort "dry/demoted /min99 model #{id} must not stay uncooled in surplus-bulk" if min99_liquid_models.any? { |m| m["name"] == id || m["alias"] == id }
end
%w[openai-gpt-oss-120b qwen3-235b-a22b-2507 openai-gpt-oss-20b openai-gpt-oss-safeguard-20b gemma-4-26b-a4b-it gemma-4-31b gemma-4-e2b mistral-5-nano mistral-5-flash hy4-flash nvidia-nemotron-3-5-lightning-30b-a3b].each do |id|
  abort "liquid /min99 model #{id} must stay uncooled in surplus-bulk" unless min99_liquid_models.any? { |m| m["name"] == id && m["alias"] == id }
  abort "liquid /min99 model #{id} must not be cooled in surplus-bulk-cooled" if min99_cooled_models.any? { |m| m["name"] == id || m["alias"] == id }
end
abort "qwen3-coder-30b-a3b-instruct must be routed in trusted surplus-bulk" unless min99_liquid_models.any? { |m| m["name"] == "qwen3-coder-30b-a3b-instruct" && m["alias"] == "qwen3-coder-30b-a3b-instruct" }
untrusted_min99_models = by_name.fetch("surplus-bulk-untrusted").fetch("models")
abort "qwen3-coder-30b-a3b-instruct must remain routed under surplus-bulk-untrusted" unless untrusted_min99_models.any? { |m| m["name"] == "qwen3-coder-30b-a3b-instruct" && m["alias"] == "untrusted/qwen3-coder-30b-a3b-instruct" && m["force-mapping"] == true }
min98_provider = by_name.fetch("surplus-bulk-min98")
abort "surplus-bulk-min98 must stay enabled" if min98_provider["disabled"] == true
min98_models = min98_provider.fetch("models")
min98_core.each do |id|
  abort "missing exact #{id} in surplus-bulk-min98" unless min98_models.any? { |m| m["name"] == id && m["alias"] == id }
end
%w[gemma-4-31b gemma-3-12b-it mistral-5-flash nvidia-nemotron-3-super-120b qwen3-next-80b-a3b-instruct qwen3-coder-30b-a3b-instruct qwen-3-8-27b].each do |id|
  abort "cost/anti-amp guardrail violated: #{id} in surplus-bulk-min98" if min98_models.any? { |m| m["name"] == id || m["alias"] == id }
end
%w[gemma-4-31b-it qwen3-235b-a22b-2507 gemma-3-27b-it openai-gpt-oss-safeguard-20b glm-4.7 gemini-3.1-flash-lite].each do |id|
  abort "missing approved step-down #{id} in surplus-bulk-min98" unless min98_models.any? { |m| m["name"] == id && m["alias"] == id }
end
abort "glm-4.7 must be routed in surplus-bulk and not surplus-bulk-cooled" unless min99_liquid_models.any? { |m| m["name"] == "glm-4.7" && m["alias"] == "glm-4.7" } && !min99_cooled_models.any? { |m| m["name"] == "glm-4.7" || m["alias"] == "glm-4.7" }
min97_provider = by_name.fetch("surplus-bulk-min97")
abort "surplus-bulk-min97 must stay enabled" if min97_provider["disabled"] == true
min97_models = min97_provider.fetch("models")
min97_core.each do |id|
  abort "missing exact #{id} in surplus-bulk-min97" unless min97_models.any? { |m| m["name"] == id && m["alias"] == id }
end
%w[openai-gpt-oss-120b nvidia-nemotron-3-nano-30b-a3b gemma-3-4b-it mistral-5-flash hy4-flash nvidia-nemotron-3-5-lightning-30b-a3b gemma-4-31b nvidia-nemotron-3-super-120b].each do |id|
  abort "cost/anti-amp guardrail violated: #{id} in surplus-bulk-min97" if min97_models.any? { |m| m["name"] == id || m["alias"] == id }
end
%w[gemma-4-31b-it qwen3-235b-a22b-2507 gemma-3-27b-it openai-gpt-oss-safeguard-20b].each do |id|
  abort "missing approved step-down #{id} in surplus-bulk-min97" unless min97_models.any? { |m| m["name"] == id && m["alias"] == id }
end
%w[
  surplus-bulk-min96-fallback surplus-bulk-min97-fallback surplus-bulk-min98-fallback-2
  surplus-bulk-min95 surplus-bulk-min98-fallback surplus-bulk-min95-fallback
  surplus-deepseek-bulk-min98-fallback surplus-deepseek-bulk-min95-fallback
  surplus-bulk-fallback-2 surplus-bulk-fallback-3 surplus-bulk-fallback-4
  surplus-bulk-peer-fallback surplus-deepseek-bulk-fallback-2
].each do |removed_tier|
  abort "#{removed_tier} must be removed" if by_name.key?(removed_tier)
end
%w[surplus-bulk surplus-bulk-cooled surplus-bulk-min98 surplus-bulk-min97 surplus-bulk-min96 surplus-bulk-fallback surplus-deepseek-bulk-fallback].each do |tier|
  models = by_name.fetch(tier).fetch("models")
  removed_over_cap.each do |id|
    abort "over-cap/EOL model #{id} still in #{tier}" if models.any? { |m| m["name"] == id || m["alias"] == id }
  end
end
{
  "surplus-bulk-fallback" => [295, "qwen3-235b-a22b-2507", false],
}.each do |tier, (expected_prio, target, cool_404)|
  provider = by_name.fetch(tier)
  abort "#{tier} must be disabled while /min99 #{target} sellers are dry" unless provider["disabled"] == true
  abort "#{tier} priority #{provider["priority"]} != #{expected_prio}" unless provider["priority"] == expected_prio
  abort "#{tier} must use /min99/v1" unless provider["base-url"] == "https://api.surplusintelligence.ai/min99/v1"
  rules = provider.fetch("request-scoped-errors")
  expected_404_action = cool_404 ? "continue-and-cooldown" : "continue"
  has_404 = rules.any? { |r| r["status"] == 404 && r["action"] == expected_404_action && Array(r["match"]).include?("minimum_discount_not_met") && Array(r["match"]).include?("no_healthy_sellers") }
  supply_503_idx = rules.index { |r| r["status"] == 503 && Array(r["match"]).include?("minimum_discount_supply_cooldown") && r["action"] == "continue-and-cooldown" }
  gen_503_idx = rules.index { |r| r["status"] == 503 && r["match"].nil? && Array(r["match-regexr"]).include?(".*") && r["action"] == "continue" }
  abort "#{tier} expected 404 dry action #{expected_404_action}" unless has_404
  abort "#{tier} must cool down 503 supply shortages ahead of generic 503 continue" unless supply_503_idx && gen_503_idx && supply_503_idx < gen_503_idx
  models = provider.fetch("models")
  abort "#{tier} must target only #{target}" unless models.map { |m| m["name"] }.uniq == [target]
  abort "#{tier} must not self-alias #{target}" if models.any? { |m| m["alias"] == target }
end
%w[deepseek-v4.1-flash-1017 deepseek-v4.1-flash deepseek-v4-flash].each do |ds_alias|
  abort "missing #{ds_alias} -> openai-gpt-oss-120b in surplus-deepseek-bulk-fallback" unless by_name.fetch("surplus-deepseek-bulk-fallback").fetch("models").any? { |m| m["name"] == "openai-gpt-oss-120b" && m["alias"] == ds_alias }
end
RUBY
}

It 'wires approved Surplus bulk pools under the 90/10 worst-case <= $1.00 / 1B cap with zero coding downgrades'
When call check_surplus_markets_and_stepdown
The status should be success
The output should be blank
End

It 'auto-generates surplus-bulk-min98 and surplus-bulk-min97 from custom-pricing.json in llm-update.sh'
When run bash -c '
  grep -Fq "__SURPLUS_BULK_MIN98_MODELS__" "$PWD/config/cliproxyapi/config.tpl.yaml" &&
  grep -Fq "__SURPLUS_BULK_MIN97_MODELS__" "$PWD/config/cliproxyapi/config.tpl.yaml" &&
  ! grep -Fq "__SURPLUS_BULK_MIN98_MODELS__" "$PWD/config/cliproxyapi/config.template.yaml" &&
  ! grep -Fq "__SURPLUS_BULK_MIN97_MODELS__" "$PWD/config/cliproxyapi/config.template.yaml" &&
  grep -Fq "render_surplus_floor_models 98" "$PWD/scripts/llm-update.sh" &&
  grep -Fq "render_surplus_floor_models 97" "$PWD/scripts/llm-update.sh"
'
The status should be success
End

check_surplus_anti_amplification() {
  local config_path="${1:-config/cliproxyapi/config.template.yaml}"
  ruby -ryaml - "$config_path" <<'RUBY'
doc = YAML.safe_load(File.read(ARGV.fetch(0)), aliases: true)
max_routes_per_model = 3
max_fallbacks_per_model = 1
max_attempts_per_model = 3
max_uncooled_routes_per_model = 0

route_counts = Hash.new(0)
fallback_counts = Hash.new(0)
attempt_counts = Hash.new(0)
uncooled_counts = Hash.new(0)

doc.fetch("openai-compatibility").each do |provider|
  next if provider["disabled"] == true
  name = provider.fetch("name")
  next unless name.start_with?("surplus-bulk", "surplus-deepseek-bulk")

  keys = provider["api-key-entries"]
  key_fanout =
    if keys == "__SURPLUS_BULK_PRIMARY_API_KEY_ENTRIES__"
      1
    elsif name == "surplus-bulk-min98" && keys == "__SURPLUS_BULK_MIN98_API_KEY_ENTRIES__"
      1
    elsif name == "surplus-bulk-min97" && keys == "__SURPLUS_BULK_MIN97_API_KEY_ENTRIES__"
      1
    elsif name == "surplus-bulk-min96" && keys == "__SURPLUS_BULK_MIN96_API_KEY_ENTRIES__"
      1
    elsif name == "surplus-bulk-untrusted-min98" && keys == "__SURPLUS_UNTRUSTED_MIN98_API_KEY_ENTRIES__"
      1
    elsif name == "surplus-bulk-untrusted-min97" && keys == "__SURPLUS_UNTRUSTED_MIN97_API_KEY_ENTRIES__"
      1
    elsif name == "surplus-bulk-untrusted-min96" && keys == "__SURPLUS_UNTRUSTED_MIN96_API_KEY_ENTRIES__"
      1
    elsif name.start_with?("surplus-bulk-untrusted") && keys == "__SURPLUS_UNTRUSTED_API_KEY_ENTRIES__"
      1
    elsif keys.is_a?(Array) && keys.size == 1
      1
    else
      abort "anti-amplification violated on #{name}: must bind bounded primary key pool, per-tier key pool, or dedicated untrusted pool, got #{keys.inspect}"
    end

  retry_count = provider.fetch("request-retry", 0).to_i
  abort "anti-amplification violated on #{name}: request-retry must be 0, got #{retry_count}" unless retry_count == 0

  rules = provider.fetch("request-scoped-errors", [])
  dry_404_matches = %w[minimum_discount_not_met no_healthy_sellers no_healthy_trusted_sellers]
  supply_503_matches = %w[minimum_discount_supply_cooldown no_healthy_sellers no_healthy_trusted_sellers minimum_discount_not_met]
  continues_dry_404 = rules.any? do |r|
    r["status"] == 404 &&
      r["action"] == "continue" &&
      dry_404_matches.all? { |m| Array(r["match"]).include?(m) }
  end
  cools_dry_404 = rules.any? do |r|
    r["status"] == 404 &&
      %w[continue-and-cooldown stop-and-cooldown].include?(r["action"]) &&
      dry_404_matches.any? { |m| Array(r["match"]).include?(m) }
  end
  supply_503_idx = rules.index do |r|
    r["status"] == 503 &&
      r["action"] == "continue-and-cooldown" &&
      supply_503_matches.all? { |m| Array(r["match"]).include?(m) }
  end
  gen_503_idx = rules.index { |r| r["status"] == 503 && r["match"].nil? && Array(r["match-regexr"]).include?(".*") && r["action"] == "continue" }
  cools_503_supply = !!(supply_503_idx && gen_503_idx && supply_503_idx < gen_503_idx)

  if name == "surplus-bulk-min98" || name == "surplus-bulk-min97" || name == "surplus-bulk-min96"
    abort "anti-amplification violated on #{name}: step-down tier must enable cooling (disable-cooling: false)" unless provider["disable-cooling"] == false
    abort "anti-amplification violated on #{name}: step-down tier must continue without cooldown on dry 404 errors (avoiding 12h lockout)" unless continues_dry_404 && !cools_dry_404
    abort "anti-amplification violated on #{name}: step-down tier must cool down on 503 supply/seller shortages ahead of generic 503 continue" unless cools_503_supply
  elsif name.include?("fallback") && !name.start_with?("surplus-bulk")
    abort "anti-amplification violated on #{name}: cross-model fallback must continue without cooldown on dry 404 errors (avoiding 12h lockout)" unless continues_dry_404 && !cools_dry_404
    abort "anti-amplification violated on #{name}: cross-model fallback must cool down on 503 supply/seller shortages ahead of generic 503 continue" unless cools_503_supply
  else
    abort "anti-amplification violated on #{name}: bulk tier must enable cooling (disable-cooling: false)" unless provider["disable-cooling"] == false
    abort "anti-amplification violated on #{name}: bulk tier must continue without cooldown on dry 404 errors (avoiding 12h lockout)" unless continues_dry_404 && !cools_dry_404
    abort "anti-amplification violated on #{name}: bulk tier must cool down on 503 supply/seller shortages ahead of generic 503 continue" unless cools_503_supply
  end

  is_uncooled = provider["disable-cooling"] == true || !cools_503_supply

  per_route_attempts = key_fanout * (1 + retry_count)
  provider.fetch("models", []).each do |model|
    alias_id = model["alias"] || model.fetch("name")
    next if alias_id == "surplus-bulk"
    route_counts[alias_id] += 1
    fallback_counts[alias_id] += 1 if name.include?("fallback")
    attempt_counts[alias_id] += per_route_attempts
    uncooled_counts[alias_id] += 1 if is_uncooled
  end
end

abort "no active Surplus bulk routes checked" if route_counts.empty?
route_counts.each do |alias_id, count|
  abort "anti-amplification violated for #{alias_id}: #{count} active Surplus routes > #{max_routes_per_model}" if count > max_routes_per_model
  fb = fallback_counts[alias_id]
  abort "anti-amplification violated for #{alias_id}: #{fb} cross-model fallback routes > #{max_fallbacks_per_model}" if fb > max_fallbacks_per_model
  attempts = attempt_counts[alias_id]
  abort "anti-amplification violated for #{alias_id}: #{attempts} worst-case upstream attempts > #{max_attempts_per_model}" if attempts > max_attempts_per_model
  uncooled = uncooled_counts[alias_id]
  abort "anti-amplification violated for #{alias_id}: #{uncooled} uncooled Surplus routes > #{max_uncooled_routes_per_model}" if uncooled > max_uncooled_routes_per_model
end
RUBY
}

check_surplus_anti_amplification_all() {
  check_surplus_anti_amplification config/cliproxyapi/config.tpl.yaml &&
    check_surplus_anti_amplification config/cliproxyapi/config.template.yaml
}

It 'enforces the Surplus anti-amplification invariant across both templates'
When call check_surplus_anti_amplification_all
The status should be success
The output should be blank
End

It 'rejects Surplus configs that reintroduce sharded keys, non-zero retries, 12h dry-404 cooldown lockouts, uncooled 503 fallbacks/step-downs/bulk tiers, or stacked fan-out'
check_surplus_anti_amplification_rejection() {
  local tmp_cfg rc1=0 rc2=0 rc3=0 rc4=0 rc5=0 rc6=0 rc7=0 rc8=0 rc9=0 rc10=0
  tmp_cfg=$(mktemp)
  cat >"$tmp_cfg" <<'YAML'
openai-compatibility:
  - name: "surplus-bulk"
    request-retry: 0
    api-key-entries: __SURPLUS_BULK_API_KEY_ENTRIES__
    models:
      - name: "openai-gpt-oss-120b"
        alias: "openai-gpt-oss-120b"
YAML
  check_surplus_anti_amplification "$tmp_cfg" || rc1=$?
  cat >"$tmp_cfg" <<'YAML'
openai-compatibility:
  - name: "surplus-bulk"
    request-retry: 2
    api-key-entries: __SURPLUS_BULK_PRIMARY_API_KEY_ENTRIES__
    models:
      - name: "openai-gpt-oss-120b"
        alias: "openai-gpt-oss-120b"
YAML
  check_surplus_anti_amplification "$tmp_cfg" || rc2=$?
  cat >"$tmp_cfg" <<'YAML'
openai-compatibility:
  - name: "surplus-deepseek-bulk-fallback"
    request-retry: 0
    api-key-entries: __SURPLUS_BULK_PRIMARY_API_KEY_ENTRIES__
    request-scoped-errors:
      - status: 404
        match: ["minimum_discount_not_met", "no_healthy_sellers", "no_healthy_trusted_sellers"]
        action: "continue-and-cooldown"
      - status: 503
        match: ["minimum_discount_supply_cooldown", "no_healthy_sellers", "no_healthy_trusted_sellers", "minimum_discount_not_met"]
        action: "continue-and-cooldown"
      - status: 503
        match-regexr: [".*"]
        action: "continue"
    models:
      - name: "qwen3-235b-a22b-2507"
        alias: "deepseek-v4-flash"
YAML
  check_surplus_anti_amplification "$tmp_cfg" || rc3=$?
  cat >"$tmp_cfg" <<'YAML'
openai-compatibility:
  - name: "surplus-bulk-fallback"
    disable-cooling: false
    request-retry: 0
    api-key-entries: __SURPLUS_BULK_PRIMARY_API_KEY_ENTRIES__
    request-scoped-errors:
      - status: 404
        match: ["minimum_discount_not_met", "no_healthy_sellers", "no_healthy_trusted_sellers"]
        action: "continue"
      - status: 503
        match: ["minimum_discount_supply_cooldown", "no_healthy_sellers", "no_healthy_trusted_sellers", "minimum_discount_not_met"]
        action: "continue-and-cooldown"
      - status: 503
        match-regexr: [".*"]
        action: "continue"
    models:
      - name: "qwen3-235b-a22b-2507"
        alias: "openai-gpt-oss-120b"
  - name: "surplus-bulk-peer-fallback"
    disable-cooling: false
    request-retry: 0
    api-key-entries: __SURPLUS_BULK_PRIMARY_API_KEY_ENTRIES__
    request-scoped-errors:
      - status: 404
        match: ["minimum_discount_not_met", "no_healthy_sellers", "no_healthy_trusted_sellers"]
        action: "continue"
      - status: 503
        match: ["minimum_discount_supply_cooldown", "no_healthy_sellers", "no_healthy_trusted_sellers", "minimum_discount_not_met"]
        action: "continue-and-cooldown"
      - status: 503
        match-regexr: [".*"]
        action: "continue"
    models:
      - name: "gemma-4-31b-it"
        alias: "openai-gpt-oss-120b"
YAML
  check_surplus_anti_amplification "$tmp_cfg" || rc4=$?
  cat >"$tmp_cfg" <<'YAML'
openai-compatibility:
  - name: "surplus-deepseek-bulk-fallback"
    request-retry: 0
    api-key-entries: __SURPLUS_BULK_PRIMARY_API_KEY_ENTRIES__
    request-scoped-errors:
      - status: 404
        match: ["minimum_discount_not_met", "no_healthy_sellers", "no_healthy_trusted_sellers"]
        action: "continue"
      - status: 503
        match-regexr: [".*"]
        action: "continue"
    models:
      - name: "qwen3-235b-a22b-2507"
        alias: "deepseek-v4-flash"
YAML
  check_surplus_anti_amplification "$tmp_cfg" || rc5=$?
  cat >"$tmp_cfg" <<'YAML'
openai-compatibility:
  - name: "surplus-bulk"
    disable-cooling: false
    request-retry: 0
    api-key-entries: __SURPLUS_BULK_PRIMARY_API_KEY_ENTRIES__
    request-scoped-errors:
      - status: 404
        match: ["minimum_discount_not_met", "no_healthy_sellers", "no_healthy_trusted_sellers"]
        action: "continue"
      - status: 503
        match: ["minimum_discount_supply_cooldown", "no_healthy_sellers", "no_healthy_trusted_sellers", "minimum_discount_not_met"]
        action: "continue-and-cooldown"
      - status: 503
        match-regexr: [".*"]
        action: "continue"
    models:
      - name: "openai-gpt-oss-20b"
        alias: "openai-gpt-oss-20b"
  - name: "surplus-bulk-cooled"
    disable-cooling: false
    request-retry: 0
    api-key-entries: __SURPLUS_BULK_PRIMARY_API_KEY_ENTRIES__
    request-scoped-errors:
      - status: 404
        match: ["minimum_discount_not_met", "no_healthy_sellers", "no_healthy_trusted_sellers"]
        action: "continue"
      - status: 503
        match: ["minimum_discount_supply_cooldown", "no_healthy_sellers", "no_healthy_trusted_sellers", "minimum_discount_not_met"]
        action: "continue-and-cooldown"
      - status: 503
        match-regexr: [".*"]
        action: "continue"
    models:
      - name: "openai-gpt-oss-20b"
        alias: "openai-gpt-oss-20b"
  - name: "surplus-bulk-min98"
    disable-cooling: false
    request-retry: 0
    api-key-entries: __SURPLUS_BULK_PRIMARY_API_KEY_ENTRIES__
    request-scoped-errors:
      - status: 404
        match: ["minimum_discount_not_met", "no_healthy_sellers", "no_healthy_trusted_sellers"]
        action: "continue"
      - status: 503
        match: ["minimum_discount_supply_cooldown", "no_healthy_sellers", "no_healthy_trusted_sellers", "minimum_discount_not_met"]
        action: "continue-and-cooldown"
      - status: 503
        match-regexr: [".*"]
        action: "continue"
    models:
      - name: "openai-gpt-oss-20b"
        alias: "openai-gpt-oss-20b"
  - name: "surplus-bulk-extra"
    disable-cooling: false
    request-retry: 0
    api-key-entries: __SURPLUS_BULK_PRIMARY_API_KEY_ENTRIES__
    request-scoped-errors:
      - status: 404
        match: ["minimum_discount_not_met", "no_healthy_sellers", "no_healthy_trusted_sellers"]
        action: "continue"
      - status: 503
        match: ["minimum_discount_supply_cooldown", "no_healthy_sellers", "no_healthy_trusted_sellers", "minimum_discount_not_met"]
        action: "continue-and-cooldown"
      - status: 503
        match-regexr: [".*"]
        action: "continue"
    models:
      - name: "openai-gpt-oss-20b"
        alias: "openai-gpt-oss-20b"
YAML
  check_surplus_anti_amplification "$tmp_cfg" || rc6=$?
  cat >"$tmp_cfg" <<'YAML'
openai-compatibility:
  - name: "surplus-bulk-min98"
    disable-cooling: false
    request-retry: 0
    api-key-entries: __SURPLUS_BULK_PRIMARY_API_KEY_ENTRIES__
    request-scoped-errors:
      - status: 404
        match: ["minimum_discount_not_met", "no_healthy_sellers", "no_healthy_trusted_sellers"]
        action: "continue"
      - status: 503
        match: ["minimum_discount_supply_cooldown", "no_healthy_sellers", "no_healthy_trusted_sellers"]
        action: "continue"
      - status: 503
        match-regexr: [".*"]
        action: "continue"
    models:
      - name: "openai-gpt-oss-20b"
        alias: "openai-gpt-oss-20b"
YAML
  check_surplus_anti_amplification "$tmp_cfg" || rc7=$?
  cat >"$tmp_cfg" <<'YAML'
openai-compatibility:
  - name: "surplus-bulk-min98"
    disable-cooling: true
    request-retry: 0
    api-key-entries: __SURPLUS_BULK_PRIMARY_API_KEY_ENTRIES__
    request-scoped-errors:
      - status: 404
        match: ["minimum_discount_not_met", "no_healthy_sellers", "no_healthy_trusted_sellers"]
        action: "continue"
      - status: 503
        match: ["minimum_discount_supply_cooldown", "no_healthy_sellers", "no_healthy_trusted_sellers", "minimum_discount_not_met"]
        action: "continue-and-cooldown"
      - status: 503
        match-regexr: [".*"]
        action: "continue"
    models:
      - name: "openai-gpt-oss-20b"
        alias: "openai-gpt-oss-20b"
YAML
  check_surplus_anti_amplification "$tmp_cfg" || rc8=$?
  cat >"$tmp_cfg" <<'YAML'
openai-compatibility:
  - name: "surplus-bulk-min98"
    disable-cooling: false
    request-retry: 0
    api-key-entries: __SURPLUS_BULK_PRIMARY_API_KEY_ENTRIES__
    request-scoped-errors:
      - status: 404
        match: ["minimum_discount_not_met", "no_healthy_sellers", "no_healthy_trusted_sellers"]
        action: "continue-and-cooldown"
      - status: 503
        match: ["minimum_discount_supply_cooldown", "no_healthy_sellers", "no_healthy_trusted_sellers", "minimum_discount_not_met"]
        action: "continue-and-cooldown"
      - status: 503
        match-regexr: [".*"]
        action: "continue"
    models:
      - name: "openai-gpt-oss-20b"
        alias: "openai-gpt-oss-20b"
YAML
  check_surplus_anti_amplification "$tmp_cfg" || rc9=$?
  cat >"$tmp_cfg" <<'YAML'
openai-compatibility:
  - name: "surplus-bulk"
    disable-cooling: true
    request-retry: 0
    api-key-entries: __SURPLUS_BULK_PRIMARY_API_KEY_ENTRIES__
    request-scoped-errors:
      - status: 404
        match: ["minimum_discount_not_met", "no_healthy_sellers", "no_healthy_trusted_sellers"]
        action: "continue"
      - status: 503
        match: ["minimum_discount_supply_cooldown", "no_healthy_sellers", "no_healthy_trusted_sellers", "minimum_discount_not_met"]
        action: "continue"
      - status: 503
        match-regexr: [".*"]
        action: "continue"
    models:
      - name: "openai-gpt-oss-20b"
        alias: "openai-gpt-oss-20b"
YAML
  check_surplus_anti_amplification "$tmp_cfg" || rc10=$?
  rm -f "$tmp_cfg"
  [ "$rc1" -ne 0 ] && [ "$rc2" -ne 0 ] && [ "$rc3" -ne 0 ] && [ "$rc4" -ne 0 ] && [ "$rc5" -ne 0 ] && [ "$rc6" -ne 0 ] && [ "$rc7" -ne 0 ] && [ "$rc8" -ne 0 ] && [ "$rc9" -ne 0 ] && [ "$rc10" -ne 0 ]
}
When call check_surplus_anti_amplification_rejection
The status should be success
The stderr should include 'must bind bounded primary key pool'
The stderr should include 'request-retry must be 0'
The stderr should include 'cross-model fallback must continue without cooldown on dry 404 errors (avoiding 12h lockout)'
The stderr should include '2 cross-model fallback routes > 1'
The stderr should include 'cross-model fallback must cool down on 503 supply/seller shortages ahead of generic 503 continue'
The stderr should include '4 active Surplus routes > 3'
The stderr should include 'step-down tier must cool down on 503 supply/seller shortages ahead of generic 503 continue'
The stderr should include 'step-down tier must enable cooling (disable-cooling: false)'
The stderr should include 'step-down tier must continue without cooldown on dry 404 errors (avoiding 12h lockout)'
The stderr should include 'bulk tier must enable cooling (disable-cooling: false)'
End

It 'renders Boundless provider with prompt cache key enabled and generic canonical aliases when configured'
printf '%s\n' 'BOUNDLESS_API_KEY=boundless-test-key' >"$TEMP_HOME/dotfiles/.env"
When run bash -c 'for file in config/cliproxyapi/config.tpl.yaml config/cliproxyapi/config.template.yaml; do
  cp -f "$2/$file" "$1/.cli-proxy-api/config.template.yaml"
  env -u BOUNDLESS_API_KEY -u BOUNDLESS_API_KEYS -u BOUNDLESS_GATE_UPSTREAM_URL HOME="$1" bash "$1/start.sh" render || exit 1
  ruby -ryaml -e '\''
    doc = YAML.safe_load(File.read(ARGV[0]), aliases: true)
    by_name = doc.fetch("openai-compatibility").each_with_object({}) { |p, h| h[p.fetch("name")] = p }
    provider = by_name.fetch("boundless")
    abort "unexpected base-url" unless provider["base-url"] == "http://127.0.0.1:8319/v1"
    abort "expected support-prompt-cache-key: true" unless provider["support-prompt-cache-key"] == true
    abort "expected disable-cooling: true" unless provider["disable-cooling"] == true
    abort "expected request-retry: 3" unless provider["request-retry"] == 3
    errors_by_status = provider.fetch("request-scoped-errors").each_with_object({}) { |e, h| h[e.fetch("status")] = e.fetch("action") }
    abort "expected 429 action continue" unless errors_by_status[429] == "continue"
    [400, 402, 404, 410].each do |code|
      abort "expected #{code} action continue-and-cooldown" unless errors_by_status[code] == "continue-and-cooldown"
    end
    expected_keys = [{"api-key" => "boundless-test-key", "proxy-url" => "direct"}]
    abort "unexpected api-key-entries: #{provider["api-key-entries"].inspect}" unless provider["api-key-entries"] == expected_keys
    glm_alias = ARGV[1].end_with?(".tpl.yaml") ? "__GLM_5_3__" : "glm-5.3"
    expected_models = {
      "deepseek-v4.1-flash" => "deepseek/deepseek-v4.1-flash-1214",
      "deepseek-v4-flash" => "deepseek/deepseek-v4.1-flash-1214",
      "qwen4-35b-a3b" => "qwen/qwen4-35b-a3b",
      "glm-5.3-flash" => "z-ai/glm-5.3-flash",
      glm_alias => "z-ai/glm-5.3",
      "mimo-v2.6-flash" => "xiaomi/mimo-v2.6-flash",
      "inkling-2-mini" => "thinkingmachines/inkling-2-mini",
      "inkling-2-mini-pi" => "harness-hub/inkling-2-mini-pi-adapted",
      "kimi-k3.1-pro" => "moonshotai/kimi-k3.1-pro",
      "ergo" => "amazon/ergo"
    }
    actual_models = provider.fetch("models").each_with_object({}) { |m, h| h[m.fetch("alias")] = m.fetch("name") }
    abort "unexpected models: #{actual_models.inspect}" unless actual_models == expected_models
    unless provider.fetch("models").all? { |m| m["force-mapping"] == true }
      abort "expected force-mapping: true on all boundless models"
    end
  '\'' "$1/.cli-proxy-api/config.yaml" "$file" || exit 1
  if grep -Fq "__BOUNDLESS_API_KEY_ENTRIES__" "$1/.cli-proxy-api/config.yaml"; then exit 1; fi
  if grep -Fq "__BOUNDLESS_GATE_UPSTREAM_URL__" "$1/.cli-proxy-api/config.yaml"; then exit 1; fi
done' _ "$TEMP_HOME" "$PWD"
The status should be success
End

It 'overrides Boundless base-url via BOUNDLESS_GATE_UPSTREAM_URL and trims trailing slashes'
printf '%s\n' 'BOUNDLESS_API_KEY=boundless-test-key' >"$TEMP_HOME/dotfiles/.env"
When run bash -c 'for file in config/cliproxyapi/config.tpl.yaml config/cliproxyapi/config.template.yaml; do
  cp -f "$2/$file" "$1/.cli-proxy-api/config.template.yaml"
  env -u BOUNDLESS_API_KEY -u BOUNDLESS_API_KEYS BOUNDLESS_GATE_UPSTREAM_URL="https://gate.example.internal:8319/v1///" HOME="$1" bash "$1/start.sh" render || exit 1
  ruby -ryaml -e '\''
    doc = YAML.safe_load(File.read(ARGV[0]), aliases: true)
    by_name = doc.fetch("openai-compatibility").each_with_object({}) { |p, h| h[p.fetch("name")] = p }
    provider = by_name.fetch("boundless")
    abort "unexpected base-url: #{provider["base-url"].inspect}" unless provider["base-url"] == "https://gate.example.internal:8319/v1"
  '\'' "$1/.cli-proxy-api/config.yaml" || exit 1
  if grep -Fq "__BOUNDLESS_GATE_UPSTREAM_URL__" "$1/.cli-proxy-api/config.yaml"; then exit 1; fi
done' _ "$TEMP_HOME" "$PWD"
The status should be success
End

It 'omits Boundless provider block when credentials are unset'
printf 'BOUNDLESS_API_KEY=\nBOUNDLESS_API_KEYS=\n' >"$TEMP_HOME/dotfiles/.env"
When run bash -c 'for file in config/cliproxyapi/config.tpl.yaml config/cliproxyapi/config.template.yaml; do
  cp -f "$2/$file" "$1/.cli-proxy-api/config.template.yaml"
  env -u BOUNDLESS_API_KEY -u BOUNDLESS_API_KEYS -u BOUNDLESS_GATE_UPSTREAM_URL HOME="$1" bash "$1/start.sh" render || exit 1
  ruby -ryaml -e '\''
    doc = YAML.safe_load(File.read(ARGV[0]), aliases: true)
    names = doc.fetch("openai-compatibility").map { |p| p.fetch("name") }
    abort "boundless should be omitted" if names.include?("boundless")
    abort "neighboring providers should remain" unless names.include?("morph-deepseek") && names.include?("opencode-campaign")
  '\'' "$1/.cli-proxy-api/config.yaml" || exit 1
  if grep -Fq "__BOUNDLESS_API_KEY_ENTRIES__" "$1/.cli-proxy-api/config.yaml"; then exit 1; fi
  if grep -Fq "__BOUNDLESS_GATE_UPSTREAM_URL__" "$1/.cli-proxy-api/config.yaml"; then exit 1; fi
done' _ "$TEMP_HOME" "$PWD"
The status should be success
End

It 'overrides Boundless base-url via BOUNDLESS_GATE_UPSTREAM_URL and trims trailing slashes'
printf '%s\n' 'BOUNDLESS_API_KEY=boundless-test-key' >"$TEMP_HOME/dotfiles/.env"
When run bash -c 'for file in config/cliproxyapi/config.tpl.yaml config/cliproxyapi/config.template.yaml; do
  cp -f "$2/$file" "$1/.cli-proxy-api/config.template.yaml"
  env -u BOUNDLESS_API_KEY -u BOUNDLESS_API_KEYS BOUNDLESS_GATE_UPSTREAM_URL="https://gate.example.internal:8319/v1///" HOME="$1" bash "$1/start.sh" render || exit 1
  ruby -ryaml -e '\''
    doc = YAML.safe_load(File.read(ARGV[0]), aliases: true)
    by_name = doc.fetch("openai-compatibility").each_with_object({}) { |p, h| h[p.fetch("name")] = p }
    provider = by_name.fetch("boundless")
    abort "unexpected base-url: #{provider["base-url"].inspect}" unless provider["base-url"] == "https://gate.example.internal:8319/v1"
  '\'' "$1/.cli-proxy-api/config.yaml" || exit 1
  if grep -Fq "__BOUNDLESS_GATE_UPSTREAM_URL__" "$1/.cli-proxy-api/config.yaml"; then exit 1; fi
done' _ "$TEMP_HOME" "$PWD"
The status should be success
End

It 'routes trusted and untrusted Surplus bulk tiers through SURPLUS_GATE_UPSTREAM_URL with strict trust prefixes while keeping non-bulk providers direct'
printf '%s\n' \
  'SURPLUS_BULK_API_KEY=surplus-canonical-test-key' \
  'SURPLUS_UNTRUSTED_API_KEY=surplus-untrusted-test-key' >"$TEMP_HOME/dotfiles/.env"
When run bash -c 'for file in config/cliproxyapi/config.tpl.yaml config/cliproxyapi/config.template.yaml; do
  cp -f "$2/$file" "$1/.cli-proxy-api/config.template.yaml"
  env -u SURPLUS_API_KEY -u SURPLUS_API_KEYS -u SURPLUS_BULK_API_KEY -u SURPLUS_BULK_API_KEYS -u SURPLUS_UNTRUSTED_API_KEY -u SURPLUS_UNTRUSTED_API_KEYS SURPLUS_GATE_UPSTREAM_URL="http://127.0.0.1:8320///" HOME="$1" bash "$1/start.sh" render || exit 1
  ruby -ryaml -e '\''
    doc = YAML.safe_load(File.read(ARGV[0]), aliases: true)
    by_name = doc.fetch("openai-compatibility").each_with_object({}) { |p, h| h[p.fetch("name")] = p }
    expected = {
      "surplus-bulk" => "http://127.0.0.1:8320/trusted/min99/v1",
      "surplus-bulk-cooled" => "http://127.0.0.1:8320/trusted/min99/v1",
      "surplus-bulk-min98" => "http://127.0.0.1:8320/trusted/min98/v1",
      "surplus-bulk-min97" => "http://127.0.0.1:8320/trusted/min97/v1",
      "surplus-bulk-min96" => "http://127.0.0.1:8320/trusted/min96/v1",
      "surplus-bulk-untrusted" => "http://127.0.0.1:8320/untrusted/min99/v1",
      "surplus-bulk-untrusted-min98" => "http://127.0.0.1:8320/untrusted/min98/v1",
      "surplus-bulk-untrusted-min97" => "http://127.0.0.1:8320/untrusted/min97/v1",
      "surplus-bulk-untrusted-min96" => "http://127.0.0.1:8320/untrusted/min96/v1",
      "surplus-deepseek" => "https://api.surplusintelligence.ai/min99/v1",
      "surplus" => "https://api.surplusintelligence.ai/v1"
    }
    expected.each do |name, url|
      actual = by_name.fetch(name).fetch("base-url")
      abort "#{name}: expected #{url}, got #{actual.inspect}" unless actual == url
    end
  '\'' "$1/.cli-proxy-api/config.yaml" || exit 1
done' _ "$TEMP_HOME" "$PWD"
The status should be success
End

It 'renders surplus-bulk-untrusted step-down tiers with dedicated SURPLUS_UNTRUSTED_API_KEY* pool, untrusted/* force-mapping aliases, and prompt_cache_key filter'
printf '%s\n' \
  'SURPLUS_BULK_API_KEY=surplus-canonical-test-key' \
  'SURPLUS_UNTRUSTED_API_KEYS=surplus-untrusted-1,surplus-untrusted-2' \
  'SURPLUS_UNTRUSTED_API_KEY=surplus-untrusted-ignored' \
  'SURPLUS_UNTRUSTED_API_KEY_2=surplus-untrusted-3' >"$TEMP_HOME/dotfiles/.env"
When run bash -c '
  cp -f "$2/config/cliproxyapi/config.template.yaml" "$1/.cli-proxy-api/config.template.yaml"
  env -u SURPLUS_API_KEY -u SURPLUS_API_KEYS -u SURPLUS_BULK_API_KEY -u SURPLUS_BULK_API_KEYS -u SURPLUS_BULK_PRIMARY_API_KEY -u SURPLUS_BULK_PRIMARY_API_KEYS -u SURPLUS_BULK_MIN98_API_KEY -u SURPLUS_BULK_MIN98_API_KEYS -u SURPLUS_BULK_MIN97_API_KEY -u SURPLUS_BULK_MIN97_API_KEYS -u SURPLUS_UNTRUSTED_API_KEY -u SURPLUS_UNTRUSTED_API_KEYS -u SURPLUS_UNTRUSTED_MIN98_API_KEY -u SURPLUS_UNTRUSTED_MIN98_API_KEYS -u SURPLUS_UNTRUSTED_MIN97_API_KEY -u SURPLUS_UNTRUSTED_MIN97_API_KEYS HOME="$1" bash "$1/start.sh" render || exit 1
  ruby -ryaml -rjson -e '\''
    doc = YAML.safe_load(File.read(ARGV[0]), aliases: true)
    bulks = JSON.parse(File.read(ARGV[1])).values.uniq
    by_name = doc.fetch("openai-compatibility").each_with_object({}) { |p, h| h[p.fetch("name")] = p }
    expected_keys = [
      {"api-key" => "surplus-untrusted-1", "proxy-url" => "direct"},
      {"api-key" => "surplus-untrusted-2", "proxy-url" => "direct"},
      {"api-key" => "surplus-untrusted-3", "proxy-url" => "direct"}
    ]
    {
      "surplus-bulk-untrusted" => ["https://api.surplusintelligence.ai/min99/v1", 305],
      "surplus-bulk-untrusted-min98" => ["https://api.surplusintelligence.ai/min98/v1", 304],
      "surplus-bulk-untrusted-min97" => ["https://api.surplusintelligence.ai/min97/v1", 303]
    }.each do |name, (url, prio)|
      p = by_name.fetch(name)
      abort "#{name}: unexpected base-url #{p["base-url"]}" unless p["base-url"] == url
      abort "#{name}: unexpected priority #{p["priority"]}" unless p["priority"] == prio
      abort "#{name}: expected request-retry: 0" unless p["request-retry"] == 0
      abort "#{name}: expected support-prompt-cache-key: false" unless p["support-prompt-cache-key"] == false
      abort "#{name}: unexpected api-key-entries: #{p["api-key-entries"].inspect}" unless p["api-key-entries"] == expected_keys
      abort "#{name}: expected disable-cooling: false" unless p["disable-cooling"] == false
      rules = p.fetch("request-scoped-errors")
      { 404 => "continue", 429 => "continue-and-cooldown" }.each do |st, expected_action|
        ok = rules.any? { |r| r["status"] == st && Array(r["match-regexr"]).include?(".*") && r["action"] == expected_action }
        abort "#{name}: expected #{expected_action} on #{st}" unless ok
      end
      models = p.fetch("models")
      abort "#{name}: expected non-empty models" if models.empty?
      unless models.all? { |m| m["alias"] == "untrusted/#{m["name"]}" && m["force-mapping"] == true }
        abort "#{name}: expected all models to map untrusted/<name> -> <name> with force-mapping: true"
      end
    end
    min99_models = by_name.fetch("surplus-bulk-untrusted").fetch("models").each_with_object({}) { |m, h| h[m["alias"]] = m["name"] }
    (%w[gpt-6-luna gpt-5.6-luna deepseek-v4.1-flash-1017 deepseek-v4.1-flash deepseek-v4.1-flash-1214 deepseek-v4-flash glm-5.3-flash] + bulks).uniq.each do |id|
      abort "missing untrusted/#{id} in surplus-bulk-untrusted" unless min99_models["untrusted/#{id}"] == id
    end
    min98_models = by_name.fetch("surplus-bulk-untrusted-min98").fetch("models").each_with_object({}) { |m, h| h[m["alias"]] = m["name"] }
    %w[gpt-6-luna gpt-5.6-luna deepseek-v4.1-flash-1017 deepseek-v4.1-flash deepseek-v4.1-flash-1214 deepseek-v4-flash glm-4.7-flash gemma-4-26b-a4b-it gemma-4-31b-it qwen3-235b-a22b-2507 gemma-3-27b-it openai-gpt-oss-safeguard-20b].each do |id|
      abort "missing untrusted/#{id} in surplus-bulk-untrusted-min98" unless min98_models["untrusted/#{id}"] == id
    end
    min97_models = by_name.fetch("surplus-bulk-untrusted-min97").fetch("models").each_with_object({}) { |m, h| h[m["alias"]] = m["name"] }
    %w[deepseek-v4.1-flash-1017 deepseek-v4.1-flash deepseek-v4.1-flash-1214 glm-4.7-flash gemma-4-26b-a4b-it gemma-4-31b-it qwen3-235b-a22b-2507 gemma-3-27b-it openai-gpt-oss-safeguard-20b].each do |id|
      abort "missing untrusted/#{id} in surplus-bulk-untrusted-min97" unless min97_models["untrusted/#{id}"] == id
    end
    abort "untrusted/deepseek-v4-flash must not be in surplus-bulk-untrusted-min97" if min97_models.key?("untrusted/deepseek-v4-flash")
    # Trusted surplus-bulk* stays isolated from untrusted/* aliases and untrusted keys,
    # while mirroring every untrusted model as plain <model>, except Boundless-owned
    # deepseek-v4.1-flash and deepseek-v4-flash, which has no trusted Surplus route.
    untrusted_only = %w[deepseek-v4.1-flash deepseek-v4-flash]
    trusted_bulk = by_name.fetch("surplus-bulk")
    trusted_cooled = by_name.fetch("surplus-bulk-cooled")
    trusted_min98 = by_name.fetch("surplus-bulk-min98")
    trusted_min97 = by_name.fetch("surplus-bulk-min97")
    [trusted_bulk, trusted_cooled, trusted_min98, trusted_min97].each do |tp|
      tmodels = tp.fetch("models")
      abort "#{tp["name"]} must not contain untrusted/* aliases" if tmodels.any? { |m| m["alias"].to_s.start_with?("untrusted/") }
      untrusted_only.each do |id|
        abort "#{tp["name"]} must not route untrusted-only #{id}" if tmodels.any? { |m| m["name"] == id || m["alias"] == id }
      end
      abort "#{tp["name"]} must not receive untrusted keys" unless tp.fetch("api-key-entries") == [{"api-key" => "surplus-canonical-test-key", "proxy-url" => "direct"}]
    end
    trusted_min99_exact = (trusted_bulk.fetch("models") + trusted_cooled.fetch("models")).select { |m| m["alias"] == m["name"] }.map { |m| m["name"] }.uniq
    min99_models.values.uniq.reject { |id| untrusted_only.include?(id) }.each do |id|
      abort "missing trusted plain #{id} in surplus-bulk/surplus-bulk-cooled" unless trusted_min99_exact.include?(id)
    end
    trusted_min98_exact = trusted_min98.fetch("models").select { |m| m["alias"] == m["name"] }.map { |m| m["name"] }.uniq
    min98_models.values.uniq.reject { |id| untrusted_only.include?(id) }.each do |id|
      abort "missing trusted plain #{id} in surplus-bulk-min98" unless trusted_min98_exact.include?(id)
    end
    trusted_min97_exact = trusted_min97.fetch("models").select { |m| m["alias"] == m["name"] }.map { |m| m["name"] }.uniq
    %w[gpt-6-luna gpt-5.6-luna deepseek-v4.1-flash-1214 glm-4.7-flash gemma-4-26b-a4b-it gemma-4-31b-it qwen3-235b-a22b-2507 gemma-3-27b-it openai-gpt-oss-safeguard-20b].each do |id|
      abort "missing trusted plain #{id} in surplus-bulk-min97" unless trusted_min97_exact.include?(id)
    end
    # payload.filter strips prompt_cache_key for untrusted/*
    filters = doc.fetch("payload").fetch("filter")
    has_untrusted_filter = filters.any? do |f|
      Array(f["models"]).any? { |m| m["name"] == "untrusted/*" && m["protocol"] == "openai" } &&
        Array(f["params"]).include?("prompt_cache_key")
    end
    abort "missing payload.filter prompt_cache_key rule for untrusted/*" unless has_untrusted_filter
  '\'' "$1/.cli-proxy-api/config.yaml" "$2/models.bulks.json" || exit 1
  if grep -Fq "__SURPLUS_UNTRUSTED_API_KEY_ENTRIES__" "$1/.cli-proxy-api/config.yaml"; then exit 1; fi
  if grep -Fq "__SURPLUS_UNTRUSTED_MIN98_API_KEY_ENTRIES__" "$1/.cli-proxy-api/config.yaml"; then exit 1; fi
  if grep -Fq "__SURPLUS_UNTRUSTED_MIN97_API_KEY_ENTRIES__" "$1/.cli-proxy-api/config.yaml"; then exit 1; fi
  if grep -Fq "__SURPLUS_UNTRUSTED_MIN96_API_KEY_ENTRIES__" "$1/.cli-proxy-api/config.yaml"; then exit 1; fi
' _ "$TEMP_HOME" "$PWD"
The status should be success
End

It 'renders dedicated per-tier Surplus keys independently of surplus-bulk and falls back to primary keys when unset'
When run bash -c '
  cp -f "$2/config/cliproxyapi/config.template.yaml" "$1/.cli-proxy-api/config.template.yaml"
  # 1. Dedicated per-tier keys isolate min98, min97, min96, untrusted-min98, untrusted-min97, and untrusted-min96 from primary keys
  printf "%s\n" \
    "SURPLUS_BULK_PRIMARY_MAX_KEYS=2" \
    "SURPLUS_BULK_API_KEY=primary-min99-key" \
    "SURPLUS_BULK_MIN98_API_KEYS=min98-key-1,min98-key-2,min98-key-3" \
    "SURPLUS_BULK_MIN97_API_KEY=min97-key-1" \
    "SURPLUS_BULK_MIN97_API_KEY_2=min97-key-2" \
    "SURPLUS_BULK_MIN96_API_KEY=min96-key-1" \
    "SURPLUS_BULK_MIN96_API_KEY_2=min96-key-2" \
    "SURPLUS_UNTRUSTED_API_KEY=untrusted-min99-key" \
    "SURPLUS_UNTRUSTED_MIN98_API_KEYS=untrusted-min98-key-1,untrusted-min98-key-2" \
    "SURPLUS_UNTRUSTED_MIN98_API_KEY_2=untrusted-min98-key-3" \
    "SURPLUS_UNTRUSTED_MIN97_API_KEYS=untrusted-min97-key-1,untrusted-min97-key-2" \
    "SURPLUS_UNTRUSTED_MIN97_API_KEY_2=untrusted-min97-key-3" \
    "SURPLUS_UNTRUSTED_MIN96_API_KEYS=untrusted-min96-key-1,untrusted-min96-key-2" \
    "SURPLUS_UNTRUSTED_MIN96_API_KEY_2=untrusted-min96-key-3" >"$1/dotfiles/.env"
  env -u SURPLUS_BULK_PRIMARY_MAX_KEYS -u SURPLUS_API_KEY -u SURPLUS_API_KEYS -u SURPLUS_BULK_API_KEY -u SURPLUS_BULK_API_KEYS -u SURPLUS_BULK_PRIMARY_API_KEY -u SURPLUS_BULK_PRIMARY_API_KEYS -u SURPLUS_BULK_MIN98_API_KEY -u SURPLUS_BULK_MIN98_API_KEYS -u SURPLUS_BULK_MIN97_API_KEY -u SURPLUS_BULK_MIN97_API_KEYS -u SURPLUS_BULK_MIN96_API_KEY -u SURPLUS_BULK_MIN96_API_KEYS -u SURPLUS_UNTRUSTED_API_KEY -u SURPLUS_UNTRUSTED_API_KEYS -u SURPLUS_UNTRUSTED_MIN98_API_KEY -u SURPLUS_UNTRUSTED_MIN98_API_KEYS -u SURPLUS_UNTRUSTED_MIN97_API_KEY -u SURPLUS_UNTRUSTED_MIN97_API_KEYS -u SURPLUS_UNTRUSTED_MIN96_API_KEY -u SURPLUS_UNTRUSTED_MIN96_API_KEYS HOME="$1" bash "$1/start.sh" render || exit 1
  ruby -ryaml -e '\''
    doc = YAML.safe_load(File.read(ARGV[0]), aliases: true)
    by_name = doc.fetch("openai-compatibility").each_with_object({}) { |p, h| h[p.fetch("name")] = p }
    keys_for = ->(name) { by_name.fetch(name).fetch("api-key-entries").map { |e| e.fetch("api-key") } }
    abort "surplus-bulk expected [primary-min99-key], got #{keys_for.call("surplus-bulk").inspect}" unless keys_for.call("surplus-bulk") == %w[primary-min99-key]
    abort "surplus-bulk-cooled expected [primary-min99-key], got #{keys_for.call("surplus-bulk-cooled").inspect}" unless keys_for.call("surplus-bulk-cooled") == %w[primary-min99-key]
    abort "surplus-bulk-min98 expected [min98-key-1, min98-key-2], got #{keys_for.call("surplus-bulk-min98").inspect}" unless keys_for.call("surplus-bulk-min98") == %w[min98-key-1 min98-key-2]
    abort "surplus-bulk-min97 expected [min97-key-1, min97-key-2], got #{keys_for.call("surplus-bulk-min97").inspect}" unless keys_for.call("surplus-bulk-min97") == %w[min97-key-1 min97-key-2]
    abort "surplus-bulk-min96 expected [min96-key-1, min96-key-2], got #{keys_for.call("surplus-bulk-min96").inspect}" unless keys_for.call("surplus-bulk-min96") == %w[min96-key-1 min96-key-2]
    abort "surplus-bulk-untrusted expected [untrusted-min99-key], got #{keys_for.call("surplus-bulk-untrusted").inspect}" unless keys_for.call("surplus-bulk-untrusted") == %w[untrusted-min99-key]
    abort "surplus-bulk-untrusted-min98 expected [untrusted-min98-key-1, untrusted-min98-key-2, untrusted-min98-key-3], got #{keys_for.call("surplus-bulk-untrusted-min98").inspect}" unless keys_for.call("surplus-bulk-untrusted-min98") == %w[untrusted-min98-key-1 untrusted-min98-key-2 untrusted-min98-key-3]
    abort "surplus-bulk-untrusted-min97 expected [untrusted-min97-key-1, untrusted-min97-key-2, untrusted-min97-key-3], got #{keys_for.call("surplus-bulk-untrusted-min97").inspect}" unless keys_for.call("surplus-bulk-untrusted-min97") == %w[untrusted-min97-key-1 untrusted-min97-key-2 untrusted-min97-key-3]
    abort "surplus-bulk-untrusted-min96 expected [untrusted-min96-key-1, untrusted-min96-key-2, untrusted-min96-key-3], got #{keys_for.call("surplus-bulk-untrusted-min96").inspect}" unless keys_for.call("surplus-bulk-untrusted-min96") == %w[untrusted-min96-key-1 untrusted-min96-key-2 untrusted-min96-key-3]
  '\'' "$1/.cli-proxy-api/config.yaml" || exit 1

  # 2. Dedicated untrusted-min98 renders even when base SURPLUS_UNTRUSTED_API_KEY* is unset
  printf "%s\n" \
    "SURPLUS_BULK_API_KEY=primary-min99-key" \
    "SURPLUS_UNTRUSTED_MIN98_API_KEY=only-untrusted-min98-key" >"$1/dotfiles/.env"
  env -u SURPLUS_BULK_PRIMARY_MAX_KEYS -u SURPLUS_API_KEY -u SURPLUS_API_KEYS -u SURPLUS_BULK_API_KEY -u SURPLUS_BULK_API_KEYS -u SURPLUS_BULK_PRIMARY_API_KEY -u SURPLUS_BULK_PRIMARY_API_KEYS -u SURPLUS_BULK_MIN98_API_KEY -u SURPLUS_BULK_MIN98_API_KEYS -u SURPLUS_BULK_MIN97_API_KEY -u SURPLUS_BULK_MIN97_API_KEYS -u SURPLUS_BULK_MIN96_API_KEY -u SURPLUS_BULK_MIN96_API_KEYS -u SURPLUS_UNTRUSTED_API_KEY -u SURPLUS_UNTRUSTED_API_KEYS -u SURPLUS_UNTRUSTED_MIN98_API_KEY -u SURPLUS_UNTRUSTED_MIN98_API_KEYS -u SURPLUS_UNTRUSTED_MIN97_API_KEY -u SURPLUS_UNTRUSTED_MIN97_API_KEYS -u SURPLUS_UNTRUSTED_MIN96_API_KEY -u SURPLUS_UNTRUSTED_MIN96_API_KEYS HOME="$1" bash "$1/start.sh" render || exit 1
  ruby -ryaml -e '\''
    doc = YAML.safe_load(File.read(ARGV[0]), aliases: true)
    by_name = doc.fetch("openai-compatibility").each_with_object({}) { |p, h| h[p.fetch("name")] = p }
    abort "surplus-bulk-untrusted should be omitted" if by_name.key?("surplus-bulk-untrusted")
    abort "surplus-bulk-untrusted-min97 should be omitted" if by_name.key?("surplus-bulk-untrusted-min97")
    abort "surplus-bulk-untrusted-min96 should be omitted" if by_name.key?("surplus-bulk-untrusted-min96")
    keys = by_name.fetch("surplus-bulk-untrusted-min98").fetch("api-key-entries").map { |e| e.fetch("api-key") }
    abort "surplus-bulk-untrusted-min98 expected [only-untrusted-min98-key], got #{keys.inspect}" unless keys == %w[only-untrusted-min98-key]
  '\'' "$1/.cli-proxy-api/config.yaml" || exit 1

  # 2b. Dedicated untrusted-min97 renders even when base SURPLUS_UNTRUSTED_API_KEY* is unset
  printf "%s\n" \
    "SURPLUS_BULK_API_KEY=primary-min99-key" \
    "SURPLUS_UNTRUSTED_MIN97_API_KEY=only-untrusted-min97-key" >"$1/dotfiles/.env"
  env -u SURPLUS_BULK_PRIMARY_MAX_KEYS -u SURPLUS_API_KEY -u SURPLUS_API_KEYS -u SURPLUS_BULK_API_KEY -u SURPLUS_BULK_API_KEYS -u SURPLUS_BULK_PRIMARY_API_KEY -u SURPLUS_BULK_PRIMARY_API_KEYS -u SURPLUS_BULK_MIN98_API_KEY -u SURPLUS_BULK_MIN98_API_KEYS -u SURPLUS_BULK_MIN97_API_KEY -u SURPLUS_BULK_MIN97_API_KEYS -u SURPLUS_BULK_MIN96_API_KEY -u SURPLUS_BULK_MIN96_API_KEYS -u SURPLUS_UNTRUSTED_API_KEY -u SURPLUS_UNTRUSTED_API_KEYS -u SURPLUS_UNTRUSTED_MIN98_API_KEY -u SURPLUS_UNTRUSTED_MIN98_API_KEYS -u SURPLUS_UNTRUSTED_MIN97_API_KEY -u SURPLUS_UNTRUSTED_MIN97_API_KEYS -u SURPLUS_UNTRUSTED_MIN96_API_KEY -u SURPLUS_UNTRUSTED_MIN96_API_KEYS HOME="$1" bash "$1/start.sh" render || exit 1
  ruby -ryaml -e '\''
    doc = YAML.safe_load(File.read(ARGV[0]), aliases: true)
    by_name = doc.fetch("openai-compatibility").each_with_object({}) { |p, h| h[p.fetch("name")] = p }
    abort "surplus-bulk-untrusted should be omitted" if by_name.key?("surplus-bulk-untrusted")
    abort "surplus-bulk-untrusted-min98 should be omitted" if by_name.key?("surplus-bulk-untrusted-min98")
    abort "surplus-bulk-untrusted-min96 should be omitted" if by_name.key?("surplus-bulk-untrusted-min96")
    keys = by_name.fetch("surplus-bulk-untrusted-min97").fetch("api-key-entries").map { |e| e.fetch("api-key") }
    abort "surplus-bulk-untrusted-min97 expected [only-untrusted-min97-key], got #{keys.inspect}" unless keys == %w[only-untrusted-min97-key]
  '\'' "$1/.cli-proxy-api/config.yaml" || exit 1

  # 3. Unset/whitespace-only per-tier vars fall back to primary bulk and base untrusted keys
  printf "%s\n" \
    "SURPLUS_BULK_PRIMARY_API_KEY_1=primary-suffixed-key" \
    "SURPLUS_BULK_MIN98_API_KEYS=\" , \"" \
    "SURPLUS_BULK_MIN97_API_KEY=\"   \"" \
    "SURPLUS_BULK_MIN96_API_KEY=\"   \"" \
    "SURPLUS_UNTRUSTED_API_KEY=untrusted-fallback-key" \
    "SURPLUS_UNTRUSTED_MIN98_API_KEY=\"   \"" \
    "SURPLUS_UNTRUSTED_MIN97_API_KEYS=\" , \"" \
    "SURPLUS_UNTRUSTED_MIN96_API_KEYS=\" , \"" >"$1/dotfiles/.env"
  env -u SURPLUS_BULK_PRIMARY_MAX_KEYS -u SURPLUS_API_KEY -u SURPLUS_API_KEYS -u SURPLUS_BULK_API_KEY -u SURPLUS_BULK_API_KEYS -u SURPLUS_BULK_PRIMARY_API_KEY -u SURPLUS_BULK_PRIMARY_API_KEYS -u SURPLUS_BULK_MIN98_API_KEY -u SURPLUS_BULK_MIN98_API_KEYS -u SURPLUS_BULK_MIN97_API_KEY -u SURPLUS_BULK_MIN97_API_KEYS -u SURPLUS_BULK_MIN96_API_KEY -u SURPLUS_BULK_MIN96_API_KEYS -u SURPLUS_UNTRUSTED_API_KEY -u SURPLUS_UNTRUSTED_API_KEYS -u SURPLUS_UNTRUSTED_MIN98_API_KEY -u SURPLUS_UNTRUSTED_MIN98_API_KEYS -u SURPLUS_UNTRUSTED_MIN97_API_KEY -u SURPLUS_UNTRUSTED_MIN97_API_KEYS -u SURPLUS_UNTRUSTED_MIN96_API_KEY -u SURPLUS_UNTRUSTED_MIN96_API_KEYS HOME="$1" bash "$1/start.sh" render || exit 1
  ruby -ryaml -e '\''
    doc = YAML.safe_load(File.read(ARGV[0]), aliases: true)
    by_name = doc.fetch("openai-compatibility").each_with_object({}) { |p, h| h[p.fetch("name")] = p }
    keys_for = ->(name) { by_name.fetch(name).fetch("api-key-entries").map { |e| e.fetch("api-key") } }
    %w[surplus-bulk surplus-bulk-min98 surplus-bulk-min97 surplus-bulk-min96].each do |name|
      abort "#{name} expected fallback [primary-suffixed-key], got #{keys_for.call(name).inspect}" unless keys_for.call(name) == %w[primary-suffixed-key]
    end
    %w[surplus-bulk-untrusted-min98 surplus-bulk-untrusted-min97 surplus-bulk-untrusted-min96].each do |name|
      abort "#{name} expected fallback [untrusted-fallback-key], got #{keys_for.call(name).inspect}" unless keys_for.call(name) == %w[untrusted-fallback-key]
    end
  '\'' "$1/.cli-proxy-api/config.yaml" || exit 1
  ! grep -Eq "__SURPLUS_(BULK_MIN98|BULK_MIN97|BULK_MIN96|UNTRUSTED_MIN98|UNTRUSTED_MIN97|UNTRUSTED_MIN96)_API_KEY_ENTRIES__" "$1/.cli-proxy-api/config.yaml" || exit 1
' _ "$TEMP_HOME" "$PWD"
The status should be success
End

It 'omits surplus-bulk-untrusted provider blocks when SURPLUS_UNTRUSTED_API_KEY* is unset'
printf '%s\n' 'SURPLUS_API_KEY=surplus-shared-key' 'SURPLUS_BULK_API_KEY=surplus-bulk-key' 'SURPLUS_UNTRUSTED_API_KEY=' 'SURPLUS_UNTRUSTED_API_KEYS=' >"$TEMP_HOME/dotfiles/.env"
When run bash -c 'for file in config/cliproxyapi/config.tpl.yaml config/cliproxyapi/config.template.yaml; do
  cp -f "$2/$file" "$1/.cli-proxy-api/config.template.yaml"
  env -u SURPLUS_API_KEY -u SURPLUS_API_KEYS -u SURPLUS_BULK_API_KEY -u SURPLUS_BULK_API_KEYS -u SURPLUS_BULK_PRIMARY_API_KEY -u SURPLUS_BULK_PRIMARY_API_KEYS -u SURPLUS_BULK_MIN98_API_KEY -u SURPLUS_BULK_MIN98_API_KEYS -u SURPLUS_BULK_MIN97_API_KEY -u SURPLUS_BULK_MIN97_API_KEYS -u SURPLUS_BULK_MIN96_API_KEY -u SURPLUS_BULK_MIN96_API_KEYS -u SURPLUS_UNTRUSTED_API_KEY -u SURPLUS_UNTRUSTED_API_KEYS -u SURPLUS_UNTRUSTED_MIN98_API_KEY -u SURPLUS_UNTRUSTED_MIN98_API_KEYS -u SURPLUS_UNTRUSTED_MIN97_API_KEY -u SURPLUS_UNTRUSTED_MIN97_API_KEYS -u SURPLUS_UNTRUSTED_MIN96_API_KEY -u SURPLUS_UNTRUSTED_MIN96_API_KEYS HOME="$1" bash "$1/start.sh" render || exit 1
  ruby -ryaml -e '\''
    doc = YAML.safe_load(File.read(ARGV[0]), aliases: true)
    names = doc.fetch("openai-compatibility").map { |p| p.fetch("name") }
    %w[surplus-bulk-untrusted surplus-bulk-untrusted-min98 surplus-bulk-untrusted-min97 surplus-bulk-untrusted-min96].each do |omitted|
      abort "#{omitted} should be omitted when SURPLUS_UNTRUSTED_API_KEY* is unset" if names.include?(omitted)
    end
    abort "neighboring providers should remain" unless names.include?("surplus-bulk-min96") && names.include?("surplus-bulk-fallback")
  '\'' "$1/.cli-proxy-api/config.yaml" || exit 1
  if grep -Fq "__SURPLUS_UNTRUSTED_API_KEY_ENTRIES__" "$1/.cli-proxy-api/config.yaml"; then exit 1; fi
  if grep -Fq "__SURPLUS_UNTRUSTED_MIN98_API_KEY_ENTRIES__" "$1/.cli-proxy-api/config.yaml"; then exit 1; fi
  if grep -Fq "__SURPLUS_UNTRUSTED_MIN97_API_KEY_ENTRIES__" "$1/.cli-proxy-api/config.yaml"; then exit 1; fi
  if grep -Fq "__SURPLUS_UNTRUSTED_MIN96_API_KEY_ENTRIES__" "$1/.cli-proxy-api/config.yaml"; then exit 1; fi
done' _ "$TEMP_HOME" "$PWD"
The status should be success
End

It 'renders a singular NVIDIA credential through the same pool'
cp "$PWD/config/cliproxyapi/config.template.yaml" "$TEMP_HOME/.cli-proxy-api/config.template.yaml"
printf '%s\n' 'NVIDIA_API_KEYS=' 'NVIDIA_API_KEY=single-key' >"$TEMP_HOME/dotfiles/.env"
When run bash -c 'HOME="$1" bash "$1/start.sh" render && sed -n '\''/name: "nvidia"/,/name: "opencode"/p'\'' "$1/.cli-proxy-api/config.yaml"' _ "$TEMP_HOME"
The output should include '      - api-key: "single-key"'
The output should include '        proxy-url: "direct"'
The output should not include '__NVIDIA_API_KEY_ENTRIES__'
The status should be success
End

It 'renders no NVIDIA credential when the host has no key'
cp "$PWD/config/cliproxyapi/config.template.yaml" "$TEMP_HOME/.cli-proxy-api/config.template.yaml"
printf '%s\n' 'NVIDIA_API_KEYS=' 'NVIDIA_API_KEY=' >"$TEMP_HOME/dotfiles/.env"
When run bash -c 'HOME="$1" bash "$1/start.sh" render && sed -n '\''/name: "nvidia"/,/name: "opencode"/p'\'' "$1/.cli-proxy-api/config.yaml"' _ "$TEMP_HOME"
The output should include 'api-key-entries: []'
The output should not include '__NVIDIA_API_KEY_ENTRIES__'
The status should be success
End

It 'renders nvidia-free through nvidia-free-5 and openrouter-free-fallback pools with direct proxy, 422/500/529 failover, and non-NIM payload filters'
cp "$PWD/config/cliproxyapi/config.template.yaml" "$TEMP_HOME/.cli-proxy-api/config.template.yaml"
printf '%s\n' 'NVIDIA_API_KEYS=' 'NVIDIA_API_KEY=nim-free-key' >"$TEMP_HOME/dotfiles/.env"
When run bash -c '
  HOME="$1" bash "$1/start.sh" render || exit 1
  ruby -ryaml -e '\''
    doc = YAML.safe_load(File.read(ARGV[0]), aliases: true)
    by_name = doc.fetch("openai-compatibility").each_with_object({}) { |p, h| h[p.fetch("name")] = p }
    filters = doc.fetch("payload").fetch("filter")
    expected_params = %w[provider prompt_cache_key reasoning include_reasoning route transforms usage]
    safety_422 = ["input rejected by content safety screening", "content safety screening"]
    {
      "nvidia-free-3" => [96, "poolside/laguna-xs-2.1"],
      "nvidia-free-4" => [95, "thinkingmachines/inkling-2-small"],
      "nvidia-free-2" => [94, "nvidia/nemotron-3-nano-omni-30b-a3b-reasoning"],
      "nvidia-free-5" => [93, "thinkingmachines/inkling-2-mini"],
      "nvidia-free" => [91, "qwen/qwen4-35b-a3b"],
    }.each do |name, (prio, model)|
      p = by_name.fetch(name)
      abort "wrong priority on #{name}" unless p["priority"] == prio
      abort "wrong entries on #{name}: #{p["api-key-entries"].inspect}" unless p["api-key-entries"] == [{"api-key" => "nim-free-key", "proxy-url" => "direct"}]
      abort "wrong models on #{name}: #{p["models"].inspect}" unless p["models"] == [{"name" => model, "alias" => "free"}]
      rules = Array(p["request-scoped-errors"])
      has_safety_422 = rules.any? do |r|
        r["status"] == 422 &&
          safety_422.all? { |m| Array(r["match"]).include?(m) } &&
          r["action"] == "continue"
      end
      abort "missing rendered 422 content-safety continue rule on #{name}" unless has_safety_422
      has_500 = rules.any? { |r| r["status"] == 500 && Array(r["match-regexr"]).include?(".*") && r["action"] == "continue" }
      has_529 = rules.any? { |r| r["status"] == 529 && Array(r["match-regexr"]).include?(".*") && r["action"] == "continue" }
      abort "missing rendered 500/529 continue rules on #{name}" unless has_500 && has_529
      has_filter = filters.any? do |f|
        Array(f["models"]).any? { |m| m["name"] == model && m["protocol"] == "openai" } &&
          expected_params.all? { |param| Array(f["params"]).include?(param) }
      end
      abort "missing rendered payload.filter for #{model}" unless has_filter
    end
    fb = by_name.fetch("openrouter-free-fallback")
    abort "wrong priority on openrouter-free-fallback: #{fb["priority"]}" unless fb["priority"] == 92
    abort "expected disable-cooling: true on openrouter-free-fallback" unless fb["disable-cooling"] == true
    fb_rules = Array(fb["request-scoped-errors"])
    fb_400_matches = ["Model is unavailable", "DEGRADED function cannot be invoked", "DEGRADED function", "requires a non-empty \x27tools\x27 array"]
    fb_400 = fb_rules.any? { |r| r["status"] == 400 && fb_400_matches.all? { |m| Array(r["match"]).include?(m) } && r["action"] == "continue" }
    fb_400_cool = fb_rules.any? { |r| r["status"] == 400 && %w[continue-and-cooldown stop-and-cooldown].include?(r["action"]) }
    fb_404 = fb_rules.any? { |r| r["status"] == 404 && Array(r["match-regexr"]).include?(".*") && r["action"] == "continue" }
    fb_404_cool = fb_rules.any? { |r| r["status"] == 404 && %w[continue-and-cooldown stop-and-cooldown].include?(r["action"]) }
    abort "missing rendered 400/404 continue (no cooldown) rules on openrouter-free-fallback" unless fb_400 && !fb_400_cool && fb_404 && !fb_404_cool
    fb_500 = fb_rules.any? { |r| r["status"] == 500 && Array(r["match-regexr"]).include?(".*") && r["action"] == "continue" }
    fb_529 = fb_rules.any? { |r| r["status"] == 529 && Array(r["match-regexr"]).include?(".*") && r["action"] == "continue" }
    abort "missing rendered 500/529 continue rules on openrouter-free-fallback" unless fb_500 && fb_529
  '\'' "$1/.cli-proxy-api/config.yaml" &&
  ! grep -Fq "__NVIDIA_API_KEY_ENTRIES__" "$1/.cli-proxy-api/config.yaml"
' _ "$TEMP_HOME"
The status should be success
End

It 'renders openrouter/free provider.ignore google-ai-studio and nvidia alongside zero-price override and paid gemini provider.only rules'
When run bash -c 'for file in config/cliproxyapi/config.tpl.yaml config/cliproxyapi/config.template.yaml; do
  cp -f "$2/$file" "$1/.cli-proxy-api/config.template.yaml"
  HOME="$1" bash "$1/start.sh" render || exit 1
  ruby -ryaml -rjson -e '\''
    doc = YAML.safe_load(File.read(ARGV[0]), aliases: true)
    payload = doc.fetch("payload")
    overrides = Array(payload.fetch("override"))
    override_raw = Array(payload.fetch("override-raw"))
    filters = Array(payload.fetch("filter"))

    free_price_rule = overrides.find do |r|
      Array(r["models"]).any? { |m| m["name"] == "openrouter/free" && m["protocol"] == "openai" }
    end
    abort "#{ARGV[1]}: missing rendered payload.override for openrouter/free" unless free_price_rule
    price_params = free_price_rule.fetch("params")
    unless price_params["provider.max_price.prompt"] == 0 && price_params["provider.max_price.completion"] == 0
      abort "#{ARGV[1]}: unexpected openrouter/free max_price params: #{price_params.inspect}"
    end

    free_ignore_rules = override_raw.select do |r|
      Array(r["models"]).any? { |m| m["name"] == "openrouter/free" }
    end
    unless free_ignore_rules.length == 1
      abort "#{ARGV[1]}: expected exactly one override-raw rule matching openrouter/free, got #{free_ignore_rules.length}"
    end
    free_ignore = free_ignore_rules.first
    unless free_ignore["models"] == [{ "name" => "openrouter/free", "protocol" => "openai" }]
      abort "#{ARGV[1]}: openrouter/free override-raw must be scoped strictly to openrouter/free openai, got #{free_ignore["models"].inspect}"
    end
    ignore_params = free_ignore.fetch("params")
    unless ignore_params.keys == ["provider.ignore"] && JSON.parse(ignore_params.fetch("provider.ignore")) == ["google-ai-studio", "nvidia"]
      abort "#{ARGV[1]}: unexpected openrouter/free override-raw params: #{ignore_params.inspect}"
    end

    gemini_rule = override_raw.find do |r|
      Array(r["models"]).any? { |m| m["name"] == "google/gemini-*" && m["protocol"] == "openai" }
    end
    abort "#{ARGV[1]}: missing rendered google/gemini-* override-raw rule" unless gemini_rule
    expected_gemini_models = [
      { "name" => "@preset/google/gemini-*", "protocol" => "openai" },
      { "name" => "@preset/gemini-*", "protocol" => "openai" },
      { "name" => "google/gemini-*", "protocol" => "openai" },
      { "name" => "~google/gemini-*", "protocol" => "openai" },
    ]
    unless gemini_rule["models"] == expected_gemini_models
      abort "#{ARGV[1]}: unexpected google/gemini-* models: #{gemini_rule["models"].inspect}"
    end
    gemini_params = gemini_rule.fetch("params")
    unless gemini_params.keys == ["provider.only"] && JSON.parse(gemini_params.fetch("provider.only")) == ["google-ai-studio"]
      abort "#{ARGV[1]}: unexpected google/gemini-* override-raw params: #{gemini_params.inspect}"
    end

    free_filters = filters.select do |f|
      Array(f["models"]).any? { |m| m["name"] == "openrouter/free" && m["protocol"] == "openai" }
    end
    stripped = free_filters.flat_map { |f| Array(f["params"]) }
    abort "#{ARGV[1]}: openrouter/free filter must not strip provider" if stripped.include?("provider")
    abort "#{ARGV[1]}: openrouter/free filter must still strip models and plugins" unless (%w[models plugins] - stripped).empty?
  '\'' "$1/.cli-proxy-api/config.yaml" "$file" || exit 1
done' _ "$TEMP_HOME" "$PWD"
The status should be success
End
End

Describe 'official configuration reference'
It 'keeps the upstream configuration guidance in both declarative templates'
When run bash -c 'for file in config/cliproxyapi/config.tpl.yaml config/cliproxyapi/config.template.yaml; do
  grep -Fq "# Credential concurrency is configured by Home in Home mode." "$file" &&
  grep -Fq "# Standard dynamic library plugins are trusted in-process code." "$file" &&
  grep -Fq "# Native Interactions API keys" "$file" &&
  grep -Fq "# Default headers for Claude API requests." "$file" &&
  grep -Fq "# Global OAuth model name aliases (per channel)" "$file" &&
  grep -Fq "#   default-raw: # Default raw rules set parameters using raw JSON when missing (must be valid JSON)." "$file" &&
  grep -Fq "#   filter: # Filter rules remove specified parameters from the payload." "$file" || exit 1
done'
The status should be success
End

It 'keeps behavior-changing official examples inactive and enforces ws-auth'
When run bash -c "grep -Fq '  # antigravity-credits: true' config/cliproxyapi/config.template.yaml && grep -Fq 'ws-auth: true' config/cliproxyapi/config.template.yaml && grep -Fq 'disable-auto-update-panel: true' config/cliproxyapi/config.template.yaml"
The status should be success
End
End

Describe 'idle-timeout keep-alives'
It 'emits non-streaming keep-alives inside the reverse proxy idle timeout'
When run bash -c 'for file in config/cliproxyapi/config.tpl.yaml config/cliproxyapi/config.template.yaml; do
  grep -Fxq "nonstream-keepalive-interval: 15" "$file" || exit 1
done'
The status should be success
End
End

Describe 'OpenCode API key pool'
setup_opencode_pool() {
  TEMP_POOL=$(mktemp -d)
  cat >"$TEMP_POOL/template.yaml" <<'YAML'
openai-compatibility:
  - name: "opencode"
    api-key-entries: __OPENCODE_API_KEY_ENTRIES__
YAML
  sed -n '/^render_api_key_entries() {/,/^}/p' "$SCRIPT" >"$TEMP_POOL/render.sh"
  cat >>"$TEMP_POOL/render.sh" <<'BASH'
render_api_key_entries __OPENCODE_API_KEY_ENTRIES__ "${OPENCODE_API_KEYS:-${OPENCODE_API_KEY:-}}" "" "OPENCODE_API_KEY" <"$1"
BASH
}

cleanup_opencode_pool() {
  rm -rf "$TEMP_POOL"
}

Before 'setup_opencode_pool'
After 'cleanup_opencode_pool'

It 'declares a generated credential pool for the existing OpenCode endpoint'
When run bash -c "sed -n '/name: \"opencode\"/,/name: \"openai\"/p' '$PWD/config/cliproxyapi/config.template.yaml'"
The output should include 'base-url: "https://opencode.ai/zen/go/v1"'
The output should include 'X-Opencode-Session: "$CPA-SESSION-ID"'
The output should include '__OPENCODE_API_KEY_ENTRIES__'
The output should not include '__OPENCODE_API_KEY__'
The status should be success
End

It 'forwards the canonical session header to OpenCode Go from both templates'
When run bash -c 'for file in config/cliproxyapi/config.tpl.yaml config/cliproxyapi/config.template.yaml; do
  grep -Fq "X-Opencode-Session: \"\$CPA-SESSION-ID\"" "$file" || exit 1
  if grep -Fq "X-Opencode-Session: \"\$X-Session-Affinity\"" "$file"; then exit 1; fi
done'
The status should be success
End

It 'renders plural keys with singular fallback without a temporary config'
When run cat "$SCRIPT"
The output should include 'OPENCODE_API_KEYS:-${OPENCODE_API_KEY:-}'
The output should include 'api-key-entries: []'
The output should include 'api_keys+=("$trimmed")'
The output should include 'render_api_key_entries __OPENCODE_API_KEY_ENTRIES__ "${OPENCODE_API_KEYS:-${OPENCODE_API_KEY:-}}" "" "OPENCODE_API_KEY" <"$TEMPLATE" |'
The output should not include 'SED_CONFIG='
The status should be success
End

It 'renders each non-empty plural key once'
When run env OPENCODE_API_KEYS='first-key, second-key,first-key,, third-key ' bash "$TEMP_POOL/render.sh" "$TEMP_POOL/template.yaml"
The output should include '      - api-key: "first-key"'
The output should include '      - api-key: "second-key"'
The output should include '      - api-key: "third-key"'
The output should not include '__OPENCODE_API_KEY_ENTRIES__'
The status should be success
End

It 'falls back to the legacy singular key'
When run env OPENCODE_API_KEYS='' OPENCODE_API_KEY='legacy-key' bash "$TEMP_POOL/render.sh" "$TEMP_POOL/template.yaml"
The output should include '      - api-key: "legacy-key"'
The output should not include 'api-key-entries: []'
The status should be success
End

It 'expands suffixed OPENCODE_API_KEY_* vars in deterministic sorted order'
When run bash -c '
  out=$(env -u OPENCODE_API_KEYS OPENCODE_API_KEY=base-key OPENCODE_API_KEY_ALT=alt-key OPENCODE_API_KEY_2=second-key bash "$1/render.sh" "$1/template.yaml")
  keys=$(printf "%s\n" "$out" | sed -n '\''s/^      - api-key: "\(.*\)"/\1/p'\'' | paste -sd, -)
  [ "$keys" = "base-key,second-key,alt-key" ]
' _ "$TEMP_POOL"
The status should be success
End
End

Describe 'proxy URL hydration'
render_proxy_fixture() (
  set -eu
  local temp_home expected actual
  temp_home=$(mktemp -d)
  trap 'rm -rf "$temp_home"' EXIT
  expected="${CLIPROXY_PROXY_URL:-}"
  mkdir -p "$temp_home/dotfiles" "$temp_home/.cli-proxy-api"
  printf 'CLIPROXY_PROXY_URL=%q\n' "$expected" >"$temp_home/dotfiles/.env"
  printf '%s\n' 'proxy-url: "__CLIPROXY_PROXY_URL__"' 'port: 8317' >"$temp_home/.cli-proxy-api/config.template.yaml"
  {
    printf '%s\n' 'set -eu' 'unset CLIPROXY_PROXY_URL CLIPROXY_API_KEY' \
      '. "$1"' 'cliproxy_load_env' \
      'CONFIG_DIR="$HOME/.cli-proxy-api"' \
      'TEMPLATE="$CONFIG_DIR/config.template.yaml"' \
      'CONFIG="$CONFIG_DIR/config.yaml"' \
      'CLAUDE_MODELS_FILE="$HOME/.config/cliproxyapi/claude-models.json"' \
      'KAMINO_MAPPING_FILE="$HOME/.config/cliproxyapi/kamino-tunnels.json"'
    sed -n '/^resolve_bind_host() {/,/^}/p; /^resolve_allow_remote_management() {/,/^}/p; /^render_bind_settings() {/,/^}/p; /^render_proxy_url() {/,/^}/p; /^render_api_key_entries() {/,/^}/p; /^render_secret_placeholders() {/,/^}/p; /^render_model_catalog() {/,/^}/p; /^if \[ -f "$TEMPLATE" \]; then/,/^fi/p' "$SCRIPT" | sed 's|@jq@|jq|g; s|@sed@|sed|g; s|@awk@|awk|g'
  } >"$temp_home/render.sh"
  HOME="$temp_home" bash "$temp_home/render.sh" "$PWD/home-manager/services/cliproxyapi/scripts/common.sh"
  actual=$(sed -n 's/^proxy-url: //p' "$temp_home/.cli-proxy-api/config.yaml")
  EXPECTED_PROXY="$expected" jq -en --argjson actual "$actual" '$actual == env.EXPECTED_PROXY' >/dev/null
  grep -Fx 'port: 8317' "$temp_home/.cli-proxy-api/config.yaml" >/dev/null
)

It 'hydrates an unset proxy as an empty string'
unset CLIPROXY_PROXY_URL
When run render_proxy_fixture
The status should be success
End

It 'preserves URL characters without sed or YAML injection'
export CLIPROXY_PROXY_URL='https://user:p%40ss&word|test"\@rp.evomi-proxy.com:1001'
When run render_proxy_fixture
The status should be success
End

It 'uses the runtime placeholder in both templates'
When run bash -c 'for file in config/cliproxyapi/config.tpl.yaml config/cliproxyapi/config.template.yaml; do
  grep -Fx '\''proxy-url: "__CLIPROXY_PROXY_URL__"'\'' "$file" >/dev/null || exit 1
done'
The status should be success
End

It 'connects every API key entry except the campaigns directly'
When run bash -c 'for file in config/cliproxyapi/config.tpl.yaml config/cliproxyapi/config.template.yaml; do
  awk '\''/^  - name: "/ { campaign = ($3 ~ /-campaign"$/) } prev ~ /^      - api-key: "__/ { direct = ($0 == "        proxy-url: \"direct\""); if (direct == campaign) bad = 1 } { prev = $0 } END { exit bad }'\'' "$file" || exit 1
done'
The status should be success
End

It 'declares a keyless OpenCode Zen campaign over the global proxy'
When run bash -c "sed -n '/name: \"opencode-campaign\"/,/name: \"surplus-bulk\"/p' '$PWD/config/cliproxyapi/config.template.yaml'"
The output should include 'base-url: "https://opencode.ai/zen/v1"'
The output should include 'priority: 302'
The output should include 'name: "mimo-v2.5-free"'
The output should include 'name: "deepseek-v4.1-flash-free"'
The output should include 'alias: "deepseek-v4.1-flash-free"'
The output should not include 'api-key'
The output should not include 'proxy-url'
The status should be success
End

It 'enables plugins'
When run bash -c "sed -n '/^plugins:/,/^  dir:/p' '$PWD/config/cliproxyapi/config.template.yaml'"
The output should include '  enabled: true'
The status should be success
End
End

Describe 'per-credential proxy assignment'
setup_proxy_assign() {
  TEMP_ASSIGN=$(mktemp -d)
  mkdir -p "$TEMP_ASSIGN/.config/cliproxyapi" "$TEMP_ASSIGN/.cli-proxy-api/objectstore/auths"
  {
    printf '%s\n' 'set -euo pipefail' 'CONFIG_DIR="$HOME/.cli-proxy-api"' 'KAMINO_MAPPING_FILE="$HOME/.config/cliproxyapi/kamino-tunnels.json"'
    sed -n '/^PROXY_URL_LOCK_FILE=/p; /^assign_proxy_urls() {/,/^}/p' "$SCRIPT" | sed 's|@jq@|jq|g; s|@flock@|:|g'
    printf '%s\n' 'assign_proxy_urls "$HOME/.cli-proxy-api/objectstore/auths"'
  } >"$TEMP_ASSIGN/assign.sh"
  for name in plain mapped direct; do
    printf '{"type":"codex","proxy_url":"%s"}\n' "$([ "$name" = direct ] && echo direct)" \
      >"$TEMP_ASSIGN/.cli-proxy-api/objectstore/auths/$name.json"
  done
  printf '%s\n' '[{"credential":"mapped.json","host":"kamino2","port":1082}]' \
    >"$TEMP_ASSIGN/.config/cliproxyapi/kamino-tunnels.json"
}

cleanup_proxy_assign() {
  rm -rf "$TEMP_ASSIGN"
}

Before 'setup_proxy_assign'
After 'cleanup_proxy_assign'

assign_and_read() {
  HOME="$TEMP_ASSIGN" CLIPROXY_PROXY_URL="$1" bash "$TEMP_ASSIGN/assign.sh" &&
    for name in plain mapped direct; do
      printf '%s=%s\n' "$name" "$(jq -r .proxy_url "$TEMP_ASSIGN/.cli-proxy-api/objectstore/auths/$name.json")"
    done
}

It 'makes unmapped auths direct and applies the mapped tunnel port'
When call assign_and_read 'http://global.example:8080'
The line 1 of output should equal 'plain=direct'
The line 2 of output should equal 'mapped=socks5://127.0.0.1:1082'
The line 3 of output should equal 'direct=direct'
End

It 'keeps the tunnel port when the proxy is unset'
When call assign_and_read ''
The line 1 of output should equal 'plain=direct'
The line 2 of output should equal 'mapped=socks5://127.0.0.1:1082'
End

It 'fails on an invalid tunnel mapping'
setup_invalid_mapping() { printf 'not json' >"$TEMP_ASSIGN/.config/cliproxyapi/kamino-tunnels.json"; }
BeforeCall 'setup_invalid_mapping'
When call assign_and_read ''
The status should be failure
The stderr should include 'Invalid kamino tunnel mapping'
End

It 'waits on the lock shared with the kamino tunnels'
When run bash -c "grep -F '@flock@ -w 30 200' '$SCRIPT' && grep -F '@flock@ -w 30 200' '$PWD/home-manager/services/cliproxyapi/scripts/kamino-tunnel.sh'"
The status should be success
The output should include 'flock'
End
End

Describe 'kamino-tunnel.sh'
TUNNEL_SCRIPT="$PWD/home-manager/services/cliproxyapi/scripts/kamino-tunnel.sh"

setup_tunnel() {
  TEMP_TUNNEL=$(mktemp -d)
  mkdir -p "$TEMP_TUNNEL/.config/cliproxyapi" "$TEMP_TUNNEL/.cli-proxy-api/objectstore/auths"
  sed 's|@jq@|jq|g; s|@flock@|:|g; s|@ssh@|echo ssh|g' "$TUNNEL_SCRIPT" >"$TEMP_TUNNEL/tunnel.sh"
  printf '%s\n' '{"type":"claude","proxy_url":""}' >"$TEMP_TUNNEL/.cli-proxy-api/objectstore/auths/my account.json"
}

cleanup_tunnel() {
  rm -rf "$TEMP_TUNNEL"
}

Before 'setup_tunnel'
After 'cleanup_tunnel'

write_tunnel_mapping() {
  printf '%s\n' "$1" >"$TEMP_TUNNEL/.config/cliproxyapi/kamino-tunnels.json"
}

It 'stamps mapped credentials, including names with spaces, then starts ssh'
write_tunnel_mapping '[{"credential":"my account.json","host":"kamino2","port":1082}]'
When run bash -c 'HOME="$1" bash "$1/tunnel.sh" 2 && jq -r .proxy_url "$1/.cli-proxy-api/objectstore/auths/my account.json"' _ "$TEMP_TUNNEL"
The status should be success
The output should include 'ssh -N -D 127.0.0.1:1082'
The output should include 'StrictHostKeyChecking=yes'
The output should include 'socks5://127.0.0.1:1082'
End

It 'exits cleanly without a tunnel when nothing is mapped to the index'
write_tunnel_mapping '[{"credential":"my account.json","host":"kamino2","port":1082}]'
When run bash -c 'HOME="$1" bash "$1/tunnel.sh" 1' _ "$TEMP_TUNNEL"
The status should be success
The output should not include 'ssh'
The stderr should include 'Nothing mapped to kamino1:1081'
End

It 'starts the tunnel for an API key mapping without touching auth files'
write_tunnel_mapping '[{"provider":"ollama-cloud","key_index":1,"host":"kamino3","port":1083}]'
When run bash -c 'HOME="$1" bash "$1/tunnel.sh" 3 && jq -r .proxy_url "$1/.cli-proxy-api/objectstore/auths/my account.json"' _ "$TEMP_TUNNEL"
The status should be success
The output should include 'ssh -N -D 127.0.0.1:1083'
The output should not include 'socks5://'
End

It 'exits cleanly when the mapping file is missing'
When run bash -c 'HOME="$1" bash "$1/tunnel.sh" 1' _ "$TEMP_TUNNEL"
The status should be success
The output should not include 'ssh'
The stderr should include 'No kamino tunnel mapping'
End

It 'fails on an invalid mapping'
write_tunnel_mapping 'not json'
When run bash -c 'HOME="$1" bash "$1/tunnel.sh" 1' _ "$TEMP_TUNNEL"
The status should be failure
The stderr should include 'Invalid JSON'
End

It 'rejects a non-numeric index'
When run bash "$TUNNEL_SCRIPT" abc
The status should be failure
The stderr should include 'positive integer'
End
End

Describe 'OAuth credential priority enforcement'
setup_oauth_priority() {
  TEMP_PRIORITY=$(mktemp -d)
  sed -n '/^ensure_oauth_priority() {/,/^}/p' "$SCRIPT" | sed 's|@jq@|jq|g' >"$TEMP_PRIORITY/fn.sh"
}

cleanup_oauth_priority() {
  rm -rf "$TEMP_PRIORITY"
}

Before 'setup_oauth_priority'
After 'cleanup_oauth_priority'

It 'bumps priority 0 auth files to the target'
cat >"$TEMP_PRIORITY/codex-test-user.json" <<'JSON'
{"provider":"codex","account":"test@example.com","priority":0}
JSON
When run bash -c '. "$1/fn.sh"; ensure_oauth_priority "$1" 300; cat "$1/codex-test-user.json"' _ "$TEMP_PRIORITY"
The output should include '"priority": 300'
The status should be success
End

It 'leaves auth files already at the target priority unchanged'
cat >"$TEMP_PRIORITY/codex-already-set.json" <<'JSON'
{"provider":"codex","account":"test@example.com","priority":300}
JSON
cp "$TEMP_PRIORITY/codex-already-set.json" "$TEMP_PRIORITY/codex-already-set.json.orig"
When run bash -c '. "$1/fn.sh"; ensure_oauth_priority "$1" 300; diff "$1/codex-already-set.json.orig" "$1/codex-already-set.json"' _ "$TEMP_PRIORITY"
The status should be success
End

It 'bumps all provider types equally'
cat >"$TEMP_PRIORITY/claude-user.json" <<'JSON'
{"provider":"claude","account":"test@example.com","priority":0}
JSON
cat >"$TEMP_PRIORITY/gemini-user.json" <<'JSON'
{"provider":"gemini","account":"test@example.com","priority":0}
JSON
When run bash -c '. "$1/fn.sh"; ensure_oauth_priority "$1" 300; jq -r .priority "$1/claude-user.json"; jq -r .priority "$1/gemini-user.json"' _ "$TEMP_PRIORITY"
The first line of output should eq '300'
The second line of output should eq '300'
The status should be success
End

It 'adds priority field when missing'
cat >"$TEMP_PRIORITY/codex-no-priority.json" <<'JSON'
{"provider":"codex","account":"new@example.com"}
JSON
When run bash -c '. "$1/fn.sh"; ensure_oauth_priority "$1" 300; jq -r .priority "$1/codex-no-priority.json"' _ "$TEMP_PRIORITY"
The output should eq '300'
The status should be success
End
End

Describe 'host-local model removals'
setup_removals() {
  TEMP_REMOVE=$(mktemp -d)
  cat >"$TEMP_REMOVE/config.yaml" <<'YAML'
port: 8317
openai-compatibility:
  - name: "aliyun"
    priority: 200
    api-key-entries:
      - api-key: ""
    models:
      - name: "deepseek-v4-flash-0731"
        alias: "deepseek-v4.1-flash"
  - name: "openrouter"
    priority: 100
    models:
      - name: "deepseek/deepseek-v4.1-flash"
        alias: "deepseek-v4.1-flash"
      # Second provider for Luna
      - name: "openai/gpt-6-luna"
        alias: "gpt-6-luna"
      - name: "openrouter/free"
        alias: "free"
        display-name: "Free"
oauth-excluded-models:
  codex:
    - "gpt-6-luna-*"
YAML
  printf '%s\n' '# reason header' 'aliyun deepseek-v4.1-flash   # 401 no key' '  openrouter   gpt-6-luna # billing' >"$TEMP_REMOVE/removed-models"
  : >"$TEMP_REMOVE/empty"
  sed -n '/^remove_listed_models() {/,/^}/p' "$SCRIPT" | sed 's|@awk@|awk|g' >"$TEMP_REMOVE/remove.sh"
  printf '%s\n' 'remove_listed_models "$1" <"$2"' >>"$TEMP_REMOVE/remove.sh"
}

cleanup_removals() {
  rm -rf "$TEMP_REMOVE"
}

Before 'setup_removals'
After 'cleanup_removals'

It 'drops listed models and their attached comments'
When run bash "$TEMP_REMOVE/remove.sh" "$TEMP_REMOVE/removed-models" "$TEMP_REMOVE/config.yaml"
The output should not include 'deepseek-v4-flash-0731'
The output should not include 'openai/gpt-6-luna'
The output should not include 'Second provider for Luna'
The output should include '      - name: "deepseek/deepseek-v4.1-flash"'
The output should include '        display-name: "Free"'
The output should include '    - "gpt-6-luna-*"'
The status should be success
End

It 'renders an empty model list for a provider left without models'
When run bash -c "bash '$TEMP_REMOVE/remove.sh' '$TEMP_REMOVE/removed-models' '$TEMP_REMOVE/config.yaml' | sed -n '/name: \"aliyun\"/,/name: \"openrouter\"/p'"
The output should include '    models: []'
The status should be success
End

It 'leaves the config unchanged when nothing is listed'
When run bash -c "bash '$TEMP_REMOVE/remove.sh' '$TEMP_REMOVE/empty' '$TEMP_REMOVE/config.yaml' | cmp - '$TEMP_REMOVE/config.yaml'"
The status should be success
End

It 'applies the host-local list during render, by alias or name, with CRLF lines'
When run bash -c '
  home="$1"
  script="$2"
  mkdir -p "$home/.cli-proxy-api" "$home/dotfiles" "$home/.config/cliproxyapi"
  cp "$3/config.yaml" "$home/.cli-proxy-api/config.template.yaml"
  : >"$home/dotfiles/.env"
  printf "%s\r\n" "aliyun deepseek-v4-flash-0731" "openrouter gpt-6-luna" >"$home/.config/cliproxyapi/removed-models"
  sed -e "s|@objectstore_enabled@|false|" -e "s|@objectstore_prefix@||" -e "s|@aws@|false|g" \
    "$PWD/home-manager/services/cliproxyapi/scripts/common.sh" >"$home/common.sh"
  sed -e "s|@common@|$home/common.sh|" -e "s|@sed@|sed|g" -e "s|@jq@|jq|g" -e "s|@awk@|awk|g" \
    -e "s|@flock@|flock|g" -e "s|@aws@|false|g" "$script" >"$home/start.sh"
  cd "$home"
  HOME="$home" bash "$home/start.sh" render
  cat "$home/.cli-proxy-api/config.yaml"
' _ "$TEMP_REMOVE/home" "$SCRIPT" "$TEMP_REMOVE"
The output should not include 'deepseek-v4-flash-0731'
The output should not include 'openai/gpt-6-luna'
The output should not include 'Second provider for Luna'
The output should include '    models: []'
The output should include '      - name: "deepseek/deepseek-v4.1-flash"'
The output should include '      - name: "openrouter/free"'
The output should include '    - "gpt-6-luna-*"'
The status should be success
End

It 'sources proxy-secrets.env after ~/dotfiles/.env during render so rotated proxy keys take precedence'
When run bash -c '
  home="$1"
  script="$2"
  mkdir -p "$home/.cli-proxy-api" "$home/dotfiles" "$home/.config/cliproxyapi"
  cat >"$home/.cli-proxy-api/config.template.yaml" <<'"'"'EOF'"'"'
host: "127.0.0.1"
port: 8317
openai-compatibility:
  - name: "surplus"
    base-url: "https://example.invalid/v1"
    api-key-entries: __SURPLUS_API_KEY_ENTRIES__
  - name: "boundless"
    base-url: "https://example.invalid/v1"
    api-key-entries: __BOUNDLESS_API_KEY_ENTRIES__
EOF
  printf "SURPLUS_API_KEY=stale-surplus-key\nBOUNDLESS_API_KEY=stale-boundless-key\n" >"$home/dotfiles/.env"
  printf "SURPLUS_API_KEY=fresh-surplus-key\nBOUNDLESS_API_KEY=fresh-boundless-key\n" >"$home/.config/cliproxyapi/proxy-secrets.env"
  sed -e "s|@objectstore_enabled@|false|" -e "s|@objectstore_prefix@||" -e "s|@aws@|false|g" \
    "$PWD/home-manager/services/cliproxyapi/scripts/common.sh" >"$home/common.sh"
  sed -e "s|@common@|$home/common.sh|" -e "s|@sed@|sed|g" -e "s|@jq@|jq|g" -e "s|@awk@|awk|g" \
    -e "s|@flock@|flock|g" -e "s|@aws@|false|g" "$script" >"$home/start.sh"
  cd "$home"
  unset SURPLUS_API_KEY SURPLUS_API_KEYS BOUNDLESS_API_KEY BOUNDLESS_API_KEYS
  HOME="$home" bash "$home/start.sh" render
  cat "$home/.cli-proxy-api/config.yaml"
' _ "$TEMP_REMOVE/home" "$SCRIPT"
The output should include 'api-key: "fresh-surplus-key"'
The output should include 'api-key: "fresh-boundless-key"'
The output should not include 'stale-surplus-key'
The output should not include 'stale-boundless-key'
The status should be success
End
End

Describe 'DeepSeek Flash aliases'
It 'serves the deepseek-v4-flash client alias on every DeepSeek Flash upstream'
When run bash -c "awk '/^      - name: \"/ { name = \$0 } /^        alias: \"deepseek-v4.1-flash\"\$/ { want[name]++ } /^        alias: \"deepseek-v4-flash\"\$/ { have[name]++ } END { for (n in want) if (have[n] < want[n]) { print \"missing v4 alias for \" n; bad = 1 } exit bad }' '$PWD/config/cliproxyapi/config.template.yaml'"
The output should equal ''
The status should be success
End
End

Describe 'usage_export'
setup_usage() {
  TEMP_USAGE=$(mktemp -d)
  printf '{"saved":true}' >"$TEMP_USAGE/usage-export.json"
  sed -n '/^usage_export() {/,/^}/p' "$SCRIPT" >"$TEMP_USAGE/export.sh"
}
cleanup_usage() {
  rm -rf "$TEMP_USAGE"
}
Before 'setup_usage'
After 'cleanup_usage'

# $1 is the body of a curl stub; it receives curl's argv.
run_export() {
  cat >"$TEMP_USAGE/run.sh" <<EOF
MANAGEMENT_KEY=k
MANAGEMENT_URL=http://127.0.0.1:1
USAGE_EXPORT_FILE='$TEMP_USAGE/usage-export.json'
curl() { $1; }
cliproxy_upload_usage_to_s3() { printf 'uploaded %s\n' "\$(cat "\$1")"; }
source '$TEMP_USAGE/export.sh'
usage_export
cat '$TEMP_USAGE/usage-export.json'
echo
ls '$TEMP_USAGE'
EOF
  bash "$TEMP_USAGE/run.sh"
}

It 'keeps the saved snapshot and skips upload when the server is down'
When call run_export 'return 7'
The line 1 of output should equal '{"saved":true}'
The output should not include 'uploaded'
The output should not include 'usage-export.json.tmp'
The status should be success
End

It 'keeps the saved snapshot when the export is empty'
When call run_export 'while [ $# -gt 0 ]; do [ "$1" = -o ] && : >"$2"; shift; done'
The line 1 of output should equal '{"saved":true}'
The output should not include 'uploaded'
The output should not include 'usage-export.json.tmp'
The status should be success
End

It 'replaces and uploads the snapshot on a successful export'
When call run_export 'while [ $# -gt 0 ]; do [ "$1" = -o ] && printf new >"$2"; shift; done'
The line 1 of output should equal 'uploaded new'
The line 2 of output should equal 'new'
The output should not include 'usage-export.json.tmp'
The status should be success
End
End

Describe 'cliproxyapi-ingress'
setup_ingress() {
  TEMP_INGRESS=$(mktemp -d)
  mkdir -p "$TEMP_INGRESS/bin"
  cat >"$TEMP_INGRESS/bin/ip" <<'EOF'
#!/usr/bin/env bash
printf '1.1.1.1 via 203.0.113.1 dev eth0 src 203.0.113.10 uid 0\n'
EOF
  cat >"$TEMP_INGRESS/bin/caddy" <<'EOF'
#!/usr/bin/env bash
printf 'caddy %s\n' "$*"
EOF
  chmod +x "$TEMP_INGRESS/bin/ip" "$TEMP_INGRESS/bin/caddy"
  sed \
    -e "s|@ip@|$TEMP_INGRESS/bin/ip|g" \
    -e 's|@awk@|awk|g' \
    -e "s|@caddy@|$TEMP_INGRESS/bin/caddy|g" \
    "$PWD/home-manager/services/cliproxyapi/scripts/ingress.sh" >"$TEMP_INGRESS/ingress.sh"
  chmod +x "$TEMP_INGRESS/ingress.sh"
}
cleanup_ingress() {
  rm -rf "$TEMP_INGRESS"
}
Before 'setup_ingress'
After 'cleanup_ingress'

It 'binds Caddy to the host public IPv4 and proxies with 600s streaming timeouts'
When run bash -c '
  CLIPROXY_INGRESS_STATE_DIR="'"$TEMP_INGRESS"'/state" bash "'"$TEMP_INGRESS"'/ingress.sh"
  cat "'"$TEMP_INGRESS"'/state/Caddyfile"
'
The output should include "caddy run --config $TEMP_INGRESS/state/Caddyfile --adapter caddyfile"
The output should include 'default_bind 203.0.113.10'
The output should include 'bind 203.0.113.10'
The output should include 'cliproxy.shunkakinoki.com'
The output should include 'reverse_proxy http://127.0.0.1:8317'
The output should include 'flush_interval -1'
The output should include 'read_timeout 600s'
The status should be success
End

It 'blocks /management.html and /v0/management* with 403 on public ingress'
When run bash -c '
  CLIPROXY_INGRESS_STATE_DIR="'"$TEMP_INGRESS"'/state" bash "'"$TEMP_INGRESS"'/ingress.sh" >/dev/null
  cat "'"$TEMP_INGRESS"'/state/Caddyfile"
'
The output should include '@management path /management.html /v0/management*'
The output should include 'respond @management 403'
The output should include 'reverse_proxy http://127.0.0.1:8317'
The status should be success
End

It 'fails cleanly when no bind IP can be determined'
printf '#!/usr/bin/env bash\nexit 0\n' >"$TEMP_INGRESS/bin/ip"
When run bash -c 'CLIPROXY_INGRESS_STATE_DIR="'"$TEMP_INGRESS"'/state" bash "'"$TEMP_INGRESS"'/ingress.sh"'
The status should be failure
The error should include 'could not determine public IPv4 bind address'
End
End

Describe 'bind host and remote-management rendering'
setup_bind() {
  TEMP_BIND=$(mktemp -d)
  sed -n '/^resolve_bind_host() {/,/^render_proxy_url() {/p' "$SCRIPT" | sed '$d; s|@jq@|jq|g' >"$TEMP_BIND/render_bind.sh"
  cat >"$TEMP_BIND/template.yaml" <<'YAML'
host: ""
port: 8317
remote-management:
  # keep comment inside remote-management
  allow-remote: true
  secret-key: "secret"
other-section:
  allow-remote: true
YAML
}
cleanup_bind() {
  rm -rf "$TEMP_BIND"
}
Before 'setup_bind'
After 'cleanup_bind'

It 'defaults both templates to loopback bind and disabled remote management'
When run bash -c '
  for file in config/cliproxyapi/config.tpl.yaml config/cliproxyapi/config.template.yaml; do
    grep -qx '\''host: "127.0.0.1"'\'' "$file" || exit 1
    sed -n "/^remote-management:/,/^auth-dir:/p" "$file" | grep -qx "  allow-remote: false" || exit 1
  done
  echo ok
'
The output should equal 'ok'
The status should be success
End

It 'renders 127.0.0.1 and allow-remote false by default on standalone hosts'
When run env -u CLIPROXY_HOST -u KUBERNETES_SERVICE_HOST -u CLIPROXY_ALLOW_REMOTE_MANAGEMENT bash -c "source '$TEMP_BIND/render_bind.sh'; render_bind_settings <'$TEMP_BIND/template.yaml'"
The output should include 'host: "127.0.0.1"'
The output should include '  allow-remote: false'
The output should include $'other-section:\n  allow-remote: true'
The status should be success
End

It 'renders 0.0.0.0 and allow-remote true automatically in Kubernetes pods'
When run env -u CLIPROXY_HOST -u CLIPROXY_ALLOW_REMOTE_MANAGEMENT KUBERNETES_SERVICE_HOST=10.96.0.1 bash -c "source '$TEMP_BIND/render_bind.sh'; render_bind_settings <'$TEMP_BIND/template.yaml'"
The output should include 'host: "0.0.0.0"'
The output should include '  allow-remote: true'
The status should be success
End

It 'honors explicit CLIPROXY_HOST and CLIPROXY_ALLOW_REMOTE_MANAGEMENT overrides'
When run env -u KUBERNETES_SERVICE_HOST CLIPROXY_HOST=0.0.0.0 CLIPROXY_ALLOW_REMOTE_MANAGEMENT=false bash -c "source '$TEMP_BIND/render_bind.sh'; render_bind_settings <'$TEMP_BIND/template.yaml'"
The output should include 'host: "0.0.0.0"'
The output should include '  allow-remote: false'
The status should be success
End

It 'rejects invalid CLIPROXY_ALLOW_REMOTE_MANAGEMENT values'
When run env -u KUBERNETES_SERVICE_HOST CLIPROXY_ALLOW_REMOTE_MANAGEMENT=yes bash -c "source '$TEMP_BIND/render_bind.sh'; render_bind_settings <'$TEMP_BIND/template.yaml'"
The status should be failure
The error should include 'CLIPROXY_ALLOW_REMOTE_MANAGEMENT must be true or false'
End

It 'keeps the systemd cliproxyapi unit loopback-bound by omitting CLIPROXY_HOST=0.0.0.0'
When run bash -c "sed -n '/systemd.user.services.cliproxyapi =/,/Install.WantedBy/p' '$PWD/home-manager/services/cliproxyapi/default.nix'"
The output should not include 'CLIPROXY_HOST=0.0.0.0'
The status should be success
End

It 'fails closed when binding non-loopback without CLIPROXY_API_KEY'
When run bash -c '
  home=$(mktemp -d)
  trap "rm -rf \"$home\"" EXIT
  mkdir -p "$home/.cli-proxy-api" "$home/dotfiles"
  printf "host: \"127.0.0.1\"\nport: 8317\n" >"$home/.cli-proxy-api/config.template.yaml"
  : >"$home/dotfiles/.env"
  sed -e "s|@objectstore_enabled@|false|" -e "s|@objectstore_prefix@||" -e "s|@aws@|false|g" \
    "$PWD/home-manager/services/cliproxyapi/scripts/common.sh" >"$home/common.sh"
  sed -e "s|@common@|$home/common.sh|" -e "s|@sed@|sed|g" -e "s|@awk@|awk|g" -e "s|@jq@|jq|g" \
    -e "s|@flock@|flock|g" -e "s|@aws@|false|g" "'"$SCRIPT"'" >"$home/start.sh"
  env -u CLIPROXY_API_KEY CLIPROXY_HOST=0.0.0.0 HOME="$home" bash "$home/start.sh" render
'
The status should be failure
The error should include 'CLIPROXY_API_KEY is required when binding non-loopback host'
End

It 'passes MANAGEMENT_PASSWORD to docker via environment instead of argv'
When run bash -c "grep -q -- '-e MANAGEMENT_PASSWORD \\\\' '$SCRIPT' && ! grep -q -- '-e MANAGEMENT_PASSWORD=' '$SCRIPT'"
The status should be success
End

It 'passes management key to curl via --config instead of Authorization header argv'
When run bash -c "! grep -q -- '-H \"Authorization: Bearer' '$SCRIPT' && grep -q -- '--config <(printf' '$SCRIPT'"
The status should be success
End

It 'uses only GKE render.sh-supported placeholders in start.sh'
When run bash -c "grep -oE '@[a-z0-9_]+@' '$SCRIPT' | sort -u"
The output should equal '@awk@
@aws@
@common@
@flock@
@jq@
@sed@'
The status should be success
End
End

Describe 'OPENROUTER_BASE_URL override'
It 'uses __OPENROUTER_BASE_URL__ placeholder for every OpenRouter provider in both templates'
When run bash -c '
  for file in config/cliproxyapi/config.tpl.yaml config/cliproxyapi/config.template.yaml; do
    count=$(grep -Fc '\''    base-url: "__OPENROUTER_BASE_URL__"'\'' "$file")
    [ "$count" -eq 7 ] || exit 1
    ! grep -Eq '\''^[^#]*base-url: "https://openrouter\.ai/api/v1"'\'' "$file" || exit 1
  done
'
The status should be success
End

It 'defaults __OPENROUTER_BASE_URL__ to https://openrouter.ai/api/v1 when unset or empty'
When run bash -c '
  source <(sed -n "/^render_secret_placeholders() {/,/^}/p" "'"$SCRIPT"'" | sed "s|@awk@|awk|g")
  out_unset=$(env -u OPENROUTER_BASE_URL bash -c "$(declare -f render_secret_placeholders); render_secret_placeholders" <<<"    base-url: \"__OPENROUTER_BASE_URL__\"")
  out_empty=$(OPENROUTER_BASE_URL="" render_secret_placeholders <<<"    base-url: \"__OPENROUTER_BASE_URL__\"")
  printf "%s\n%s\n" "$out_unset" "$out_empty"
'
The line 1 of output should equal '    base-url: "https://openrouter.ai/api/v1"'
The line 2 of output should equal '    base-url: "https://openrouter.ai/api/v1"'
The status should be success
End

It 'overrides __OPENROUTER_BASE_URL__ with Cloudflare AI Gateway URL and trims trailing slashes and newlines'
When run bash -c '
  source <(sed -n "/^render_secret_placeholders() {/,/^}/p" "'"$SCRIPT"'" | sed "s|@awk@|awk|g")
  OPENROUTER_BASE_URL=$'\''https://gateway.ai.cloudflare.com/v1/acct-123/cliproxy/openrouter///\r\n'\'' \
    render_secret_placeholders <<<"    base-url: \"__OPENROUTER_BASE_URL__\""
'
The output should equal '    base-url: "https://gateway.ai.cloudflare.com/v1/acct-123/cliproxy/openrouter"'
The status should be success
End

It 'injects cf-aig-authorization into all 7 OpenRouter providers when gateway URL and token are set'
When run bash -c '
  source <(sed -n "/^render_secret_placeholders() {/,/^}/p" "'"$SCRIPT"'" | sed "s|@awk@|awk|g")
  rendered=$(OPENROUTER_BASE_URL="https://gateway.ai.cloudflare.com/v1/acct-123/cliproxy/openrouter" \
    CLOUDFLARE_AI_GATEWAY_TOKEN=$'\''cf-token-123\r\n'\'' \
    render_secret_placeholders <"$PWD/config/cliproxyapi/config.template.yaml")
  count=$(grep -Fc '\''      cf-aig-authorization: "Bearer cf-token-123"'\'' <<<"$rendered")
  [ "$count" -eq 7 ] || { echo "expected 7 headers, got $count"; exit 1; }
  for provider in openrouter-presets openrouter-free openrouter-free-2 openrouter-free-3 openrouter-free-4 openrouter openrouter-free-fallback; do
    block=$(awk -v p="$provider" '\''
      $0 == "  - name: \"" p "\"" { active = 1; next }
      active && (/^  - name: "/ || /^[^ #]/) { exit }
      active { print }
    '\'' <<<"$rendered")
    grep -Fq '\''    headers:'\'' <<<"$block" || { echo "missing headers in $provider"; exit 1; }
    grep -Fq '\''      cf-aig-authorization: "Bearer cf-token-123"'\'' <<<"$block" || { echo "missing auth header in $provider"; exit 1; }
  done
  # Ensure non-OpenRouter providers (e.g. opencode) are not given cf-aig-authorization
  opencode_block=$(awk '\''
    $0 == "  - name: \"opencode\"" { active = 1; next }
    active && (/^  - name: "/ || /^[^ #]/) { exit }
    active { print }
  '\'' <<<"$rendered")
  ! grep -Fq '\''cf-aig-authorization'\'' <<<"$opencode_block" || { echo "unexpected auth header in opencode"; exit 1; }
'
The status should be success
End

It 'preserves existing headers on OpenRouter providers when injecting cf-aig-authorization'
When run bash -c '
  source <(sed -n "/^render_secret_placeholders() {/,/^}/p" "'"$SCRIPT"'" | sed "s|@awk@|awk|g")
  OPENROUTER_API_KEY="test-or-key" \
    OPENROUTER_BASE_URL="https://gateway.ai.cloudflare.com/v1/acct-123/cliproxy/openrouter" \
    CLOUDFLARE_AI_GATEWAY_TOKEN="cf-token-abc" \
    render_secret_placeholders <<'\''YAML'\''
openai-compatibility:
  - name: "openrouter"
    priority: 100
    base-url: "__OPENROUTER_BASE_URL__"
    headers:
      HTTP-Referer: "https://example.com"
      X-Title: "CLIProxy"
    api-key-entries:
      - api-key: "__OPENROUTER_API_KEY__"
YAML
'
The output should equal 'openai-compatibility:
  - name: "openrouter"
    priority: 100
    base-url: "https://gateway.ai.cloudflare.com/v1/acct-123/cliproxy/openrouter"
    headers:
      cf-aig-authorization: "Bearer cf-token-abc"
      HTTP-Referer: "https://example.com"
      X-Title: "CLIProxy"
    api-key-entries:
      - api-key: "test-or-key"'
The status should be success
End

It 'omits cf-aig-authorization when token is unset or base URL is not Cloudflare AI Gateway'
When run bash -c '
  source <(sed -n "/^render_secret_placeholders() {/,/^}/p" "'"$SCRIPT"'" | sed "s|@awk@|awk|g")
  out_no_token=$(env -u CLOUDFLARE_AI_GATEWAY_TOKEN OPENROUTER_BASE_URL="https://gateway.ai.cloudflare.com/v1/acct-123/cliproxy/openrouter" \
    bash -c "$(declare -f render_secret_placeholders); render_secret_placeholders" <"$PWD/config/cliproxyapi/config.template.yaml")
  out_default_url=$(env -u OPENROUTER_BASE_URL CLOUDFLARE_AI_GATEWAY_TOKEN="cf-token-123" \
    bash -c "$(declare -f render_secret_placeholders); render_secret_placeholders" <"$PWD/config/cliproxyapi/config.template.yaml")
  ! grep -Fq "cf-aig-authorization" <<<"$out_no_token" || { echo "injected without token"; exit 1; }
  ! grep -Fq "cf-aig-authorization" <<<"$out_default_url" || { echo "injected for non-gateway URL"; exit 1; }
'
The status should be success
End

It 'mounts config.yaml read-write in docker so management API updates persist'
When run bash -c '
  grep -Fq -- "-v \"\$CONFIG:/CLIProxyAPI/config.yaml\"" "'"$SCRIPT"'" &&
  ! grep -Fq -- "/CLIProxyAPI/config.yaml:ro" "'"$SCRIPT"'"
'
The status should be success
End
End

End
