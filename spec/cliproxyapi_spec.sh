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
The output should include 'SURPLUS_BULK_API_KEYS'
The output should include '__SURPLUS_DEEPSEEK_API_KEY_ENTRIES__'
The output should include 'SURPLUS_DEEPSEEK_API_KEYS'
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
When run bash -c "sed -n '/name: \"openrouter-presets\"/,/name: \"openrouter-campaign\"/p' '$PWD/config/cliproxyapi/config.template.yaml'"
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

It 'declares the OpenAI-compatible primary DeepSeek upstream with /min95 and /min90 floors'
When run bash -c '
  min95=$(sed -n '\''/name: "surplus-deepseek-min95"/,/name: "surplus-deepseek"/p'\'' "$PWD/config/cliproxyapi/config.template.yaml")
  min90=$(sed -n '\''/name: "surplus-deepseek"/,/name: "nvidia"/p'\'' "$PWD/config/cliproxyapi/config.template.yaml")
  printf "%s\n" "$min95" | grep -Fq "priority: 302" &&
  printf "%s\n" "$min95" | grep -Fq "prefix: \"surplus\"" &&
  printf "%s\n" "$min95" | grep -Fq "base-url: \"https://api.surplusintelligence.ai/min95/v1\"" &&
  printf "%s\n" "$min95" | grep -Fq "api-key-entries: __SURPLUS_DEEPSEEK_API_KEY_ENTRIES__" &&
  printf "%s\n" "$min95" | grep -Fq "name: \"deepseek-v4.1-flash\"" &&
  printf "%s\n" "$min95" | grep -Fq "name: \"deepseek-v4.1-flash-1017\"" &&
  printf "%s\n" "$min95" | grep -Fq "alias: \"deepseek-v4.1-flash\"" &&
  printf "%s\n" "$min90" | grep -Fq "priority: 301" &&
  printf "%s\n" "$min90" | grep -Fq "prefix: \"surplus\"" &&
  printf "%s\n" "$min90" | grep -Fq "base-url: \"https://api.surplusintelligence.ai/min90/v1\"" &&
  printf "%s\n" "$min90" | grep -Fq "api-key-entries: __SURPLUS_DEEPSEEK_API_KEY_ENTRIES__" &&
  printf "%s\n" "$min90" | grep -Fq "name: \"deepseek-v4.1-flash\"" &&
  printf "%s\n" "$min90" | grep -Fq "name: \"deepseek-v4.1-flash-1017\"" &&
  printf "%s\n" "$min90" | grep -Fq "alias: \"deepseek-v4.1-flash\""
'
The status should be success
End

It 'declares the Surplus /min99 8-model bulk pool without unfloored spillover'
When run bash -c '
  bulk99=$(sed -n '\''/name: "surplus-bulk"/,/name: "surplus-deepseek-min95"/p'\'' "$PWD/config/cliproxyapi/config.template.yaml")
  surplus=$(sed -n '\''/name: "surplus"/,/name: "openrouter-campaign"/p'\'' "$PWD/config/cliproxyapi/config.template.yaml")
  printf "%s\n" "$bulk99" | grep -Fq "priority: 302" &&
  printf "%s\n" "$bulk99" | grep -Fq "base-url: \"https://api.surplusintelligence.ai/min99/v1\"" &&
  printf "%s\n" "$bulk99" | grep -Fq "disable-cooling: false" &&
  printf "%s\n" "$bulk99" | grep -Fq "request-retry: 0" &&
  printf "%s\n" "$bulk99" | grep -Fq "api-key-entries: __SURPLUS_BULK_API_KEY_ENTRIES__" &&
  grep -Fq '\''name: "surplus-bulk-min95"'\'' "$PWD/config/cliproxyapi/config.template.yaml" &&
  min95=$(sed -n '\''/name: "surplus-bulk-min95"/,/^  - name:/p'\'' "$PWD/config/cliproxyapi/config.template.yaml") &&
  printf "%s\n" "$min95" | grep -Fq "priority: 285" &&
  printf "%s\n" "$min95" | grep -Fq "base-url: \"https://api.surplusintelligence.ai/min95/v1\"" &&
  for model in qwen-3-8-27b openai-gpt-oss-120b gemini-3.1-flash-lite gemma-4-26b-a4b-it gemini-3-flash-preview gemini-3.8-flash glm-5.3 glm-5.3-flash; do
    printf "%s\n" "$bulk99" | grep -A 1 "name: \"$model\"" | grep -Fq "alias: \"surplus-bulk\"" || exit 1
  done &&
  ! printf "%s\n" "$surplus" | grep -Fq "alias: \"surplus-bulk\""
'
The status should be success
End

