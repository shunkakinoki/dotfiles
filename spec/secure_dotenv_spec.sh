#!/usr/bin/env bash
# shellcheck disable=SC2329,SC2016

Describe 'home-manager/modules/secure-dotenv/secure-dotenv.sh'
SCRIPT="$PWD/home-manager/modules/secure-dotenv/secure-dotenv.sh"
no_gnu_find() { ! find . -maxdepth 0 -readable >/dev/null 2>&1; }

Describe 'script properties'
It 'uses bash shebang'
When run bash -c "head -1 '$SCRIPT'"
The output should include '#!/usr/bin/env bash'
End

It 'uses strict mode'
When run bash -c "head -5 '$SCRIPT'"
The output should include 'set -euo pipefail'
End

It 'passes bash syntax check after stripping placeholders'
When run bash -c "sed 's|@[A-Za-z_][A-Za-z0-9_]*@|/usr/bin/test|g' '$SCRIPT' | bash -n"
The status should be success
End
End

Describe 'placeholder substitutions'
It 'references @find@'
When run bash -c "grep '@find@' '$SCRIPT'"
The output should include '@find@'
End

It 'references @stat@'
When run bash -c "grep '@stat@' '$SCRIPT'"
The output should include '@stat@'
End

It 'references bounded low-priority scan commands'
When run bash -c "grep '@timeout@' '$SCRIPT' && grep '@nice@' '$SCRIPT'"
The output should include '@nice@'
End
End

Describe 'requires HOME_DIR argument'
It 'reads HOME_DIR from $1'
When run bash -c "grep 'HOME_DIR=.\$1.' '$SCRIPT'"
The output should include 'HOME_DIR="$1"'
End
End

Describe 'functional behavior'
Skip if 'the script requires GNU find (activation substitutes pkgs.findutils)' no_gnu_find
setup() {
  TEST_HOME="$(mktemp -d)"
  # Create .env files with non-600 permissions
  echo "SECRET=value" >"$TEST_HOME/.env"
  chmod 644 "$TEST_HOME/.env"

  mkdir -p "$TEST_HOME/subdir"
  echo "DB_URL=postgres://..." >"$TEST_HOME/subdir/.env.local"
  chmod 755 "$TEST_HOME/subdir/.env.local"

  echo "KEY=val" >"$TEST_HOME/app.env"
  chmod 644 "$TEST_HOME/app.env"

  # Create a file already at 600
  echo "OK=true" >"$TEST_HOME/.env.safe"
  chmod 600 "$TEST_HOME/.env.safe"

  # Create a symlink (should be skipped)
  ln -s "$TEST_HOME/.env" "$TEST_HOME/.env.link"

  # Create a portable stat wrapper that accepts GNU stat -c '%a' syntax
  STAT_WRAPPER="$TEST_HOME/portable-stat.sh"
  cat >"$STAT_WRAPPER" <<'WRAPPER'
#!/usr/bin/env bash
if stat -c '%a' "$0" >/dev/null 2>&1; then
  exec stat "$@"
fi
# macOS: translate -c '%a' to -f '%Lp'
args=()
while [[ $# -gt 0 ]]; do
  case "$1" in
    -c) shift; args+=(-f "$(echo "$1" | sed "s/%a/%Lp/g")"); shift ;;
    *) args+=("$1"); shift ;;
  esac
done
exec stat "${args[@]}"
WRAPPER
  chmod +x "$STAT_WRAPPER"

  # Preprocess the script, replacing placeholders with real commands
  PROCESSED_SCRIPT="$TEST_HOME/secure-dotenv-test.sh"
  sed \
    -e "s|@find@|$(command -v find)|g" \
    -e "s|@nice@|$(command -v nice)|g" \
    -e "s|@stat@|$STAT_WRAPPER|g" \
    -e "s|@timeout@|$(command -v timeout)|g" \
    "$SCRIPT" >"$PROCESSED_SCRIPT"
  chmod +x "$PROCESSED_SCRIPT"

  export TEST_HOME PROCESSED_SCRIPT STAT_WRAPPER
}
cleanup() {
  rm -rf "$TEST_HOME"
  unset TEST_HOME PROCESSED_SCRIPT
}
Before 'setup'
After 'cleanup'

It 'changes .env from 644 to 600'
When run bash "$PROCESSED_SCRIPT" "$TEST_HOME"
The status should be success
End

It 'changes .env.local from 755 to 600'
When run bash -c "bash '$PROCESSED_SCRIPT' '$TEST_HOME' && '$STAT_WRAPPER' -c '%a' '$TEST_HOME/subdir/.env.local'"
The output should equal '600'
End

It 'changes app.env from 644 to 600'
When run bash -c "bash '$PROCESSED_SCRIPT' '$TEST_HOME' && '$STAT_WRAPPER' -c '%a' '$TEST_HOME/app.env'"
The output should equal '600'
End

It 'leaves already-600 files unchanged'
When run bash -c "bash '$PROCESSED_SCRIPT' '$TEST_HOME' && '$STAT_WRAPPER' -c '%a' '$TEST_HOME/.env.safe'"
The output should equal '600'
End

