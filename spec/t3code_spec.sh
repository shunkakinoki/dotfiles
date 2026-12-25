#!/usr/bin/env bash
# shellcheck disable=SC2329,SC2016

Describe 'config/t3code/activate-settings.sh'
SETTINGS_SCRIPT="$PWD/config/t3code/activate-settings.sh"
CLIENT_SCRIPT="$PWD/config/t3code/activate-client-settings.sh"
MANAGED_SERVER="$PWD/config/t3code/server-settings.json"
MANAGED_CLIENT="$PWD/config/t3code/client-settings.json"

setup() {
  TEMP_DIR=$(mktemp -d)
  STATE_DIR="$TEMP_DIR/userdata"
  mkdir -p "$STATE_DIR"
}

cleanup() {
  rm -rf "$TEMP_DIR"
}

run_settings() {
  bash "$SETTINGS_SCRIPT" "$MANAGED_SERVER" "$(command -v jq)" "$TEMP_DIR/.env" \
    "$STATE_DIR"
}

run_client() {
  bash "$CLIENT_SCRIPT" "$MANAGED_CLIENT" "$(command -v jq)" "$STATE_DIR"
}

Before 'setup'
After 'cleanup'

It 'creates settings.json with the managed instances when absent'
cat >"$TEMP_DIR/.env" <<'ENV'
CLIPROXY_API_KEY=test_cliproxy_key
ENV
When run env HOME="$TEMP_DIR" bash -c "bash '$SETTINGS_SCRIPT' '$MANAGED_SERVER' \"\$(command -v jq)\" '$TEMP_DIR/.env' '$STATE_DIR' && jq -e '.providerInstances[\"claude-cliproxy\"].driver == \"claudeAgent\" and .providerInstances[\"codex-cliproxy\"].driver == \"codex\"' '$STATE_DIR/settings.json' >/dev/null"
The status should be success
End

# T3 Code's ProviderInstanceConfig schema has no top-level homePath; the
# drivers read it from the opaque `config` blob. Keeping it at the top level
# makes T3 drop it on rewrite, so the instance falls back to the login-backed
# default home and reports the stale credential as logged out.
It 'carries the instance home path inside the config blob'
When run bash -c "jq -e '.providerInstances[\"claude-cliproxy\"].config.homePath == \"~/.claude-cliproxy\" and .providerInstances[\"codex-cliproxy\"].config.homePath == \"~/.codex-t3/cliproxy\"' '$MANAGED_SERVER' >/dev/null"
The status should be success
End

It 'declares no top-level home path on the managed instances'
When run bash -c "jq -e '[.providerInstances[] | select(has(\"homePath\"))] | length == 0' '$MANAGED_SERVER' >/dev/null"
The status should be success
End

It 'injects the CLIProxy key from the dotenv'
cat >"$TEMP_DIR/.env" <<'ENV'
CLIPROXY_API_KEY=test_cliproxy_key
ENV
When run env -u CLIPROXY_API_KEY HOME="$TEMP_DIR" bash -c "bash '$SETTINGS_SCRIPT' '$MANAGED_SERVER' \"\$(command -v jq)\" '$TEMP_DIR/.env' '$STATE_DIR' && jq -e '[.providerInstances[\"claude-cliproxy\"].environment[] | select(.name == \"ANTHROPIC_AUTH_TOKEN\") | .value == \"test_cliproxy_key\" and .sensitive == true] | all' '$STATE_DIR/settings.json' >/dev/null"
The status should be success
End

It 'renders the host-only base URL Claude Code expects'
cat >"$TEMP_DIR/.env" <<'ENV'
CLIPROXY_API_KEY=test_cliproxy_key
ENV
When run env HOME="$TEMP_DIR" bash -c "bash '$SETTINGS_SCRIPT' '$MANAGED_SERVER' \"\$(command -v jq)\" '$TEMP_DIR/.env' '$STATE_DIR' && jq -e '[.providerInstances[\"claude-cliproxy\"].environment[] | select(.name == \"ANTHROPIC_BASE_URL\") | .value] | first == \"https://cliproxy.shunkakinoki.com\"' '$STATE_DIR/settings.json' >/dev/null"
The status should be success
End

# T3 Code copies a sensitive instance value into its own secret store, so a
# persisted placeholder is kept as if it were a credential and every CLIProxy
# request fails until someone clears the store by hand.
It 'never persists the placeholder when the dotenv has no key'
: >"$TEMP_DIR/.env"
When run env -u CLIPROXY_API_KEY HOME="$TEMP_DIR" bash -c "bash '$SETTINGS_SCRIPT' '$MANAGED_SERVER' \"\$(command -v jq)\" '$TEMP_DIR/.env' '$STATE_DIR' && jq -e '[.. | strings | select(. == \"__CLIPROXY_API_KEY__\")] | length == 0' '$STATE_DIR/settings.json' >/dev/null"
The status should be success
The stderr should include 'CLIPROXY_API_KEY not found'
End

# The dotenv is hydrated out of band, so an activation that races it must not
# blank a credential T3 Code is already using.
It 'keeps the credential T3 already holds when the dotenv has no key'
: >"$TEMP_DIR/.env"
cat >"$STATE_DIR/settings.json" <<'JSON'
{
  "providerInstances": {
    "claude-cliproxy": {
      "driver": "claudeAgent",
      "environment": [{"name": "ANTHROPIC_AUTH_TOKEN", "value": "existing_key", "sensitive": true}]
    }
  }
}
JSON
When run env -u CLIPROXY_API_KEY HOME="$TEMP_DIR" bash -c "bash '$SETTINGS_SCRIPT' '$MANAGED_SERVER' \"\$(command -v jq)\" '$TEMP_DIR/.env' '$STATE_DIR' && jq -e '([.providerInstances[\"claude-cliproxy\"].environment[] | select(.name == \"ANTHROPIC_AUTH_TOKEN\") | .value] | first == \"existing_key\") and (.providerInstances[\"codex-cliproxy\"].environment[0].value == \"existing_key\")' '$STATE_DIR/settings.json' >/dev/null"
The status should be success
The output should start with 'Applied to the T3 Code settings: '
End

