#!/usr/bin/env bash
# shellcheck disable=SC2016,SC2329

Describe 'config/codex/activate.sh'
SCRIPT="$PWD/config/codex/activate.sh"
SYNC_SCRIPT="$PWD/config/codex/sync-desktop-settings.sh"
ENSURE_AGENT_SCRIPT="$PWD/config/codex/ensure-desktop-settings-agent.sh"
HOOKS_JSON="$PWD/config/codex/hooks.json"
CONFIG_TOML="$PWD/config/codex/config.toml"
DESKTOP_SETTINGS_JSON="$PWD/config/codex/desktop-settings.json"
PROFILES_DIR="$PWD/config/codex/profiles"

It 'uses bash shebang'
When run bash -c "head -1 '$SCRIPT'"
The output should include '#!/usr/bin/env bash'
End

It 'creates hooks directory'
When run bash -c "grep 'mkdir -p' '$SCRIPT'"
The output should include '.codex/hooks'
End

It 'copies config.toml with restricted permissions'
When run bash -c "grep 'chmod 600' '$SCRIPT'"
The output should include 'chmod 600'
End

It 'copies hooks.json'
When run bash -c "grep 'HOOKS_JSON' '$SCRIPT'"
The output should include 'HOOKS_JSON'
End

It 'installs the managed hooks unchanged'
TMP_HOME="$(mktemp -d)"
TMP_SYNC="$TMP_HOME/sync.sh"
mkdir -p "$TMP_HOME/bin"
cat >"$TMP_SYNC" <<'SH'
#!/usr/bin/env bash
set -euo pipefail
SH
chmod +x "$TMP_SYNC"

When run bash -c 'HOME="$1" PATH="$1/bin:/usr/bin:/bin" bash "$2" "$3" "$4" "$5" "$6" "$7" "$8" && cmp -s "$9" "$1/.codex/hooks.json"' _ "$TMP_HOME" "$SCRIPT" "$CONFIG_TOML" "$HOOKS_JSON" "$DESKTOP_SETTINGS_JSON" "$(command -v jq)" "$TMP_SYNC" "$PROFILES_DIR" "$HOOKS_JSON"
The status should be success
End

It 'gives the T3 Code CLIProxy home the managed config routed through CLIProxy'
TMP_HOME="$(mktemp -d)"
TMP_SYNC="$TMP_HOME/sync.sh"
printf '#!/usr/bin/env bash\n' >"$TMP_SYNC"
chmod +x "$TMP_SYNC"
mkdir -p "$TMP_HOME/.codex-t3/cliproxy"
printf '[projects."/kept"]\ntrust_level = "trusted"\n' >"$TMP_HOME/.codex-t3/cliproxy/config.toml"

When run bash -c 'HOME="$1" bash "$2" "$3" "$4" "$5" "$6" "$7" "$8" && t3="$1/.codex-t3/cliproxy" && head -1 "$t3/config.toml" | grep -qx "model_provider = \"cliproxyapi\"" && grep -q "default_subagent_model" "$t3/config.toml" && grep -qF "[projects.\"/kept\"]" "$t3/config.toml" && cmp -s "$4" "$t3/hooks.json"' _ "$TMP_HOME" "$SCRIPT" "$CONFIG_TOML" "$HOOKS_JSON" "$DESKTOP_SETTINGS_JSON" "$(command -v jq)" "$TMP_SYNC" "$PROFILES_DIR"
The status should be success
End

It 'symlinks default and T3 Code CLIProxy Codex homes to global ~/AGENTS.md'
TMP_HOME="$(mktemp -d)"
TMP_SYNC="$TMP_HOME/sync.sh"
printf '#!/usr/bin/env bash\n' >"$TMP_SYNC"
chmod +x "$TMP_SYNC"
mkdir -p "$TMP_HOME/.codex" "$TMP_HOME/.codex-t3/cliproxy"
printf '# Global Rules\n' >"$TMP_HOME/AGENTS.md"
printf 'stale\n' >"$TMP_HOME/.codex/AGENTS.md"
printf 'stale\n' >"$TMP_HOME/.codex-t3/cliproxy/AGENTS.md"

When run bash -c 'HOME="$1" bash "$2" "$3" "$4" "$5" "$6" "$7" "$8" && test -L "$1/.codex/AGENTS.md" && test -L "$1/.codex-t3/cliproxy/AGENTS.md" && test "$(readlink "$1/.codex/AGENTS.md")" = "$1/AGENTS.md" && test "$(readlink "$1/.codex-t3/cliproxy/AGENTS.md")" = "$1/AGENTS.md" && cmp -s "$1/AGENTS.md" "$1/.codex/AGENTS.md" && cmp -s "$1/AGENTS.md" "$1/.codex-t3/cliproxy/AGENTS.md"' _ "$TMP_HOME" "$SCRIPT" "$CONFIG_TOML" "$HOOKS_JSON" "$DESKTOP_SETTINGS_JSON" "$(command -v jq)" "$TMP_SYNC" "$PROFILES_DIR"
The status should be success
End

It 'declares the Codex Desktop Git and worktree preferences'
When run jq -r '[.["git-branch-prefix"], .["git-pull-request-merge-method"], .["git-always-force-push"], .["git-create-pull-request-as-draft"], .["worktree-auto-cleanup-enabled"], .["worktree-keep-count"]] | @tsv' "$DESKTOP_SETTINGS_JSON"
The output should eq 'codex/	squash	true	true	true	300'
End

It 'persists inline review delivery through config.toml'
When run grep -qF 'reviewDelivery = "inline"' "$CONFIG_TOML"
The status should be success
End

