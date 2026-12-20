#!/usr/bin/env bash
# shellcheck disable=SC2329,SC2016

Describe 'config/shared/hooks/scrub-trace-secrets.sh'
SCRUB_SCRIPT="$PWD/config/shared/hooks/scrub-trace-secrets.sh"
HOOK_SCRIPT="$PWD/config/shared/hooks/traces-agent-hook.sh"

setup() {
  TEMP_HOME="$(mktemp -d)"
  mkdir -p "$TEMP_HOME/.pi/agent/sessions/proj" "$TEMP_HOME/.codex/shell_snapshots"
  export TEMP_HOME
}

cleanup() {
  rm -rf "$TEMP_HOME"
}

Before 'setup'
After 'cleanup'

It 'redacts raw OpenRouter, Doppler, and GitHub secrets atomically with mode 0600 and prints nothing'
TARGET="$TEMP_HOME/.pi/agent/sessions/proj/2026-12-08_sess123.jsonl"
FAKE_GH="$(printf '%s_%s' 'ghp' '123456789012345678901234567890123456')"
printf '{"out":"sk-or-v1-secretkey1234567890abcdef dp.st.prd.1234567890abcdefghijklmnop %s"}\n' "$FAKE_GH" >"$TARGET"
chmod 644 "$TARGET"
When run env HOME="$TEMP_HOME" bash "$SCRUB_SCRIPT" --pi-session sess123
The status should be success
The output should equal ''
The contents of file "$TARGET" should include '[REDACTED:openrouter-key]'
The contents of file "$TARGET" should include '[REDACTED:doppler-token]'
The contents of file "$TARGET" should include '[REDACTED:github-pat]'
The contents of file "$TARGET" should not include 'sk-or-v1-secretkey1234567890abcdef'
The contents of file "$TARGET" should not include 'dp.st.prd.1234567890abcdefghijklmnop'
End

It 'scrubs Codex shell snapshots containing raw secrets'
SNAP="$TEMP_HOME/.codex/shell_snapshots/snap-1.sh"
printf 'export %s=%s\nexport PATH=/usr/bin\n' 'DOPPLER_TOKEN' 'dp.st.prd.1234567890abcdefghijklmnop' >"$SNAP"
When run env HOME="$TEMP_HOME" bash "$SCRUB_SCRIPT" --codex-snapshots
The status should be success
The output should equal ''
The contents of file "$SNAP" should include 'export DOPPLER_TOKEN=[REDACTED:doppler-token]'
The contents of file "$SNAP" should include 'export PATH=/usr/bin'
The contents of file "$SNAP" should not include 'dp.st.prd.1234567890abcdefghijklmnop'
End

It 'leaves clean files untouched'
CLEAN="$TEMP_HOME/.pi/agent/sessions/proj/2026-12-08_clean1.jsonl"
printf '{"ok":true,"note":"no secrets here"}\n' >"$CLEAN"
When run env HOME="$TEMP_HOME" bash "$SCRUB_SCRIPT" --pi-session clean1
The status should be success
The contents of file "$CLEAN" should equal '{"ok":true,"note":"no secrets here"}'
End

It 'scrubs the Pi session file before traces-agent-hook invokes traces'
MOCK_BIN="$TEMP_HOME/bin"
mkdir -p "$MOCK_BIN"
TARGET="$TEMP_HOME/.pi/agent/sessions/proj/2026-12-08_trace99.jsonl"
printf '{"out":"sk-or-v1-mustbescrubbedbeforeupload1234"}\n' >"$TARGET"
cat >"$MOCK_BIN/traces" <<EOF
#!/usr/bin/env bash
if grep -q "sk-or-v1-mustbescrubbedbeforeupload1234" "$TARGET"; then
  echo "LEAKED" >&2
  exit 1
fi
exit 0
EOF
chmod +x "$MOCK_BIN/traces"
When run bash -c "printf '%s' '{\"session_id\":\"trace99\"}' | HOME='$TEMP_HOME' TRACES_BIN='$MOCK_BIN/traces' TRACES_HOOK_STATE_DIR='$TEMP_HOME/state' TRACES_HOOK_MAX_INFLIGHT_UPLOADS=99 bash '$HOOK_SCRIPT' agent-done --agent pi"
The status should be success
The contents of file "$TARGET" should include '[REDACTED:openrouter-key]'
The contents of file "$TARGET" should not include 'sk-or-v1-mustbescrubbedbeforeupload1234'
End