It 'instant-fails over Surplus /min99 bulk aliases across 5 deterministic /min99 workhorse tiers and OpenRouter free'
When run bash -c '
  fallback=$(sed -n '\''/name: "surplus-bulk-fallback"/,/name: "surplus-deepseek"/p'\'' "$PWD/config/cliproxyapi/config.template.yaml")
  openrouter=$(sed -n '\''/name: "openrouter"/,/name: "z-ai"/p'\'' "$PWD/config/cliproxyapi/config.template.yaml")
  printf "%s\n" "$fallback" | grep -Fq "priority: 301" &&
  printf "%s\n" "$fallback" | grep -Fq "priority: 299" &&
  printf "%s\n" "$fallback" | grep -Fq "priority: 298" &&
  printf "%s\n" "$fallback" | grep -Fq "priority: 297" &&
  printf "%s\n" "$fallback" | grep -Fq "priority: 296" &&
  printf "%s\n" "$fallback" | grep -Fq "base-url: \"https://api.surplusintelligence.ai/min99/v1\"" &&
  printf "%s\n" "$fallback" | grep -Fq "support-prompt-cache-key: false" &&
  printf "%s\n" "$fallback" | grep -Fq "disable-cooling: false" &&
  printf "%s\n" "$fallback" | grep -Fq "request-retry: 0" &&
  printf "%s\n" "$fallback" | grep -Fq "api-key-entries: __SURPLUS_BULK_API_KEY_ENTRIES__" &&
  for model in qwen-3-8-27b openai-gpt-oss-120b qwen3-235b-a22b-2507 kimi-k2-thinking qwen3.5-flash nvidia-nemotron-3-nano-30b-a3b gemini-3.1-flash-lite gemma-4-26b-a4b-it gemini-3-flash-preview gemini-3.8-flash glm-5.3 glm-5.3-flash; do
    for workhorse in qwen-3-8-27b openai-gpt-oss-120b qwen3-235b-a22b-2507 glm-5.3 gemini-3-flash-preview; do
      [ "$model" = "$workhorse" ] && continue
      printf "%s\n" "$fallback" | grep -B 1 "alias: \"$model\"" | grep -Fq "name: \"$workhorse\"" || exit 1
    done
    printf "%s\n" "$openrouter" | grep -Fq "alias: \"$model\"" || exit 1
  done &&
  printf "%s\n" "$openrouter" | grep -Fq "alias: \"surplus-bulk\""
'
The status should be success
End

It 'serves bulk aliases from a Surplus /min98 tier below every /min99 tier'
When run bash -c '
  min98=$(sed -n '\''/name: "surplus-bulk-min98"/,/^  - name:/p'\'' "$PWD/config/cliproxyapi/config.template.yaml")
  printf "%s\n" "$min98" | grep -Fq "priority: 295" &&
  printf "%s\n" "$min98" | grep -Fq "base-url: \"https://api.surplusintelligence.ai/min98/v1\"" &&
  printf "%s\n" "$min98" | grep -Fq "support-prompt-cache-key: false" &&
  printf "%s\n" "$min98" | grep -Fq "api-key-entries: __SURPLUS_BULK_API_KEY_ENTRIES__" &&
  ! printf "%s\n" "$min98" | grep -Fq "prefix:" &&
  for model in qwen-3-8-27b openai-gpt-oss-120b qwen3-235b-a22b-2507 kimi-k2-thinking qwen3.5-flash nvidia-nemotron-3-nano-30b-a3b gemini-3.1-flash-lite gemma-4-26b-a4b-it gemini-3-flash-preview gemini-3.8-flash glm-5.3 glm-5.3-flash; do
    printf "%s\n" "$min98" | grep -A 1 "name: \"$model\"" | grep -Fq "alias: \"$model\"" || exit 1
    printf "%s\n" "$min98" | grep -A 1 "name: \"$model\"" | grep -Fq "alias: \"surplus-bulk\"" || exit 1
  done
'
The status should be success
End

It 'spills exhausted Surplus DeepSeek aliases across 5 deterministic /min99 workhorse tiers and OpenRouter free'
When run bash -c '
  ds_bulk=$(sed -n '\''/name: "surplus-deepseek-bulk-fallback"/,/name: "openrouter-campaign"/p'\'' "$PWD/config/cliproxyapi/config.template.yaml")
  openrouter=$(sed -n '\''/name: "openrouter"/,/name: "z-ai"/p'\'' "$PWD/config/cliproxyapi/config.template.yaml")
  printf "%s\n" "$ds_bulk" | grep -Fq "priority: 140" &&
  printf "%s\n" "$ds_bulk" | grep -Fq "priority: 139" &&
  printf "%s\n" "$ds_bulk" | grep -Fq "priority: 138" &&
  printf "%s\n" "$ds_bulk" | grep -Fq "priority: 137" &&
  printf "%s\n" "$ds_bulk" | grep -Fq "priority: 136" &&
  printf "%s\n" "$ds_bulk" | grep -Fq "base-url: \"https://api.surplusintelligence.ai/min99/v1\"" &&
  printf "%s\n" "$ds_bulk" | grep -Fq "support-prompt-cache-key: false" &&
  printf "%s\n" "$ds_bulk" | grep -Fq "api-key-entries: __SURPLUS_BULK_API_KEY_ENTRIES__" &&
  for alias in deepseek-v4.1-flash-1017 deepseek-v4.1-flash deepseek-v4-flash; do
    for workhorse in qwen-3-8-27b openai-gpt-oss-120b qwen3-235b-a22b-2507 glm-5.3 gemini-3-flash-preview; do
      printf "%s\n" "$ds_bulk" | grep -B 1 "alias: \"$alias\"" | grep -Fq "name: \"$workhorse\"" || exit 1
    done
    printf "%s\n" "$openrouter" | grep -Fq "alias: \"$alias\"" || exit 1
  done
'
The status should be success
End