It 'merges managed Desktop settings into the app-owned atom state without replacing unrelated state'
TMP_HOME="$(mktemp -d)"
mkdir -p "$TMP_HOME/.codex"
cat >"$TMP_HOME/.codex/.codex-global-state.json" <<'JSON'
{
  "unrelated-top-level": "preserved",
  "electron-persisted-atom-state": {
    "unrelated-setting": 42
  },
  "git-always-force-push": false
}
JSON

When run bash -c 'HOME="$1" bash "$2" "$3" "$4" "$5" "$6" "$7" "$8" && jq -r ".[\"unrelated-top-level\"], .[\"electron-persisted-atom-state\"][\"unrelated-setting\"], .[\"electron-persisted-atom-state\"][\"git-always-force-push\"], .[\"electron-persisted-atom-state\"][\"git-pull-request-merge-method\"], .[\"electron-persisted-atom-state\"][\"worktree-keep-count\"], has(\"worktree-keep-count\")" "$1/.codex/.codex-global-state.json"' _ "$TMP_HOME" "$SCRIPT" "$CONFIG_TOML" "$HOOKS_JSON" "$DESKTOP_SETTINGS_JSON" "$(command -v jq)" "$SYNC_SCRIPT" "$PROFILES_DIR"
The status should be success
The line 1 should eq 'preserved'
The line 2 should eq '42'
The line 3 should eq 'true'
The line 4 should eq 'squash'
The line 5 should eq '300'
The line 6 should eq 'false'
End

It 'installs named profiles and removes the legacy table from the active base config'
TMP_HOME="$(mktemp -d)"
mkdir -p "$TMP_HOME/.codex"
printf '[profiles.cliproxy]\nmodel = "stale"\n' >"$TMP_HOME/.codex/config.toml"
When run bash -c 'HOME="$1" bash "$2" "$3" "$4" "$5" "$6" "$7" "$8" && for profile in cliproxy cliproxy-astra cliproxy-sol cliproxy-luna qwen-local; do cmp "$8/$profile.config.toml" "$1/.codex/$profile.config.toml" || exit 1; done && ! grep -q "^\[profiles\." "$1/.codex/config.toml"' _ "$TMP_HOME" "$SCRIPT" "$CONFIG_TOML" "$HOOKS_JSON" "$DESKTOP_SETTINGS_JSON" "$(command -v jq)" "$SYNC_SCRIPT" "$PROFILES_DIR"
The status should be success
End

It 'keeps Codex directory and hook trust across repeated activations'
TMP_HOME="$(mktemp -d)"
mkdir -p "$TMP_HOME/.codex"
cat >"$TMP_HOME/.codex/config.toml" <<'TOML'
model = "stale"

[projects."/repo"]
trust_level = "trusted"

[tui.model_availability_nux]
stale = 1

[hooks.state]

[hooks.state."/home/.codex/hooks.json:pre_tool_use:0:0"]
trusted_hash = "sha256:base"
TOML
cat >"$TMP_HOME/.codex/cliproxy.config.toml" <<'TOML'
model = "stale"

[hooks.state."/home/.codex/hooks.json:pre_tool_use:0:0"]
trusted_hash = "sha256:profile"
TOML
When run bash -c 'for run in 1 2; do HOME="$1" bash "$2" "$3" "$4" "$5" "$6" "$7" "$8" || exit 1; done && config="$1/.codex/config.toml" && profile="$1/.codex/cliproxy.config.toml" && cmp -s "$3" <(head -n "$(wc -l <"$3")" "$config") && cmp -s "$8/cliproxy.config.toml" <(head -n "$(wc -l <"$8/cliproxy.config.toml")" "$profile") && [[ $(grep -cxF "[projects.\"/repo\"]" "$config") == 1 && $(grep -cxF "trust_level = \"trusted\"" "$config") == 1 && $(grep -cxF "[hooks.state]" "$config") == 1 && $(grep -cxF "trusted_hash = \"sha256:base\"" "$config") == 1 && $(grep -cxF "trusted_hash = \"sha256:profile\"" "$profile") == 1 ]] && ! grep -q -e "^model = \"stale\"" -e "tui.model_availability_nux" "$config" "$profile"' _ "$TMP_HOME" "$SCRIPT" "$CONFIG_TOML" "$HOOKS_JSON" "$DESKTOP_SETTINGS_JSON" "$(command -v jq)" "$SYNC_SCRIPT" "$PROFILES_DIR"
The status should be success
End

It 'collapses duplicate trust tables left by a concurrent or interrupted write'
TMP_HOME="$(mktemp -d)"
TMP_SYNC="$TMP_HOME/sync.sh"
printf '#!/usr/bin/env bash\n' >"$TMP_SYNC"
chmod +x "$TMP_SYNC"
mkdir -p "$TMP_HOME/.codex"
cat >"$TMP_HOME/.codex/config.toml" <<'TOML'
[projects."/repo"]
trust_level = "trusted"

[projects."/repo"]
trust_level = "trusted"

[hooks.state."/home/.codex/hooks.json:pre_tool_use:0:0"]
trusted_hash = "sha256:dup"

[hooks.state."/home/.codex/hooks.json:pre_tool_use:0:0"]
trusted_hash = "sha256:dup"
TOML
When run bash -c 'HOME="$1" bash "$2" "$3" "$4" "$5" "$6" "$7" "$8" && config="$1/.codex/config.toml" && [[ $(grep -cxF "[projects.\"/repo\"]" "$config") == 1 ]] && [[ $(grep -cxF "trust_level = \"trusted\"" "$config") == 1 ]] && [[ $(grep -cxF "[hooks.state.\"/home/.codex/hooks.json:pre_tool_use:0:0\"]" "$config") == 1 ]] && [[ $(grep -cxF "trusted_hash = \"sha256:dup\"" "$config") == 1 ]] && ! ls -A "$1/.codex" | grep -q "^\\."' _ "$TMP_HOME" "$SCRIPT" "$CONFIG_TOML" "$HOOKS_JSON" "$DESKTOP_SETTINGS_JSON" "$(command -v jq)" "$TMP_SYNC" "$PROFILES_DIR"
The status should be success
End

