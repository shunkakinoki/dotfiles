#!/usr/bin/env bash
# shellcheck disable=SC2329,SC2016

Describe 'atuin-history.sh'
HOOK_SCRIPT="$PWD/config/claude/hooks/atuin-history.sh"
CLAUDE_DEFAULT="$PWD/config/claude/default.nix"
CLAUDE_SETTINGS="$PWD/config/claude/settings.json"
BASH_CONFIG="$PWD/home-manager/programs/bash/default.nix"
BASH_ENV_FILE="$PWD/home-manager/programs/bash/bash_env.sh"
FISH_CONFIG="$PWD/home-manager/programs/fish/default.nix"
ZSH_CONFIG="$PWD/home-manager/programs/zsh/default.nix"

run_hook() {
  printf '%s\n' "$1" | PATH="$MOCK_BIN:$PATH" HOME=/nonexistent bash "$HOOK_SCRIPT"
}

run_hook_and_log() {
  run_hook "$1"
  cat "$MOCK_LOG"
}

Describe 'hook behavior'
setup() {
  mock_bin_setup

  cat >"$MOCK_BIN/atuin" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
: "${MOCK_LOG:?MOCK_LOG must be set}"
subcommand="$1"
action="$2"
shift 2
printf 'cwd=%s subcommand=%s action=%s author=%s intent=%s args=%s\n' \
  "$PWD" \
  "$subcommand" \
  "$action" \
  "${ATUIN_HISTORY_AUTHOR:-}" \
  "${ATUIN_HISTORY_INTENT:-}" \
  "$*" >>"$MOCK_LOG"
if [ "$subcommand" = "history" ] && [ "$action" = "start" ]; then
  printf 'mock-history-id\n'
fi
EOF
  chmod +x "$MOCK_BIN/atuin"

  TEMP_CWD=$(mktemp -d)
}

cleanup() {
  rm -rf "$TEMP_CWD"
  mock_bin_cleanup
}

Before 'setup'
After 'cleanup'

It 'records completed Bash commands with object tool_result'
When run run_hook_and_log "{\"cwd\":\"$TEMP_CWD\",\"tool_name\":\"Bash\",\"tool_input\":{\"command\":\"echo hook-test\",\"description\":\"Testing hook\"},\"tool_result\":{\"exit_code\":0,\"duration_ms\":12}}"
The status should be success
The output should include "cwd=$TEMP_CWD subcommand=history action=start author=claude intent=Testing hook args=-- echo hook-test"
The output should include "cwd=$TEMP_CWD subcommand=history action=end author=claude intent=Testing hook args=--exit 0 --duration 12 mock-history-id"
End

It 'records completed Bash commands with string tool_result'
When run run_hook_and_log "{\"cwd\":\"$TEMP_CWD\",\"tool_name\":\"Bash\",\"tool_input\":{\"command\":\"echo hello\",\"description\":\"Say hello\"},\"tool_result\":\"hello\"}"
The status should be success
The output should include "cwd=$TEMP_CWD subcommand=history action=start author=claude intent=Say hello args=-- echo hello"
The output should include "cwd=$TEMP_CWD subcommand=history action=end author=claude intent=Say hello args=--exit 0 --duration 0 mock-history-id"
End

It 'skips background Bash commands'
When run run_hook_and_log "{\"cwd\":\"$TEMP_CWD\",\"tool_name\":\"Bash\",\"tool_input\":{\"command\":\"sleep 1\",\"run_in_background\":true},\"tool_result\":\"running\"}"
The status should be success
The output should eq ''
End

It 'skips non-Bash tool events'
When run run_hook_and_log '{"cwd":"/tmp","tool_name":"Read","tool_input":{"path":"README.md"},"tool_result":"file contents"}'
The status should be success
The output should eq ''
End