It 'purges a secret-store entry that holds the placeholder'
cat >"$TEMP_DIR/.env" <<'ENV'
CLIPROXY_API_KEY=test_cliproxy_key
ENV
mkdir -p "$STATE_DIR/secrets"
printf '%s' '__CLIPROXY_API_KEY__' >"$STATE_DIR/secrets/provider-env-poisoned.bin"
printf '%s' 'real_key' >"$STATE_DIR/secrets/provider-env-healthy.bin"
When run env HOME="$TEMP_DIR" bash -c "bash '$SETTINGS_SCRIPT' '$MANAGED_SERVER' \"\$(command -v jq)\" '$TEMP_DIR/.env' '$STATE_DIR' && [ ! -e '$STATE_DIR/secrets/provider-env-poisoned.bin' ] && [ -e '$STATE_DIR/secrets/provider-env-healthy.bin' ]"
The status should be success
End

# T3 Code serves the provider from its secret store, not from the settings
# value, so a render that only writes settings.json leaves the instance running
# on whatever the store already held.
It 'writes the credential into the T3 secret store'
cat >"$TEMP_DIR/.env" <<'ENV'
CLIPROXY_API_KEY=test_cliproxy_key
ENV
CLAUDE_SECRET="$STATE_DIR/secrets/provider-env-Y2xhdWRlLWNsaXByb3h5-QU5USFJPUElDX0FVVEhfVE9LRU4.bin"
CODEX_SECRET="$STATE_DIR/secrets/provider-env-Y29kZXgtY2xpcHJveHk-Q0xJUFJPWFlfQVBJX0tFWQ.bin"
When run env -u CLIPROXY_API_KEY HOME="$TEMP_DIR" bash -c "bash '$SETTINGS_SCRIPT' '$MANAGED_SERVER' \"\$(command -v jq)\" '$TEMP_DIR/.env' '$STATE_DIR' && [ \"\$(cat '$CLAUDE_SECRET')\" = test_cliproxy_key ] && [ \"\$(cat '$CODEX_SECRET')\" = test_cliproxy_key ] && [ \"\$(stat -c %a '$CLAUDE_SECRET')\" = 600 ]"
The status should be success
End

# T3 strips the value from the settings once it owns the secret, so the store is
# the only remaining copy on a host whose dotenv has since gone missing.
# T3 Code watches its settings and reloads provider state when they change, so
# an activation that renders the same content must touch nothing.
It 'rewrites nothing when the render is unchanged'
cat >"$TEMP_DIR/.env" <<'ENV'
CLIPROXY_API_KEY=test_cliproxy_key
ENV
RENDER="bash '$SETTINGS_SCRIPT' '$MANAGED_SERVER' \"\$(command -v jq)\" '$TEMP_DIR/.env' '$STATE_DIR'"
TOUCHED="'$STATE_DIR/settings.json' '$TEMP_DIR/.codex-t3/cliproxy/auth.json' '$STATE_DIR/secrets/provider-env-Y2xhdWRlLWNsaXByb3h5-QU5USFJPUElDX0FVVEhfVE9LRU4.bin'"
When run env -u CLIPROXY_API_KEY HOME="$TEMP_DIR" bash -c "$RENDER && before=\$(stat -c %y $TOUCHED) && $RENDER && [ \"\$before\" = \"\$(stat -c %y $TOUCHED)\" ]"
The status should be success
End

It 'leaves no temporary render behind'
cat >"$TEMP_DIR/.env" <<'ENV'
CLIPROXY_API_KEY=test_cliproxy_key
ENV
When run env -u CLIPROXY_API_KEY HOME="$TEMP_DIR" bash -c "bash '$SETTINGS_SCRIPT' '$MANAGED_SERVER' \"\$(command -v jq)\" '$TEMP_DIR/.env' '$STATE_DIR' && bash '$SETTINGS_SCRIPT' '$MANAGED_SERVER' \"\$(command -v jq)\" '$TEMP_DIR/.env' '$STATE_DIR' && [ \"\$(find '$STATE_DIR' -name 'settings.json.*' | wc -l)\" -eq 0 ]"
The status should be success
End

It 'recovers the credential from the secret store'
: >"$TEMP_DIR/.env"
mkdir -p "$STATE_DIR/secrets"
printf '%s' 'stored_key' >"$STATE_DIR/secrets/provider-env-Y2xhdWRlLWNsaXByb3h5-QU5USFJPUElDX0FVVEhfVE9LRU4.bin"
When run env -u CLIPROXY_API_KEY HOME="$TEMP_DIR" bash -c "bash '$SETTINGS_SCRIPT' '$MANAGED_SERVER' \"\$(command -v jq)\" '$TEMP_DIR/.env' '$STATE_DIR' && jq -e '([.providerInstances[\"claude-cliproxy\"].environment[] | select(.name == \"ANTHROPIC_AUTH_TOKEN\") | .value] | first == \"stored_key\")' '$STATE_DIR/settings.json' >/dev/null"
The status should be success
End