It 'ignores trust-like headers inside multiline strings'
TMP_HOME="$(mktemp -d)"
mkdir -p "$TMP_HOME/.codex"
cat >"$TMP_HOME/.codex/config.toml" <<'TOML'
notes = """
[projects."/basic"]
"""
literal = '''
[hooks.state."/literal:pre_tool_use:0:0"]
'''

[projects."/repo"]
trust_level = "trusted"
TOML
When run bash -c 'HOME="$1" bash "$2" "$3" "$4" "$5" "$6" "$7" "$8" && config="$1/.codex/config.toml" && [[ $(grep -cxF "[projects.\"/repo\"]" "$config") == 1 ]] && ! grep -q -e "/basic" -e "/literal" -e "^\"\"\"" -e "^'"'''"'" "$config"' _ "$TMP_HOME" "$SCRIPT" "$CONFIG_TOML" "$HOOKS_JSON" "$DESKTOP_SETTINGS_JSON" "$(command -v jq)" "$SYNC_SCRIPT" "$PROFILES_DIR"
The status should be success
End

It 'keeps trust tables after nested, escaped, and commented delimiters'
TMP_HOME="$(mktemp -d)"
mkdir -p "$TMP_HOME/.codex"
cat >"$TMP_HOME/.codex/config.toml" <<'TOML'
escaped = """x\"""
[projects."/escaped"]
"""
nested = """a'''b"""
single = "'''"
commented = 1 # """

[projects."/repo"]
trust_level = "trusted"
TOML
When run bash -c 'HOME="$1" bash "$2" "$3" "$4" "$5" "$6" "$7" "$8" && config="$1/.codex/config.toml" && [[ $(grep -cxF "[projects.\"/repo\"]" "$config") == 1 ]] && ! grep -q "/escaped" "$config"' _ "$TMP_HOME" "$SCRIPT" "$CONFIG_TOML" "$HOOKS_JSON" "$DESKTOP_SETTINGS_JSON" "$(command -v jq)" "$SYNC_SCRIPT" "$PROFILES_DIR"
The status should be success
End

It 'restores managed atom-state Desktop settings after the app replaces its state'
TMP_HOME="$(mktemp -d)"
mkdir -p "$TMP_HOME/.codex"
cat >"$TMP_HOME/.codex/.codex-global-state.json" <<'JSON'
{
  "unrelated-top-level": "preserved",
  "electron-persisted-atom-state": {
    "unrelated-setting": 42
  }
}
JSON

When run bash -c 'HOME="$1" bash "$2" "$3" "$4" && jq -r ".[\"unrelated-top-level\"], .[\"electron-persisted-atom-state\"][\"unrelated-setting\"], .[\"electron-persisted-atom-state\"][\"git-branch-prefix\"], .[\"electron-persisted-atom-state\"][\"worktree-keep-count\"], has(\"worktree-keep-count\")" "$1/.codex/.codex-global-state.json"' _ "$TMP_HOME" "$SYNC_SCRIPT" "$DESKTOP_SETTINGS_JSON" "$(command -v jq)"
The status should be success
The line 1 should eq 'preserved'
The line 2 should eq '42'
The line 3 should eq 'codex/'
The line 4 should eq '300'
The line 5 should eq 'false'
End

It 'removes stale top-level copies of managed Desktop settings'
TMP_HOME="$(mktemp -d)"
mkdir -p "$TMP_HOME/.codex"
cat >"$TMP_HOME/.codex/.codex-global-state.json" <<'JSON'
{
  "git-branch-prefix": "stale/",
  "worktree-keep-count": 15,
  "electron-persisted-atom-state": {
    "unrelated-setting": 42
  }
}
JSON

When run bash -c 'HOME="$1" bash "$2" "$3" "$4" && jq -r ".[\"electron-persisted-atom-state\"][\"unrelated-setting\"], .[\"electron-persisted-atom-state\"][\"git-branch-prefix\"], .[\"electron-persisted-atom-state\"][\"worktree-keep-count\"], has(\"git-branch-prefix\"), has(\"worktree-keep-count\")" "$1/.codex/.codex-global-state.json"' _ "$TMP_HOME" "$SYNC_SCRIPT" "$DESKTOP_SETTINGS_JSON" "$(command -v jq)"
The status should be success
The line 1 should eq '42'
The line 2 should eq 'codex/'
The line 3 should eq '300'
The line 4 should eq 'false'
The line 5 should eq 'false'
End

It 'does not rewrite state when managed Desktop settings already match'
TMP_HOME="$(mktemp -d)"
mkdir -p "$TMP_HOME/.codex"
jq -n --slurpfile settings "$DESKTOP_SETTINGS_JSON" '{
  "unrelated-top-level": "preserved",
  "electron-persisted-atom-state": $settings[0]
}' >"$TMP_HOME/.codex/.codex-global-state.json"

When run bash -c 'HOME="$1" bash "$2" "$3" "$4" && before=$(ls -di "$1/.codex/.codex-global-state.json") && before=${before%% *} && HOME="$1" bash "$2" "$3" "$4" && after=$(ls -di "$1/.codex/.codex-global-state.json") && after=${after%% *} && test "$before" = "$after" && printf "%s\\n" unchanged' _ "$TMP_HOME" "$SYNC_SCRIPT" "$DESKTOP_SETTINGS_JSON" "$(command -v jq)"
The status should be success
The output should eq 'unchanged'
End