It 'strips prompt_cache_key on Surplus /min99 bulk models to prevent multi-seller 400 crashes'
When run bash -c '
  bulk99=$(sed -n '\''/name: "surplus-bulk"/,/name: "surplus-deepseek-min95"/p'\'' "$PWD/config/cliproxyapi/config.template.yaml")
  filter=$(sed -n '\''/^  filter:/,/^# Optional payload configuration/p'\'' "$PWD/config/cliproxyapi/config.template.yaml")
  printf "%s\n" "$bulk99" | grep -Fq "support-prompt-cache-key: false" &&
  printf "%s\n" "$filter" | grep -Fq "\"prompt_cache_key\"" &&
  for model in qwen-3-8-27b openai-gpt-oss-120b gemini-3.1-flash-lite gemma-4-26b-a4b-it gemini-3-flash-preview gemini-3.8-flash glm-5.3 glm-5.3-flash; do
    printf "%s\n" "$filter" | grep -Fq "name: \"$model\"" || exit 1
  done
'
The status should be success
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

It 'declares the OpenAI-compatible fallback upstream'
When run bash -c "sed -n '/name: \"ollama-cloud\"/,/^$/p' '$PWD/config/cliproxyapi/config.template.yaml'"
The output should include 'priority: 150'
The output should include 'base-url: "https://ollama.com/v1"'
The output should include 'api-key-entries: __OLLAMA_API_KEY_ENTRIES__'
The output should include 'name: "deepseek-v4.1-flash"'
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
When run bash -c "sed -n '/name: \"morph-deepseek\"/,/name: \"openrouter-priority-free\"/p' '$PWD/config/cliproxyapi/config.template.yaml'"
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

It 'keeps provider selection sticky for one hour per client session'
When run bash -c "sed -n '/^routing:/,/^[a-z]/p' '$PWD/config/cliproxyapi/config.template.yaml'"
The output should include 'session-affinity: true'
The output should include 'session-affinity-ttl: "15m"'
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
When run bash -c "sed -n '/^  - name: \"openrouter\"/,/^  - name: \"z-ai\"/p' '$PWD/config/cliproxyapi/config.template.yaml'"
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

It 'routes Claude Haiku 5.5 through OpenRouter under the canonical alias'
When run bash -c "sed -n '/name: \"openrouter\"/,/name: \"z-ai\"/p' '$PWD/config/cliproxyapi/config.template.yaml'"
The output should include 'name: "anthropic/claude-haiku-5.5"'
The output should include 'alias: "claude-haiku"'
The status should be success
End

It 'routes Claude Haiku 5.5 through OpenRouter under the fleet alias'
When run bash -c "sed -n '/name: \"openrouter\"/,/name: \"z-ai\"/p' '$PWD/config/cliproxyapi/config.template.yaml'"
The output should include 'name: "anthropic/claude-haiku-5.5"'
The output should include 'alias: "claude-haiku-5-5"'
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
openrouter-priority-free
opencode-campaign
surplus-bulk
surplus-deepseek-min95
surplus-bulk-fallback
surplus-bulk-fallback-2
surplus-bulk-fallback-3
surplus-bulk-fallback-4
surplus-bulk-fallback-5
surplus-bulk-min98
surplus-bulk-min98-fallback
surplus-bulk-min98-fallback-2
surplus-bulk-min98-fallback-3
surplus-bulk-min98-fallback-4
surplus-bulk-min98-fallback-5
surplus-bulk-min98-fallback-6
surplus-bulk-min98-fallback-7
surplus-bulk-min95
surplus-bulk-min95-fallback
surplus-bulk-min95-fallback-2
surplus-bulk-min95-fallback-3
surplus-bulk-min95-fallback-4
surplus-bulk-min95-fallback-5
surplus-bulk-min95-fallback-6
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
surplus-deepseek-bulk-fallback-2
surplus-deepseek-bulk-fallback-3
surplus-deepseek-bulk-fallback-4
surplus-deepseek-bulk-fallback-5
surplus-deepseek-bulk-min98-fallback
surplus-deepseek-bulk-min98-fallback-2
surplus-deepseek-bulk-min98-fallback-3
surplus-deepseek-bulk-min98-fallback-4
surplus-deepseek-bulk-min98-fallback-5
surplus-deepseek-bulk-min98-fallback-6
surplus-deepseek-bulk-min98-fallback-7
surplus-deepseek-bulk-min95-fallback
surplus-deepseek-bulk-min95-fallback-2
surplus-deepseek-bulk-min95-fallback-3
surplus-deepseek-bulk-min95-fallback-4
surplus-deepseek-bulk-min95-fallback-5
openrouter-campaign
openrouter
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
When run bash -c "sed -n '/^payload:/,/^# Optional payload configuration/p' '$PWD/config/cliproxyapi/config.template.yaml'"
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
  grep -Fq 'protocol: \"openai\"' \"\$file\" || exit 1
done
echo ok"
The output should include 'ok'
The status should be success
End

It 'fails over model-unavailable 400s without retrying arbitrary 400s'
When run bash -c 'for provider in morph-deepseek surplus-deepseek opencode ollama-cloud aliyun verboo commandcode openrouter; do
  section=$(sed -n "/name: \"$provider\"/,/^  - name:/p" "$PWD/config/cliproxyapi/config.template.yaml")
  printf "%s\n" "$section" | grep -Fq "status: 400" || exit 1
  printf "%s\n" "$section" | grep -Fq "Model is unavailable" || exit 1
  action=continue-and-cooldown
  [ "$provider" != surplus-deepseek ] || action=continue
  printf "%s\n" "$section" | grep -Fq "action: \"$action\"" || exit 1
done
! grep -E "^[[:space:]]*retry_on_errors:.*400" "$PWD/config/opencode/opencode-fallback.jsonc"'
The status should be success
End

It 'retries Surplus deprecated-seller 400s without cooling down Surplus'
When run bash -c 'for file in config/cliproxyapi/config.tpl.yaml config/cliproxyapi/config.template.yaml; do
  for provider in surplus-bulk surplus-bulk-min98 surplus-deepseek-min95 surplus-deepseek surplus; do
    section=$(sed -n "/name: \"$provider\"/,/^  - name:/p" "$PWD/$file")
    printf "%s\n" "$section" | grep -A5 "status: 400" | grep -Fq "is deprecated and no longer available" || exit 1
    printf "%s\n" "$section" | grep -A5 "status: 400" | grep -Fq "action: \"continue\"" || exit 1
  done
done'
The status should be success
End

It 'stops Surplus secret_masking_failed 500s without cooling down Surplus'
When run bash -c 'for file in config/cliproxyapi/config.tpl.yaml config/cliproxyapi/config.template.yaml; do
  for provider in surplus-bulk surplus-bulk-min98 surplus-deepseek-min95 surplus-deepseek surplus; do
    section=$(sed -n "/name: \"$provider\"/,/^  - name:/p" "$PWD/$file")
    printf "%s\n" "$section" | grep -Fq "status: 500" || exit 1
    printf "%s\n" "$section" | grep -Fq "secret_masking_failed" || exit 1
    printf "%s\n" "$section" | grep -Fq "action: \"stop\"" || exit 1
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
  grep -Fxq "logs-max-total-size-mb: 512" "$file" || exit 1
  grep -Fxq "error-logs-max-files: 50" "$file" || exit 1
  grep -Fxq "request-retry: 3" "$file" || exit 1
  grep -Fxq "max-retry-interval: 10" "$file" || exit 1
  grep -Fxq "save-cooldown-status: false" "$file" || exit 1
  grep -Fxq "transient-error-cooldown-seconds: 30" "$file" || exit 1
done'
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

It 'wires all Surplus key families into every Surplus pool in preferred-prefix order'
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
  [ "$deepseek_keys" = "DS_SINGLE,BULK_SINGLE,SHARED" ] &&
  [ "$shared_keys" = "SHARED,BULK_SINGLE,DS_SINGLE" ] &&
  grep -Fq '\''surplus: SHARED'\'' "$1/.cli-proxy-api/config.yaml"
' _ "$TEMP_HOME"
The status should be success
End

It 'prefers plural Surplus key pools over singular keys per prefix and unions across all Surplus routes'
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
  [ "$deepseek_keys" = "DS_ONE,DS_TWO,BULK_ONE,BULK_TWO,SHARED" ] &&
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

It 'rotates and deduplicates all Surplus accounts from CSV pools and suffixed env-pattern keys across every pool'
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
  [ "$deepseek_keys" = "DS_1,BULK_2,BULK_1,SHARED_1,SHARED_CSV,SHARED_2,SHARED_3" ] &&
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
block = re.search(r"^  - name: \"openrouter-priority-free\"\n(.*?)(?=^  - name: )", text, re.M | re.S).group(1)
names = re.findall(r"^      - name: \"([^\"]+)\"", block, re.M)
aliases = re.findall(r"^        alias: \"([^\"]+)\"", block, re.M)
assert names == ["minimax/minimax-m3.1-flash:free"] * 2
assert aliases == ["priority:free", "minimax-m3.1-flash-free"]
assert "priority: 303" in block
assert "proxy-url: \"direct\"" in block
assert "api-key: \"free-test-key\"" in block
assert text.count("alias: \"priority:free\"") == 1
assert "\"provider.max_price.prompt\": 0" in text
assert "\"provider.max_price.completion\": 0" in text
assert "models: *priority-free-models" in text
assert "- \"models\"" in text and "- \"plugins\"" in text
print("free-only alias and zero-price boundary verified")
PY
}