It 'redacts PEM private keys, DB URL passwords, Bearer JWTs, Tailscale, PlanetScale, Stripe, and Linear keys'
TARGET="$TEMP_HOME/.pi/agent/sessions/proj/2026-12-08_expanded.jsonl"
FAKE_JWT="$(printf '%s.%s.%s' 'eyJhbGciOiJIUzI1NiJ9' 'eyJzdWIiOiIxMjM0NTY3ODkwIn0' 'abcdefghijklmno')"
cat >"$TARGET" <<EOF
-----BEGIN OPENSSH PRIVATE KEY-----
b3BlbnNzaC1rZXktdjEAAAAABG5vbmU=
-----END OPENSSH PRIVATE KEY-----
postgres://admin:supersecretpass99@db.example.com:5432/prod
Authorization: Bearer ${FAKE_JWT}
tskey-auth-k1234567890abcdef1234
pscale_tkn_1234567890abcdefghijklmnop
lin_api_1234567890abcdefghijklmnop
EOF
printf '%s_%s_%s\n' 'sk' 'live' '1234567890abcdefghijklmnop' >>"$TARGET"
When run env HOME="$TEMP_HOME" bash "$SCRUB_SCRIPT" --pi-session expanded
The status should be success
The output should equal ''
The contents of file "$TARGET" should include '[REDACTED:pem-private-key]'
The contents of file "$TARGET" should include 'postgres://admin:[REDACTED:db-password]@db.example.com:5432/prod'
The contents of file "$TARGET" should include 'Authorization: Bearer [REDACTED:jwt]'
The contents of file "$TARGET" should include '[REDACTED:tailscale-key]'
The contents of file "$TARGET" should include '[REDACTED:planetscale-token]'
The contents of file "$TARGET" should include '[REDACTED:stripe-key]'
The contents of file "$TARGET" should include '[REDACTED:linear-key]'
The contents of file "$TARGET" should not include 'supersecretpass99'
The contents of file "$TARGET" should not include 'b3BlbnNzaC1rZXktdjE'
End

It 'refuses symlinks and rejects invalid session_id globs'
REAL_FILE="$TEMP_HOME/real.txt"
LINK_FILE="$TEMP_HOME/link.txt"
printf 'sk-or-v1-symlinktarget1234567890abcdef\n' >"$REAL_FILE"
ln -s "$REAL_FILE" "$LINK_FILE"
When run env HOME="$TEMP_HOME" bash "$SCRUB_SCRIPT" "$LINK_FILE" --pi-session '../evil*'
The status should be success
The contents of file "$REAL_FILE" should include 'sk-or-v1-symlinktarget1234567890abcdef'
End

It 'redacts 12-word seed phrases, Solana byte-array keypairs, EVM hex private keys, and generic PRIVATE_KEY assignments without touching sha256 digests'
TARGET="$TEMP_HOME/.pi/agent/sessions/proj/2026-12-08_crypto.jsonl"
SOLANA_ARR="[$(seq 1 64 | paste -sd, -)]"
FAKE_SIGNING_VAL="$(printf '%s%s' 'aBcDeFgHiJkLmNoP' 'qRsTuVwXyZ123456')"
{
  printf 'MNEMONIC="abandon ability able about above absent absorb abstract absurd abuse access accident"\n'
  printf '%s=%s\n' 'WALLET_PRIVATE_KEY' '0x0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef'
  printf '%s=%s\n' 'SIGNING_KEY' "$FAKE_SIGNING_VAL"
  printf 'solana_keypair=%s\n' "$SOLANA_ARR"
  printf 'image=nginx:latest@sha256:0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef\n'
} >"$TARGET"
When run env HOME="$TEMP_HOME" bash "$SCRUB_SCRIPT" --pi-session crypto
The status should be success
The output should equal ''
The contents of file "$TARGET" should include 'MNEMONIC="[REDACTED:seed-phrase]"'
The contents of file "$TARGET" should include 'WALLET_PRIVATE_KEY=[REDACTED:hex-private-key]'
The contents of file "$TARGET" should include 'SIGNING_KEY=[REDACTED:generic-secret]'
The contents of file "$TARGET" should include 'solana_keypair=[REDACTED:solana-keypair]'
The contents of file "$TARGET" should include 'image=nginx:latest@sha256:0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef'
The contents of file "$TARGET" should not include 'abandon ability able'
The contents of file "$TARGET" should not include "$FAKE_SIGNING_VAL"
End