It 'installs and bootstraps a missing Desktop settings LaunchAgent'
TMP_HOME="$(mktemp -d)"
MOCK_BIN="$TMP_HOME/bin"
LAUNCHCTL_LOG="$TMP_HOME/launchctl.log"
SOURCE_PLIST="$TMP_HOME/source.plist"
mkdir -p "$MOCK_BIN"
printf '%s\n' '<plist><dict><key>Label</key><string>test-agent</string></dict></plist>' >"$SOURCE_PLIST"
cat >"$MOCK_BIN/launchctl" <<'SH'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$LAUNCHCTL_LOG"
if [[ $1 == print ]]; then
  exit 1
fi
SH
chmod +x "$MOCK_BIN/launchctl"

When run bash -c 'HOME="$1" LAUNCHCTL_LOG="$2" bash "$3" "test-agent" "$4" "$5" "$(command -v install)" "$(command -v id)" && cmp -s "$4" "$1/Library/LaunchAgents/test-agent.plist" && cat "$2"' _ "$TMP_HOME" "$LAUNCHCTL_LOG" "$ENSURE_AGENT_SCRIPT" "$SOURCE_PLIST" "$MOCK_BIN/launchctl"
The status should be success
The line 1 should eq "print gui/$(id -u)/test-agent"
The line 2 should eq "bootstrap gui/$(id -u) $TMP_HOME/Library/LaunchAgents/test-agent.plist"
End

It 'replaces a stale plist without restarting an already loaded agent'
TMP_HOME="$(mktemp -d)"
MOCK_BIN="$TMP_HOME/bin"
LAUNCHCTL_LOG="$TMP_HOME/launchctl.log"
SOURCE_PLIST="$TMP_HOME/source.plist"
mkdir -p "$MOCK_BIN" "$TMP_HOME/Library/LaunchAgents"
printf '%s\n' '<plist><dict><key>Label</key><string>test-agent</string></dict></plist>' >"$SOURCE_PLIST"
printf '%s\n' '<plist><dict><key>Label</key><string>stale-agent</string></dict></plist>' >"$TMP_HOME/Library/LaunchAgents/test-agent.plist"
cat >"$MOCK_BIN/launchctl" <<'SH'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$LAUNCHCTL_LOG"
exit 0
SH
chmod +x "$MOCK_BIN/launchctl"

When run bash -c 'HOME="$1" LAUNCHCTL_LOG="$2" bash "$3" "test-agent" "$4" "$5" "$(command -v install)" "$(command -v id)" && cmp -s "$4" "$1/Library/LaunchAgents/test-agent.plist" && cat "$2"' _ "$TMP_HOME" "$LAUNCHCTL_LOG" "$ENSURE_AGENT_SCRIPT" "$SOURCE_PLIST" "$MOCK_BIN/launchctl"
The status should be success
The output should eq "print gui/$(id -u)/test-agent"
End

It 'registers the shared main/master push blocker'
When run jq -r '.hooks.PreToolUse[] | select(.matcher == "Bash") | .hooks[].command' "$HOOKS_JSON"
The output should include 'config/shared/hooks/block-git-push.sh'
End

It 'registers the shared GitHub settings blocker'
When run jq -r '.hooks.PreToolUse[] | select(.matcher == "Bash") | .hooks[].command' "$HOOKS_JSON"
The output should include 'config/shared/hooks/block-gh-settings.sh'
End

It 'registers dcg in the Bash pre-tool hook chain'
When run jq -r '.hooks.PreToolUse[] | select(.matcher == "Bash") | .hooks[].command' "$HOOKS_JSON"
The output should include '$HOME/dotfiles/config/shared/hooks/dcg-guard.sh'
End
End

Describe 'config/codex/default.nix'
DEFAULT_NIX="$PWD/config/codex/default.nix"

It 'watches Codex Desktop global state for app-owned rewrites'
When run cat "$DEFAULT_NIX"
The output should include 'codex-desktop-settings-sync'
The output should include 'WatchPaths'
The output should include '.codex/.codex-global-state.json'
End

It 'self-heals a missed Desktop settings LaunchAgent registration'
When run cat "$DEFAULT_NIX"
The output should include 'ensureDesktopSettingsAgent'
The output should include 'entryAfter [ "setupLaunchAgents" ]'
End
End

Describe 'config/herdr/default.nix'
HERDR_DEFAULT_NIX="$PWD/config/herdr/default.nix"

It 'installs native Codex and OpenCode integrations after harness activation'
When run cat "$HERDR_DEFAULT_NIX"
The output should include 'installHerdrIntegrations'
The output should include 'codexConfig'
The output should include 'linkGeneration'
The output should include 'install-integrations.sh'
The output should include 'llm-agents.herdr'
End
End

Describe 'config/herdr/install-integrations.sh'
HERDR_INSTALL_SCRIPT="$PWD/config/herdr/install-integrations.sh"

It 'installs both native harness integrations through the supplied executable'
TMP_HOME="$(mktemp -d)"
MOCK_HERDR="$TMP_HOME/herdr"
LOG_FILE="$TMP_HOME/integration.log"
cat >"$MOCK_HERDR" <<'SH'
#!/usr/bin/env bash
set -euo pipefail
printf '%s\n' "$*" >>"$HERDR_TEST_LOG"
SH
chmod +x "$MOCK_HERDR"