It 'skips secret-bearing and leading-space Bash commands'
or_tok="$(printf '%s%s' 'sk-or-v1-' 'a1b2c3d4e5f6a7b8c9d0')"
dp_tok="$(printf '%s%s' 'dp.st.prd.' 'aB9kLm2PqR7vXy4Wz1Cd8Ef3Gh6Jk0Mn')"
When run bash -c '
  run_one() {
    printf "%s\n" "$1" | PATH="'"$MOCK_BIN"':$PATH" HOME=/nonexistent bash "'"$HOOK_SCRIPT"'"
  }
  run_one "{\"cwd\":\"'"$TEMP_CWD"'\",\"tool_name\":\"Bash\",\"tool_input\":{\"command\":\" echo secret-space\"},\"tool_result\":{\"exit_code\":0}}"
  run_one "{\"cwd\":\"'"$TEMP_CWD"'\",\"tool_name\":\"Bash\",\"tool_input\":{\"command\":\"echo '"$or_tok"'\"},\"tool_result\":{\"exit_code\":0}}"
  run_one "{\"cwd\":\"'"$TEMP_CWD"'\",\"tool_name\":\"Bash\",\"tool_input\":{\"command\":\"echo '"$dp_tok"'\"},\"tool_result\":{\"exit_code\":0}}"
  run_one "{\"cwd\":\"'"$TEMP_CWD"'\",\"tool_name\":\"Bash\",\"tool_input\":{\"command\":\"doppler secrets download --project dotfiles\"},\"tool_result\":{\"exit_code\":0}}"
  run_one "{\"cwd\":\"'"$TEMP_CWD"'\",\"tool_name\":\"Bash\",\"tool_input\":{\"command\":\"API_KEY=supersecret curl https://example.com\"},\"tool_result\":{\"exit_code\":0}}"
  cat "'"$MOCK_LOG"'"
'
The status should be success
The output should eq ''
End
End

Describe 'hook wiring'
It 'registers the hook file in Claude Home Manager config'
When run bash -c "grep -F 'home.file.\".claude/hooks/atuin-history.sh\"' '$CLAUDE_DEFAULT'"
The status should be success
The output should include '.claude/hooks/atuin-history.sh'
End

It 'registers the PostToolUse Bash hook in Claude settings'
When run bash -c "grep -F '\"command\": \"\$HOME/.claude/hooks/atuin-history.sh\"' '$CLAUDE_SETTINGS'"
The status should be success
The output should include '$HOME/.claude/hooks/atuin-history.sh'
End
End

Describe 'non-interactive alias config'
It 'enables bash alias expansion in bashrcExtra'
When run bash -c "grep -F 'shopt -s expand_aliases' '$BASH_CONFIG'"
The status should be success
The output should include 'shopt -s expand_aliases'
End

It 'defines the zsh alias from envExtra so .zshenv sees it'
When run bash -c "grep -F \"alias rm='\" '$ZSH_CONFIG'"
The status should be success
The output should include "alias rm="
The output should include "trash"
The output should include "gomi"
End

It 'adds local binaries to zsh envExtra for non-interactive commands'
When run bash -c "grep -F 'export PATH=\"\$HOME/.bun/bin:\$HOME/.bun/install/global/node_modules/.bin:\$HOME/.cargo/bin:\$HOME/.local/bin:\$PATH\"' '$ZSH_CONFIG'"
The status should be success
The output should include '.local/bin'
The output should include '.bun/bin'
The output should include '.bun/install/global/node_modules/.bin'
The output should include '.cargo/bin'
End

It 'adds local binaries to bash profileExtra before bashrc'
When run bash -c "grep -F 'export PATH=\"\$HOME/.bun/bin:\$HOME/.bun/install/global/node_modules/.bin:\$HOME/.cargo/bin:\$HOME/.local/bin:\$PATH\"' '$BASH_CONFIG'"
The status should be success
The output should include '.local/bin'
The output should include '.bun/bin'
The output should include '.bun/install/global/node_modules/.bin'
The output should include '.cargo/bin'
End