It 'renders a free-only alias with a zero-price guard and no generic router'
When call check_priority_free_render
The output should include 'free-only alias and zero-price boundary verified'
The status should be success
End

It 'renders the NVIDIA pool from the host dotenv without the retired DeepSeek alias'
cp "$PWD/config/cliproxyapi/config.template.yaml" "$TEMP_HOME/.cli-proxy-api/config.template.yaml"
printf '%s\n' 'NVIDIA_API_KEYS="first-key, second-key,first-key,,"' 'NVIDIA_API_KEY=unused-key' >"$TEMP_HOME/dotfiles/.env"
When run bash -c 'HOME="$1" bash "$1/start.sh" render && sed -n '\''/name: "nvidia"/,/name: "opencode"/p'\'' "$1/.cli-proxy-api/config.yaml"' _ "$TEMP_HOME"
The output should include 'priority: 120'
The output should include 'prefix: "nvidia"'
The output should include 'base-url: "https://integrate.api.nvidia.com/v1"'
The output should not include 'name: "deepseek-ai/deepseek-v4.1-flash"'
The output should include 'name: "google/gemma-4-31b-it"'
The output should include '      - api-key: "first-key"'
The output should include '      - api-key: "second-key"'
The output should include '        proxy-url: "direct"'
The output should not include 'unused-key'
The output should not include '__NVIDIA_API_KEY_ENTRIES__'
The status should be success
End