It 'restarts t3code when the credential first becomes resolvable'
cat >"$TEMP_DIR/.env" <<'ENV'
CLIPROXY_API_KEY=test_cliproxy_key
ENV
cat >"$TEMP_DIR/systemctl" <<SYSTEMCTL
#!/usr/bin/env bash
printf '%s\n' "\$*" >>"$TEMP_DIR/systemctl.log"
[ "\$2" != is-active ] || echo inactive
SYSTEMCTL
chmod +x "$TEMP_DIR/systemctl"
When run env HOME="$TEMP_DIR" bash -c "bash '$SETTINGS_SCRIPT' '$MANAGED_SERVER' \"\$(command -v jq)\" '$TEMP_DIR/.env' '$STATE_DIR' '$TEMP_DIR/systemctl' && grep -q 'restart t3code.service' '$TEMP_DIR/systemctl.log'"
The status should be success
End

It 'leaves t3code alone when the credential is unchanged'
cat >"$TEMP_DIR/.env" <<'ENV'
CLIPROXY_API_KEY=test_cliproxy_key
ENV
cat >"$TEMP_DIR/systemctl" <<SYSTEMCTL
#!/usr/bin/env bash
printf '%s\n' "\$*" >>"$TEMP_DIR/systemctl.log"
[ "\$2" != is-active ] || echo inactive
SYSTEMCTL
chmod +x "$TEMP_DIR/systemctl"
When run env HOME="$TEMP_DIR" bash -c "bash '$SETTINGS_SCRIPT' '$MANAGED_SERVER' \"\$(command -v jq)\" '$TEMP_DIR/.env' '$STATE_DIR' '$TEMP_DIR/systemctl' && bash '$SETTINGS_SCRIPT' '$MANAGED_SERVER' \"\$(command -v jq)\" '$TEMP_DIR/.env' '$STATE_DIR' '$TEMP_DIR/systemctl' && [ \"\$(grep -c 'restart t3code.service' '$TEMP_DIR/systemctl.log')\" -eq 1 ]"
The status should be success
End

# T3 re-renders this file in its own shape: sensitive values move into its secret
# store and blank out, a key it owns is masked, and schema defaults drop. A byte
# comparison then rewrites on every activation, and each write reloads provider
# state and retires every live session on the instance.
It 'leaves the render T3 keeps untouched'
cat >"$TEMP_DIR/.env" <<'ENV'
CLIPROXY_API_KEY=test_cliproxy_key
ENV
cat >"$TEMP_DIR/systemctl" <<SYSTEMCTL
#!/usr/bin/env bash
printf '%s\n' "\$*" >>"$TEMP_DIR/systemctl.log"
[ "\$2" != is-active ] || echo inactive
SYSTEMCTL
chmod +x "$TEMP_DIR/systemctl"
GROK_PATH='/nix/store/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa-grok.sh'
RENDER="bash '$SETTINGS_SCRIPT' '$MANAGED_SERVER' \"\$(command -v jq)\" '$TEMP_DIR/.env' '$STATE_DIR' '$TEMP_DIR/systemctl' '$GROK_PATH' 'https://cliproxy.example'"
SHAPE="jq 'del(.providers) | (.providerInstances[].environment[]? | select(.sensitive != true)) |= (. + {sensitive: false}) | (.providerInstances[].environment[]? | select(.sensitive == true)) |= (. + {value: \"\", valueRedacted: true}) | (.providerInstances[].config? | select(type == \"object\" and has(\"apiKey\"))) |= (.apiKey = \"#\")'"
When run env -u CLIPROXY_API_KEY HOME="$TEMP_DIR" bash -c "$RENDER && $SHAPE '$STATE_DIR/settings.json' >'$STATE_DIR/shaped.json' && mv '$STATE_DIR/shaped.json' '$STATE_DIR/settings.json' && before=\$(stat -c %y '$STATE_DIR/settings.json') && $RENDER && [ \"\$before\" = \"\$(stat -c %y '$STATE_DIR/settings.json')\" ] && [ \"\$(grep -c 'restart t3code.service' '$TEMP_DIR/systemctl.log')\" -eq 1 ]"
The status should be success
End

It 'still rewrites and restarts when a managed value really changes'
cat >"$TEMP_DIR/.env" <<'ENV'
CLIPROXY_API_KEY=test_cliproxy_key
ENV
cat >"$TEMP_DIR/systemctl" <<SYSTEMCTL
#!/usr/bin/env bash
printf '%s\n' "\$*" >>"$TEMP_DIR/systemctl.log"
[ "\$2" != is-active ] || echo inactive
SYSTEMCTL
chmod +x "$TEMP_DIR/systemctl"
GROK_PATH='/nix/store/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa-grok.sh'
RENDER_FIRST="bash '$SETTINGS_SCRIPT' '$MANAGED_SERVER' \"\$(command -v jq)\" '$TEMP_DIR/.env' '$STATE_DIR' '$TEMP_DIR/systemctl' '$GROK_PATH' 'https://old.example'"
RENDER_SECOND="bash '$SETTINGS_SCRIPT' '$MANAGED_SERVER' \"\$(command -v jq)\" '$TEMP_DIR/.env' '$STATE_DIR' '$TEMP_DIR/systemctl' '$GROK_PATH' 'https://new.example'"
When run env -u CLIPROXY_API_KEY HOME="$TEMP_DIR" bash -c "$RENDER_FIRST && $RENDER_SECOND && jq -e '[.providerInstances[\"claude-cliproxy\"].environment[] | select(.name == \"ANTHROPIC_BASE_URL\") | .value] | first == \"https://new.example\"' '$STATE_DIR/settings.json' >/dev/null && [ \"\$(grep -c 'restart t3code.service' '$TEMP_DIR/systemctl.log')\" -eq 2 ]"
The status should be success
The output should start with 'Applied to the T3 Code settings: '
End