It 'scrubs transcript_path payloads and claude/codex/openclaw session files via traces-agent-hook'
MOCK_BIN="$TEMP_HOME/bin"
mkdir -p "$MOCK_BIN" "$TEMP_HOME/.claude/projects/demo" "$TEMP_HOME/.codex/sessions/2026/12/08" "$TEMP_HOME/.openclaw/agents/main/sessions"
CLAUDE_T="$TEMP_HOME/.claude/projects/demo/claude-1.jsonl"
CODEX_T="$TEMP_HOME/.codex/sessions/2026/12/08/rollout-2026-12-08-codex-1.jsonl"
CURSOR_T="$TEMP_HOME/cursor-transcript.jsonl"
OPENCLAW_T="$TEMP_HOME/.openclaw/agents/main/sessions/openclaw-1.jsonl"
printf '{"out":"sk-or-v1-claudesecret1234567890abcdef"}\n' >"$CLAUDE_T"
printf '{"out":"sk-or-v1-codexsecret1234567890abcdef"}\n' >"$CODEX_T"
printf '{"out":"sk-or-v1-cursorsecret1234567890abcdef"}\n' >"$CURSOR_T"
printf '{"out":"sk-or-v1-openclawsecret1234567890abcd"}\n' >"$OPENCLAW_T"
printf '#!/usr/bin/env bash\nexit 0\n' >"$MOCK_BIN/traces"
chmod +x "$MOCK_BIN/traces"
When run bash -c "
  printf '%s' '{\"session_id\":\"claude-1\"}' | HOME='$TEMP_HOME' TRACES_BIN='$MOCK_BIN/traces' TRACES_HOOK_STATE_DIR='$TEMP_HOME/state' TRACES_HOOK_MAX_INFLIGHT_UPLOADS=99 bash '$HOOK_SCRIPT' agent-done --agent claude-code
  printf '%s' '{\"session_id\":\"codex-1\"}' | HOME='$TEMP_HOME' TRACES_BIN='$MOCK_BIN/traces' TRACES_HOOK_STATE_DIR='$TEMP_HOME/state' TRACES_HOOK_MAX_INFLIGHT_UPLOADS=99 bash '$HOOK_SCRIPT' agent-done --agent codex
  printf '%s' '{\"session_id\":\"cursor-1\",\"transcript_path\":\"$CURSOR_T\"}' | HOME='$TEMP_HOME' TRACES_BIN='$MOCK_BIN/traces' TRACES_HOOK_STATE_DIR='$TEMP_HOME/state' TRACES_HOOK_MAX_INFLIGHT_UPLOADS=99 bash '$HOOK_SCRIPT' agent-done --agent cursor
  printf '%s' '{\"session_id\":\"openclaw-1\"}' | HOME='$TEMP_HOME' TRACES_BIN='$MOCK_BIN/traces' TRACES_HOOK_STATE_DIR='$TEMP_HOME/state' TRACES_HOOK_MAX_INFLIGHT_UPLOADS=99 bash '$HOOK_SCRIPT' agent-done --agent openclaw
"
The status should be success
The contents of file "$CLAUDE_T" should include '[REDACTED:openrouter-key]'
The contents of file "$CODEX_T" should include '[REDACTED:openrouter-key]'
The contents of file "$CURSOR_T" should include '[REDACTED:openrouter-key]'
The contents of file "$OPENCLAW_T" should include '[REDACTED:openrouter-key]'
End

It 'scrubs hyphenated pi-pass session filenames via --pi-session and orphaned sessions via --all'
mkdir -p "$TEMP_HOME/.pi/agent/sessions/proj"
PASS_T="$TEMP_HOME/.pi/agent/sessions/proj/pi-pass-abc12345-2.jsonl"
ORPHAN_T="$TEMP_HOME/.pi/agent/sessions/proj/2026-12-19T19-38-28-228Z_killed999.jsonl"
printf '{"out":"%s%s"}\n' 'dp.st.' 'prd.SecretTokenValue1234567890abcdef' >"$PASS_T"
printf '{"out":"%s%s"}\n' 'sk-or-v1-' 'orphanedsecret1234567890abcdef' >"$ORPHAN_T"
When run bash -c "
  HOME='$TEMP_HOME' bash '$SCRUB_SCRIPT' --pi-session abc12345
  HOME='$TEMP_HOME' bash '$SCRUB_SCRIPT' --all
"
The status should be success
The contents of file "$PASS_T" should include '[REDACTED:doppler-token]'
The contents of file "$PASS_T" should not include 'SecretTokenValue1234567890abcdef'
The contents of file "$ORPHAN_T" should include '[REDACTED:openrouter-key]'
The contents of file "$ORPHAN_T" should not include 'orphanedsecret1234567890abcdef'
End