When run bash -c 'HERDR_TEST_LOG="$1" bash "$2" "$3" && cat "$1"' _ "$LOG_FILE" "$HERDR_INSTALL_SCRIPT" "$MOCK_HERDR"
The status should be success
The output should include 'integration install codex'
The output should include 'integration install opencode'
End

It 'requires an executable argument'
When run bash "$HERDR_INSTALL_SCRIPT"
The status should not be success
The stderr should include 'Herdr executable required'
End
End

Describe 'config/copilot/activate.sh'
SCRIPT="$PWD/config/copilot/activate.sh"
CONFIG_JSON="$PWD/config/copilot/config.json"

It 'uses bash shebang'
When run bash -c "head -1 '$SCRIPT'"
The output should include '#!/usr/bin/env bash'
End

It 'creates .copilot directory'
When run bash -c "grep 'mkdir -p' '$SCRIPT'"
The output should include '.copilot'
End

It 'registers dcg in the pre-tool hook chain'
When run jq -r '.hooks.preToolUse[].command' "$CONFIG_JSON"
The output should include '$HOME/dotfiles/config/shared/hooks/dcg-guard.sh'
End

It 'registers rtk rewrite in the pre-tool hook chain'
When run jq -r '.hooks.preToolUse[].command' "$CONFIG_JSON"
The output should include '$HOME/dotfiles/config/shared/hooks/rtk-rewrite.sh'
End

It 'registers security in the pre-tool hook chain'
When run jq -r '.hooks.preToolUse[].command' "$CONFIG_JSON"
The output should include '$HOME/dotfiles/config/shared/hooks/security.sh'
End

It 'replaces existing config with the managed config'
TMP_HOME="$(mktemp -d)"
mkdir -p "$TMP_HOME/.copilot"
cat >"$TMP_HOME/.copilot/config.json" <<'JSON'
{
  "banner": "never",
  "hooks": {
    "preToolUse": [
      {
        "type": "command",
        "command": "existing-hook",
        "timeout": 1
      }
    ]
  }
}
JSON

When run bash -c 'HOME="$1" bash "$2" "$3" && jq -r ".disableAllHooks, (.hooks.preToolUse[].command)" "$1/.copilot/config.json"' _ "$TMP_HOME" "$SCRIPT" "$CONFIG_JSON"
The status should be success
The output should include 'false'
The output should include '$HOME/dotfiles/config/shared/hooks/dcg-guard.sh'
End
End

Describe 'config/copilot/default.nix'
DEFAULT_NIX="$PWD/config/copilot/default.nix"

It 'no longer deploys per-agent rtk-rewrite or security copies (now sourced from shared/hooks)'
When run cat "$DEFAULT_NIX"
The output should not include '.copilot/hooks/rtk-rewrite.sh'
The output should not include '.copilot/hooks/security.sh'
End
End

Describe 'config/claude/activate.sh'
SCRIPT="$PWD/config/claude/activate.sh"

It 'uses bash shebang'
When run bash -c "head -1 '$SCRIPT'"
The output should include '#!/usr/bin/env bash'
End

It 'creates .claude directory'
When run bash -c "temp_home=\$(mktemp -d); HOME=\"\$temp_home\" bash '$SCRIPT' '$PWD/config/claude/settings.json' '$PWD/config/claude/app-state.json' && test -f \"\$temp_home/.claude/settings.json\""
The status should be success
End

It 'copies settings.json'
When run bash -c "grep 'SETTINGS_JSON' '$SCRIPT'"
The output should include 'SETTINGS_JSON'
End

It 'uses the Bash hostname without requiring the hostname executable'
When run bash -c "grep 'HOSTNAME:-unknown' '$SCRIPT' && ! grep -q '\$(hostname)' '$SCRIPT'"
The status should be success
The output should include 'HOSTNAME:-unknown'
End

# Claude Code turns tool search off for non-Anthropic base URLs such as
# CLIProxy; without it every MCP schema loads up front and auto-compact thrashes.
It 'writes the same settings into the T3 Code Claude config dir'
When run bash -c "temp_home=\$(mktemp -d); HOME=\"\$temp_home\" bash '$SCRIPT' '$PWD/config/claude/settings.json' '$PWD/config/claude/app-state.json' && jq -e '.env.CLAUDE_CODE_SUBAGENT_MODEL and .env.ENABLE_TOOL_SEARCH == \"auto\"' \"\$temp_home/.claude-cliproxy/settings.json\" >/dev/null && cmp -s \"\$temp_home/.claude/settings.json\" \"\$temp_home/.claude-cliproxy/settings.json\""
The status should be success
End

It 'symlinks T3 Code Claude CLAUDE.md to global ~/.claude/CLAUDE.md'
When run bash -c "temp_home=\$(mktemp -d); mkdir -p \"\$temp_home/.claude\" \"\$temp_home/.claude-cliproxy\"; printf '# Global Rules\\n' >\"\$temp_home/.claude/CLAUDE.md\"; printf 'stale\\n' >\"\$temp_home/.claude-cliproxy/CLAUDE.md\"; HOME=\"\$temp_home\" bash '$SCRIPT' '$PWD/config/claude/settings.json' '$PWD/config/claude/app-state.json' && test -L \"\$temp_home/.claude-cliproxy/CLAUDE.md\" && test \"\$(readlink \"\$temp_home/.claude-cliproxy/CLAUDE.md\")\" = \"\$temp_home/.claude/CLAUDE.md\" && cmp -s \"\$temp_home/.claude/CLAUDE.md\" \"\$temp_home/.claude-cliproxy/CLAUDE.md\""
The status should be success
End
It 'merges the declared state into existing and missing Claude state files'
When run bash -c "temp_home=\$(mktemp -d); mkdir -p \"\$temp_home/.claude-cliproxy\"; echo '{\"numStartups\":3}' >\"\$temp_home/.claude-cliproxy/.claude.json\"; HOME=\"\$temp_home\" bash '$SCRIPT' '$PWD/config/claude/settings.json' '$PWD/config/claude/app-state.json' && jq -e '.hasSeenAutoModeOutsideReadPrompt == true and .numStartups == 3' \"\$temp_home/.claude-cliproxy/.claude.json\" >/dev/null && jq -e '.hasSeenAutoModeOutsideReadPrompt == true' \"\$temp_home/.claude.json\" >/dev/null"
The status should be success
End