# A rebuilt wrapper gets a new store path, and the instance has to follow it or
# it keeps running the old script until the store is collected.
It 'rewrites when the wrapper moves to a new store path'
cat >"$TEMP_DIR/.env" <<'ENV'
CLIPROXY_API_KEY=test_cliproxy_key
ENV
cat >"$TEMP_DIR/systemctl" <<SYSTEMCTL
#!/usr/bin/env bash
printf '%s\n' "\$*" >>"$TEMP_DIR/systemctl.log"
[ "\$2" != is-active ] || echo inactive
SYSTEMCTL
chmod +x "$TEMP_DIR/systemctl"
RENDER_OLD="bash '$SETTINGS_SCRIPT' '$MANAGED_SERVER' \"\$(command -v jq)\" '$TEMP_DIR/.env' '$STATE_DIR' '$TEMP_DIR/systemctl' '/nix/store/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa-grok.sh'"
RENDER_NEW="bash '$SETTINGS_SCRIPT' '$MANAGED_SERVER' \"\$(command -v jq)\" '$TEMP_DIR/.env' '$STATE_DIR' '$TEMP_DIR/systemctl' '/nix/store/bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb-grok.sh'"
When run env -u CLIPROXY_API_KEY HOME="$TEMP_DIR" bash -c "$RENDER_OLD && $RENDER_NEW && jq -e '.providerInstances.grok.config.binaryPath == \"/nix/store/bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb-grok.sh\"' '$STATE_DIR/settings.json' >/dev/null && [ \"\$(grep -c 'restart t3code.service' '$TEMP_DIR/systemctl.log')\" -eq 2 ]"
The status should be success
The output should start with 'Applied to the T3 Code settings: '
End

# T3 masks an instance key once it owns the value, so a rotation is invisible to
# the fingerprint; the store write has to carry the new key into the settings too.
It 'carries a rotated credential into the masked instance key'
cat >"$TEMP_DIR/.env" <<'ENV'
CLIPROXY_API_KEY=test_cliproxy_key
ENV
cat >"$TEMP_DIR/systemctl" <<SYSTEMCTL
#!/usr/bin/env bash
printf '%s\n' "\$*" >>"$TEMP_DIR/systemctl.log"
[ "\$2" != is-active ] || echo inactive
SYSTEMCTL
chmod +x "$TEMP_DIR/systemctl"
RENDER="bash '$SETTINGS_SCRIPT' '$MANAGED_SERVER' \"\$(command -v jq)\" '$TEMP_DIR/.env' '$STATE_DIR' '$TEMP_DIR/systemctl'"
SHAPE="jq '(.providerInstances[].environment[]? | select(.sensitive == true)) |= (. + {value: \"\", valueRedacted: true}) | (.providerInstances[].config? | select(type == \"object\" and has(\"apiKey\"))) |= (.apiKey = \"#\")'"
When run env -u CLIPROXY_API_KEY HOME="$TEMP_DIR" bash -c "$RENDER && $SHAPE '$STATE_DIR/settings.json' >'$STATE_DIR/shaped.json' && mv '$STATE_DIR/shaped.json' '$STATE_DIR/settings.json' && printf 'CLIPROXY_API_KEY=test_rotated_key\\n' >'$TEMP_DIR/.env' && $RENDER && jq -e '.providerInstances[\"antigravity-cliproxy\"].config.apiKey == \"test_rotated_key\"' '$STATE_DIR/settings.json' >/dev/null && [ \"\$(grep -c 'restart t3code.service' '$TEMP_DIR/systemctl.log')\" -eq 2 ]"
The status should be success
The output should start with 'Applied to the T3 Code settings: '
End

It 'preserves unmanaged app-owned settings and unrelated instances'
cat >"$TEMP_DIR/.env" <<'ENV'
CLIPROXY_API_KEY=test_cliproxy_key
ENV
cat >"$STATE_DIR/settings.json" <<'JSON'
{
  "pullRequestMergeMethod": "squash",
  "defaultAutoPull": true,
  "providerInstances": {"opencode": {"driver": "opencode", "config": {"binaryPath": "opencode"}}}
}
JSON
When run env HOME="$TEMP_DIR" bash -c "bash '$SETTINGS_SCRIPT' '$MANAGED_SERVER' \"\$(command -v jq)\" '$TEMP_DIR/.env' '$STATE_DIR' && jq -e '.pullRequestMergeMethod == \"squash\" and .defaultAutoPull == true and .providerInstances.opencode.config.binaryPath == \"opencode\" and (.providerInstances[\"codex-cliproxy\"] != null)' '$STATE_DIR/settings.json' >/dev/null"
The status should be success
The output should start with 'Applied to the T3 Code settings: '
End