It 'configures BASH_ENV for plain non-interactive bash commands'
When run bash -c "grep -F 'BASH_ENV = \"\$HOME/.bash_env\"' '$BASH_CONFIG' && grep -F 'home.file.\".bash_env\".source = ./bash_env.sh' '$BASH_CONFIG' && ! grep -F 'home.file.\".bash_env\".text' '$BASH_CONFIG'"
The status should be success
The output should include 'BASH_ENV'
The output should include 'bash_env.sh'
End

It 'loads cargo, local, and bun bins from the bash non-interactive env file'
When run bash -c "grep -F 'export PATH=\"\$HOME/.cargo/bin:\$PATH\"' '$BASH_ENV_FILE' && grep -F '\"\$HOME/.bun/bin\"' '$BASH_ENV_FILE' && grep -F 'export PATH=\"\$HOME/.local/bin:\$PATH\"' '$BASH_ENV_FILE'"
The status should be success
The output should include '.cargo/bin'
The output should include '.bun/bin'
The output should include '.local/bin'
End

It 'moves ~/.bun/bin ahead of an inherited bun global node_modules/.bin'
When run env -i HOME=/h PATH=/h/.bun/install/global/node_modules/.bin:/h/.bun/bin:/usr/bin:/bin bash --norc --noprofile -c ". '$BASH_ENV_FILE' >/dev/null 2>&1; echo \"\$PATH\""
The status should be success
The output should include '/h/.bun/bin:/h/.bun/install/global/node_modules/.bin:'
The output should not include ':/h/.bun/bin:/usr/bin'
End

It 'removes adjacent duplicate bun entries from an inherited PATH'
When run env -i HOME=/h PATH=/h/.bun/bin:/h/.bun/bin:/usr/bin:/bin bash --norc --noprofile -c ". '$BASH_ENV_FILE' >/dev/null 2>&1; echo \"\$PATH\""
The status should be success
The output should include '/h/.bun/bin:/h/.bun/install/global/node_modules/.bin:'
The output should not include '/h/.bun/bin:/h/.bun/bin'
The output should not include ':/h/.bun/bin:/usr/bin'
End

It 'adds local binaries to fish shellInit before login-only setup'
When run bash -c "grep -F 'set -gx PATH \$HOME/.bun/bin \$HOME/.bun/install/global/node_modules/.bin \$HOME/.cargo/bin \$HOME/.local/bin \$PATH' '$FISH_CONFIG'"
The status should be success
The output should include '.local/bin'
The output should include '.bun/bin'
The output should include '.bun/install/global/node_modules/.bin'
The output should include '.cargo/bin'
End

It 'prepends bun global node_modules/.bin after homebrew in bash initExtra so it wins on macOS'
When run bash -c "awk '/export PATH=\"\\/opt\\/homebrew\\/bin:/{brew=NR} /export PATH=\"\\\$HOME\\/.bun\\/install\\/global\\/node_modules\\/.bin:/{bun=NR} END{ if (brew && bun && bun > brew) print \"ok\"; else print \"bad brew=\" brew \" bun=\" bun }' '$BASH_CONFIG'"
The status should be success
The output should eq 'ok'
End

It 'prepends bun global node_modules/.bin after homebrew in zsh initContent so it wins on macOS'
When run bash -c "awk '/export PATH=\"\\/opt\\/homebrew\\/bin:/{brew=NR} /export PATH=\"\\\$HOME\\/.bun\\/install\\/global\\/node_modules\\/.bin:/{bun=NR} END{ if (brew && bun && bun > brew) print \"ok\"; else print \"bad brew=\" brew \" bun=\" bun }' '$ZSH_CONFIG'"
The status should be success
The output should eq 'ok'
End

It 'prepends bun global node_modules/.bin after homebrew in fish loginShellInit so it wins on macOS'
When run bash -c "awk '/fish_add_path -p -m \\/opt\\/homebrew\\/bin/{brew=NR} /fish_add_path -p -m ~\\/.bun\\/install\\/global\\/node_modules\\/.bin/{bun=NR} END{ if (brew && bun && bun > brew) print \"ok\"; else print \"bad brew=\" brew \" bun=\" bun }' '$FISH_CONFIG'"
The status should be success
The output should eq 'ok'
End
End
End