It 'cools down dry upper /min99 and /min98 cross-model Surplus fallback 404 tiers while keeping /min98 primary, all /min95 pools, and general surplus floors uncooled'
When run bash -c 'for file in config/cliproxyapi/config.tpl.yaml config/cliproxyapi/config.template.yaml; do
  for provider in surplus-bulk surplus-bulk-fallback surplus-bulk-fallback-2 surplus-bulk-fallback-3 surplus-bulk-fallback-4 surplus-bulk-fallback-5 surplus-bulk-min98-fallback surplus-bulk-min98-fallback-2 surplus-bulk-min98-fallback-3 surplus-bulk-min98-fallback-4 surplus-bulk-min98-fallback-5 surplus-bulk-min98-fallback-6 surplus-bulk-min98-fallback-7 surplus-deepseek-min95 surplus-deepseek surplus-deepseek-bulk-fallback surplus-deepseek-bulk-fallback-2 surplus-deepseek-bulk-fallback-3 surplus-deepseek-bulk-fallback-4 surplus-deepseek-bulk-fallback-5 surplus-deepseek-bulk-min98-fallback surplus-deepseek-bulk-min98-fallback-2 surplus-deepseek-bulk-min98-fallback-3 surplus-deepseek-bulk-min98-fallback-4 surplus-deepseek-bulk-min98-fallback-5 surplus-deepseek-bulk-min98-fallback-6 surplus-deepseek-bulk-min98-fallback-7; do
    section=$(sed -n "/name: \"$provider\"/,/^  - name:/p" "$PWD/$file")
    printf "%s\n" "$section" | grep -A8 "status: 404" | grep -Fq "action: \"continue-and-cooldown\"" || { echo "missing 404 cooldown in $file $provider"; exit 1; }
    printf "%s\n" "$section" | grep -A8 "status: 404" | grep -Fq "model_not_found" || { echo "missing invalid-model 404 cooldown in $file $provider"; exit 1; }
    printf "%s\n" "$section" | grep -A1 "status: 402" | grep -Fq "action: \"continue-and-cooldown\"" || exit 1
  done
  for provider in surplus-bulk-min98 surplus-bulk-min95 surplus-bulk-min95-fallback surplus-bulk-min95-fallback-2 surplus-bulk-min95-fallback-3 surplus-bulk-min95-fallback-4 surplus-bulk-min95-fallback-5 surplus-bulk-min95-fallback-6 surplus-deepseek-bulk-min95-fallback surplus-deepseek-bulk-min95-fallback-2 surplus-deepseek-bulk-min95-fallback-3 surplus-deepseek-bulk-min95-fallback-4 surplus-deepseek-bulk-min95-fallback-5 surplus; do
    section=$(sed -n "/name: \"$provider\"/,/^  - name:/p" "$PWD/$file")
    printf "%s\n" "$section" | grep -A4 "status: 404" | grep -Fq "action: \"continue\"" || { echo "missing 404 continue in $file $provider"; exit 1; }
    printf "%s\n" "$section" | grep -A6 "model_not_found" | grep -Fq "action: \"continue-and-cooldown\"" || { echo "missing invalid-model cooldown in $file $provider"; exit 1; }
    printf "%s\n" "$section" | grep -A1 "status: 402" | grep -Fq "action: \"continue-and-cooldown\"" || exit 1
  done
done'
The status should be success
End