It 'strictly syncs favorites, providerModelPreferences, and model selections'
cat >"$TEMP_DIR/.env" <<'ENV'
CLIPROXY_API_KEY=test_cliproxy_key
ENV
cat >"$STATE_DIR/settings.json" <<'JSON'
{
  "favorites": [{"provider": "opencode", "model": "cliproxyapi/stale-local"}],
  "providerModelPreferences": {"codex-cliproxy": {"hiddenModels": ["gpt-6.2-sol"], "modelOrder": []}},
  "defaultModelSelection": {"instanceId": "opencode", "model": "opencode/old"},
  "fallbackModelSelection": {"instanceId": "opencode", "model": "opencode/old"},
  "textGenerationModelSelection": {"instanceId": "opencode", "model": "opencode/old"},
  "reviewGuideModelSelection": {"instanceId": "opencode", "model": "opencode/old"}
}
JSON
When run env HOME="$TEMP_DIR" bash -c "bash '$SETTINGS_SCRIPT' '$MANAGED_SERVER' \"\$(command -v jq)\" '$TEMP_DIR/.env' '$STATE_DIR' && jq -e --slurpfile managed '$MANAGED_SERVER' '.favorites == \$managed[0].favorites and .providerModelPreferences == \$managed[0].providerModelPreferences and .defaultModelSelection == \$managed[0].defaultModelSelection and .fallbackModelSelection == \$managed[0].fallbackModelSelection and .textGenerationModelSelection == \$managed[0].textGenerationModelSelection and .reviewGuideModelSelection == \$managed[0].reviewGuideModelSelection' '$STATE_DIR/settings.json' >/dev/null"
The status should be success
The output should start with 'Applied to the T3 Code settings: '
End

It 'leaves model preferences untouched when omitted from the managed template'
cat >"$TEMP_DIR/.env" <<'ENV'
CLIPROXY_API_KEY=test_cliproxy_key
ENV
cat >"$STATE_DIR/settings.json" <<'JSON'
{
  "favorites": [{"provider": "opencode", "model": "opencode/custom"}],
  "providerModelPreferences": {"opencode": {"hiddenModels": ["opencode/old"], "modelOrder": ["opencode/custom"]}},
  "defaultModelSelection": {"instanceId": "opencode", "model": "opencode/custom"},
  "fallbackModelSelection": {"instanceId": "opencode", "model": "opencode/fallback"},
  "textGenerationModelSelection": {"instanceId": "opencode", "model": "opencode/textgen"},
  "reviewGuideModelSelection": {"instanceId": "opencode", "model": "opencode/review"}
}
JSON
When run env HOME="$TEMP_DIR" bash -c "jq 'del(.favorites, .providerModelPreferences, .defaultModelSelection, .fallbackModelSelection, .textGenerationModelSelection, .reviewGuideModelSelection)' '$MANAGED_SERVER' >'$TEMP_DIR/minimal-server.json' && bash '$SETTINGS_SCRIPT' '$TEMP_DIR/minimal-server.json' \"\$(command -v jq)\" '$TEMP_DIR/.env' '$STATE_DIR' && jq -e '.favorites == [{\"provider\": \"opencode\", \"model\": \"opencode/custom\"}] and .providerModelPreferences == {\"opencode\": {\"hiddenModels\": [\"opencode/old\"], \"modelOrder\": [\"opencode/custom\"]}} and .defaultModelSelection == {\"instanceId\": \"opencode\", \"model\": \"opencode/custom\"} and .fallbackModelSelection == {\"instanceId\": \"opencode\", \"model\": \"opencode/fallback\"} and .textGenerationModelSelection == {\"instanceId\": \"opencode\", \"model\": \"opencode/textgen\"} and .reviewGuideModelSelection == {\"instanceId\": \"opencode\", \"model\": \"opencode/review\"}' '$STATE_DIR/settings.json' >/dev/null"
The status should be success
The output should start with 'Applied to the T3 Code settings: '
End

It 'refreshes provider health every minute without dropping app-owned overrides'
printf 'CLIPROXY_API_KEY=%s\n' DUMMY >"$TEMP_DIR/.env"
cat >"$STATE_DIR/settings.json" <<'JSON'
{"backgroundActivity": {"schemaVersion": 1, "profile": "custom", "baseProfile": "balanced", "overrides": {"idleClientTtl": 120000}}}
JSON
When run env HOME="$TEMP_DIR" bash -c "bash '$SETTINGS_SCRIPT' '$MANAGED_SERVER' \"\$(command -v jq)\" '$TEMP_DIR/.env' '$STATE_DIR' && jq -e '.backgroundActivity.overrides.providerHealthRefreshInterval == 60000 and .backgroundActivity.overrides.idleClientTtl == 120000 and .backgroundActivity.profile == \"custom\"' '$STATE_DIR/settings.json' >/dev/null"
The status should be success
The output should start with 'Applied to the T3 Code settings: '
End

It 'leaves a malformed settings.json untouched'
echo 'not json' >"$STATE_DIR/settings.json"
When run env HOME="$TEMP_DIR" bash -c "bash '$SETTINGS_SCRIPT' '$MANAGED_SERVER' \"\$(command -v jq)\" '$TEMP_DIR/.env' '$STATE_DIR' && grep -q 'not json' '$STATE_DIR/settings.json'"
The status should be success
The stderr should include 'malformed, leaving them unchanged'
End

It 'seeds the Codex auth record so the instance is not reported as logged out'
printf 'CLIPROXY_API_KEY=test\n' >"$TEMP_DIR/shared-values"
When run env HOME="$TEMP_DIR" bash -c "mkdir -p '$TEMP_DIR/.codex-t3/cliproxy' && bash '$SETTINGS_SCRIPT' '$MANAGED_SERVER' \"\$(command -v jq)\" '$TEMP_DIR/shared-values' '$STATE_DIR' && jq -e '.OPENAI_API_KEY == \"test\"' '$TEMP_DIR/.codex-t3/cliproxy/auth.json' >/dev/null"
The status should be success
End

It 'writes no Codex auth record when the key is missing'
: >"$TEMP_DIR/.env"
When run env -u CLIPROXY_API_KEY HOME="$TEMP_DIR" bash -c "mkdir -p '$TEMP_DIR/.codex-t3/cliproxy' && bash '$SETTINGS_SCRIPT' '$MANAGED_SERVER' \"\$(command -v jq)\" '$TEMP_DIR/.env' '$STATE_DIR' && [ ! -e '$TEMP_DIR/.codex-t3/cliproxy/auth.json' ]"
The status should be success
The stderr should include 'CLIPROXY_API_KEY not found'
End

