#!/usr/bin/env bash
# shellcheck disable=SC2016,SC2329

Describe 'shared hooks/dcg-guard.sh'
SCRIPT="$PWD/config/shared/hooks/dcg-guard.sh"
BASH_BIN="$(command -v bash)"

setup() {
  TEMP_DIR="$(mktemp -d)"
  MOCK_BIN="$TEMP_DIR/bin"
  mkdir -p "$MOCK_BIN"
}

cleanup() {
  rm -rf "$TEMP_DIR"
}

BeforeEach 'setup'
AfterEach 'cleanup'

It 'exits 0 when dcg is not installed'
When run env -i PATH="$MOCK_BIN" "$BASH_BIN" --noprofile --norc "$SCRIPT"
The status should eq 0
The output should eq ''
The stderr should eq ''
End

It 'exits 0 when dcg is present but not executable'
printf '%s\n' '#!/bin/sh' 'exit 0' >"$MOCK_BIN/dcg"
chmod 644 "$MOCK_BIN/dcg"
When run env -i PATH="$MOCK_BIN" "$BASH_BIN" --noprofile --norc "$SCRIPT"
The status should eq 0
The stderr should eq ''
End

It 'skips the tracked hook command with exit 0 when dcg is not installed'
hook_command="$(jq -r '[.. | objects | .command? // empty | select(test("dcg-guard"))][0]' config/copilot/config.json)"
When run env -i HOME="$TEMP_DIR" PATH="$MOCK_BIN" /bin/sh -c "$hook_command"
The status should eq 0
The stderr should eq ''
End

It 'preserves successful dcg output and enables fail-closed parsing'
cat >"$MOCK_BIN/dcg" <<'SH'
#!/bin/sh
IFS= read -r input || true
printf 'fail_closed=%s input=%s\n' "${DCG_FAIL_CLOSED:-}" "$input"
SH
chmod 755 "$MOCK_BIN/dcg"
Data '{"tool_name":"Bash","tool_input":{"command":"git status"}}'
When run env -i PATH="$MOCK_BIN:/usr/bin:/bin" "$BASH_BIN" --noprofile --norc "$SCRIPT"
The status should be success
The output should eq 'fail_closed=1 input={"tool_name":"Bash","tool_input":{"command":"git status"}}'
End

It 'preserves an intentional dcg block'
cat >"$MOCK_BIN/dcg" <<'SH'
#!/bin/sh
echo 'blocked by mock dcg' >&2
exit 2
SH
chmod 755 "$MOCK_BIN/dcg"
When run env -i PATH="$MOCK_BIN:/usr/bin:/bin" "$BASH_BIN" --noprofile --norc "$SCRIPT"
The status should eq 2
The stderr should include 'blocked by mock dcg'
The stderr should not include 'dcg failed with status'
End

It 'maps an abnormal dcg failure to a hard refusal'
cat >"$MOCK_BIN/dcg" <<'SH'
#!/bin/sh
exit 1
SH
chmod 755 "$MOCK_BIN/dcg"
When run env -i PATH="$MOCK_BIN:/usr/bin:/bin" "$BASH_BIN" --noprofile --norc "$SCRIPT"
The status should eq 2
The stderr should include 'dcg failed with status 1'
End

It 'routes every tracked dcg hook through the wrapper'
When run bash -c '
  commands="$(
  for config in \
    config/claude/settings.json \
    config/claude/settings.tpl.json \
    config/codex/hooks.json \
    config/copilot/config.json \
    config/devin/hooks.v1.json \
    config/opencode/hooks.json; do
    jq -r ".. | objects | .command? // empty" "$config"
  done
  )"
  grep -Fqx "dcg" <<<"$commands" && exit 1
  grep -Fqx "command -v dcg >/dev/null 2>&1 && dcg" <<<"$commands" && exit 1
  printf "%s\n" "$commands"
'
The status should be success
The output should include '! command -v dcg >/dev/null 2>&1 || $HOME/dotfiles/config/shared/hooks/dcg-guard.sh'
End

It 'keeps every agent dcg-guard timeout above DCG hook_timeout_ms'
When run bash -c '
  set -euo pipefail
  dcg_ms="$(grep -E "^hook_timeout_ms[[:space:]]*=" config/dcg/config.toml | awk -F= "{print \$2}" | tr -d "[:space:]")"
  test "$dcg_ms" -eq 10000
  min_seconds=15
  min_ms=15000
  test "$min_ms" -gt "$dcg_ms"

  # Seconds-based agent configs (Codex / Copilot / Devin / Claude).
  for config in \
    config/claude/settings.json \
    config/claude/settings.tpl.json \
    config/codex/hooks.json \
    config/copilot/config.json \
    config/devin/hooks.v1.json; do
    timeouts="$(
      jq -r "
        .. | objects
        | select((.command? // \"\") | test(\"dcg-guard\"))
        | .timeout // empty
      " "$config"
    )"
    test -n "$timeouts"
    while IFS= read -r timeout; do
      test "$timeout" -ge "$min_seconds"
      printf "%s timeout=%s\n" "$config" "$timeout"
    done <<<"$timeouts"
  done

  # OpenCode uses milliseconds.
  opencode_timeout="$(
    jq -r "
      .. | objects
      | select((.command? // \"\") | test(\"dcg-guard\"))
      | .timeout // empty
    " config/opencode/hooks.json
  )"
  test -n "$opencode_timeout"
  test "$opencode_timeout" -ge "$min_ms"
  printf "config/opencode/hooks.json timeout=%s\n" "$opencode_timeout"

  # Pi in-process guard timeout must also exceed DCG.
  pi_timeout="$(
    grep -E "^const HOOK_TIMEOUT_MS = [0-9]+;" config/pi/security-guard.ts \
      | grep -Eo "[0-9]+"
  )"
  test "$pi_timeout" -ge "$min_ms"
  printf "config/pi/security-guard.ts HOOK_TIMEOUT_MS=%s\n" "$pi_timeout"
'
The status should be success
The output should include 'timeout=15'
The output should include 'config/opencode/hooks.json timeout=15000'
The output should include 'config/pi/security-guard.ts HOOK_TIMEOUT_MS=15000'
End

It 'documents fail-closed behavior in the wrapper and normalizer'
When run bash -c '
  grep -q "DCG_FAIL_CLOSED=1" config/shared/hooks/dcg-guard.sh
  grep -q "fail closed" scripts/normalize-dcg-hooks.sh
  grep -q ">=15s / 15000ms" scripts/normalize-dcg-hooks.sh
'
The status should be success
End

End
