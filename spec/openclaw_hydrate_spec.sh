#!/usr/bin/env bash
# shellcheck disable=SC2329

Describe 'config/openclaw/hydrate.sh'
SCRIPT="$PWD/config/openclaw/hydrate.sh"

template_uses_cliproxy_flash_default() {
  jq -e '
    .agents.defaults.model == {
      "primary": "cliproxy/gpt-6-luna",
      "fallbacks": [
        "cliproxy/deepseek-v4.1-flash-1017",
        "cliproxy/free",
        "cliproxy/claude-haiku-5-5",
        "cliproxy/gpt-6.2-sol",
        "cliproxy/claude-sonnet-5-6"
      ]
    } and
    (.models.providers.cliproxy.models | any(.id == "deepseek-v4.1-flash-1017")) and
    (.models.providers.cliproxy.models | any(.id == "deepseek-v4.1-flash-uncensored")) and
    (.models.providers.cliproxy.models | any(.id == "free")) and
    (.models.providers.cliproxy.models | any(.id == "gpt-6-luna")) and
    (.models.providers.cliproxy.models | any(.id == "claude-haiku-5-5")) and
    (.models.providers.cliproxy.models | any(.id == "gpt-6.2-sol")) and
    (.models.providers.cliproxy.models | any(.id == "claude-sonnet-5-6")) and
    (.models.providers.cliproxy.models | all(
      if (.id == "deepseek-v4.1-flash-1017" or .id == "deepseek-v4.1-flash-uncensored" or .id == "gpt-6-luna")
      then .compat.supportsPromptCacheKey == true
      else .compat.supportsPromptCacheKey? != true
      end
    ))
  ' "$PWD/config/openclaw/openclaw.template.json" >/dev/null
}

template_disables_groups() {
  jq -e '
    (.broadcast? == null) and
    (.channels.telegram.groups? == null) and
    (.channels.telegram.groupPolicy == "disabled") and
    (.channels.whatsapp.groups? == null) and
    (.channels.whatsapp.groupPolicy == "disabled") and
    (.channels.whatsapp.ackReaction? == null) and
    (.messages.ackReactionScope? == null) and
    (.hooks.mappings | all(
      (.deliver? == null) and (.channel? == null) and (.to? == null)
    ))
  ' "$PWD/config/openclaw/openclaw.template.json" >/dev/null
}

template_routes_telegram_to_main() {
  jq -e '
    .bindings == [
      {
        "type": "route",
        "agentId": "main",
        "match": {
          "channel": "telegram",
          "accountId": "default"
        }
      }
    ]
  ' "$PWD/config/openclaw/openclaw.template.json" >/dev/null
}

Describe 'channel routing'
It 'routes the Telegram default account to the main agent'
When call template_routes_telegram_to_main
The status should be success
End
End

Describe 'script properties'
It 'uses bash shebang'
When run bash -c "head -1 '$SCRIPT'"
The output should include '#!/usr/bin/env bash'
End

It 'uses strict mode'
When run bash -c "head -5 '$SCRIPT'"
The output should include 'set -euo pipefail'
End
End

Describe 'directory configuration'
It 'uses ~/.openclaw for state directory'
When run bash -c "grep 'STATE_DIR=' '$SCRIPT'"
The output should include '.openclaw'
End

It 'uses ~/.config/openclaw for secrets'
When run bash -c "grep 'SECRETS_DIR=' '$SCRIPT'"
The output should include '.config/openclaw'
End

It 'reads from dotfiles .env file'
When run bash -c "grep 'ENV_FILE=' '$SCRIPT'"
The output should include 'dotfiles/.env'
End

It 'uses cliproxyapi config as the Kyber source of truth'
When run bash -c "grep 'CLIPROXY_CONFIG=' '$SCRIPT'"
The output should include '.cli-proxy-api/config.yaml'
End
End

Describe 'secret loading'
It 'loads CLIPROXY_API_KEY from cliproxyapi config root'
When run bash -c "grep 'read_cliproxy_api_key_from_config' '$SCRIPT'"
The output should include 'read_cliproxy_api_key_from_config'
End

