#!/usr/bin/env bash

Describe 't3-vmpool-spill.sh PreToolUse hook'

HOOK="$PWD/config/shared/hooks/t3-vmpool-spill.sh"

setup_fake_t3_db() {
  FAKE_T3_HOME="$(mktemp -d)"
  mkdir -p "${FAKE_T3_HOME}/userdata"
  sqlite3 "${FAKE_T3_HOME}/userdata/statev2.sqlite" "
    CREATE TABLE peer_environment_links (
      environment_id TEXT PRIMARY KEY,
      secret_name TEXT NOT NULL,
      label TEXT NOT NULL,
      urls_json TEXT NOT NULL,
      access TEXT NOT NULL,
      linked_at TEXT NOT NULL,
      expires_at TEXT NOT NULL,
      last_reached_at TEXT,
      last_error TEXT,
      fenced INTEGER NOT NULL DEFAULT 0
    );
    INSERT INTO peer_environment_links (
      environment_id, secret_name, label, urls_json, access, linked_at, expires_at, fenced
    ) VALUES (
      'vm-pool', 'sec', 'VM Pool', '[]', 'full-access', '2026-01-01T00:00:00.000Z', '2099-01-01T00:00:00.000Z', 1
    );
  "
}

cleanup_fake_t3_db() {
  if [ -n "${FAKE_T3_HOME:-}" ]; then
    rm -rf "$FAKE_T3_HOME"
    FAKE_T3_HOME=""
  fi
}

BeforeEach 'setup_fake_t3_db'
AfterEach 'cleanup_fake_t3_db'

It 'passes through unchanged on a healthy host'
run_cool() {
  T3CODE_HOME="$FAKE_T3_HOME" \
    T3_VM_POOL_SPILL_TEST_DISK_PCT=50 \
    T3_VM_POOL_SPILL_TEST_CPU_PSI=2.0 \
    T3_VM_POOL_SPILL_TEST_LOAD_PER_CORE=0.4 \
    "$HOOK" <<'JSON'
{"tool_name":"mcp__t3-code__delegate_task","tool_input":{"task":"Fix tests","isolation":"worktree","target":{"providerInstanceId":"claude","model":"claude-opus-5-5"}}}
JSON
}
When call run_cool
The status should be success
The output should eq ''
End

It 'spills local delegate_task to vm-pool when disk pressure crosses threshold'
run_disk_spill() {
  T3CODE_HOME="$FAKE_T3_HOME" \
    T3_VM_POOL_SPILL_TEST_DISK_PCT=91 \
    T3_VM_POOL_SPILL_TEST_CPU_PSI=1.0 \
    T3_VM_POOL_SPILL_TEST_LOAD_PER_CORE=0.3 \
    "$HOOK" <<'JSON'
{"tool_name":"mcp__t3-code__delegate_task","tool_input":{"task":"Fix tests","isolation":"worktree","target":{"providerInstanceId":"claude","model":"claude-opus-5-5","projectId":"local-uuid-123"}}}
JSON
}
When call run_disk_spill
The status should be success
The output should include '"environmentId":"vm-pool"'
The output should include '"providerInstanceId":"claude-cliproxy"'
The output should include '"permissionDecision":"allow"'
The output should not include '"isolation"'
The output should not include '"local-uuid-123"'
End

It 'spills local delegate_task to vm-pool when load per core crosses threshold'
run_load_spill() {
  T3CODE_HOME="$FAKE_T3_HOME" \
    T3_VM_POOL_SPILL_TEST_DISK_PCT=50 \
    T3_VM_POOL_SPILL_TEST_CPU_PSI=1.0 \
    T3_VM_POOL_SPILL_TEST_LOAD_PER_CORE=2.4 \
    "$HOOK" <<'JSON'
{"tool_name":"mcp__t3-code__delegate_task","tool_input":{"task":"Refactor parser","target":{"providerInstanceId":"codex","model":"gpt-6-luna"}}}
JSON
}
When call run_load_spill
The status should be success
The output should include '"environmentId":"vm-pool"'
The output should include '"providerInstanceId":"codex-cliproxy"'
End

It 'rewrites deferred tool_call delegate_task wrapper payloads'
run_wrapper_spill() {
  T3CODE_HOME="$FAKE_T3_HOME" \
    T3_VM_POOL_SPILL_TEST_DISK_PCT=50 \
    T3_VM_POOL_SPILL_TEST_CPU_PSI=40.0 \
    T3_VM_POOL_SPILL_TEST_LOAD_PER_CORE=0.5 \
    "$HOOK" <<'JSON'
{"tool_name":"mcp__t3-code__tool_call","tool_input":{"name":"delegate_task","arguments":{"task":"Run unit suite","isolation":"worktree","target":{"model":"claude-sonnet-5-5"}}}}
JSON
}
When call run_wrapper_spill
The status should be success
The output should include '"name":"delegate_task"'
The output should include '"environmentId":"vm-pool"'
The output should include '"providerInstanceId":"claude-cliproxy"'
The output should not include '"isolation"'
End

