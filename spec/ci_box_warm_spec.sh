#!/usr/bin/env bash

Describe 'CI box warm runner'

setup() {
  TEST_ROOT=$(mktemp -d)
  mkdir -p "$TEST_ROOT/bin" "$TEST_ROOT/home/ghq/github.com/org/a-first" "$TEST_ROOT/home/ghq/github.com/org/b-second"
  jq_root=$(dirname "$(dirname "$(command -v jq)")")
  find_root=$(dirname "$(dirname "$(command -v find)")")
  git_root=$(dirname "$(dirname "$(command -v git)")")
  sed \
    -e "s#@git@#$git_root#g" \
    -e "s#@jq@#$jq_root#g" \
    -e "s#@findutils@#$find_root#g" \
    -e "s#@bunBin@#$TEST_ROOT/bin/bun#g" \
    "$PWD/home-manager/services/ci-box-warm/run.sh" >"$TEST_ROOT/run.sh"
  chmod +x "$TEST_ROOT/run.sh"
  cat >"$TEST_ROOT/bin/bun" <<'BUN'
#!/usr/bin/env bash
printf '%s|%s|%s\n' "$PWD" "$*" "$(git rev-parse HEAD 2>/dev/null)" >>"$BUN_LOG"
if [ "${FAIL_FIRST:-0}" = 1 ]; then
  count=$(wc -l <"$BUN_LOG")
  if [ "$count" -eq 1 ]; then
    exit 1
  fi
fi
if [ "${FAIL_ALL:-0}" = 1 ]; then
  exit 1
fi
exit 0
BUN
  chmod +x "$TEST_ROOT/bin/bun"
}

cleanup() { rm -rf "$TEST_ROOT"; }

git_quiet() { git -c user.name=t -c user.email=t@example.com -c init.defaultBranch=main -c commit.gpgsign=false "$@" >/dev/null 2>&1; }

# A shallow clone one commit behind its upstream, like a box checkout that
# predates the warm command's own self-heal.
stale_checkout() {
  upstream="$TEST_ROOT/upstream"
  checkout="$TEST_ROOT/home/ghq/github.com/org/b-second"
  rm -rf "$checkout"
  git_quiet init "$upstream"
  printf '{"scripts":{"ci:box-warm":"echo warm"}}\n' >"$upstream/package.json"
  git_quiet -C "$upstream" add package.json
  git_quiet -C "$upstream" commit -m one
  git_quiet clone --depth=1 "file://$upstream" "$checkout"
  printf 'two\n' >"$upstream/two"
  git_quiet -C "$upstream" add two
  git_quiet -C "$upstream" commit -m two
  latest=$(git -C "$upstream" rev-parse HEAD)
  stale=$(git -C "$checkout" rev-parse HEAD)
}
Before setup
After cleanup

It 'runs the first checkout that defines the command in scripts'
cat >"$TEST_ROOT/home/ghq/github.com/org/a-first/package.json" <<'JSON'
{"dependencies":{"note":"ci:box-warm"}}
JSON
cat >"$TEST_ROOT/home/ghq/github.com/org/b-second/package.json" <<'JSON'
{"scripts":{"ci:box-warm":"echo warm"}}
JSON
When run env HOME="$TEST_ROOT/home" BUN_LOG="$TEST_ROOT/bun.log" "$TEST_ROOT/run.sh"
The status should be success
The contents of file "$TEST_ROOT/bun.log" should include "$TEST_ROOT/home/ghq/github.com/org/b-second|run ci:box-warm"
End

It 'continues to the next matching checkout when an earlier run fails'
cat >"$TEST_ROOT/home/ghq/github.com/org/a-first/package.json" <<'JSON'
{"scripts":{"ci:box-warm":"echo first"}}
JSON
cat >"$TEST_ROOT/home/ghq/github.com/org/b-second/package.json" <<'JSON'
{"scripts":{"ci:box-warm":"echo second"}}
JSON
When run env HOME="$TEST_ROOT/home" BUN_LOG="$TEST_ROOT/bun.log" FAIL_FIRST=1 "$TEST_ROOT/run.sh"
The status should be success
The contents of file "$TEST_ROOT/bun.log" should include "$TEST_ROOT/home/ghq/github.com/org/b-second|run ci:box-warm"
The contents of file "$TEST_ROOT/bun.log" should include "$TEST_ROOT/home/ghq/github.com/org/a-first|run ci:box-warm"
End