It 'falls back to cliproxy key file'
When run bash -c "grep 'CLIPROXY_API_KEY' '$SCRIPT'"
The output should include 'cliproxy-key'
End

It 'loads TELEGRAM_TOKEN from file'
When run bash -c "grep 'TELEGRAM_TOKEN' '$SCRIPT'"
The output should include 'telegram-token'
End

It 'loads GATEWAY_TOKEN from file'
When run bash -c "grep 'GATEWAY_TOKEN' '$SCRIPT'"
The output should include 'gateway-token'
End

It 'loads ANTHROPIC_API_KEY from file'
When run bash -c "grep 'ANTHROPIC_API_KEY' '$SCRIPT'"
The output should include 'anthropic-key'
End

It 'loads WHATSAPP_ALLOW_FROM from file'
When run bash -c "grep 'WHATSAPP_ALLOW_FROM' '$SCRIPT'"
The output should include 'whatsapp-allow-from'
End
End

Describe 'gateway api key resolution'
setup_gateway() {
  TEMP_HOME=$(mktemp -d)
  mkdir -p "$TEMP_HOME/.cli-proxy-api"
  mkdir -p "$TEMP_HOME/.config/openclaw"
  mkdir -p "$TEMP_HOME/openclaw/bin"
  mkdir -p "$TEMP_HOME/chromium/bin"
  mkdir -p "$TEMP_HOME/templates"

  cat >"$TEMP_HOME/.cli-proxy-api/config.yaml" <<'YAML'
api-keys:
  - "from-cliproxy-config"
YAML

  cat >"$TEMP_HOME/.config/openclaw/gateway-token" <<'EOF'
gateway-token
EOF

  cat >"$TEMP_HOME/.config/openclaw/cliproxy-key" <<'EOF'
from-secret-file
EOF

  cat >"$TEMP_HOME/templates/openclaw.json" <<'EOF'
{"apiKey":"__CLIPROXY_API_KEY__","token":"__GATEWAY_TOKEN__","workspace":"__WORKSPACE__","home":"__HOME__","chromium":"__CHROMIUM_PATH__"}
EOF

  cat >"$TEMP_HOME/openclaw/bin/openclaw" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF
  chmod +x "$TEMP_HOME/openclaw/bin/openclaw"

  cat >"$TEMP_HOME/chromium/bin/chromium" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF
  chmod +x "$TEMP_HOME/chromium/bin/chromium"

  echo "fake-soul" >"$TEMP_HOME/SOUL.md"

  PREPROCESSED_SCRIPT="$TEMP_HOME/hydrate.sh"
  sed \
    -e 's|@mode@|gateway|g' \
    -e 's|@sed@|sed|g' \
    -e 's|@awk@|awk|g' \
    -e 's|@git@|git|g' \
    -e 's|@tracesHookManifest@|'"$PWD"'/generated/hooks/traces/openclaw/HOOK.md|g' \
    -e 's|@tracesHookHandler@|'"$PWD"'/generated/hooks/traces/openclaw/handler.js|g' \
    -e 's|@template@|'"$TEMP_HOME"'/templates/openclaw.json|g' \
    -e 's|@chromium@|'"$TEMP_HOME"'/chromium|g' \
    -e 's|@soul@|'"$TEMP_HOME"'/SOUL.md|g' \
    "$SCRIPT" >"$PREPROCESSED_SCRIPT"
  chmod +x "$PREPROCESSED_SCRIPT"
}

cleanup_gateway() {
  rm -rf "$TEMP_HOME"
}

Before 'setup_gateway'
After 'cleanup_gateway'

It 'prefers the root api-keys entry from cliproxyapi config over the secret file'
When run bash -c 'HOME="'"$TEMP_HOME"'" OPENCLAW_CONFIG_PATH="'"$TEMP_HOME"'/generated-openclaw.json" bash "'"$PREPROCESSED_SCRIPT"'" >/dev/null 2>&1; cat "'"$TEMP_HOME"'/generated-openclaw.json"'
The status should be success
The output should include 'from-cliproxy-config'
The output should not include 'from-secret-file'
End