# Traces indexes only ~/.claude/projects, so T3 Code sessions must land there.
It 'merges T3 Code Claude sessions into the shared projects dir without overwriting'
When run bash -c "temp_home=\$(mktemp -d); mkdir -p \"\$temp_home/.claude/projects/-repo\" \"\$temp_home/.claude-cliproxy/projects/-repo/s2/subagents\"; echo kept >\"\$temp_home/.claude/projects/-repo/s1.jsonl\"; echo t3 >\"\$temp_home/.claude-cliproxy/projects/-repo/s2.jsonl\"; echo sub >\"\$temp_home/.claude-cliproxy/projects/-repo/s2/subagents/a.jsonl\"; echo dup >\"\$temp_home/.claude-cliproxy/projects/-repo/s1.jsonl\"; HOME=\"\$temp_home\" bash '$SCRIPT' '$PWD/config/claude/settings.json' '$PWD/config/claude/app-state.json' 2>/dev/null; p=\"\$temp_home/.claude/projects/-repo\"; test -L \"\$temp_home/.claude-cliproxy/projects\" && grep -qx kept \"\$p/s1.jsonl\" && grep -qx t3 \"\$p/s2.jsonl\" && grep -qx sub \"\$p/s2/subagents/a.jsonl\" && grep -qx dup \"\$temp_home/.claude-cliproxy/projects.merging/-repo/s1.jsonl\" && HOME=\"\$temp_home\" bash '$SCRIPT' '$PWD/config/claude/settings.json' '$PWD/config/claude/app-state.json' 2>/dev/null && test -L \"\$temp_home/.claude-cliproxy/projects\""
The status should be success
End
End

Describe 'config/dcg/activate.sh'
SCRIPT="$PWD/config/dcg/activate.sh"

It 'uses bash shebang'
When run bash -c "head -1 '$SCRIPT'"
The output should include '#!/usr/bin/env bash'
End

It 'creates packs directory'
When run bash -c "grep 'mkdir -p' '$SCRIPT'"
The output should include '.config/dcg/packs'
End

It 'copies config.toml'
When run bash -c "grep 'CONFIG_TOML' '$SCRIPT'"
The output should include 'CONFIG_TOML'
End

It 'sets hook_timeout_ms to 10000'
When run bash -c "grep -E '^hook_timeout_ms[[:space:]]*=' config/dcg/config.toml"
The output should eq 'hook_timeout_ms = 10000'
End
End

Describe 'config/cursor/activate.sh'
SCRIPT="$PWD/config/cursor/activate.sh"

It 'uses bash shebang'
When run bash -c "head -1 '$SCRIPT'"
The output should include '#!/usr/bin/env bash'
End

It 'creates .cursor directory'
When run bash -c "grep 'mkdir -p' '$SCRIPT'"
The output should include '.cursor'
End
End

Describe 'config/omp/activate.sh'
SCRIPT="$PWD/config/omp/activate.sh"

It 'uses bash shebang'
When run bash -c "head -1 '$SCRIPT'"
The output should include '#!/usr/bin/env bash'
End

It 'creates agent and extensions directories'
When run bash -c "grep 'mkdir -p' '$SCRIPT'"
The output should include 'extensions'
End

It 'creates swarm-extension symlink'
When run bash -c "grep 'ln -sfn' '$SCRIPT'"
The output should include 'swarm-extension'
End
End

Describe 'config/gemini/activate.sh'
SCRIPT="$PWD/config/gemini/activate.sh"

It 'uses bash shebang'
When run bash -c "head -1 '$SCRIPT'"
The output should include '#!/usr/bin/env bash'
End

It 'only copies if settings.json does not exist'
When run bash -c "grep '! -f' '$SCRIPT'"
The output should include 'settings.json'
End
End

Describe 'config/serena/activate.sh'
SCRIPT="$PWD/config/serena/activate.sh"

It 'uses bash shebang'
When run bash -c "head -1 '$SCRIPT'"
The output should include '#!/usr/bin/env bash'
End

It 'replaces symlinks with real files'
When run bash -c "grep -- '-L' '$SCRIPT'"
The output should include '-L'
End

It 'makes file writable'
When run bash -c "grep 'chmod u+w' '$SCRIPT'"
The output should include 'chmod u+w'
End
End

Describe 'config/git-ai/activate.sh'
SCRIPT="$PWD/config/git-ai/activate.sh"

It 'uses bash shebang'
When run bash -c "head -1 '$SCRIPT'"
The output should include '#!/usr/bin/env bash'
End

It 'creates .git-ai directory'
When run bash -c "grep 'mkdir -p' '$SCRIPT'"
The output should include '.git-ai'
End

It 'injects git_path via jq'
When run bash -c "grep 'jq' '$SCRIPT'"
The output should include 'git_path'
End
End

Describe 'config/fx/activate.sh'
SCRIPT="$PWD/config/fx/activate.sh"
HOOKS_JSON="$PWD/config/fx/hooks.json"

