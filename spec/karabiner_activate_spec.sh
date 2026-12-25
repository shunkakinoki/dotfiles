#!/usr/bin/env bash
# shellcheck disable=SC2329

Describe 'config/karabiner/activate.sh'
SCRIPT="$PWD/config/karabiner/activate.sh"

setup() {
  TEMP_DIR="$(mktemp -d)"
  MANAGED="$TEMP_DIR/managed.json"
  LIVE="$TEMP_DIR/config/karabiner.json"
  INSTALLED="$TEMP_DIR/state/karabiner.json"
  echo '{"a":1,"b":2}' >"$MANAGED"
  chmod 444 "$MANAGED"
}
cleanup() { rm -rf "$TEMP_DIR"; }
BeforeEach 'setup'
AfterEach 'cleanup'

activate() { bash "$SCRIPT" "$MANAGED" "$(command -v jq)" "$LIVE" "$INSTALLED"; }
change_managed() {
  rm -f "$MANAGED"
  echo '{"a":9}' >"$MANAGED"
}

It 'replaces a symlink with a writable file and leaves its target alone'
replace_symlink() {
  mkdir -p "$(dirname "$LIVE")"
  ln -s "$MANAGED" "$LIVE"
  activate
  find "$LIVE" -type f -perm 600 -exec cat {} +
  find "$MANAGED" -perm 444 -exec echo 'target unchanged' \;
}
When call replace_symlink
The line 1 of output should equal '{"a":1,"b":2}'
The line 2 of output should equal 'target unchanged'
End

It 'keeps settings app edits when the managed file has not changed'
keep_edits() {
  activate
  echo '{"a":5}' >"$LIVE"
  activate
  cat "$LIVE"
}
When call keep_edits
The output should equal '{"a":5}'
End

It 'installs a managed change over a file that was only reformatted'
update_unedited() {
  activate
  printf '{\n "b": 2,\n "a": 1\n}\n' >"$LIVE"
  change_managed
  activate
  cat "$LIVE"
}
When call update_unedited
The output should equal '{"a":9}'
End

It 'keeps edits and warns when the managed file changed too'
conflict() {
  activate
  echo '{"a":5}' >"$LIVE"
  change_managed
  activate
  cat "$LIVE"
}
When call conflict
The output should equal '{"a":5}'
The stderr should include 'local edits'
End
End