It 'installs the traces hook pack as a directory with HOOK.md and a JS handler'
When run bash -c 'HOME="'"$TEMP_HOME"'" OPENCLAW_CONFIG_PATH="'"$TEMP_HOME"'/generated-openclaw.json" bash "'"$PREPROCESSED_SCRIPT"'" >/dev/null 2>&1; ls "'"$TEMP_HOME"'/.openclaw/hooks/traces"'
The status should be success
The output should include 'HOOK.md'
The output should include 'handler.js'
End

It 'initialises the workspace git repository traces publishes from'
When run bash -c 'HOME="'"$TEMP_HOME"'" OPENCLAW_CONFIG_PATH="'"$TEMP_HOME"'/generated-openclaw.json" bash "'"$PREPROCESSED_SCRIPT"'" >/dev/null 2>&1; test -d "'"$TEMP_HOME"'/.openclaw/workspace/.git" && echo repo'
The status should be success
The output should include 'repo'
End
End

Describe 'client config generation'
setup_client() {
  TEMP_HOME=$(mktemp -d)
  mkdir -p "$TEMP_HOME/.config/openclaw"

  cat >"$TEMP_HOME/.config/openclaw/gateway-token" <<'EOF'
gateway-token
EOF

  echo "fake-soul" >"$TEMP_HOME/SOUL.md"

  PREPROCESSED_SCRIPT="$TEMP_HOME/hydrate.sh"
  sed \
    -e 's|@mode@|client|g' \
    -e 's|@sed@|sed|g' \
    -e 's|@awk@|awk|g' \
    -e 's|@git@|git|g' \
    -e 's|@tracesHookManifest@|'"$PWD"'/generated/hooks/traces/openclaw/HOOK.md|g' \
    -e 's|@tracesHookHandler@|'"$PWD"'/generated/hooks/traces/openclaw/handler.js|g' \
    -e 's|@template@|/unused|g' \
    -e 's|@chromium@|/unused|g' \
    -e 's|@soul@|'"$TEMP_HOME"'/SOUL.md|g' \
    "$SCRIPT" >"$PREPROCESSED_SCRIPT"
  chmod +x "$PREPROCESSED_SCRIPT"
}

cleanup_client() {
  rm -rf "$TEMP_HOME"
}

Before 'setup_client'
After 'cleanup_client'

It 'writes the Beskar Tailscale Serve URL with the gateway port'
When run bash -c 'HOME="'"$TEMP_HOME"'" OPENCLAW_CONFIG_PATH="'"$TEMP_HOME"'/generated-openclaw.json" bash "'"$PREPROCESSED_SCRIPT"'" >/dev/null 2>&1; cat "'"$TEMP_HOME"'/generated-openclaw.json"'
The status should be success
The output should include '"transport": "direct"'
The output should include '"url": "wss://beskar.tail950b36.ts.net:18789"'
End
It 'writes openclaw.json with 0600 permissions and 0700 state dir'
# shellcheck disable=SC2016
When run bash -c 'umask 022; HOME="'"$TEMP_HOME"'" OPENCLAW_CONFIG_PATH="'"$TEMP_HOME"'/.openclaw/openclaw.json" bash "'"$PREPROCESSED_SCRIPT"'" >/dev/null 2>&1; mode() { stat -c "%a" "$1" 2>/dev/null || stat -f "%Lp" "$1"; }; printf "dir=%s cfg=%s\n" "$(mode "'"$TEMP_HOME"'/.openclaw")" "$(mode "'"$TEMP_HOME"'/.openclaw/openclaw.json")"'
The status should be success
The output should equal 'dir=700 cfg=600'
End
End

Describe 'config generation'
It 'uses awk ENVIRON to substitute secret values without exposing them in argv'
When run bash -c "grep '@awk@' '$SCRIPT' && grep 'ENVIRON\[' '$SCRIPT' && ! grep '@sed@' '$SCRIPT'"
The output should include '@awk@'
The output should include 'ENVIRON['
End

It 'substitutes CLIPROXY_API_KEY in template'
When run bash -c "grep '__CLIPROXY_API_KEY__' '$SCRIPT'"
The output should include 'CLIPROXY_API_KEY'
End