It 'does not carry a committed credential in the managed template'
When run bash -c "! grep -qE 'sk-|sk_' '$MANAGED_SERVER'"
The status should be success
End

It 'creates client-settings.json with the managed favorites'
When run env HOME="$TEMP_DIR" bash -c "bash '$CLIENT_SCRIPT' '$MANAGED_CLIENT' \"\$(command -v jq)\" '$STATE_DIR' && jq -e '.favorites | map(.provider) | index(\"codex-cliproxy\") != null' '$STATE_DIR/client-settings.json' >/dev/null"
The status should be success
End

It 'replaces managed favorites without duplicating them'
cat >"$STATE_DIR/client-settings.json" <<'JSON'
{"favorites": [{"provider": "opencode", "model": "opencode/free"}, {"provider": "codex-cliproxy", "model": "gpt-5.6-sol"}]}
JSON
When run env HOME="$TEMP_DIR" bash -c "bash '$CLIENT_SCRIPT' '$MANAGED_CLIENT' \"\$(command -v jq)\" '$STATE_DIR' && jq -e '([.favorites[] | select(.provider == \"codex-cliproxy\")] | length == 1) and (.favorites | map(.provider) | index(\"opencode\") != null)' '$STATE_DIR/client-settings.json' >/dev/null"
The status should be success
End

It 'merges the managed load-balancing toggle over an existing value'
cat >"$STATE_DIR/client-settings.json" <<'JSON'
{"loadBalancingEnabled": false, "loadBalancingWeights": {"env-a": 0}}
JSON
When run env HOME="$TEMP_DIR" bash -c "bash '$CLIENT_SCRIPT' '$MANAGED_CLIENT' \"\$(command -v jq)\" '$STATE_DIR' && jq -e '.loadBalancingEnabled == true and .loadBalancingWeights[\"env-a\"] == 0' '$STATE_DIR/client-settings.json' >/dev/null"
The status should be success
End

It 'overrides a managed weight, keeps a device-local one, and adds the rest'
cat >"$STATE_DIR/client-settings.json" <<'JSON'
{"loadBalancingWeights": {"env-a": 0, "df67cbf5-ef55-405a-91ca-d5b506c339bc": 50}}
JSON
When run env HOME="$TEMP_DIR" bash -c "bash '$CLIENT_SCRIPT' '$MANAGED_CLIENT' \"\$(command -v jq)\" '$STATE_DIR' && jq -e '.loadBalancingWeights[\"df67cbf5-ef55-405a-91ca-d5b506c339bc\"] == 25 and .loadBalancingWeights[\"env-a\"] == 0 and ([.loadBalancingWeights[] | select(. == 100)] | length) == 6' '$STATE_DIR/client-settings.json' >/dev/null"
The status should be success
End

It 'forces repository grouping and clears per-project overrides'
cat >"$STATE_DIR/client-settings.json" <<'JSON'
{"sidebarProjectGroupingMode": "separate", "sidebarProjectGroupingOverrides": {"env-a:/root/dotfiles": "separate"}, "theme": "dark"}
JSON
When run env HOME="$TEMP_DIR" bash -c "bash '$CLIENT_SCRIPT' '$MANAGED_CLIENT' \"\$(command -v jq)\" '$STATE_DIR' && jq -e '.sidebarProjectGroupingMode == \"repository\" and .sidebarProjectGroupingOverrides == {} and .theme == \"dark\"' '$STATE_DIR/client-settings.json' >/dev/null"
The status should be success
End

It 'leaves the load-balancing toggle alone when the template omits it'
cat >"$STATE_DIR/client-settings.json" <<'JSON'
{"loadBalancingEnabled": false}
JSON
When run env HOME="$TEMP_DIR" bash -c "jq 'del(.loadBalancingEnabled)' '$MANAGED_CLIENT' >'$TEMP_DIR/managed-without-toggle.json' && bash '$CLIENT_SCRIPT' '$TEMP_DIR/managed-without-toggle.json' \"\$(command -v jq)\" '$STATE_DIR' && jq -e '.loadBalancingEnabled == false' '$STATE_DIR/client-settings.json' >/dev/null"
The status should be success
End
End

Describe 'config/t3code/activate-settings.sh and a running T3'
SETTINGS_SCRIPT="$PWD/config/t3code/activate-settings.sh"
MANAGED_SERVER="$PWD/config/t3code/server-settings.json"

# Starts from a finished activation, so each test changes one thing.
setup() {
  TEMP_DIR=$(mktemp -d)
  STATE_DIR="$TEMP_DIR/userdata"
  CLAUDE_STORE="$STATE_DIR/secrets/provider-env-Y2xhdWRlLWNsaXByb3h5-QU5USFJPUElDX0FVVEhfVE9LRU4.bin"
  mkdir -p "$STATE_DIR"
  printf '%s\n' '#!/usr/bin/env bash' \
    'printf "%s\n" "$*" >>"${0%/*}/systemctl.log"' \
    '[ "$2" != is-active ] || cat "${0%/*}/t3-state"' >"$TEMP_DIR/systemctl"
  chmod +x "$TEMP_DIR/systemctl"
  use_key first-dummy
  activate https://old.example ''
  t3_is active
  before="$(snapshot)"
}

cleanup() {
  rm -rf "$TEMP_DIR"
}

use_key() { printf 'CLIPROXY_API_KEY=%s\n' "$1" >"$TEMP_DIR/shared-values"; }
t3_is() { printf '%s' "$1" >"$TEMP_DIR/t3-state"; }