It 'installs hooks.json into FX_HOME with private permissions, enables and trusts hooks when supported'
fx_install() {
  tmp=$(mktemp -d)
  trap 'rm -rf "$tmp"' EXIT
  cat >"$tmp/fx" <<'EOF'
#!/bin/sh
if [ "$1" = "config" ] && [ "$2" = "schema" ]; then
  printf '%s\n' '{"properties":{"experimental":{"properties":{"hooks":{"type":"boolean"}}}}}'
  exit 0
fi
if [ "$1" = "--help" ]; then
  printf 'Commands:\n  hook <command> ...   Manage hooks\n'
  exit 0
fi
printf '%s\n' "$(pwd) $FX_HOME $*" >>"$FX_HOME/fx-args"
EOF
  chmod +x "$tmp/fx"
  FX_HOME="$tmp/fx-home" bash "$SCRIPT" "$HOOKS_JSON" "$tmp/fx" || return 1
  cmp -s "$HOOKS_JSON" "$tmp/fx-home/hooks.json" || return 1
  { stat -c '%a' "$tmp/fx-home/hooks.json" 2>/dev/null || stat -f '%Lp' "$tmp/fx-home/hooks.json"; } || return 1
  cat "$tmp/fx-home/fx-args"
  find "$tmp/fx-home" -name 'hooks.json.*' | wc -l | tr -d ' '
}
When run fx_install
The line 1 of output should equal '600'
The line 2 of output should end with 'fx-home config set experimental.hooks true'
The line 3 of output should end with 'fx-home hook trust'
The line 3 of output should not start with "$PWD "
The line 4 of output should equal '0'
End

It 'prunes only experimental.hooks under settings.lock and preserves sibling experimental keys'
fx_install_stable_sibling() {
  tmp=$(mktemp -d)
  trap 'rm -rf "$tmp"' EXIT
  mkdir -p "$tmp/fx-home"
  printf '%s\n' '{"theme":"dark","experimental":{"hooks":true,"monitor":true}}' >"$tmp/fx-home/settings.json"
  cat >"$tmp/fx" <<'EOF'
#!/bin/sh
if [ "$1" = "config" ] && [ "$2" = "schema" ]; then
  printf '%s\n' '{"properties":{"theme":{"type":"string"}}}'
  exit 0
fi
if [ "$1" = "--help" ]; then
  printf 'Commands:\n  config   Show and change fx settings\n'
  exit 0
fi
printf '%s\n' "unexpected: $*" >&2
exit 2
EOF
  chmod +x "$tmp/fx"
  cat >"$tmp/flock-spy" <<'EOF'
#!/bin/sh
printf '%s\n' "$*" >>"$FX_HOME/flock-args"
exec flock "$@"
EOF
  chmod +x "$tmp/flock-spy"
  FX_HOME="$tmp/fx-home" bash "$SCRIPT" "$HOOKS_JSON" "$tmp/fx" jq "$tmp/flock-spy" || return 1
  cmp -s "$HOOKS_JSON" "$tmp/fx-home/hooks.json" || return 1
  { stat -c '%a' "$tmp/fx-home/settings.json" 2>/dev/null || stat -f '%Lp' "$tmp/fx-home/settings.json"; } || return 1
  jq -c . "$tmp/fx-home/settings.json"
  cat "$tmp/fx-home/flock-args"
  test -f "$tmp/fx-home/settings.lock" || return 1
  find "$tmp/fx-home" \( -name 'hooks.json.*' -o -name 'settings.json.*' \) | wc -l | tr -d ' '
}
When run fx_install_stable_sibling
The line 1 of output should equal '600'
The line 2 of output should equal '{"theme":"dark","experimental":{"monitor":true}}'
The line 3 of output should equal '-w 10 9'
The line 4 of output should equal '0'
End

It 'configures cliproxyapi provider and cache/context defaults while preserving user overrides'
fx_install_cliproxyapi() {
  tmp=$(mktemp -d)
  trap 'rm -rf "$tmp"' EXIT
  mkdir -p "$tmp/fx-home"
  printf '%s\n' '{"provider":"google","context_limits":{"skill_catalog_bytes":4096}}' >"$tmp/fx-home/settings.json"
  cat >"$tmp/fx" <<'EOF'
#!/bin/sh
if [ "$1" = "config" ] && [ "$2" = "schema" ]; then
  printf '%s\n' '{"properties":{"providers":{"type":"object"}}}'
  exit 0
fi
if [ "$1" = "--help" ]; then
  printf 'Commands:\n  config   Show and change fx settings\n'
  exit 0
fi
exit 2
EOF
  chmod +x "$tmp/fx"
  cat >"$tmp/flock-noop" <<'EOF'
#!/bin/sh
exit 0
EOF
  chmod +x "$tmp/flock-noop"
  FX_HOME="$tmp/fx-home" bash "$SCRIPT" "$HOOKS_JSON" "$tmp/fx" jq "$tmp/flock-noop" "http://127.0.0.1:8318" || return 1
  { stat -c '%a' "$tmp/fx-home/settings.json" 2>/dev/null || stat -f '%Lp' "$tmp/fx-home/settings.json"; } || return 1
  jq -e '.provider == "google" and .cache_warming == true and .providers.cliproxyapi == {protocol:"openai-chat-completions",base_url:"http://127.0.0.1:8318/v1",auth:{type:"bearer",env:"CLIPROXY_API_KEY"}} and .context_limits == {skill_catalog_bytes:4096,skill_description_bytes:120,mcp_server_instructions_bytes:1024,mcp_description_bytes:120} and .permission.read["/proc/*/environ"] == "deny" and .permission.read["~/.ssh/*"] == "deny" and .permission.edit["~/.ssh/*"] == "deny" and .permission.bash["env"] == "deny" and .permission.bash["printenv*"] == "deny"' "$tmp/fx-home/settings.json" >/dev/null
  echo ok
}
When run fx_install_cliproxyapi
The line 1 of output should equal '600'
The line 2 of output should equal 'ok'
End