It 'substitutes TELEGRAM_TOKEN in template'
When run bash -c "grep '__TELEGRAM_TOKEN__' '$SCRIPT'"
The output should include 'TELEGRAM_TOKEN'
End

It 'substitutes WHATSAPP_ALLOW_FROM in template'
When run bash -c "grep '__WHATSAPP_ALLOW_FROM__' '$SCRIPT'"
The output should include 'WHATSAPP_ALLOW_FROM'
End

It 'creates state directory'
When run bash -c "grep 'mkdir -p' '$SCRIPT'"
The output should include 'STATE_DIR'
End
End

Describe 'declarative template'
It 'uses CLIProxy DeepSeek V4 Flash with resilient fallbacks'
When call template_uses_cliproxy_flash_default
The status should be success
End

It 'removes group routing and explicitly disables group messages'
When call template_disables_groups
The status should be success
End

It 'contains no configured group identifiers'
When run bash -c "! rg -q '@g\\.us|\"kind\": \"group\"' '$PWD/config/openclaw/openclaw.template.json'"
The status should be success
End

It 'keeps the compiled wiki digest out of the cached system prefix'
When run bash -c "jq -e '.plugins.entries[\"memory-wiki\"].config.context.includeCompiledDigestPrompt == false' '$PWD/config/openclaw/openclaw.tpl.json' '$PWD/config/openclaw/openclaw.template.json' >/dev/null"
The status should be success
End

It 'disables raw GitHub webhook prompt-injection mappings to the main agent'
When run bash -c "jq -se 'all(.hooks.mappings | length == 0)' '$PWD/config/openclaw/openclaw.tpl.json' '$PWD/config/openclaw/openclaw.template.json' >/dev/null"
The status should be success
End

It 'configures ACP with a default agent and enables the acpx backend'
When run bash -c "jq -e '.acp.enabled == true and .acp.backend == \"acpx\" and .acp.defaultAgent == \"codex\" and .plugins.entries.acpx.enabled == true' '$PWD/config/openclaw/openclaw.tpl.json' '$PWD/config/openclaw/openclaw.template.json' >/dev/null"
The status should be success
End

It 'keys agents by id instead of the retired agents.list array'
When run bash -c "jq -e '(has(\"list\") | not) and (.entries | type == \"object\") and (.entries | has(\"main\"))' <(jq '.agents' '$PWD/config/openclaw/openclaw.tpl.json') <(jq '.agents' '$PWD/config/openclaw/openclaw.template.json') >/dev/null"
The status should be success
End

# The generated template is rendered from the .tpl source, so a state-bounding
# key edited only in the generated file is silently reverted by llm-update.
It 'bounds session and cron state in both the source and the generated template'
When run bash -c "jq -e '.session.maintenance.mode == \"enforce\" and .session.maintenance.pruneAfter == \"7d\" and .session.maintenance.maxDiskBytes == \"2gb\" and .cron.sessionRetention == \"6h\"' '$PWD/config/openclaw/openclaw.tpl.json' '$PWD/config/openclaw/openclaw.template.json' >/dev/null"
The status should be success
End

It 'debounces WhatsApp inbound through messages instead of the rejected channel key'
When run bash -c "jq -e '(.channels.whatsapp | has(\"debounceMs\") | not) and .messages.inbound.byChannel.whatsapp == 300' '$PWD/config/openclaw/openclaw.tpl.json' '$PWD/config/openclaw/openclaw.template.json' >/dev/null"
The status should be success
End

It 'caps the skills catalog injected above the cache boundary'
When run bash -c "jq -c '.skills.limits' '$PWD/config/openclaw/openclaw.tpl.json' '$PWD/config/openclaw/openclaw.template.json'"
The output should include '"maxSkillsInPrompt":20'
The output should include '"maxSkillsPromptChars":4000'
The status should be success
End
End

Describe 'execution'
It 'generates config without starting gateway'
When run bash -c "grep 'Generated openclaw gateway config' '$SCRIPT'"
The output should include 'Generated openclaw gateway config'
End
End

End