activate() {
  env HOME="$TEMP_DIR" bash "$SETTINGS_SCRIPT" \
    "$MANAGED_SERVER" "$(command -v jq)" "$TEMP_DIR/shared-values" "$STATE_DIR" \
    "${2-$TEMP_DIR/systemctl}" grok "$1"
}

snapshot() {
  find "$STATE_DIR" "$TEMP_DIR/.codex-t3" -type f -printf '%p %T@ ' -exec sha256sum {} \; | sort
}

untouched() { [ "$before" = "$(snapshot)" ]; }
restarted() { grep -q 'restart t3code.service' "$TEMP_DIR/systemctl.log" 2>/dev/null; }
base_url() {
  jq -r '.providerInstances["claude-cliproxy"].environment[] | select(.name == "ANTHROPIC_BASE_URL").value' "$STATE_DIR/settings.json"
}

Before 'setup'
After 'cleanup'

It 'names a changed field without writing it'
When call activate https://new.example
The status should be success
The output should include 'providerInstances.claude-cliproxy.environment.ANTHROPIC_BASE_URL.value'
The output should not include 'new.example'
The output should not include 'old.example'
Assert untouched
Assert [ "$(restarted && echo yes)" = "" ]
End

It 'names a changed key without writing it'
use_key second-dummy
When call activate https://old.example
The status should be success
The output should include 'claude-cliproxy.ANTHROPIC_AUTH_TOKEN'
The output should include 'codex-cliproxy.CLIPROXY_API_KEY'
The output should include '.codex-t3/cliproxy/auth.json'
The output should not include 'dummy'
Assert untouched
Assert [ "$(restarted && echo yes)" = "" ]
End

It 'names a stored placeholder without removing it'
printf '%s' '__CLIPROXY_API_KEY__' >"$CLAUDE_STORE"
before="$(snapshot)"
When call activate https://old.example
The status should be success
The output should include 'claude-cliproxy.ANTHROPIC_AUTH_TOKEN'
The output should not include 'dummy'
Assert untouched
Assert [ "$(restarted && echo yes)" = "" ]
End

It 'ignores the key and base URL of the caller'
export CLIPROXY_API_KEY=ambient-dummy CLIPROXY_BASE_URL=https://ambient.example
When call activate https://old.example
The status should be success
The output should equal ''
Assert untouched
End

It 'applies at the next start of T3 what a switch held back'
start_after_switch() {
  use_key second-dummy
  activate https://new.example
  untouched || return 1
  export CLIPROXY_API_KEY=ambient-dummy CLIPROXY_BASE_URL=https://ambient.example
  activate https://new.example ''
  activate https://new.example
}
When call start_after_switch
The status should be success
The line 1 of output should include 'its next start applies what differs: '
The line 2 of output should start with 'Applied to the T3 Code settings: '
The lines of output should equal 2
The result of function base_url should equal 'https://new.example'
The contents of file "$CLAUDE_STORE" should equal 'second-dummy'
Assert [ "$(restarted && echo yes)" = "" ]
End

It 'keeps the key T3 holds when only the caller has another'
printf '' >"$TEMP_DIR/shared-values"
export CLIPROXY_API_KEY=ambient-dummy
When call activate https://old.example ''
The status should be success
The output should equal ''
The contents of file "$CLAUDE_STORE" should equal 'first-dummy'
End

It 'says nothing when nothing differs'
When call activate https://old.example
The status should be success
The output should equal ''
Assert untouched
Assert [ "$(restarted && echo yes)" = "" ]
End

It 'names a setting whose list only changed order'
jq '.favorites |= reverse' "$STATE_DIR/settings.json" >"$TEMP_DIR/reordered.json"
cp -f "$TEMP_DIR/reordered.json" "$STATE_DIR/settings.json"
before="$(snapshot)"
When call activate https://old.example
The status should be success
The output should end with ': favorites'
Assert untouched
End

It 'holds a change when the user manager does not answer'
printf '%s\n' '#!/usr/bin/env bash' 'echo "Failed to connect to bus" >&2' 'exit 1' >"$TEMP_DIR/systemctl"
When call activate https://new.example
The status should be success
The output should include 'ANTHROPIC_BASE_URL'
The stderr should include 'Failed to connect to bus'
Assert untouched
End

Describe 'in a state other than active'
Parameters
activating
deactivating
reloading
End

It "holds a change while the unit state is '$1'"
t3_is "$1"
When call activate https://new.example
The status should be success
The output should include 'ANTHROPIC_BASE_URL'
Assert untouched
Assert [ "$(restarted && echo yes)" = "" ]
End
End

Describe 'once it has stopped'
Parameters
inactive
failed
unknown
End

It "applies a changed field and key when the unit is '$1'"
t3_is "$1"
use_key second-dummy
When call activate https://new.example
The status should be success
The output should start with 'Applied to the T3 Code settings: '
The output should include 'claude-cliproxy.ANTHROPIC_AUTH_TOKEN'
The output should include 'environment.ANTHROPIC_BASE_URL.value'
The output should not include 'dummy'
The result of function base_url should equal 'https://new.example'
The contents of file "$CLAUDE_STORE" should equal 'second-dummy'
Assert restarted
End
End

It 'applies a changed field and key without a systemctl path'
use_key second-dummy
When call activate https://new.example ''
The status should be success
The output should start with 'Applied to the T3 Code settings: '
The output should include 'claude-cliproxy.ANTHROPIC_AUTH_TOKEN'
The output should include 'environment.ANTHROPIC_BASE_URL.value'
The output should not include 'dummy'
The result of function base_url should equal 'https://new.example'
The contents of file "$CLAUDE_STORE" should equal 'second-dummy'
End
End