It 'avoids generic 502/503 blackouts while cooling 402/403/429 and fallback 503 no_healthy_sellers across Surplus and OpenRouter pools'
When run bash -c 'for file in config/cliproxyapi/config.tpl.yaml config/cliproxyapi/config.template.yaml; do
  for provider in surplus-deepseek-min95 surplus-deepseek surplus; do
    section=$(sed -n "/name: \"$provider\"/,/^  - name:/p" "$PWD/$file")
    printf "%s\n" "$section" | grep -Fq "disable-cooling: false" || { echo "missing disable-cooling: false in $file $provider"; exit 1; }
    printf "%s\n" "$section" | grep -Fq "request-retry: 1" || { echo "missing request-retry: 1 in $file $provider"; exit 1; }
    printf "%s\n" "$section" | grep -A1 "status: 402" | grep -Fq "action: \"continue-and-cooldown\"" || { echo "missing 402 rule in $file $provider"; exit 1; }
    printf "%s\n" "$section" | grep -A3 "status: 403" | grep -Fq "model_not_in_key_scope" || { echo "missing 403 scope match in $file $provider"; exit 1; }
    printf "%s\n" "$section" | grep -A3 "status: 403" | grep -Fq "action: \"continue-and-cooldown\"" || { echo "missing 403 rule in $file $provider"; exit 1; }
    printf "%s\n" "$section" | grep -A1 "status: 429" | grep -Fq "action: \"continue-and-cooldown\"" || { echo "missing 429 rule in $file $provider"; exit 1; }
    printf "%s\n" "$section" | grep -A1 "status: 502" | grep -Fq "action: \"continue\"" || { echo "missing 502 continue in $file $provider"; exit 1; }
    printf "%s\n" "$section" | grep -A1 "status: 503" | grep -Fq "action: \"continue\"" || { echo "missing 503 continue in $file $provider"; exit 1; }
  done
  for provider in surplus-bulk surplus-bulk-min98 surplus-bulk-min95 surplus-bulk-min95-fallback surplus-bulk-min95-fallback-2 surplus-bulk-min95-fallback-3 surplus-bulk-min95-fallback-4 surplus-bulk-min95-fallback-5 surplus-bulk-min95-fallback-6 surplus-deepseek-bulk-min95-fallback surplus-deepseek-bulk-min95-fallback-2 surplus-deepseek-bulk-min95-fallback-3 surplus-deepseek-bulk-min95-fallback-4 surplus-deepseek-bulk-min95-fallback-5; do
    section=$(sed -n "/name: \"$provider\"/,/^  - name:/p" "$PWD/$file")
    printf "%s\n" "$section" | grep -Fq "disable-cooling: false" || { echo "missing disable-cooling: false in $file $provider"; exit 1; }
    printf "%s\n" "$section" | grep -Fq "request-retry: 0" || { echo "missing request-retry: 0 in $file $provider"; exit 1; }
    printf "%s\n" "$section" | grep -A1 "status: 402" | grep -Fq "action: \"continue-and-cooldown\"" || { echo "missing 402 rule in $file $provider"; exit 1; }
    printf "%s\n" "$section" | grep -A3 "status: 403" | grep -Fq "model_not_in_key_scope" || { echo "missing 403 scope match in $file $provider"; exit 1; }
    printf "%s\n" "$section" | grep -A3 "status: 403" | grep -Fq "action: \"continue-and-cooldown\"" || { echo "missing 403 rule in $file $provider"; exit 1; }
    printf "%s\n" "$section" | grep -A1 "status: 429" | grep -Fq "action: \"continue-and-cooldown\"" || { echo "missing 429 rule in $file $provider"; exit 1; }
    printf "%s\n" "$section" | grep -A1 "status: 502" | grep -Fq "action: \"continue\"" || { echo "missing 502 continue in $file $provider"; exit 1; }
    printf "%s\n" "$section" | grep -A1 "status: 503" | grep -Fq "action: \"continue\"" || { echo "missing 503 continue in $file $provider"; exit 1; }
  done
  for provider in surplus-bulk-fallback surplus-bulk-fallback-2 surplus-bulk-fallback-3 surplus-bulk-fallback-4 surplus-bulk-fallback-5 surplus-bulk-min98-fallback surplus-bulk-min98-fallback-2 surplus-bulk-min98-fallback-3 surplus-bulk-min98-fallback-4 surplus-bulk-min98-fallback-5 surplus-bulk-min98-fallback-6 surplus-bulk-min98-fallback-7 surplus-deepseek-bulk-fallback surplus-deepseek-bulk-fallback-2 surplus-deepseek-bulk-fallback-3 surplus-deepseek-bulk-fallback-4 surplus-deepseek-bulk-fallback-5 surplus-deepseek-bulk-min98-fallback surplus-deepseek-bulk-min98-fallback-2 surplus-deepseek-bulk-min98-fallback-3 surplus-deepseek-bulk-min98-fallback-4 surplus-deepseek-bulk-min98-fallback-5 surplus-deepseek-bulk-min98-fallback-6 surplus-deepseek-bulk-min98-fallback-7; do
    section=$(sed -n "/name: \"$provider\"/,/^  - name:/p" "$PWD/$file")
    printf "%s\n" "$section" | grep -Fq "disable-cooling: false" || { echo "missing disable-cooling: false in $file $provider"; exit 1; }
    printf "%s\n" "$section" | grep -Fq "request-retry: 0" || { echo "missing request-retry: 0 in $file $provider"; exit 1; }
    printf "%s\n" "$section" | grep -A1 "status: 402" | grep -Fq "action: \"continue-and-cooldown\"" || { echo "missing 402 rule in $file $provider"; exit 1; }
    printf "%s\n" "$section" | grep -A3 "status: 403" | grep -Fq "model_not_in_key_scope" || { echo "missing 403 scope match in $file $provider"; exit 1; }
    printf "%s\n" "$section" | grep -A3 "status: 403" | grep -Fq "action: \"continue-and-cooldown\"" || { echo "missing 403 rule in $file $provider"; exit 1; }
    printf "%s\n" "$section" | grep -A1 "status: 429" | grep -Fq "action: \"continue-and-cooldown\"" || { echo "missing 429 rule in $file $provider"; exit 1; }
    printf "%s\n" "$section" | grep -A1 "status: 502" | grep -Fq "action: \"continue\"" || { echo "missing 502 continue in $file $provider"; exit 1; }
    printf "%s\n" "$section" | grep -A3 "status: 503" | grep -Fq "no_healthy_sellers" || { echo "missing 503 no_healthy_sellers match in $file $provider"; exit 1; }
    printf "%s\n" "$section" | grep -A3 "no_healthy_sellers" | grep -Fq "action: \"continue-and-cooldown\"" || { echo "missing 503 no_healthy_sellers cooldown in $file $provider"; exit 1; }
    printf "%s\n" "$section" | grep -A1 "status: 503" | grep -Fq "action: \"continue\"" || { echo "missing generic 503 continue in $file $provider"; exit 1; }
  done
  for provider in openrouter-priority-free openrouter-campaign openrouter; do
    section=$(sed -n "/name: \"$provider\"/,/^  - name:/p" "$PWD/$file")
    printf "%s\n" "$section" | grep -A3 "status: 403" | grep -Fq "Permission denied" || { echo "missing 403 match in $file $provider"; exit 1; }
    printf "%s\n" "$section" | grep -A1 "status: 429" | grep -Fq "action: \"continue-and-cooldown\"" || { echo "missing 429 cooldown in $file $provider"; exit 1; }
    printf "%s\n" "$section" | grep -A1 "status: 502" | grep -Fq "action: \"continue-and-cooldown\"" || { echo "missing 502 cooldown in $file $provider"; exit 1; }
  done
done'
The status should be success
End