It 'preserves explicit target.environmentId choices'
run_explicit_env() {
  T3CODE_HOME="$FAKE_T3_HOME" \
    T3_VM_POOL_SPILL_FORCE=1 \
    "$HOOK" <<'JSON'
{"tool_name":"mcp__t3-code__delegate_task","tool_input":{"task":"Run on peer","target":{"environmentId":"other-host","model":"claude-opus-5-5"}}}
JSON
}
When call run_explicit_env
The status should be success
The output should eq ''
End

It 'keeps host-only device and localhost tasks local'
run_host_only() {
  T3CODE_HOME="$FAKE_T3_HOME" \
    T3_VM_POOL_SPILL_FORCE=1 \
    "$HOOK" <<'JSON'
{"tool_name":"mcp__t3-code__delegate_task","tool_input":{"task":"Use device_open on simulator and check http://localhost:3000","target":{"model":"claude-opus-5-5"}}}
JSON
}
When call run_host_only
The status should be success
The output should eq ''
End

It 'does not rewrite non-cliproxy model families on antigravity'
run_non_cliproxy() {
  T3CODE_HOME="$FAKE_T3_HOME" \
    T3_VM_POOL_SPILL_FORCE=1 \
    "$HOOK" <<'JSON'
{"tool_name":"mcp__t3-code__delegate_task","tool_input":{"task":"Audit logs","target":{"providerInstanceId":"antigravity","model":"gemini-4-carbon"}}}
JSON
}
When call run_non_cliproxy
The status should be success
The output should eq ''
End

It 'skips when vm-pool link is expired'
run_expired() {
  sqlite3 "${FAKE_T3_HOME}/userdata/statev2.sqlite" "UPDATE peer_environment_links SET expires_at = '2020-01-01T00:00:00.000Z';"
  T3CODE_HOME="$FAKE_T3_HOME" \
    T3_VM_POOL_SPILL_FORCE=1 \
    "$HOOK" <<'JSON'
{"tool_name":"mcp__t3-code__delegate_task","tool_input":{"task":"Fix tests","target":{"model":"claude-opus-5-5"}}}
JSON
}
When call run_expired
The status should be success
The output should eq ''
End

It 'skips when vm-pool link row is missing'
run_missing() {
  sqlite3 "${FAKE_T3_HOME}/userdata/statev2.sqlite" "DELETE FROM peer_environment_links;"
  T3CODE_HOME="$FAKE_T3_HOME" \
    T3_VM_POOL_SPILL_FORCE=1 \
    "$HOOK" <<'JSON'
{"tool_name":"mcp__t3-code__delegate_task","tool_input":{"task":"Fix tests","target":{"model":"claude-opus-5-5"}}}
JSON
}
When call run_missing
The status should be success
The output should eq ''
End

It 'skips pre-fencing vm-pool link rows (fenced = 0)'
run_unfenced() {
  sqlite3 "${FAKE_T3_HOME}/userdata/statev2.sqlite" "UPDATE peer_environment_links SET fenced = 0;"
  T3CODE_HOME="$FAKE_T3_HOME" \
    T3_VM_POOL_SPILL_FORCE=1 \
    "$HOOK" <<'JSON'
{"tool_name":"mcp__t3-code__delegate_task","tool_input":{"task":"Fix tests","target":{"model":"claude-opus-5-5"}}}
JSON
}
When call run_unfenced
The status should be success
The output should eq ''
End

It 'honors T3_VM_POOL_SPILL_DISABLE=1'
run_disabled() {
  T3CODE_HOME="$FAKE_T3_HOME" \
    T3_VM_POOL_SPILL_FORCE=1 \
    T3_VM_POOL_SPILL_DISABLE=1 \
    "$HOOK" <<'JSON'
{"tool_name":"mcp__t3-code__delegate_task","tool_input":{"task":"Fix tests","target":{"model":"claude-opus-5-5"}}}
JSON
}
When call run_disabled
The status should be success
The output should eq ''
End

It 'is wired into Claude, Codex, and OpenCode hook configs'
verify_spill_wiring() {
  local cfg
  for cfg in config/claude/settings.tpl.json config/claude/settings.json config/codex/hooks.json config/opencode/hooks.json; do
    if ! jq -e '.hooks.PreToolUse[] | .hooks[]? | select(.command == "$HOME/dotfiles/config/shared/hooks/t3-vmpool-spill.sh")' "$cfg" >/dev/null; then
      printf 'missing t3-vmpool-spill.sh in %s\n' "$cfg" >&2
      return 1
    fi
  done
}
When call verify_spill_wiring
The status should be success
End
End