It 'drops the empty experimental object after pruning experimental.hooks on stable fx'
fx_install_stable_empty() {
  tmp=$(mktemp -d)
  trap 'rm -rf "$tmp"' EXIT
  mkdir -p "$tmp/fx-home"
  printf '%s\n' '{"theme":"dark","experimental":{"hooks":true}}' >"$tmp/fx-home/settings.json"
  cat >"$tmp/fx" <<'EOF'
#!/bin/sh
if [ "$1" = "config" ] && [ "$2" = "schema" ]; then
  printf '%s\n' '{"properties":{"theme":{"type":"string"}}}'
  exit 0
fi
if [ "$1" = "--help" ]; then
  printf 'Commands:\n  config   Show and change fx settings\n'
  exit 0
fi
printf '%s\n' "unexpected: $*" >&2
exit 2
EOF
  chmod +x "$tmp/fx"
  FX_HOME="$tmp/fx-home" bash "$SCRIPT" "$HOOKS_JSON" "$tmp/fx" || return 1
  cmp -s "$HOOKS_JSON" "$tmp/fx-home/hooks.json" || return 1
  { stat -c '%a' "$tmp/fx-home/settings.json" 2>/dev/null || stat -f '%Lp' "$tmp/fx-home/settings.json"; } || return 1
  jq -c . "$tmp/fx-home/settings.json"
  find "$tmp/fx-home" \( -name 'hooks.json.*' -o -name 'settings.json.*' \) | wc -l | tr -d ' '
}
When run fx_install_stable_empty
The line 1 of output should equal '600'
The line 2 of output should equal '{"theme":"dark"}'
The line 3 of output should equal '0'
End

It 'registers the shared Bash guards'
When run jq -r '.hooks.PreToolUse[] | select(.matcher == "Bash") | .hooks[].command' "$HOOKS_JSON"
The output should include 'config/shared/hooks/security.sh'
The output should include 'config/shared/hooks/block-git-push.sh'
The output should include 'config/shared/hooks/block-git-identity.sh'
The output should include 'config/shared/hooks/block-gh-settings.sh'
End

It 'installs the fx harness binary from the overlay'
When run bash -c "sed -n '/fx-harness = prev.stdenvNoCC.mkDerivation rec {/,/meta.mainProgram = \"fx\"/p' overlays/default.nix; grep -Fx '  fx-harness' home-manager/packages/default.nix"
The output should include 'vercel-labs/fx/releases/download'
The output should include 'install -Dm755 fx $out/bin/fx'
The output should include '  fx-harness'
End

It 'leaves claude_settings unset in hooks.json so Claude hooks are not loaded twice'
When run jq -r '.claude_settings // "unset"' "$HOOKS_JSON"
The output should equal 'unset'
End
End

Describe 'config/grok/activate.sh'
SCRIPT="$PWD/config/grok/activate.sh"
HOOKS_JSON="$PWD/config/grok/plugin/hooks/hooks.json"

It 'uses bash shebang'
When run bash -c "head -1 '$SCRIPT'"
The output should include '#!/usr/bin/env bash'
End

It 'creates the .grok directory'
When run bash -c "grep 'mkdir -p' '$SCRIPT'"
The output should include '.grok'
End

It 'copies config.toml'
When run bash -c "grep 'CONFIG_TOML' '$SCRIPT'"
The output should include 'CONFIG_TOML'
End

It 'copies config.toml with restricted permissions'
When run bash -c "grep 'chmod 600' '$SCRIPT'"
The output should include 'chmod 600'
End

It 'installs the security-hook plugin'
When run bash -c "grep 'PLUGIN_DIR' '$SCRIPT'"
The output should include 'PLUGIN_DIR'
End

It 'registers the shared security hook'
When run jq -r '.hooks.PreToolUse[] | select(.matcher == "Bash|bash|shell") | .hooks[].command' "$HOOKS_JSON"
The output should include 'config/shared/hooks/security.sh'
End

It 'registers the shared main/master push blocker'
When run jq -r '.hooks.PreToolUse[] | select(.matcher == "Bash|bash|shell") | .hooks[].command' "$HOOKS_JSON"
The output should include 'config/shared/hooks/block-git-push.sh'
End

It 'registers the shared GitHub settings blocker'
When run jq -r '.hooks.PreToolUse[] | select(.matcher == "Bash|bash|shell") | .hooks[].command' "$HOOKS_JSON"
The output should include 'config/shared/hooks/block-gh-settings.sh'
End
End

Describe 'config/obsidian/activate.sh'
SCRIPT="$PWD/config/obsidian/activate.sh"

It 'uses bash shebang'
When run bash -c "head -1 '$SCRIPT'"
The output should include '#!/usr/bin/env bash'
End

It 'substitutes home directory placeholder'
When run bash -c "grep '__HOME_DIR__' '$SCRIPT'"
The output should include '__HOME_DIR__'
End

It 'creates obsidian config directory'
When run bash -c "grep 'mkdir -p' '$SCRIPT'"
The output should include 'obsidian'
End
End

Describe 'config/obsidian/default.nix'
It 'quotes the home directory argument when invoking the helper'
When run cat "$PWD/config/obsidian/default.nix"
The output should include '"${config.home.homeDirectory}"'
End
End