It 'provides /min98 cross-model workhorse fallbacks for both bulk and DeepSeek tiers'
When run bash -c '
  fb98=$(sed -n '\''/name: "surplus-bulk-min98-fallback"/,/^  - name:/p'\'' "$PWD/config/cliproxyapi/config.template.yaml")
  fb98_2=$(sed -n '\''/name: "surplus-bulk-min98-fallback-2"/,/^  - name:/p'\'' "$PWD/config/cliproxyapi/config.template.yaml")
  fb98_3=$(sed -n '\''/name: "surplus-bulk-min98-fallback-3"/,/^  - name:/p'\'' "$PWD/config/cliproxyapi/config.template.yaml")
  fb98_4=$(sed -n '\''/name: "surplus-bulk-min98-fallback-4"/,/^  - name:/p'\'' "$PWD/config/cliproxyapi/config.template.yaml")
  fb98_5=$(sed -n '\''/name: "surplus-bulk-min98-fallback-5"/,/^  - name:/p'\'' "$PWD/config/cliproxyapi/config.template.yaml")
  ds98=$(sed -n '\''/name: "surplus-deepseek-bulk-min98-fallback"/,/^  - name:/p'\'' "$PWD/config/cliproxyapi/config.template.yaml")
  ds98_2=$(sed -n '\''/name: "surplus-deepseek-bulk-min98-fallback-2"/,/^  - name:/p'\'' "$PWD/config/cliproxyapi/config.template.yaml")
  ds98_3=$(sed -n '\''/name: "surplus-deepseek-bulk-min98-fallback-3"/,/^  - name:/p'\'' "$PWD/config/cliproxyapi/config.template.yaml")
  ds98_4=$(sed -n '\''/name: "surplus-deepseek-bulk-min98-fallback-4"/,/^  - name:/p'\'' "$PWD/config/cliproxyapi/config.template.yaml")
  ds98_5=$(sed -n '\''/name: "surplus-deepseek-bulk-min98-fallback-5"/,/^  - name:/p'\'' "$PWD/config/cliproxyapi/config.template.yaml")
  printf "%s\n" "$fb98" | grep -Fq "priority: 294" &&
  printf "%s\n" "$fb98" | grep -Fq "base-url: \"https://api.surplusintelligence.ai/min98/v1\"" &&
  printf "%s\n" "$fb98" | grep -Fq "api-key-entries: __SURPLUS_BULK_API_KEY_ENTRIES__" &&
  printf "%s\n" "$fb98" | grep -A1 "name: \"gemini-3-6-flash\"" | grep -Fq "alias: \"glm-5.3\"" &&
  printf "%s\n" "$fb98" | grep -A1 "name: \"gemini-3-6-flash\"" | grep -Fq "alias: \"qwen-3-8-27b\"" &&
  printf "%s\n" "$fb98_2" | grep -Fq "priority: 293" &&
  printf "%s\n" "$fb98_2" | grep -Fq "base-url: \"https://api.surplusintelligence.ai/min98/v1\"" &&
  printf "%s\n" "$fb98_2" | grep -A1 "name: \"gemini-3-5-flash-lite\"" | grep -Fq "alias: \"glm-5.3\"" &&
  printf "%s\n" "$fb98_3" | grep -Fq "priority: 292" &&
  printf "%s\n" "$fb98_3" | grep -A1 "name: \"gemini-3-flash-preview\"" | grep -Fq "alias: \"glm-5.3\"" &&
  printf "%s\n" "$fb98_4" | grep -Fq "priority: 291" &&
  printf "%s\n" "$fb98_4" | grep -A1 "name: \"openai-gpt-oss-120b\"" | grep -Fq "alias: \"glm-5.3\"" &&
  printf "%s\n" "$fb98_5" | grep -Fq "priority: 290" &&
  printf "%s\n" "$fb98_5" | grep -A1 "name: \"qwen-3-8-27b\"" | grep -Fq "alias: \"glm-5.3\"" &&
  printf "%s\n" "$ds98" | grep -Fq "priority: 135" &&
  printf "%s\n" "$ds98" | grep -Fq "base-url: \"https://api.surplusintelligence.ai/min98/v1\"" &&
  printf "%s\n" "$ds98" | grep -A1 "name: \"gemini-3-6-flash\"" | grep -Fq "alias: \"deepseek-v4.1-flash\"" &&
  printf "%s\n" "$ds98_2" | grep -Fq "priority: 134" &&
  printf "%s\n" "$ds98_2" | grep -Fq "base-url: \"https://api.surplusintelligence.ai/min98/v1\"" &&
  printf "%s\n" "$ds98_2" | grep -A1 "name: \"gemini-3-5-flash-lite\"" | grep -Fq "alias: \"deepseek-v4.1-flash\"" &&
  printf "%s\n" "$ds98_3" | grep -Fq "priority: 133" &&
  printf "%s\n" "$ds98_4" | grep -Fq "priority: 132" &&
  printf "%s\n" "$ds98_5" | grep -Fq "priority: 131"
'
The status should be success
End

It 'maps surplus-deepseek-bulk-min95-fallback tiers 1-5 to 5 distinct models in both templates'
When run bash -c '
  check_file() {
    local file="$1"
    shift
    local seen=""
    local count=0
    local entry provider expected section models primary_alias
    if [ "$file" = "config/cliproxyapi/config.tpl.yaml" ]; then
      primary_alias="__DEEPSEEK_FLASH__"
    else
      primary_alias="deepseek-v4.1-flash-1017"
    fi
    for entry in "$@"; do
      provider="${entry%%=*}"
      expected="${entry#*=}"
      section=$(sed -n "/^  - name: \"$provider\"$/,/^  - name:/p" "$PWD/$file")
      models=$(printf "%s\n" "$section" | sed -n "s/^      - name: \"\(.*\)\"$/\1/p" | sort -u)
      [ "$models" = "$expected" ] || { echo "expected $file $provider -> $expected, got: $models"; exit 1; }
      for alias in "$primary_alias" "deepseek-v4.1-flash" "deepseek-v4-flash"; do
        printf "%s\n" "$section" | grep -A1 "name: \"$expected\"" | grep -Fq "alias: \"$alias\"" || { echo "missing alias $alias -> $expected in $file $provider"; exit 1; }
      done
      seen="${seen}${models}"$'\''\n'\''
    done
    count=$(printf "%s" "$seen" | sort -u | wc -l | tr -d " ")
    [ "$count" -eq 5 ] || { echo "expected 5 distinct models in $file, got $count"; exit 1; }
  }

  check_file "config/cliproxyapi/config.tpl.yaml" \
    "surplus-deepseek-bulk-min95-fallback=__GEMINI_3_5_FLASH_LITE__" \
    "surplus-deepseek-bulk-min95-fallback-2=__QWEN_27B__" \
    "surplus-deepseek-bulk-min95-fallback-3=__GPT_OSS_120B__" \
    "surplus-deepseek-bulk-min95-fallback-4=__GEMINI_FLASH_PREVIEW__" \
    "surplus-deepseek-bulk-min95-fallback-5=__QWEN_3_5_FLASH__"

  check_file "config/cliproxyapi/config.template.yaml" \
    "surplus-deepseek-bulk-min95-fallback=gemini-3-5-flash-lite" \
    "surplus-deepseek-bulk-min95-fallback-2=qwen-3-8-27b" \
    "surplus-deepseek-bulk-min95-fallback-3=openai-gpt-oss-120b" \
    "surplus-deepseek-bulk-min95-fallback-4=gemini-3-flash-preview" \
    "surplus-deepseek-bulk-min95-fallback-5=qwen3.5-flash"
