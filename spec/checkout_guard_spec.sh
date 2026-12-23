#!/usr/bin/env bash
# shellcheck disable=SC2016,SC2329

Describe 'shared hooks/checkout-guard.sh'
SCRIPT="$PWD/config/shared/hooks/checkout-guard.sh"

setup() {
  FAKE_HOME="$(cd -P "$(mktemp -d)" && pwd -P)"
  OWNER="$FAKE_HOME/ghq/github.com/org"
  mkdir -p "$OWNER/repo/.git/objects" "$OWNER/repo/.git/worktrees/lane" "$OWNER/repo/dist" \
    "$OWNER/repo/tmp/clone/.git" "$OWNER/lane" "$FAKE_HOME/dotfiles/.git" "$FAKE_HOME/scratch/clone/.git"
  touch "$OWNER/lane/.git"
  ln -s "$OWNER/repo" "$FAKE_HOME/link"
}
cleanup() { rm -rf "$FAKE_HOME"; }
BeforeEach 'setup'
AfterEach 'cleanup'

# Runs a command through the hook with the agent started in a directory relative to OWNER.
check_in() {
  jq -n --arg command "$2" --arg cwd "$OWNER/$1" \
    '{tool_name: "Bash", cwd: $cwd, tool_input: {command: $command}}' |
    HOME="$FAKE_HOME" bash "$SCRIPT"
}

Describe 'blocks'
Parameters
repo 'cd ~/ghq && rm -rf .cache || echo skip; cd github.com/org || mkdir -p github.com/org; rm -rf repo && git clone --depth=1 url repo'
repo 'rm -rf ~/ghq/github.com/org/repo'
repo 'rm -rf "$HOME/ghq/github.com/org/repo/"'
repo 'rm -r ${HOME}/ghq/github.com/org/repo'
repo 'rm --recursive --force ../repo'
repo '(cd .. && rm -rf repo)'
repo 'bash -c "cd .. && rm -rf repo"'
repo 'if true; then /bin/rm -fr ../repo; fi'
repo 'cd /tmp && rm -rf ~/ghq/github.com'
repo 'rm -rf ~/ghq'
repo 'rm -rf .git'
repo 'rm -rf .git/objects'
repo 'rm -rf *'
repo 'rm -rf ./*'
repo 'rm -rf ../re*'
repo 'rm -rf ~/link/'
repo 'rm -rf dist ../repo'
repo 'rm -rf ~/dotfiles'
repo 'FOO=1 timeout 60 rm -rf ../repo'
repo 'env -i nohup rm -rf ../repo'
repo '(cd dist); rm -rf ../repo'
repo 'if false; then cd dist; fi; rm -rf ../repo'
repo 'cd dist; cd -; rm -rf ../repo'
repo 'cd missing || rm -rf ../repo'
repo 'cd missing; rm -rf *'
repo 'env -u UNUSED rm -rf ../repo'
repo 'rm -rf .git/objects/pack'
repo 'rm -rf ~/li?k/.git'
repo 'rm -rf .'
End

It "refuses: $2"
When call check_in "$1" "$2"
The status should eq 2
The stderr should include 'BLOCKED'
End
End

Describe 'allows'
Parameters
repo 'rm -rf dist'
repo 'rm -rf dist/*'
repo 'rm -rf ./node_modules apps/*/.next'
repo 'rm -rf .git/worktrees/lane'
repo 'rm -rf tmp/clone'
repo 'cd dist && rm -rf *'
repo 'rm -f .git/index.lock'
repo 'rm -rf ../lane'
lane 'rm -rf *'
repo 'rm -rf ~/scratch/clone'
repo 'rm -rf ../missing'
repo 'rm -rf dist 2>/dev/null'
repo 'ls ../repo'
repo 'cd ~/scratch/clone && rm -rf .git'
repo 'mkdir -p out && cd out && rm -rf *'
End

It "permits: $2"
When call check_in "$1" "$2"
The status should be success
End
End

It 'runs from the shared security hook with the agent working directory'
SCRIPT="$PWD/config/shared/hooks/security.sh"
When call check_in repo 'cd .. && rm -rf repo'
The status should eq 2
The stderr should include 'checkout-guard.sh'
End

It 'protects checkouts when ghq is a symlink to another volume'
move_ghq() { mv "$FAKE_HOME/ghq" "$FAKE_HOME/volume" && ln -s "$FAKE_HOME/volume" "$FAKE_HOME/ghq"; }
BeforeCall 'move_ghq'
When call check_in repo 'rm -rf ../repo'
The status should eq 2
The stderr should include 'BLOCKED'
End

It 'is registered for Claude Code shell commands'
When run jq -r '.hooks.PreToolUse[] | select(.matcher == "Bash") | .hooks[].command' "$PWD/config/claude/settings.json"
The output should include 'config/shared/hooks/checkout-guard.sh'
End
End