It 'does not follow symlinks'
When run bash -c "bash '$PROCESSED_SCRIPT' '$TEST_HOME' && test -L '$TEST_HOME/.env.link' && echo 'still-symlink'"
The output should equal 'still-symlink'
End

It 'bounds a stalled scan without leaving the scanner running'
SLOW_FIND="$TEST_HOME/slow-find.sh"
SLOW_PID="$TEST_HOME/slow-find.pid"
cat >"$SLOW_FIND" <<'SLOW'
#!/usr/bin/env bash
echo "$$" >"$SLOW_FIND_PID_FILE"
sleep 30
SLOW
chmod +x "$SLOW_FIND"
SLOW_SCRIPT="$TEST_HOME/secure-dotenv-slow-test.sh"
sed \
  -e "s|@find@|$SLOW_FIND|g" \
  -e "s|@nice@|$(command -v nice)|g" \
  -e "s|@stat@|$STAT_WRAPPER|g" \
  -e "s|@timeout@|$(command -v timeout)|g" \
  "$SCRIPT" >"$SLOW_SCRIPT"
When run bash -c "SLOW_FIND_PID_FILE='$SLOW_PID' SECURE_DOTENV_SCAN_TIMEOUT_SECONDS=0.1 bash '$SLOW_SCRIPT' '$TEST_HOME'; pid=\$(cat '$SLOW_PID'); ! kill -0 \"\$pid\" 2>/dev/null"
The status should be success
The stderr should include 'dotenv permission scan exceeded 0.1s'
End

It 'skips directories it cannot traverse and still secures other files'
When run bash -c "mkdir '$TEST_HOME/locked' && chmod 000 '$TEST_HOME/locked'; bash '$PROCESSED_SCRIPT' '$TEST_HOME'; rc=\$?; chmod 700 '$TEST_HOME/locked'; [ \$rc -eq 0 ] && '$STAT_WRAPPER' -c '%a' '$TEST_HOME/app.env'"
The output should equal '600'
End
End

Describe 'depth limit'
It 'uses maxdepth 4'
When run bash -c "grep 'maxdepth 4' '$SCRIPT'"
The output should include 'maxdepth 4'
End
End

Describe 'Library pruning'
It 'prunes the macOS Library directory'
When run bash -c "grep -F -- '-path \"\${HOME_DIR}/Library\"' '$SCRIPT'"
The output should include 'Library'
End

It 'skips .env files under Library'
Skip if 'the script requires GNU find (activation substitutes pkgs.findutils)' no_gnu_find
TEST_HOME="$(mktemp -d)"
mkdir -p "$TEST_HOME/Library/Group Containers/app"
echo "SECRET=value" >"$TEST_HOME/Library/Group Containers/app/.env"
chmod 644 "$TEST_HOME/Library/Group Containers/app/.env"
PROCESSED_SCRIPT="$TEST_HOME/secure-dotenv-test.sh"
sed \
  -e "s|@find@|$(command -v find)|g" \
  -e "s|@nice@|$(command -v nice)|g" \
  -e "s|@stat@|$(command -v stat)|g" \
  -e "s|@timeout@|$(command -v timeout)|g" \
  "$SCRIPT" >"$PROCESSED_SCRIPT"
When run bash -c "bash '$PROCESSED_SCRIPT' '$TEST_HOME'; ls -l '$TEST_HOME/Library/Group Containers/app/.env' | cut -c1-10; rm -rf '$TEST_HOME'"
The output should include 'rw-r--r--'
End
End

Describe 'large-tree pruning'
It 'prunes cache, package, runtime, and build-artifact directories'
When run bash -c "grep -Fq -- '-path \"\${HOME_DIR}/.cache\"' '$SCRIPT' && grep -Fq -- '-name node_modules' '$SCRIPT' && grep -Fq -- '-name target' '$SCRIPT'"
The status should be success
End

It 'skips dotenv files under Trash and agent state while securing others'
Skip if 'the script requires GNU find (activation substitutes pkgs.findutils)' no_gnu_find
TEST_HOME="$(mktemp -d)"
for d in .Trash/old .serena/proj .roborev/run app; do
  mkdir -p "$TEST_HOME/$d"
  echo "SECRET=value" >"$TEST_HOME/$d/.env"
  chmod 644 "$TEST_HOME/$d/.env"
done
PROCESSED_SCRIPT="$TEST_HOME/secure-dotenv-test.sh"
sed \
  -e "s|@find@|$(command -v find)|g" \
  -e "s|@nice@|$(command -v nice)|g" \
  -e "s|@stat@|$(command -v stat)|g" \
  -e "s|@timeout@|$(command -v timeout)|g" \
  "$SCRIPT" >"$PROCESSED_SCRIPT"
When run bash -c "bash '$PROCESSED_SCRIPT' '$TEST_HOME'; cd '$TEST_HOME' && for d in .Trash/old .serena/proj .roborev/run app; do echo \"\$d \$(stat -c %a \$d/.env)\"; done; rm -rf '$TEST_HOME'"
The line 1 of output should eq '.Trash/old 644'
The line 2 of output should eq '.serena/proj 644'
The line 3 of output should eq '.roborev/run 644'
The line 4 of output should eq 'app 600'
End
End

End
