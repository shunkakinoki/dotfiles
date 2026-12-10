#!/usr/bin/env bash
Describe 'managed Codex configuration'
It 'disables startup update prompts in config.toml'
When run grep -E '^check_for_update_on_startup = false$' "$PWD/config/codex/config.toml"
The status should be success
The output should include 'check_for_update_on_startup = false'
End

It 'disables startup update prompts in config.tpl.toml'
When run grep -E '^check_for_update_on_startup = false$' "$PWD/config/codex/config.tpl.toml"
The status should be success
The output should include 'check_for_update_on_startup = false'
End

It 'disables shell environment snapshots in config.toml'
When run grep -E '^shell_snapshot = false$' "$PWD/config/codex/config.toml"
The status should be success
The output should include 'shell_snapshot = false'
End

It 'disables shell environment snapshots in config.tpl.toml'
When run grep -E '^shell_snapshot = false$' "$PWD/config/codex/config.tpl.toml"
The status should be success
The output should include 'shell_snapshot = false'
End
End