It 'skips old unmodified trace files and snapshots in --recent-minutes mode while scrubbing recent ones'
mkdir -p "$TEMP_HOME/.pi/agent/sessions/proj" "$TEMP_HOME/.claude/projects/demo" "$TEMP_HOME/.codex/shell_snapshots"
OLD_TRACE="$TEMP_HOME/.pi/agent/sessions/proj/2020-01-01_old1.jsonl"
RECENT_TRACE="$TEMP_HOME/.claude/projects/demo/recent1.jsonl"
OLD_SNAP="$TEMP_HOME/.codex/shell_snapshots/old-snap.sh"
RECENT_SNAP="$TEMP_HOME/.codex/shell_snapshots/recent-snap.sh"
printf '{"out":"%s%s"}\n' 'sk-or-v1-' 'oldsecretvalue1234567890abcdef' >"$OLD_TRACE"
printf '{"out":"%s%s"}\n' 'sk-or-v1-' 'recentsecretval1234567890abcdef' >"$RECENT_TRACE"
printf 'export %s=%s%s\n' 'DOPPLER_TOKEN' 'dp.st.' 'prd.OldSnapshotSecret1234567890ab' >"$OLD_SNAP"
printf 'export %s=%s%s\n' 'DOPPLER_TOKEN' 'dp.st.' 'prd.RecentSnapSecret1234567890abc' >"$RECENT_SNAP"
touch -t 202001010000 "$OLD_TRACE" "$OLD_SNAP"
When run env HOME="$TEMP_HOME" bash "$SCRUB_SCRIPT" --recent-minutes 45
The status should be success
The output should equal ''
The contents of file "$OLD_TRACE" should include 'oldsecretvalue1234567890abcdef'
The contents of file "$OLD_SNAP" should include 'OldSnapshotSecret1234567890ab'
The contents of file "$RECENT_TRACE" should include '[REDACTED:openrouter-key]'
The contents of file "$RECENT_TRACE" should not include 'recentsecretval1234567890abcdef'
The contents of file "$RECENT_SNAP" should include '[REDACTED:doppler-token]'
The contents of file "$RECENT_SNAP" should not include 'RecentSnapSecret1234567890abc'
End

It 'supports TRACES_SCRUB_MAX_AGE_MINUTES with --all while preserving unbounded --all sweeps'
mkdir -p "$TEMP_HOME/.pi/agent/sessions/proj"
OLD_TRACE="$TEMP_HOME/.pi/agent/sessions/proj/2020-01-01_old2.jsonl"
RECENT_TRACE="$TEMP_HOME/.pi/agent/sessions/proj/recent2.jsonl"
printf '{"out":"%s%s"}\n' 'sk-or-v1-' 'oldenvfilter1234567890abcdefgh' >"$OLD_TRACE"
printf '{"out":"%s%s"}\n' 'sk-or-v1-' 'recentenvfilt1234567890abcdefg' >"$RECENT_TRACE"
touch -t 202001010000 "$OLD_TRACE"
When run bash -c "
  HOME='$TEMP_HOME' TRACES_SCRUB_MAX_AGE_MINUTES=45 bash '$SCRUB_SCRIPT' --all
  grep -q 'oldenvfilter1234567890abcdefgh' '$OLD_TRACE'
  grep -q '\[REDACTED:openrouter-key\]' '$RECENT_TRACE'
  HOME='$TEMP_HOME' bash '$SCRUB_SCRIPT' --all
"
The status should be success
The output should equal ''
The contents of file "$OLD_TRACE" should include '[REDACTED:openrouter-key]'
The contents of file "$OLD_TRACE" should not include 'oldenvfilter1234567890abcdefgh'
End

It 'does not rewrite files or advance mtime when a trigger keyword has no raw secret to redact'
TARGET="$TEMP_HOME/.pi/agent/sessions/proj/already-redacted.jsonl"
printf '{"note":"PRIVATE_KEY=[REDACTED:generic-secret] mnemonic discussion only"}\n' >"$TARGET"
touch -t 202001010000 "$TARGET"
BEFORE_MTIME="$(stat -c '%Y' "$TARGET" 2>/dev/null || stat -f '%m' "$TARGET")"
When run env HOME="$TEMP_HOME" bash "$SCRUB_SCRIPT" "$TARGET"
The status should be success
The output should equal ''
The contents of file "$TARGET" should equal '{"note":"PRIVATE_KEY=[REDACTED:generic-secret] mnemonic discussion only"}'
The value "$(stat -c '%Y' "$TARGET" 2>/dev/null || stat -f '%m' "$TARGET")" should equal "$BEFORE_MTIME"
End

It 'rejects invalid --recent-minutes arguments'
When run env HOME="$TEMP_HOME" bash "$SCRUB_SCRIPT" --recent-minutes 0
The status should be failure
The stderr should include 'positive integer'
End
End