Describe 'config/t3code grok binary path'
SETTINGS_SCRIPT="$PWD/config/t3code/activate-settings.sh"
MANAGED_SERVER="$PWD/config/t3code/server-settings.json"

setup() {
  TEMP_DIR=$(mktemp -d)
  STATE_DIR="$TEMP_DIR/userdata"
  mkdir -p "$STATE_DIR"
  printf 'CLIPROXY_API_KEY=k\n' >"$TEMP_DIR/.env"
}

cleanup() {
  rm -rf "$TEMP_DIR"
}

Before 'setup'
After 'cleanup'

It 'points the grok instance at the wrapper'
When run env HOME="$TEMP_DIR" bash -c "bash '$SETTINGS_SCRIPT' '$MANAGED_SERVER' \"\$(command -v jq)\" '$TEMP_DIR/.env' '$STATE_DIR' '' /store/grok.sh && jq -e '.providerInstances.grok.driver == \"grok\" and .providerInstances.grok.config.binaryPath == \"/store/grok.sh\"' '$STATE_DIR/settings.json' >/dev/null"
The status should be success
End

It 'keeps the user grok instance settings when overriding the binary path'
cat >"$STATE_DIR/settings.json" <<'JSON'
{"providerInstances":{"grok":{"driver":"grok","enabled":false,"config":{"binaryPath":"grok","customModels":["m"]}}}}
JSON
When run env HOME="$TEMP_DIR" bash -c "bash '$SETTINGS_SCRIPT' '$MANAGED_SERVER' \"\$(command -v jq)\" '$TEMP_DIR/.env' '$STATE_DIR' '' /store/grok.sh && jq -e '(.providerInstances.grok | del(.environment)) == {driver: \"grok\", enabled: false, config: {binaryPath: \"/store/grok.sh\", customModels: [\"m\"]}}' '$STATE_DIR/settings.json' >/dev/null"
The status should be success
The output should start with 'Applied to the T3 Code settings: '
End

It 'falls back to grok on PATH without a wrapper argument'
When run env HOME="$TEMP_DIR" bash -c "bash '$SETTINGS_SCRIPT' '$MANAGED_SERVER' \"\$(command -v jq)\" '$TEMP_DIR/.env' '$STATE_DIR' && jq -e '.providerInstances.grok.config.binaryPath == \"grok\"' '$STATE_DIR/settings.json' >/dev/null"
The status should be success
End
End

Describe 'config/t3code/grok.sh'
WRAPPER="$PWD/config/t3code/grok.sh"

# Mirrors the npm layout: the package's bin/grok launches $HOME/.grok/bin/grok,
# and bin/postinstall.js repoints that symlink at grok-<version>, but only for a
# global install; any other unpacks the binary into the package.
setup() {
  TEMP_DIR=$(mktemp -d)
  PKG="$TEMP_DIR/lib/node_modules/@xai-official/grok"
  mkdir -p "$PKG/bin" "$TEMP_DIR/bin" "$TEMP_DIR/.grok/bin"
  printf '{\n  "name": "@xai-official/grok",\n  "version": "1.0.70"\n}\n' >"$PKG/package.json"
  printf '#!/usr/bin/env bash\nexec "$HOME/.grok/bin/grok" "$@"\n' >"$PKG/bin/grok"
  printf '%s\n' \
    'const fs = require("fs");' \
    'const link = `${process.env.HOME}/.grok/bin/grok`;' \
    'if (process.env.npm_config_global !== "true") {' \
    '  fs.writeFileSync(__dirname + "/grok-native", "binary");' \
    '  process.exit();' \
    '}' \
    'fs.rmSync(link, { force: true });' \
    'fs.symlinkSync("grok-1.0.70", link);' \
    'console.log("repointed");' >"$PKG/bin/postinstall.js"
  printf '#!/usr/bin/env bash\necho "grok 1.0.67 $*"\n' >"$TEMP_DIR/.grok/bin/grok-1.0.67"
  printf '#!/usr/bin/env bash\necho "grok 1.0.70 $*"\n' >"$TEMP_DIR/.grok/bin/grok-1.0.70"
  chmod +x "$PKG/bin/grok" "$TEMP_DIR/.grok/bin/grok-1.0.67" "$TEMP_DIR/.grok/bin/grok-1.0.70"
  ln -s grok-1.0.67 "$TEMP_DIR/.grok/bin/grok"
  ln -s ../lib/node_modules/@xai-official/grok/bin/grok "$TEMP_DIR/bin/grok"
}

cleanup() {
  rm -rf "$TEMP_DIR"
}

Before 'setup'
After 'cleanup'

It 'repoints a stale launcher before running grok'
When run env -u GROK_HOME HOME="$TEMP_DIR" PATH="$TEMP_DIR/bin:$PATH" bash "$WRAPPER" --version
The status should be success
The output should equal 'grok 1.0.70 --version'
The stderr should include 'repointed'
End

It 'leaves a current launcher alone'
ln -sfn grok-1.0.70 "$TEMP_DIR/.grok/bin/grok"
When run env -u GROK_HOME HOME="$TEMP_DIR" PATH="$TEMP_DIR/bin:$PATH" bash "$WRAPPER" --version
The status should be success
The output should equal 'grok 1.0.70 --version'
The stderr should equal ''
End

It 'fails when grok is not on PATH'
When run env HOME="$TEMP_DIR" PATH="/usr/bin:/bin" bash "$WRAPPER" --version
The status should equal 127
The stderr should include 'grok: not found on PATH'
End
End