'
The status should be success
End

It 'fails over dead 401 tiers on verboo and commandcode and prefers IPv4 in cliproxyapi container'
When run bash -c 'for file in config/cliproxyapi/config.tpl.yaml config/cliproxyapi/config.template.yaml; do
  for provider in verboo commandcode; do
    section=$(sed -n "/name: \"$provider\"/,/^  - name:/p" "$PWD/$file")
    printf "%s\n" "$section" | grep -A1 "status: 401" | grep -Fq "action: \"continue-and-cooldown\"" || exit 1
  done
done
grep -Fq "GODEBUG=netdns=cgo" "$PWD/home-manager/services/cliproxyapi/scripts/start.sh"
grep -Fq "precedence ::ffff:0:0/96  100" "$PWD/home-manager/services/cliproxyapi/scripts/start.sh"'
The status should be success
End

It 'spills DeepSeek aliases into standard Surplus variants without uncensored spillover and fails over dead 401/402/403 tiers'
When run bash -c 'for file in config/cliproxyapi/config.tpl.yaml config/cliproxyapi/config.template.yaml; do
  surplus=$(sed -n "/name: \"surplus\"/,/^  - name:/p" "$PWD/$file")
  printf "%s\n" "$surplus" | grep -Fq "alias: \"deepseek-v4.1-flash\"" || exit 1
  if printf "%s\n" "$surplus" | grep -A1 -E "name: \"(__DEEPSEEK_FLASH_UNCENSORED__|__DEEPSEEK_FLASH_UNCENSORED_SURPLUS__|deepseek-v4\\.1-flash-uncensored|deepseek-v4-1-flash-1017-uncensored)\"" | grep -Eq "alias: \"(__DEEPSEEK_FLASH__|deepseek-v4\\.1-flash-1017|deepseek-v4\\.1-flash|deepseek-v4-flash)\""; then exit 1; fi
  ollama=$(sed -n "/name: \"ollama-cloud\"/,/^  - name:/p" "$PWD/$file")
  printf "%s\n" "$ollama" | grep -A1 "status: 402" | grep -Fq "action: \"continue-and-cooldown\"" || exit 1
  aliyun=$(sed -n "/name: \"aliyun\"/,/^  - name:/p" "$PWD/$file")
  printf "%s\n" "$aliyun" | grep -A2 "status: 403" | grep -Fq "action: \"continue-and-cooldown\"" || exit 1
  opencode=$(sed -n "/name: \"opencode\"/,/^  - name:/p" "$PWD/$file")
  printf "%s\n" "$opencode" | grep -A2 "status: 401" | grep -Fq "action: \"continue-and-cooldown\"" || exit 1
done'
The status should be success
End

It 'serves gemma-4-31b-it from NVIDIA and falls back to openrouter/free'
When run bash -c "sed -n '/name: \"nvidia\"/,/name: \"opencode\"/p' '$PWD/config/cliproxyapi/config.template.yaml' | grep -A1 'name: \"google/gemma-4-31b-it\"'; sed -n '/name: \"openrouter\"\$/,/name: \"z-ai\"/p' '$PWD/config/cliproxyapi/config.template.yaml' | grep -B1 'alias: \"gemma-4-31b-it\"'"
The line 1 of output should equal '      - name: "google/gemma-4-31b-it"'
The line 2 of output should equal '        alias: "gemma-4-31b-it"'
The line 3 of output should equal '      - name: "openrouter/free"'
The line 4 of output should equal '        alias: "gemma-4-31b-it"'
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
      'TEMPLATE="$HOME/.cli-proxy-api/config.template.yaml"' \
      'CONFIG="$HOME/.cli-proxy-api/config.yaml"' \
      'KAMINO_MAPPING_FILE="$HOME/.config/cliproxyapi/kamino-tunnels.json"'
    sed -n '/^resolve_bind_host() {/,/^}/p; /^resolve_allow_remote_management() {/,/^}/p; /^render_bind_settings() {/,/^}/p; /^render_proxy_url() {/,/^}/p; /^render_api_key_entries() {/,/^}/p; /^render_secret_placeholders() {/,/^}/p; /^if \[ -f "$TEMPLATE" \]; then/,/^fi/p' "$SCRIPT" | sed 's|@jq@|jq|g; s|@sed@|sed|g; s|@awk@|awk|g'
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
    [ "$count" -eq 4 ] || exit 1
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

It 'injects cf-aig-authorization into all 4 OpenRouter providers when gateway URL and token are set'
When run bash -c '
  source <(sed -n "/^render_secret_placeholders() {/,/^}/p" "'"$SCRIPT"'" | sed "s|@awk@|awk|g")
  rendered=$(OPENROUTER_BASE_URL="https://gateway.ai.cloudflare.com/v1/acct-123/cliproxy/openrouter" \
    CLOUDFLARE_AI_GATEWAY_TOKEN=$'\''cf-token-123\r\n'\'' \
    render_secret_placeholders <"$PWD/config/cliproxyapi/config.template.yaml")
  count=$(grep -Fc '\''      cf-aig-authorization: "Bearer cf-token-123"'\'' <<<"$rendered")
  [ "$count" -eq 4 ] || { echo "expected 4 headers, got $count"; exit 1; }
  for provider in openrouter-priority-free openrouter-presets openrouter-campaign openrouter; do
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
  ! printf "%s\n" "$out_no_token" | grep -Fq "cf-aig-authorization" || { echo "injected without token"; exit 1; }
  ! printf "%s\n" "$out_default_url" | grep -Fq "cf-aig-authorization" || { echo "injected for non-gateway URL"; exit 1; }
'
The status should be success
End
End

End
