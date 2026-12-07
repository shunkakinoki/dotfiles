#!/usr/bin/env bash
# shellcheck disable=SC2016

Describe 'home-manager/programs/starship/starship-prompt.sh'
SCRIPT="$PWD/home-manager/programs/starship/starship-prompt.sh"

setup() {
  TEST_DIR=$(mktemp -d)
  printf '#!/usr/bin/env bash\necho "locks=${GIT_OPTIONAL_LOCKS:-unset} args=$*"\n' >"$TEST_DIR/starship"
  chmod +x "$TEST_DIR/starship"
  sed "s|@starship@|$TEST_DIR/starship|" "$SCRIPT" >"$TEST_DIR/wrapper.sh"
}
cleanup() { rm -rf "$TEST_DIR"; }
BeforeEach 'setup'
AfterEach 'cleanup'

It 'uses bash shebang'
When run bash -c "head -1 '$SCRIPT'"
The output should eq '#!/usr/bin/env bash'
End

It 'execs starship with optional git locks disabled and args forwarded'
When run bash "$TEST_DIR/wrapper.sh" prompt --status=0
The output should eq 'locks=0 args=prompt --status=0'
End

It 'is wired into the shell init scripts'
When run cat "$PWD/home-manager/programs/starship/default.nix"
The output should include 'replaceVars ./starship-prompt.sh'
End
End
