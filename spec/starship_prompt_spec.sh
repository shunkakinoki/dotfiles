#!/usr/bin/env bash
# shellcheck disable=SC2016,SC2329

Describe 'home-manager/programs/starship/starship-prompt.sh'
SCRIPT="$PWD/home-manager/programs/starship/starship-prompt.sh"

setup() {
  TEST_DIR=$(mktemp -d)
  printf '#!/usr/bin/env bash\necho "locks=${GIT_OPTIONAL_LOCKS:-unset}"\nprintf "<%%s>\\n" "$@"\n' >"$TEST_DIR/starship"
  chmod +x "$TEST_DIR/starship"
  local content
  content=$(<"$SCRIPT")
  # Quoted replacement keeps & and backslashes in TMPDIR literal.
  printf '%s\n' "${content//@starship@/"$TEST_DIR/starship"}" >"$TEST_DIR/wrapper.sh"
}
cleanup() { rm -rf "$TEST_DIR"; }
BeforeEach 'setup'
AfterEach 'cleanup'

It 'uses bash shebang'
When run bash -c "head -1 '$SCRIPT'"
The output should eq '#!/usr/bin/env bash'
End

It 'execs starship with optional git locks disabled and args preserved'
When run bash "$TEST_DIR/wrapper.sh" prompt --status=0 "a b"
The line 1 of output should eq 'locks=0'
The line 2 of output should eq '<prompt>'
The line 3 of output should eq '<--status=0>'
The line 4 of output should eq '<a b>'
End

It 'computes git status with the git executable so command_timeout bounds it'
When run cat "$PWD/config/starship/starship.toml"
The output should include 'use_git_executable = true'
End

It 'is wired into the shell init scripts'
When run cat "$PWD/home-manager/programs/starship/default.nix"
The output should include 'replaceVars ./starship-prompt.sh'
End
End