It 'fails clearly when no checkout exposes the command'
When run env HOME="$TEST_ROOT/home" BUN_LOG="$TEST_ROOT/bun.log" "$TEST_ROOT/run.sh"
The status should be failure
The error should include 'could not find a ghq checkout exposing ci:box-warm'
End

It 'reports when every matching checkout fails'
cat >"$TEST_ROOT/home/ghq/github.com/org/a-first/package.json" <<'JSON'
{"scripts":{"ci:box-warm":"echo first"}}
JSON
cat >"$TEST_ROOT/home/ghq/github.com/org/b-second/package.json" <<'JSON'
{"scripts":{"ci:box-warm":"echo second"}}
JSON
When run env HOME="$TEST_ROOT/home" BUN_LOG="$TEST_ROOT/bun.log" FAIL_ALL=1 "$TEST_ROOT/run.sh"
The status should be failure
The error should include 'all ghq checkouts exposing ci:box-warm failed'
End

It 'fast-forwards a stale clean main checkout before running the warm command'
stale_checkout
mkdir -p "$checkout/.git/objects/info/commit-graphs"
: >"$checkout/.git/objects/info/commit-graphs/commit-graph-chain"
When run env HOME="$TEST_ROOT/home" BUN_LOG="$TEST_ROOT/bun.log" "$TEST_ROOT/run.sh"
The status should be success
The contents of file "$TEST_ROOT/bun.log" should include "$checkout|run ci:box-warm|$latest"
The path "$checkout/.git/objects/info/commit-graphs" should not be exist
End

It 'leaves a main checkout with tracked changes at its commit'
stale_checkout
printf '{"scripts":{"ci:box-warm":"echo local"}}\n' >"$checkout/package.json"
When run env HOME="$TEST_ROOT/home" BUN_LOG="$TEST_ROOT/bun.log" "$TEST_ROOT/run.sh"
The status should be success
The contents of file "$TEST_ROOT/bun.log" should include "$checkout|run ci:box-warm|$stale"
End

It 'fast-forwards past untracked files and keeps them'
stale_checkout
mkdir -p "$checkout/.beads"
printf 'state\n' >"$checkout/.beads/state"
When run env HOME="$TEST_ROOT/home" BUN_LOG="$TEST_ROOT/bun.log" "$TEST_ROOT/run.sh"
The status should be success
The contents of file "$TEST_ROOT/bun.log" should include "$checkout|run ci:box-warm|$latest"
The contents of file "$checkout/.beads/state" should equal state
End

It 'warns, keeps the untracked file, and still warms when it blocks the fast-forward'
stale_checkout
printf 'local\n' >"$checkout/two"
When run env HOME="$TEST_ROOT/home" BUN_LOG="$TEST_ROOT/bun.log" "$TEST_ROOT/run.sh"
The status should be success
The error should include "WARNING: $checkout stays at $stale"
The error should include "Untracked working tree file 'two' would be overwritten"
The contents of file "$TEST_ROOT/bun.log" should include "$checkout|run ci:box-warm|$stale"
The contents of file "$checkout/two" should equal local
End

It 'skips a checkout whose fast-forwarded revision drops the warm command'
stale_checkout
printf '{"scripts":{}}\n' >"$upstream/package.json"
git_quiet -C "$upstream" commit -am drop
When run env HOME="$TEST_ROOT/home" BUN_LOG="$TEST_ROOT/bun.log" "$TEST_ROOT/run.sh"
The status should be failure
The error should include 'could not enter any ghq checkout exposing ci:box-warm'
The path "$TEST_ROOT/bun.log" should not be exist
End

It 'never moves a checkout off main'
stale_checkout
git_quiet -C "$checkout" switch -c feature
When run env HOME="$TEST_ROOT/home" BUN_LOG="$TEST_ROOT/bun.log" "$TEST_ROOT/run.sh"
The status should be success
The contents of file "$TEST_ROOT/bun.log" should include "$checkout|run ci:box-warm|$stale"
The value "$(git -C "$checkout" rev-parse --abbrev-ref HEAD)" should equal feature
End
End
