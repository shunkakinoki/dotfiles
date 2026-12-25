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

It 'scrubs Pi session_file directly in O(1) without --pi-session or find when session_file exists'
MOCK_BIN="$TEMP_HOME/bin"
SCRUB_LOG="$TEMP_HOME/scrub-args.log"
FIND_LOG="$TEMP_HOME/find-called.log"
mkdir -p "$MOCK_BIN"
TARGET="$TEMP_HOME/.pi/agent/sessions/proj/2026-12-08_direct1.jsonl"
printf '{"out":"%s%s"}\n' 'sk-or-v1-' 'directscrubsecret1234567890abcd' >"$TARGET"
printf '#!/usr/bin/env bash\nexit 0\n' >"$MOCK_BIN/traces"
cat >"$MOCK_BIN/find" <<EOF
#!/usr/bin/env bash
printf '%s\n' "\$*" >>"$FIND_LOG"
exit 1
EOF
cat >"$MOCK_BIN/scrub-wrapper" <<EOF
#!/usr/bin/env bash
printf '%s\n' "\$*" >>"$SCRUB_LOG"
exec bash "$SCRUB_SCRIPT" "\$@"
EOF
chmod +x "$MOCK_BIN/traces" "$MOCK_BIN/find" "$MOCK_BIN/scrub-wrapper"
When run bash -c "printf '%s' '{\"session_id\":\"direct1\",\"session_file\":\"$TARGET\"}' | PATH='$MOCK_BIN:$PATH' HOME='$TEMP_HOME' TRACES_BIN='$MOCK_BIN/traces' TRACES_SCRUB_SCRIPT='$MOCK_BIN/scrub-wrapper' TRACES_HOOK_STATE_DIR='$TEMP_HOME/state' TRACES_HOOK_MAX_INFLIGHT_UPLOADS=99 bash '$HOOK_SCRIPT' agent-done --agent pi"
The status should be success
The contents of file "$TARGET" should include '[REDACTED:openrouter-key]'
The contents of file "$TARGET" should not include 'directscrubsecret1234567890abcd'
The contents of file "$SCRUB_LOG" should equal "$TARGET"
The contents of file "$SCRUB_LOG" should not include '--pi-session'
The file "$FIND_LOG" should not be exist
End

It 'falls back to --pi-session when Pi session_file points to a nonexistent path'
MOCK_BIN="$TEMP_HOME/bin"
SCRUB_LOG="$TEMP_HOME/scrub-fallback.log"
mkdir -p "$MOCK_BIN"
TARGET="$TEMP_HOME/.pi/agent/sessions/proj/2026-12-08_fallback1.jsonl"
printf '{"out":"%s%s"}\n' 'sk-or-v1-' 'fallbacksecret1234567890abcdefg' >"$TARGET"
printf '#!/usr/bin/env bash\nexit 0\n' >"$MOCK_BIN/traces"
cat >"$MOCK_BIN/scrub-wrapper" <<EOF
#!/usr/bin/env bash
printf '%s\n' "\$*" >>"$SCRUB_LOG"
exec bash "$SCRUB_SCRIPT" "\$@"
EOF
chmod +x "$MOCK_BIN/traces" "$MOCK_BIN/scrub-wrapper"
When run bash -c "printf '%s' '{\"session_id\":\"fallback1\",\"session_file\":\"$TEMP_HOME/missing.jsonl\"}' | HOME='$TEMP_HOME' TRACES_BIN='$MOCK_BIN/traces' TRACES_SCRUB_SCRIPT='$MOCK_BIN/scrub-wrapper' TRACES_HOOK_STATE_DIR='$TEMP_HOME/state' TRACES_HOOK_MAX_INFLIGHT_UPLOADS=99 bash '$HOOK_SCRIPT' agent-done --agent pi"
The status should be success
The contents of file "$TARGET" should include '[REDACTED:openrouter-key]'
The contents of file "$SCRUB_LOG" should equal '--pi-session fallback1'
End

It 'bounds --pi-session and --since-stamp Pi find traversals to -maxdepth 2 and stops early on --pi-session'
MOCK_BIN="$TEMP_HOME/bin"
FIND_LOG="$TEMP_HOME/pi-find.log"
REAL_FIND="$(command -v find)"
mkdir -p "$MOCK_BIN" "$TEMP_HOME/.pi/agent/sessions/proj/deep"
SHALLOW="$TEMP_HOME/.pi/agent/sessions/proj/2026-12-08_depthcheck.jsonl"
DEEP="$TEMP_HOME/.pi/agent/sessions/proj/deep/2026-12-08_depthcheck.jsonl"
STAMP="$TEMP_HOME/state/depth.stamp"
printf '{"out":"%s%s"}\n' 'sk-or-v1-' 'shallowsecret1234567890abcdefgh' >"$SHALLOW"
printf '{"out":"%s%s"}\n' 'sk-or-v1-' 'deepunscanned1234567890abcdefgh' >"$DEEP"
cat >"$MOCK_BIN/find" <<EOF
#!/usr/bin/env bash
printf '%s\n' "\$*" >>"$FIND_LOG"
exec "$REAL_FIND" "\$@"
EOF
chmod +x "$MOCK_BIN/find"
When run bash -e -c "
  HOME='$TEMP_HOME' PATH='$MOCK_BIN:$PATH' bash '$SCRUB_SCRIPT' --pi-session depthcheck
  HOME='$TEMP_HOME' PATH='$MOCK_BIN:$PATH' bash '$SCRUB_SCRIPT' --since-stamp '$STAMP'
"
The status should be success
The contents of file "$SHALLOW" should include '[REDACTED:openrouter-key]'
The contents of file "$DEEP" should include 'deepunscanned1234567890abcdefgh'
The contents of file "$FIND_LOG" should include '-maxdepth 2 -type f -name *depthcheck*.jsonl -print0 -quit'
The contents of file "$FIND_LOG" should include '-maxdepth 2 -type f -name *.jsonl -mmin -1440 -print0'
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
When run bash -e -c "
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
When run bash -e -c "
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
When run bash -e -c "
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

It 'preserves action order and still scrubs transcripts when snapshot scrubbing fails'
MOCK_BIN="$TEMP_HOME/mock-bin"
ORDER_LOG="$TEMP_HOME/mktemp-order.log"
REAL_MKTEMP="$(command -v mktemp)"
mkdir -p "$MOCK_BIN" "$TEMP_HOME/.codex/sessions/2026/12/08" "$TEMP_HOME/.codex/shell_snapshots"
TRANSCRIPT="$TEMP_HOME/codex-transcript.jsonl"
SESSION_T="$TEMP_HOME/.codex/sessions/2026/12/08/rollout-codex-fail1.jsonl"
SNAP="$TEMP_HOME/.codex/shell_snapshots/snap-fail.sh"
printf '{"out":"%s%s"}\n' 'sk-or-v1-' 'transcriptfirst1234567890abcdef' >"$TRANSCRIPT"
printf '{"out":"%s%s"}\n' 'sk-or-v1-' 'sessionsecond1234567890abcdefgh' >"$SESSION_T"
printf 'export %s=%s%s\n' 'DOPPLER_TOKEN' 'dp.st.' 'prd.SnapFailureSecret1234567890ab' >"$SNAP"
cat >"$MOCK_BIN/mktemp" <<EOF
#!/usr/bin/env bash
printf '%s\n' "\$1" >>"$ORDER_LOG"
case "\$1" in
*/shell_snapshots/*)
  exit 1
  ;;
esac
exec "$REAL_MKTEMP" "\$@"
EOF
chmod +x "$MOCK_BIN/mktemp"
When run env HOME="$TEMP_HOME" PATH="$MOCK_BIN:$PATH" bash "$SCRUB_SCRIPT" "$TRANSCRIPT" --codex-session codex-fail1 --codex-snapshots
The status should be failure
The contents of file "$TRANSCRIPT" should include '[REDACTED:openrouter-key]'
The contents of file "$TRANSCRIPT" should not include 'transcriptfirst1234567890abcdef'
The contents of file "$SESSION_T" should include '[REDACTED:openrouter-key]'
The contents of file "$SESSION_T" should not include 'sessionsecond1234567890abcdefgh'
The contents of file "$SNAP" should include 'SnapFailureSecret1234567890ab'
The value "$(head -n 1 "$ORDER_LOG")" should include 'codex-transcript.jsonl'
The value "$(tail -n 1 "$ORDER_LOG")" should include 'shell_snapshots'
End

It 'continues scrubbing independent transcripts even when --codex-snapshots runs first and fails'
MOCK_BIN="$TEMP_HOME/mock-bin"
REAL_MKTEMP="$(command -v mktemp)"
mkdir -p "$MOCK_BIN" "$TEMP_HOME/.codex/sessions/2026/12/08" "$TEMP_HOME/.codex/shell_snapshots"
TRANSCRIPT="$TEMP_HOME/codex-after-snap.jsonl"
SESSION_T="$TEMP_HOME/.codex/sessions/2026/12/08/rollout-codex-after.jsonl"
SNAP="$TEMP_HOME/.codex/shell_snapshots/snap-first-fail.sh"
printf '{"out":"%s%s"}\n' 'sk-or-v1-' 'transcriptafter1234567890abcdef' >"$TRANSCRIPT"
printf '{"out":"%s%s"}\n' 'sk-or-v1-' 'sessionafter1234567890abcdefghi' >"$SESSION_T"
printf 'export %s=%s%s\n' 'DOPPLER_TOKEN' 'dp.st.' 'prd.FirstSnapFailSecret1234567890' >"$SNAP"
cat >"$MOCK_BIN/mktemp" <<EOF
#!/usr/bin/env bash
case "\$1" in
*/shell_snapshots/*)
  exit 1
  ;;
esac
exec "$REAL_MKTEMP" "\$@"
EOF
chmod +x "$MOCK_BIN/mktemp"
When run env HOME="$TEMP_HOME" PATH="$MOCK_BIN:$PATH" bash "$SCRUB_SCRIPT" --codex-snapshots --codex-session codex-after "$TRANSCRIPT"
The status should be failure
The contents of file "$TRANSCRIPT" should include '[REDACTED:openrouter-key]'
The contents of file "$TRANSCRIPT" should not include 'transcriptafter1234567890abcdef'
The contents of file "$SESSION_T" should include '[REDACTED:openrouter-key]'
The contents of file "$SESSION_T" should not include 'sessionafter1234567890abcdefghi'
End

It 'bounds cold-start --since-stamp sweeps to recent files, commits the stamp, and keeps subsequent runs incremental'
mkdir -p "$TEMP_HOME/.pi/agent/sessions/proj" "$TEMP_HOME/.claude/projects/demo" "$TEMP_HOME/.codex/shell_snapshots"
STAMP="$TEMP_HOME/state/trace-secret-scrub/last-sweep.stamp"
ANCIENT_TRACE="$TEMP_HOME/.pi/agent/sessions/proj/2020-01-01_ancient.jsonl"
ANCIENT_SNAP="$TEMP_HOME/.codex/shell_snapshots/ancient-snap.sh"
RECENT_COLD_TRACE="$TEMP_HOME/.pi/agent/sessions/proj/recent-cold.jsonl"
RECENT_COLD_SNAP="$TEMP_HOME/.codex/shell_snapshots/recent-cold-snap.sh"
OLD_SKIP_TRACE="$TEMP_HOME/.pi/agent/sessions/proj/2020-01-02_skip.jsonl"
NEW_TRACE="$TEMP_HOME/.claude/projects/demo/new-after-stamp.jsonl"
NEW_SNAP="$TEMP_HOME/.codex/shell_snapshots/new-snap.sh"
printf '{"out":"%s%s"}\n' 'sk-or-v1-' 'ancientfirstrun1234567890abcdef' >"$ANCIENT_TRACE"
printf 'export %s=%s%s\n' 'DOPPLER_TOKEN' 'dp.st.' 'prd.AncientSnapSecret1234567890ab' >"$ANCIENT_SNAP"
printf '{"out":"%s%s"}\n' 'sk-or-v1-' 'recentcoldstart1234567890abcdef' >"$RECENT_COLD_TRACE"
printf 'export %s=%s%s\n' 'DOPPLER_TOKEN' 'dp.st.' 'prd.RecentColdSnapSec1234567890ab' >"$RECENT_COLD_SNAP"
touch -t 202001010000 "$ANCIENT_TRACE" "$ANCIENT_SNAP"
When run bash -e -c "
  HOME='$TEMP_HOME' bash '$SCRUB_SCRIPT' --since-stamp '$STAMP'
  test -f '$STAMP'
  grep -q 'ancientfirstrun1234567890abcdef' '$ANCIENT_TRACE'
  grep -q 'AncientSnapSecret1234567890ab' '$ANCIENT_SNAP'
  grep -q '\[REDACTED:openrouter-key\]' '$RECENT_COLD_TRACE'
  grep -q '\[REDACTED:doppler-token\]' '$RECENT_COLD_SNAP'
  printf '{\"out\":\"%s%s\"}\n' 'sk-or-v1-' 'backdatedskipme1234567890abcdef' >'$OLD_SKIP_TRACE'
  touch -t 202001020000 '$OLD_SKIP_TRACE'
  printf '{\"out\":\"%s%s\"}\n' 'sk-or-v1-' 'newincremental1234567890abcdefg' >'$NEW_TRACE'
  printf 'export %s=%s%s\n' 'DOPPLER_TOKEN' 'dp.st.' 'prd.NewIncrSnapSecret1234567890ab' >'$NEW_SNAP'
  HOME='$TEMP_HOME' bash '$SCRUB_SCRIPT' --since-stamp '$STAMP'
"
The status should be success
The output should equal ''
The file "$STAMP" should be exist
The contents of file "$ANCIENT_TRACE" should include 'ancientfirstrun1234567890abcdef'
The contents of file "$ANCIENT_SNAP" should include 'AncientSnapSecret1234567890ab'
The contents of file "$RECENT_COLD_TRACE" should include '[REDACTED:openrouter-key]'
The contents of file "$RECENT_COLD_TRACE" should not include 'recentcoldstart1234567890abcdef'
The contents of file "$RECENT_COLD_SNAP" should include '[REDACTED:doppler-token]'
The contents of file "$RECENT_COLD_SNAP" should not include 'RecentColdSnapSec1234567890ab'
The contents of file "$OLD_SKIP_TRACE" should include 'backdatedskipme1234567890abcdef'
The contents of file "$NEW_TRACE" should include '[REDACTED:openrouter-key]'
The contents of file "$NEW_TRACE" should not include 'newincremental1234567890abcdefg'
The contents of file "$NEW_SNAP" should include '[REDACTED:doppler-token]'
The contents of file "$NEW_SNAP" should not include 'NewIncrSnapSecret1234567890ab'
End

It 'does not run a directory-wide rg pass over ancient files during cold-start --since-stamp'
MOCK_BIN="$TEMP_HOME/mock-bin"
RG_LOG="$TEMP_HOME/rg.log"
REAL_RG="$(command -v rg)"
mkdir -p "$MOCK_BIN" "$TEMP_HOME/.pi/agent/sessions/proj"
STAMP="$TEMP_HOME/state/trace-secret-scrub/last-sweep.stamp"
ANCIENT_TRACE="$TEMP_HOME/.pi/agent/sessions/proj/2020-01-01_ancient.jsonl"
RECENT_TRACE="$TEMP_HOME/.pi/agent/sessions/proj/recent.jsonl"
printf '{"out":"%s%s"}\n' 'sk-or-v1-' 'ancientneverread1234567890abcde' >"$ANCIENT_TRACE"
printf '{"out":"%s%s"}\n' 'sk-or-v1-' 'recentonlyread1234567890abcdefg' >"$RECENT_TRACE"
touch -t 202001010000 "$ANCIENT_TRACE"
cat >"$MOCK_BIN/rg" <<EOF
#!/usr/bin/env bash
printf '%s\n' "\$*" >>"$RG_LOG"
exec "$REAL_RG" "\$@"
EOF
chmod +x "$MOCK_BIN/rg"
When run env HOME="$TEMP_HOME" PATH="$MOCK_BIN:$PATH" bash "$SCRUB_SCRIPT" --since-stamp "$STAMP"
The status should be success
The file "$STAMP" should be exist
The contents of file "$RG_LOG" should include "$RECENT_TRACE"
The contents of file "$RG_LOG" should not include "$ANCIENT_TRACE"
The contents of file "$RG_LOG" should not include ' -l '
The contents of file "$RECENT_TRACE" should include '[REDACTED:openrouter-key]'
The contents of file "$ANCIENT_TRACE" should include 'ancientneverread1234567890abcde'
End

It 'respects TRACES_SCRUB_INITIAL_WINDOW_HOURS on cold-start --since-stamp while leaving explicit --all unbounded'
mkdir -p "$TEMP_HOME/.pi/agent/sessions/proj"
STAMP="$TEMP_HOME/state/trace-secret-scrub/last-sweep.stamp"
OUTSIDE_WINDOW="$TEMP_HOME/.pi/agent/sessions/proj/four-hours-ago.jsonl"
INSIDE_WINDOW="$TEMP_HOME/.pi/agent/sessions/proj/one-hour-ago.jsonl"
printf '{"out":"%s%s"}\n' 'sk-or-v1-' 'outsidewindow1234567890abcdefgh' >"$OUTSIDE_WINDOW"
printf '{"out":"%s%s"}\n' 'sk-or-v1-' 'insidewindow1234567890abcdefghi' >"$INSIDE_WINDOW"
perl -e '
  my ($out, $in) = @ARGV;
  my $now = time();
  utime($now - 14400, $now - 14400, $out) or exit 1;
  utime($now - 3600,  $now - 3600,  $in)  or exit 1;
' "$OUTSIDE_WINDOW" "$INSIDE_WINDOW"
When run bash -e -c "
  HOME='$TEMP_HOME' TRACES_SCRUB_INITIAL_WINDOW_HOURS=2 bash '$SCRUB_SCRIPT' --since-stamp '$STAMP'
  test -f '$STAMP'
  grep -q 'outsidewindow1234567890abcdefgh' '$OUTSIDE_WINDOW'
  grep -q '\[REDACTED:openrouter-key\]' '$INSIDE_WINDOW'
  HOME='$TEMP_HOME' bash '$SCRUB_SCRIPT' --all
"
The status should be success
The output should equal ''
The file "$STAMP" should be exist
The contents of file "$INSIDE_WINDOW" should include '[REDACTED:openrouter-key]'
The contents of file "$INSIDE_WINDOW" should not include 'insidewindow1234567890abcdefghi'
The contents of file "$OUTSIDE_WINDOW" should include '[REDACTED:openrouter-key]'
The contents of file "$OUTSIDE_WINDOW" should not include 'outsidewindow1234567890abcdefgh'
End

It 'rejects invalid TRACES_SCRUB_INITIAL_WINDOW_HOURS values'
When run env HOME="$TEMP_HOME" TRACES_SCRUB_INITIAL_WINDOW_HOURS=0 bash "$SCRUB_SCRIPT" --since-stamp "$TEMP_HOME/stamp"
The status should be failure
The stderr should include 'invalid TRACES_SCRUB_INITIAL_WINDOW_HOURS'
End

It 'catches up files modified after an old stamp beyond 45 minutes without rescanning pre-stamp files'
mkdir -p "$TEMP_HOME/.pi/agent/sessions/proj" "$TEMP_HOME/.codex/shell_snapshots"
STAMP="$TEMP_HOME/state/trace-secret-scrub/last-sweep.stamp"
mkdir -p "$(dirname "$STAMP")"
: >"$STAMP"
BEFORE_STAMP_TRACE="$TEMP_HOME/.pi/agent/sessions/proj/before-stamp.jsonl"
DOWNTIME_TRACE="$TEMP_HOME/.pi/agent/sessions/proj/downtime-2h.jsonl"
DOWNTIME_SNAP="$TEMP_HOME/.codex/shell_snapshots/downtime-2h.sh"
printf '{"out":"%s%s"}\n' 'sk-or-v1-' 'prestampignored1234567890abcdef' >"$BEFORE_STAMP_TRACE"
printf '{"out":"%s%s"}\n' 'sk-or-v1-' 'downtimecatchup1234567890abcdef' >"$DOWNTIME_TRACE"
printf 'export %s=%s%s\n' 'DOPPLER_TOKEN' 'dp.st.' 'prd.DowntimeSnapSecret1234567890a' >"$DOWNTIME_SNAP"
perl -e '
  my ($before, $stamp, $down_t, $down_s) = @ARGV;
  my $now = time();
  utime($now - 14400, $now - 14400, $before) or exit 1;
  utime($now - 10800, $now - 10800, $stamp) or exit 1;
  utime($now - 7200,  $now - 7200,  $down_t) or exit 1;
  utime($now - 7200,  $now - 7200,  $down_s) or exit 1;
' "$BEFORE_STAMP_TRACE" "$STAMP" "$DOWNTIME_TRACE" "$DOWNTIME_SNAP"
OLD_STAMP_MTIME="$(stat -c '%Y' "$STAMP" 2>/dev/null || stat -f '%m' "$STAMP")"
When run env HOME="$TEMP_HOME" bash "$SCRUB_SCRIPT" --since-stamp "$STAMP"
The status should be success
The output should equal ''
The contents of file "$BEFORE_STAMP_TRACE" should include 'prestampignored1234567890abcdef'
The contents of file "$DOWNTIME_TRACE" should include '[REDACTED:openrouter-key]'
The contents of file "$DOWNTIME_TRACE" should not include 'downtimecatchup1234567890abcdef'
The contents of file "$DOWNTIME_SNAP" should include '[REDACTED:doppler-token]'
The contents of file "$DOWNTIME_SNAP" should not include 'DowntimeSnapSecret1234567890a'
The value "$(stat -c '%Y' "$STAMP" 2>/dev/null || stat -f '%m' "$STAMP")" should not equal "$OLD_STAMP_MTIME"
End

It 'does not commit --since-stamp when a sweep fails'
MOCK_BIN="$TEMP_HOME/mock-bin"
REAL_MKTEMP="$(command -v mktemp)"
mkdir -p "$MOCK_BIN" "$TEMP_HOME/.pi/agent/sessions/proj" "$TEMP_HOME/.codex/shell_snapshots"
STAMP="$TEMP_HOME/state/trace-secret-scrub/last-sweep.stamp"
TRACE="$TEMP_HOME/.pi/agent/sessions/proj/partial-ok.jsonl"
SNAP="$TEMP_HOME/.codex/shell_snapshots/partial-fail.sh"
printf '{"out":"%s%s"}\n' 'sk-or-v1-' 'partialoksecret1234567890abcdef' >"$TRACE"
printf 'export %s=%s%s\n' 'DOPPLER_TOKEN' 'dp.st.' 'prd.PartialFailSnap1234567890abcd' >"$SNAP"
cat >"$MOCK_BIN/mktemp" <<EOF
#!/usr/bin/env bash
case "\$1" in
*/shell_snapshots/*)
  exit 1
  ;;
esac
exec "$REAL_MKTEMP" "\$@"
EOF
chmod +x "$MOCK_BIN/mktemp"
When run env HOME="$TEMP_HOME" PATH="$MOCK_BIN:$PATH" bash "$SCRUB_SCRIPT" --since-stamp "$STAMP"
The status should be failure
The file "$STAMP" should not be exist
The contents of file "$TRACE" should include '[REDACTED:openrouter-key]'
End

It 'rejects combining --since-stamp with --recent-minutes'
When run env HOME="$TEMP_HOME" bash "$SCRUB_SCRIPT" --since-stamp "$TEMP_HOME/stamp" --recent-minutes 45
The status should be failure
The stderr should include 'cannot be combined'
End

It 'handles leading-zero TRACES_SCRUB_STAMP_OVERLAP_SECONDS in the no-Perl timestamp fallback'
NO_PERL_BIN="$TEMP_HOME/no-perl-bin"
mkdir -p "$NO_PERL_BIN"
for tool in bash basename chmod date dirname find grep mkdir mktemp mv rm touch; do
  tool_path="$(command -v "$tool")"
  ln -s "$tool_path" "$NO_PERL_BIN/$tool"
done
STAMP="$TEMP_HOME/state/trace-secret-scrub/last-sweep.stamp"
BEFORE_EPOCH="$(date +%s)"
When run env HOME="$TEMP_HOME" PATH="$NO_PERL_BIN" TRACES_SCRUB_STAMP_OVERLAP_SECONDS=08 bash "$SCRUB_SCRIPT" --since-stamp "$STAMP"
The status should be success
The output should equal ''
The file "$STAMP" should be exist
The value "$(
  after_epoch="$(date +%s)"
  stamp_mtime="$(stat -c '%Y' "$STAMP" 2>/dev/null || stat -f '%m' "$STAMP")"
  if [ "$stamp_mtime" -ge "$((BEFORE_EPOCH - 8))" ] && [ "$stamp_mtime" -le "$((after_epoch - 8))" ]; then
    printf 'ok'
  else
    printf 'bad:%s:%s:%s' "$BEFORE_EPOCH" "$stamp_mtime" "$after_epoch"
  fi
)" should equal 'ok'
End

It 'fails and does not advance --since-stamp when incremental find returns a traversal error'
MOCK_BIN="$TEMP_HOME/mock-bin"
REAL_FIND="$(command -v find)"
mkdir -p "$MOCK_BIN" "$TEMP_HOME/.pi/agent/sessions/proj" "$TEMP_HOME/.codex/shell_snapshots"
STAMP="$TEMP_HOME/state/trace-secret-scrub/last-sweep.stamp"
mkdir -p "$(dirname "$STAMP")"
: >"$STAMP"
touch -t 202001010000 "$STAMP"
OLD_STAMP_MTIME="$(stat -c '%Y' "$STAMP" 2>/dev/null || stat -f '%m' "$STAMP")"
TRACE="$TEMP_HOME/.pi/agent/sessions/proj/find-partial.jsonl"
SNAP="$TEMP_HOME/.codex/shell_snapshots/after-find-fail.sh"
printf '{"out":"%s%s"}\n' 'sk-or-v1-' 'findpartialok1234567890abcdefgh' >"$TRACE"
printf 'export %s=%s%s\n' 'DOPPLER_TOKEN' 'dp.st.' 'prd.AfterFindFailSnap1234567890ab' >"$SNAP"
cat >"$MOCK_BIN/find" <<EOF
#!/usr/bin/env bash
case "\$1" in
*/.pi/agent/sessions)
  "$REAL_FIND" "\$@"
  exit 1
  ;;
esac
exec "$REAL_FIND" "\$@"
EOF
chmod +x "$MOCK_BIN/find"
When run env HOME="$TEMP_HOME" PATH="$MOCK_BIN:$PATH" bash "$SCRUB_SCRIPT" --since-stamp "$STAMP"
The status should be failure
The stderr should include 'listing the files failed'
The contents of file "$TRACE" should include '[REDACTED:openrouter-key]'
The contents of file "$TRACE" should not include 'findpartialok1234567890abcdefgh'
The contents of file "$SNAP" should include '[REDACTED:doppler-token]'
The contents of file "$SNAP" should not include 'AfterFindFailSnap1234567890ab'
The value "$(stat -c '%Y' "$STAMP" 2>/dev/null || stat -f '%m' "$STAMP")" should equal "$OLD_STAMP_MTIME"
End

It 'fails and does not commit --since-stamp when rg exits with an error on a cold-start file'
MOCK_BIN="$TEMP_HOME/mock-bin"
mkdir -p "$MOCK_BIN" "$TEMP_HOME/.pi/agent/sessions/proj"
STAMP="$TEMP_HOME/state/trace-secret-scrub/last-sweep.stamp"
TRACE="$TEMP_HOME/.pi/agent/sessions/proj/recent-rg-error.jsonl"
printf '{"out":"clean content"}\n' >"$TRACE"
cat >"$MOCK_BIN/rg" <<'EOF'
#!/usr/bin/env bash
exit 2
EOF
chmod +x "$MOCK_BIN/rg"
When run env HOME="$TEMP_HOME" PATH="$MOCK_BIN:$PATH" bash "$SCRUB_SCRIPT" --since-stamp "$STAMP"
The status should be failure
The file "$STAMP" should not be exist
End

stamp_epoch() {
  stat -c '%Y' "$1" 2>/dev/null || stat -f '%m' "$1"
}

# Three traces, three, two and one hours old, each swept as its own batch.
setup_ordered_traces() {
  MOCK_BIN="$TEMP_HOME/mock-bin"
  REAL_RG="$(command -v rg)"
  SESSIONS="$TEMP_HOME/.pi/agent/sessions/proj"
  STAMP="$TEMP_HOME/state/trace-secret-scrub/last-sweep.stamp"
  mkdir -p "$MOCK_BIN" "$SESSIONS"
  for name in first second third; do
    printf '{"out":"%s%s"}\n' 'sk-or-v1-' "${name}ordered1234567890abcdefgh" >"$SESSIONS/$name.jsonl"
  done
  perl -e '
    my ($dir) = @ARGV;
    my $now = time();
    my %age = (first => 10800, second => 7200, third => 3600);
    utime($now - $age{$_}, $now - $age{$_}, "$dir/$_.jsonl") or exit 1 for keys %age;
  ' "$SESSIONS"
  FIRST_EPOCH="$(stamp_epoch "$SESSIONS/first.jsonl")"
}

It 'keeps the progress of finished batches when a later file fails, and still scrubs the rest'
setup_ordered_traces
cat >"$MOCK_BIN/rg" <<EOF
#!/usr/bin/env bash
case "\$*" in *second.jsonl*) exit 2 ;; esac
exec "$REAL_RG" "\$@"
EOF
chmod +x "$MOCK_BIN/rg"
When run env HOME="$TEMP_HOME" PATH="$MOCK_BIN:$PATH" TRACES_SCRUB_BATCH_BYTES=1 bash "$SCRUB_SCRIPT" --since-stamp "$STAMP"
The status should be failure
The value "$(stamp_epoch "$STAMP")" should equal "$((FIRST_EPOCH - 1))"
The contents of file "$SESSIONS/first.jsonl" should include '[REDACTED:openrouter-key]'
The contents of file "$SESSIONS/second.jsonl" should include 'secondordered1234567890abcdefgh'
The contents of file "$SESSIONS/third.jsonl" should include '[REDACTED:openrouter-key]'
End

It 'stops on SIGTERM with its progress saved and no temporary files left'
setup_ordered_traces
# Sleep only after the catch-up pass reaches second (priority already ran).
cat >"$MOCK_BIN/rg" <<EOF
#!/usr/bin/env bash
if [ -f "$TEMP_HOME/priority-done" ]; then
  case "\$*" in *second.jsonl*) : >"$TEMP_HOME/reached-second"; sleep 1 ;; esac
else
  case "\$*" in *first.jsonl*) : >"$TEMP_HOME/priority-done" ;; esac
fi
exec "$REAL_RG" "\$@"
EOF
chmod +x "$MOCK_BIN/rg"
terminate_mid_sweep() {
  HOME="$TEMP_HOME" PATH="$MOCK_BIN:$PATH" TRACES_SCRUB_BATCH_BYTES=1 bash "$SCRUB_SCRIPT" --since-stamp "$STAMP" &
  local pid=$! tries=0
  while [ ! -e "$TEMP_HOME/reached-second" ] && [ "$tries" -lt 100 ]; do
    sleep 0.1
    tries=$((tries + 1))
  done
  kill -TERM "$pid"
  wait "$pid"
}
When call terminate_mid_sweep
The status should equal 143
The value "$(stamp_epoch "$STAMP")" should equal "$((FIRST_EPOCH - 1))"
The value "$(ls -A "$(dirname "$STAMP")")" should equal 'last-sweep.stamp'
End

It 'stops at the time budget and scrubs the rest on later sweeps'
setup_ordered_traces
# Slow only the catch-up/backfill path after priority marks itself done.
cat >"$MOCK_BIN/rg" <<EOF
#!/usr/bin/env bash
if [ -f "$TEMP_HOME/priority-done" ]; then
  sleep 1.1
else
  case "\$*" in *first.jsonl*) : >"$TEMP_HOME/priority-done" ;; esac
fi
exec "$REAL_RG" "\$@"
EOF
chmod +x "$MOCK_BIN/rg"
sweep() {
  rm -f "$TEMP_HOME/priority-done"
  env HOME="$TEMP_HOME" PATH="$MOCK_BIN:$PATH" TRACES_SCRUB_BATCH_BYTES=1 TRACES_SCRUB_TIME_BUDGET_SECONDS=1 bash "$SCRUB_SCRIPT" --since-stamp "$STAMP" || return
  grep -l 'REDACTED' "$SESSIONS"/*.jsonl | xargs -n 1 basename | sort
}
sweep_until_done() {
  sweep || return
  sweep || return
  sweep || return
  sweep
}
When call sweep_until_done
The status should be success
The output should include 'scrub-trace-secrets: time budget of 1s reached'
The output should include 'first.jsonl'
The output should include 'second.jsonl'
The output should include 'third.jsonl'
The contents of file "$SESSIONS/first.jsonl" should include '[REDACTED:openrouter-key]'
The contents of file "$SESSIONS/second.jsonl" should include '[REDACTED:openrouter-key]'
The contents of file "$SESSIONS/third.jsonl" should include '[REDACTED:openrouter-key]'
The value "$(($(stamp_epoch "$STAMP") >= FIRST_EPOCH + 7199))" should equal 1
End

It 'stops at the time budget when listing the files fails'
setup_ordered_traces
REAL_FIND="$(command -v find)"
mkdir -p "$(dirname "$STAMP")"
: >"$STAMP"
touch -t 202001010000 "$STAMP"
STAMP_BEFORE="$(stamp_epoch "$STAMP")"
cat >"$MOCK_BIN/find" <<EOF
#!/usr/bin/env bash
"$REAL_FIND" "\$@"
case "\$1" in */.pi/agent/sessions) exit 143 ;; esac
EOF
cat >"$MOCK_BIN/rg" <<EOF
#!/usr/bin/env bash
sleep 0.5
exec "$REAL_RG" "\$@"
EOF
chmod +x "$MOCK_BIN/find" "$MOCK_BIN/rg"
When run env HOME="$TEMP_HOME" PATH="$MOCK_BIN:$PATH" TRACES_SCRUB_BATCH_BYTES=1 TRACES_SCRUB_TIME_BUDGET_SECONDS=1 bash "$SCRUB_SCRIPT" --since-stamp "$STAMP"
The status should be failure
The stderr should include 'listing the files failed'
The output should include 'time budget of 1s reached, 2 files left'
The value "$(stamp_epoch "$STAMP")" should equal "$STAMP_BEFORE"
End

It 'does not spend the time budget on listing the files'
setup_ordered_traces
REAL_FIND="$(command -v find)"
cat >"$MOCK_BIN/find" <<EOF
#!/usr/bin/env bash
case "\$1" in */.pi/agent/sessions) sleep 6 ;; esac
exec "$REAL_FIND" "\$@"
EOF
chmod +x "$MOCK_BIN/find"
When run env HOME="$TEMP_HOME" PATH="$MOCK_BIN:$PATH" TRACES_SCRUB_BATCH_BYTES=1 TRACES_SCRUB_TIME_BUDGET_SECONDS=5 bash "$SCRUB_SCRIPT" --since-stamp "$STAMP"
The status should be success
The output should equal ''
The value "$(($(stamp_epoch "$STAMP") >= FIRST_EPOCH + 7199))" should equal 1
End

It 'scans a file again when it changes after a sweep'
setup_ordered_traces
change_between_sweeps() {
  env HOME="$TEMP_HOME" bash "$SCRUB_SCRIPT" --since-stamp "$STAMP" || return
  printf '{"out":"%s%s"}\n' 'sk-or-v1-' 'addedlater1234567890abcdefgh' >>"$SESSIONS/first.jsonl"
  env HOME="$TEMP_HOME" bash "$SCRUB_SCRIPT" --since-stamp "$STAMP"
}
When call change_between_sweeps
The status should be success
The contents of file "$SESSIONS/first.jsonl" should not include 'addedlater1234567890abcdefgh'
The value "$(grep -c 'REDACTED:openrouter-key' "$SESSIONS/first.jsonl")" should equal 2
End

It 'leaves an already scrubbed file untouched'
TRACE="$TEMP_HOME/scrubbed.jsonl"
VALUE='abcdefgh1234567890ijklmnop'
{
  printf '{"a":"//registry.example/:_%s=%s"}\n' authToken "$VALUE"
  printf '{"a":"https://x.example/?token=%s"}\n' "$VALUE"
  printf '{"a":"Cookie: %s"}\n' "$VALUE"
  printf '{"a":"x-access-token:%s@example.com"}\n' "$VALUE"
  printf '{"a":"postgres://user:%s@db.example/x"}\n' "$VALUE"
} >"$TRACE"
scrub_twice() {
  bash "$SCRUB_SCRIPT" "$TRACE" || return
  touch -t 202001010000 "$TRACE"
  SCRUBBED_EPOCH="$(stamp_epoch "$TRACE")"
  bash "$SCRUB_SCRIPT" "$TRACE"
}
When call scrub_twice
The status should be success
The contents of file "$TRACE" should not include "$VALUE"
The value "$(grep -c 'REDACTED' "$TRACE")" should equal 5
The value "$(stamp_epoch "$TRACE")" should equal "$SCRUBBED_EPOCH"
End

It 'scrubs every npm registry token in a line'
TRACE="$TEMP_HOME/npmrc.jsonl"
{
  printf '{"a":"//one.example/:_%s=%s","b":"//two.example/x/:_%s=%s"}\n' authToken firsttoken1234567890 authToken secondtoken1234567890
  printf '{"a":"//one.example/:_%s=%s","b":"//two.example/x/:_%s=%s"}\n' auth thirdtoken1234567890 authToken fourthtoken1234567890
} >"$TRACE"
When run bash "$SCRUB_SCRIPT" "$TRACE"
The status should be success
The contents of file "$TRACE" should not include 'token1234567890'
The contents of file "$TRACE" should include '//two.example/x/:_authToken=[REDACTED:npmrc-token]'
End

It 'scrubs a trace with a long base64 run in linear time'
TRACE="$TEMP_HOME/base64.jsonl"
perl -e '
  srand 1;
  my @c = ("A".."Z", "a".."z", 0..9, "+", "/");
  print "{\"key\":\"", join("", map { $c[rand 64] } 1 .. 8_000_000), "\"}\n";
' >"$TRACE"
printf '{"out":"%s%s"}\n' 'sk-or-v1-' 'afterbase641234567890abcdefgh' >>"$TRACE"
When run bash -c 'ulimit -t 5; exec bash "$1" "$2"' _ "$SCRUB_SCRIPT" "$TRACE"
The status should be success
The value "$(tail -n 1 "$TRACE")" should equal '{"out":"[REDACTED:openrouter-key]"}'
End

It 'does not print the scrub program when a signal ends perl'
MOCK_BIN="$TEMP_HOME/mock-bin"
mkdir -p "$MOCK_BIN"
TRACE="$TEMP_HOME/killed.jsonl"
printf '{"out":"%s%s"}\n' 'sk-or-v1-' 'killedperl1234567890abcdefgh' >"$TRACE"
printf '#!/usr/bin/env bash\nkill -TERM $$\n' >"$MOCK_BIN/perl"
chmod +x "$MOCK_BIN/perl"
When run env PATH="$MOCK_BIN:$PATH" bash "$SCRUB_SCRIPT" "$TRACE"
The status should be failure
The stderr should not include 'REDACTED'
The contents of file "$TRACE" should include 'killedperl1234567890abcdefgh'
End

It 'commits the stamp when a listed file is deleted before it is scanned'
setup_ordered_traces
cat >"$MOCK_BIN/rg" <<EOF
#!/usr/bin/env bash
rm -f "$SESSIONS/second.jsonl"
exec "$REAL_RG" "\$@"
EOF
chmod +x "$MOCK_BIN/rg"
When run env HOME="$TEMP_HOME" PATH="$MOCK_BIN:$PATH" bash "$SCRUB_SCRIPT" --since-stamp "$STAMP"
The status should be success
The value "$(($(stamp_epoch "$STAMP") > FIRST_EPOCH + 3600))" should equal 1
The contents of file "$SESSIONS/first.jsonl" should include '[REDACTED:openrouter-key]'
The contents of file "$SESSIONS/third.jsonl" should include '[REDACTED:openrouter-key]'
End

It 'fails explicit --all when rg exits with an error'
MOCK_BIN="$TEMP_HOME/mock-bin"
mkdir -p "$MOCK_BIN" "$TEMP_HOME/.pi/agent/sessions/proj"
cat >"$MOCK_BIN/rg" <<'EOF'
#!/usr/bin/env bash
exit 2
EOF
chmod +x "$MOCK_BIN/rg"
When run env HOME="$TEMP_HOME" PATH="$MOCK_BIN:$PATH" bash "$SCRUB_SCRIPT" --all
The status should be failure
End

It 'keeps the rest of the file after a private key header with no END line'
TARGET="$TEMP_HOME/.pi/agent/sessions/proj/2026-12-23_pemcut.jsonl"
HEADER="$(printf '%s %s%s' '-----BEGIN RSA PRIVATE' 'KEY' '-----')"
printf '%s\n' "{\"a\":\"$HEADER" 'MIIEowIBAAKCAQEAfakefakefakefake' 'fakefakefakefake"}' '{"b":"keep me"}' >"$TARGET"
When run env HOME="$TEMP_HOME" bash "$SCRUB_SCRIPT" --pi-session pemcut
The status should be success
The output should equal ''
The contents of file "$TARGET" should include '{"a":"[REDACTED:pem-private-key]"}'
The contents of file "$TARGET" should include '{"b":"keep me"}'
The contents of file "$TARGET" should not include 'MIIEowIBAAKCAQEA'
End

It 'keeps lines that a still-open writer appends after the scrub'
TARGET="$TEMP_HOME/.pi/agent/sessions/proj/2026-12-23_live1.jsonl"
live_append() {
  exec 7>>"$TARGET"
  printf '{"out":"sk-or-v1-secretkey1234567890abcdef"}\n' >&7
  env HOME="$TEMP_HOME" bash "$SCRUB_SCRIPT" --pi-session live1 || return 1
  printf '{"later":"kept"}\n' >&7
  exec 7>&-
}
When call live_append
The status should be success
The contents of file "$TARGET" should include '[REDACTED:openrouter-key]'
The contents of file "$TARGET" should include '{"later":"kept"}'
The contents of file "$TARGET" should not include 'sk-or-v1-secretkey1234567890abcdef'
End

It 'hands files whose only secret sits under a camelCase JSON field to the scrubber'
TARGET="$TEMP_HOME/.pi/agent/sessions/proj/2026-12-24_camel.jsonl"
{
  printf '{"apiKey":"%s"}\n' 'abcdefghijklmnopqrstuvwx'
  printf '{"accessToken":"%s"}\n' 'abcdefghijklmnopqrstuvwx'
  printf '{"privateKey":"%s"}\n' 'abcdefghijklmnopqrstuvwx'
} >"$TARGET"
When run env HOME="$TEMP_HOME" bash "$SCRUB_SCRIPT" --pi-session camel
The status should be success
The output should equal ''
The contents of file "$TARGET" should include '{"apiKey":"[REDACTED:json-secret]"}'
The contents of file "$TARGET" should include '{"accessToken":"[REDACTED:json-secret]"}'
The contents of file "$TARGET" should not include 'abcdefghijklmnopqrstuvwx'
End

It 'leaves a file a sweep finds still in use and scrubs it once it goes quiet'
STAMP="$TEMP_HOME/state/trace-secret-scrub/last-sweep.stamp"
TRACE="$TEMP_HOME/.pi/agent/sessions/proj/busy.jsonl"
printf '{"out":"%s%s"}\n' 'sk-or-v1-' 'busysessionsecret1234567890abc' >"$TRACE"
perl -e 'my $t = time() - 90; utime($t, $t, $ARGV[0]) or exit 1' "$TRACE"
busy_then_quiet() {
  env HOME="$TEMP_HOME" TRACES_SCRUB_BUSY_SECONDS=120 bash "$SCRUB_SCRIPT" --since-stamp "$STAMP" || return 1
  grep -q 'busysessionsecret1234567890abc' "$TRACE" || return 2
  # The file has since gone quiet; the stamp must not have passed it.
  env HOME="$TEMP_HOME" TRACES_SCRUB_BUSY_SECONDS=0 bash "$SCRUB_SCRIPT" --since-stamp "$STAMP" || return 3
}
When call busy_then_quiet
The status should be success
The output should include 'deferred'
The contents of file "$TRACE" should include '[REDACTED:openrouter-key]'
The contents of file "$TRACE" should not include 'busysessionsecret1234567890abc'
End

It 'backfills files behind the stamp after recent ones when the redaction rules change'
STAMP="$TEMP_HOME/state/trace-secret-scrub/last-sweep.stamp"
mkdir -p "$(dirname "$STAMP")"
: >"$STAMP"
OLD="$TEMP_HOME/.pi/agent/sessions/proj/old-format.jsonl"
NEW="$TEMP_HOME/.pi/agent/sessions/proj/new-format.jsonl"
printf '{"refresh_token":"%s"}\n' 'abcdefghijklmnopqrstuvwx' >"$OLD"
printf '{"out":"%s%s"}\n' 'sk-or-v1-' 'recentsecret1234567890abcdef' >"$NEW"
perl -e 'my $now = time(); utime($now - 7200, $now - 7200, $ARGV[0]) or exit 1; utime($now - 3600, $now - 3600, $ARGV[1]) or exit 1; utime($now - 10, $now - 10, $ARGV[2]) or exit 1' "$OLD" "$STAMP" "$NEW"
STAMP_BEFORE="$(perl -e 'print((stat($ARGV[0]))[9])' "$STAMP")"
rescan_twice() {
  env HOME="$TEMP_HOME" TRACES_SCRUB_RESCAN_ON_RULES_CHANGE=1 bash "$SCRUB_SCRIPT" --since-stamp "$STAMP" || return 1
  env HOME="$TEMP_HOME" TRACES_SCRUB_RESCAN_ON_RULES_CHANGE=1 bash "$SCRUB_SCRIPT" --since-stamp "$STAMP" || return 2
}
When call rescan_twice
The status should be success
The output should equal 'scrub-trace-secrets: redaction rules changed, backfilling history after recent files'
The contents of file "$OLD" should include '{"refresh_token":"[REDACTED:json-secret]"}'
The contents of file "$NEW" should include '[REDACTED:openrouter-key]'
The value "$(($(perl -e 'print((stat($ARGV[0]))[9])' "$STAMP") > STAMP_BEFORE))" should equal 1
The value "$([ -e "$(dirname "$STAMP")/.last-sweep.stamp.backfill" ] && echo 1 || echo 0)" should equal 0
End

It 'scrubs a new secret before a large historical backfill under a tiny time budget'
STAMP="$TEMP_HOME/state/trace-secret-scrub/last-sweep.stamp"
mkdir -p "$(dirname "$STAMP")" "$TEMP_HOME/.pi/agent/sessions/proj"
: >"$STAMP"
BACKLOG_DIR="$TEMP_HOME/.pi/agent/sessions/proj"
NEW="$BACKLOG_DIR/zz-new.jsonl"
printf '{"out":"%s%s"}\n' 'sk-or-v1-' 'budgetnewsecret1234567890ab' >"$NEW"
perl -e 'my $now = time(); utime($now - 3600, $now - 3600, $ARGV[0]) or exit 1' "$STAMP"
# Many old secret files; each scrub sleeps via a wrapper? Instead make them large
# enough that oldest-first would burn the budget. Use TRACES_SCRUB_BATCH_BYTES=1
# and a mock rg that is slow on old files only — simpler: plant old files and a
# 1s budget with a perl sleep injected by making scrub process priority new first.
i=0
while [ "$i" -lt 20 ]; do
  printf '{"refresh_token":"%s%02d"}\n' 'abcdefghijklmnopqrstuv' "$i" >"$BACKLOG_DIR/old-$i.jsonl"
  perl -e 'my $t = time() - 8000 + $ARGV[0]; utime($t, $t, $ARGV[1]) or exit 1' "$i" "$BACKLOG_DIR/old-$i.jsonl"
  i=$((i + 1))
done
perl -e 'my $t = time() - 5; utime($t, $t, $ARGV[0]) or exit 1' "$NEW"
printf 'stale\n' >"$(dirname "$STAMP")/.last-sweep.stamp.rules"
recent_wins() {
  env HOME="$TEMP_HOME" TRACES_SCRUB_RESCAN_ON_RULES_CHANGE=1 TRACES_SCRUB_TIME_BUDGET_SECONDS=1 TRACES_SCRUB_BATCH_BYTES=1 bash "$SCRUB_SCRIPT" --since-stamp "$STAMP"
}
When call recent_wins
The status should be success
The output should include 'backfilling history after recent files'
The contents of file "$NEW" should include '[REDACTED:openrouter-key]'
The contents of file "$NEW" should not include 'budgetnewsecret1234567890ab'
End

# History behind the stamp, waiting for a rescan under changed rules. Each trace
# is its own batch. The mock find refuses to list history again once
# $TEMP_HOME/no-relist exists, and hangs while $TEMP_HOME/hang exists.
setup_history_traces() {
  setup_ordered_traces
  STATE="$(dirname "$STAMP")"
  CURSOR="$STATE/.last-sweep.stamp.backfill"
  HISTORY="$STATE/.last-sweep.stamp.history"
  REAL_FIND="$(command -v find)"
  mkdir -p "$STATE"
  : >"$STAMP"
  perl -e 'my $t = time() - 1800; utime($t, $t, $ARGV[0]) or exit 1' "$STAMP"
  printf 'stale\n' >"$STATE/.last-sweep.stamp.rules"
  cat >"$MOCK_BIN/find" <<EOF
#!/usr/bin/env bash
case "\$1" in
"$TEMP_HOME/.pi/"*)
  if [ -e "$TEMP_HOME/hang" ]; then
    : >"$TEMP_HOME/reached"
    sleep 1
  fi
  if [ -e "$TEMP_HOME/no-relist" ]; then
    case "\$*" in *"-newer $CURSOR "*) exit 1 ;; esac
  fi
  ;;
esac
exec "$REAL_FIND" "\$@"
EOF
  cat >"$MOCK_BIN/rg" <<EOF
#!/usr/bin/env bash
[ ! -e "$TEMP_HOME/slow" ] || sleep 1.1
exec "$REAL_RG" "\$@"
EOF
  chmod +x "$MOCK_BIN/find" "$MOCK_BIN/rg"
}

history_sweep() {
  env HOME="$TEMP_HOME" PATH="$MOCK_BIN:$PATH" TRACES_SCRUB_RESCAN_ON_RULES_CHANGE=1 \
    TRACES_SCRUB_BATCH_BYTES=1 "$@" bash "$SCRUB_SCRIPT" --since-stamp "$STAMP"
}

# Scrubs the first history trace, then runs out of time.
history_sweep_first() {
  : >"$TEMP_HOME/slow"
  history_sweep TRACES_SCRUB_TIME_BUDGET_SECONDS=1 || return
  rm -f "$TEMP_HOME/slow"
  ! grep -q REDACTED "$SESSIONS/third.jsonl"
}

# Ends a sweep with SIGTERM once a mock has created $TEMP_HOME/reached.
history_sweep_killed() {
  local pid tries=0 kill_rc=0
  rm -f "$TEMP_HOME/reached"
  HOME="$TEMP_HOME" PATH="$MOCK_BIN:$PATH" TRACES_SCRUB_RESCAN_ON_RULES_CHANGE=1 \
    TRACES_SCRUB_BATCH_BYTES=1 bash "$SCRUB_SCRIPT" --since-stamp "$STAMP" &
  pid=$!
  while [ ! -e "$TEMP_HOME/reached" ] && [ "$tries" -lt 100 ]; do
    sleep 0.1
    tries=$((tries + 1))
  done
  kill -TERM "$pid"
  wait "$pid" || kill_rc=$?
  [ "$kill_rc" -eq 143 ]
}

raw_traces() {
  grep -L REDACTED "$SESSIONS"/*.jsonl | wc -l | tr -d ' '
}

It 'resumes the saved history listing after a sweep is killed while scanning'
setup_history_traces
cat >"$MOCK_BIN/rg" <<EOF
#!/usr/bin/env bash
case "\$*" in *second.jsonl*) [ -e "$TEMP_HOME/no-relist" ] || { : >"$TEMP_HOME/reached"; sleep 1; } ;; esac
exec "$REAL_RG" "\$@"
EOF
killed_scanning() {
  history_sweep_killed || return 1
  [ "$(stamp_epoch "$CURSOR")" -eq "$((FIRST_EPOCH - 1))" ] || return 2
  : >"$TEMP_HOME/no-relist"
  history_sweep
}
When call killed_scanning
The status should be success
The output should include 'redaction rules changed'
The value "$(raw_traces)" should equal 0
The file "$CURSOR" should not be exist
The file "$HISTORY" should not be exist
End

It 'resumes the saved history listing after a sweep is killed while listing'
setup_history_traces
killed_listing() {
  history_sweep_first || return 1
  local cursor_before stamp_before
  cursor_before="$(stamp_epoch "$CURSOR")"
  stamp_before="$(stamp_epoch "$STAMP")"
  : >"$TEMP_HOME/no-relist"
  : >"$TEMP_HOME/hang"
  history_sweep_killed || return 2
  rm -f "$TEMP_HOME/hang"
  [ "$(stamp_epoch "$CURSOR")" -eq "$cursor_before" ] || return 3
  [ "$(stamp_epoch "$STAMP")" -eq "$stamp_before" ] || return 4
  history_sweep
}
When call killed_listing
The status should be success
The output should include 'files left for the next sweep'
The value "$(raw_traces)" should equal 0
The file "$CURSOR" should not be exist
End

It 'saves no history listing when the sweep that builds it is killed'
setup_history_traces
killed_first_listing() {
  : >"$TEMP_HOME/hang"
  history_sweep_killed || return 1
  rm -f "$TEMP_HOME/hang"
  [ ! -e "$HISTORY" ] || return 2
  [ "$(stamp_epoch "$CURSOR")" -eq 0 ] || return 3
  history_sweep_first || return 4
  [ -s "$HISTORY" ] || return 5
  history_sweep
}
When call killed_first_listing
The status should be success
The output should include 'files left for the next sweep'
The value "$(raw_traces)" should equal 0
End

It 'keeps the saved history listing to the owner and to paths only'
setup_history_traces
When call history_sweep_first
The status should be success
The output should include 'files left for the next sweep'
The value "$(stat -c '%a' "$HISTORY" 2>/dev/null || stat -f '%Lp' "$HISTORY")" should equal 600
The value "$(tr '\0' '\n' <"$HISTORY" | grep -c "^[0-9]* $SESSIONS/[a-z]*\.jsonl\$")" should equal 3
The value "$(tr '\0' '\n' <"$HISTORY" | wc -l | tr -d ' ')" should equal 4
End

It 'scrubs history files that change or arrive after the listing was saved'
setup_history_traces
changed_after_listing() {
  history_sweep_first || return 1
  : >"$TEMP_HOME/no-relist"
  # One gains a secret and a new mtime. Two more arrive with old mtimes: one
  # replaces a listed trace, one was never listed.
  printf '{"out":"%s%s"}\n' 'sk-or-v1-' 'changedlater1234567890abcdef' >>"$SESSIONS/third.jsonl"
  printf '{"out":"%s%s"}\n' 'sk-or-v1-' 'restoredlater1234567890abcde' >"$SESSIONS/restored.jsonl"
  printf '{"out":"%s%s"}\n' 'sk-or-v1-' 'replacedlater1234567890abcde' >"$TEMP_HOME/replacement"
  perl -e 'my $t = shift; utime($t, $t, $_) or exit 1 for @ARGV' "$((FIRST_EPOCH + 5000))" "$SESSIONS/restored.jsonl" "$TEMP_HOME/replacement"
  mv "$TEMP_HOME/replacement" "$SESSIONS/second.jsonl"
  history_sweep
}
When call changed_after_listing
The status should be success
The output should include 'files left for the next sweep'
The value "$(raw_traces)" should equal 0
The value "$(cat "$SESSIONS"/*.jsonl)" should not include 'later1234567890abcde'
The file "$CURSOR" should not be exist
End

It 'finishes history when a listed file was deleted after the listing was saved'
setup_history_traces
deleted_after_listing() {
  history_sweep_first || return 1
  : >"$TEMP_HOME/no-relist"
  rm -f "$SESSIONS/second.jsonl"
  history_sweep
}
When call deleted_after_listing
The status should be success
The output should include 'files left for the next sweep'
The value "$(raw_traces)" should equal 0
The file "$CURSOR" should not be exist
End

Describe 'with an unusable saved history listing'
Parameters
'half-written' 'my $b = <$in>; $b = substr($b, 0, length($b) / 2)'
'missing an entry' 'my $b = <$in>; $b =~ s/\0[^\0]*third\.jsonl//'
'altered' 'my $b = <$in>; $b =~ s/third/thirt/'
'empty' 'my $b = ""'
End

It "lists history again when the listing is $1"
setup_history_traces
damaged_listing() {
  history_sweep_first || return 1
  perl -0777 -e 'my ($path) = @ARGV; open my $in, "<:raw", $path or exit 1; '"$1"'; open my $out, ">:raw", $path or exit 1; print $out $b; close $out or exit 1' "$HISTORY" || return 2
  history_sweep
}
When call damaged_listing "$2"
The status should be success
The output should include 'files left for the next sweep'
The stderr should include 'saved history listing is unusable'
The value "$(raw_traces)" should equal 0
The file "$CURSOR" should not be exist
End
End

It 'drops the saved history listing when the redaction rules change again'
setup_history_traces
rules_change_again() {
  history_sweep_first || return 1
  history_sweep_first || return 2
  [ -s "$HISTORY" ] || return 3
  [ "$(stamp_epoch "$CURSOR")" -ge "$FIRST_EPOCH" ] || return 4
  # Stands in for a secret only the newest rules cover, behind the cursor.
  printf '{"out":"%s%s"}\n' 'sk-or-v1-' 'newrulesecret1234567890abcde' >"$SESSIONS/first.jsonl"
  perl -e 'utime($ARGV[0], $ARGV[0], $ARGV[1]) or exit 1' "$FIRST_EPOCH" "$SESSIONS/first.jsonl"
  printf 'stale\n' >"$STATE/.last-sweep.stamp.rules"
  history_sweep
}
When call rules_change_again
The status should be success
The output should include 'redaction rules changed'
The value "$(raw_traces)" should equal 0
The contents of file "$SESSIONS/first.jsonl" should not include 'newrulesecret1234567890abcde'
The file "$CURSOR" should not be exist
End

It 'gives history its own time after recent files use up the budget'
setup_history_traces
starved_history() {
  local i t
  for i in 1 2 3 4 5 6; do
    printf '{"out":"%s%s"}\n' 'sk-or-v1-' "recent${i}secret1234567890abcdef" >"$SESSIONS/recent-$i.jsonl"
    t="$(($(date +%s) - 1000 + i * 100))"
    perl -e 'utime($ARGV[0], $ARGV[0], $ARGV[1]) or exit 1' "$t" "$SESSIONS/recent-$i.jsonl"
  done
  : >"$TEMP_HOME/slow"
  STAMP_BEFORE="$(stamp_epoch "$STAMP")"
  history_sweep PRIORITY_MAX_FILES=1 TRACES_SCRUB_TIME_BUDGET_SECONDS=2
}
When call starved_history
The status should be success
The output should include 'files left for the next sweep, 2 of them history'
The value "$(($(stamp_epoch "$STAMP") > STAMP_BEFORE))" should equal 1
The value "$(stamp_epoch "$CURSOR")" should equal "$((FIRST_EPOCH - 1))"
The contents of file "$SESSIONS/first.jsonl" should include '[REDACTED:openrouter-key]'
End

It 'keeps scanning history when a recent file cannot be scanned'
setup_history_traces
printf '{"out":"recent"}\n' >"$SESSIONS/broken.jsonl"
perl -e 'my $t = time() - 600; utime($t, $t, $ARGV[0]) or exit 1' "$SESSIONS/broken.jsonl"
STAMP_BEFORE="$(stamp_epoch "$STAMP")"
cat >"$MOCK_BIN/rg" <<EOF
#!/usr/bin/env bash
case "\$*" in *broken.jsonl*) exit 2 ;; esac
exec "$REAL_RG" "\$@"
EOF
When call history_sweep
The status should be failure
The output should include 'redaction rules changed'
The value "$(raw_traces)" should equal 1
The value "$(stamp_epoch "$STAMP")" should equal "$STAMP_BEFORE"
The file "$CURSOR" should not be exist
End

It 'stops at the time budget before a history file it cannot scan'
setup_history_traces
cat >"$MOCK_BIN/rg" <<EOF
#!/usr/bin/env bash
sleep 1.1
case "\$*" in *first.jsonl*) exit 2 ;; esac
exec "$REAL_RG" "\$@"
EOF
When call history_sweep TRACES_SCRUB_TIME_BUDGET_SECONDS=1
The status should be failure
The output should include '2 of them history'
The stderr should include 'a history file could not be scrubbed'
The value "$(stamp_epoch "$CURSOR")" should equal 0
End

It 'force-scrubs a file kept busy past TRACES_SCRUB_BUSY_MAX_SECONDS and logs deferred counts'
STAMP="$TEMP_HOME/state/trace-secret-scrub/last-sweep.stamp"
TRACE="$TEMP_HOME/.pi/agent/sessions/proj/always-busy.jsonl"
printf '{"out":"%s%s"}\n' 'sk-or-v1-' 'alwaysbusysecret1234567890ab' >"$TRACE"
perl -e 'my $t = time() - 30; utime($t, $t, $ARGV[0]) or exit 1' "$TRACE"
force_busy() {
  env HOME="$TEMP_HOME" TRACES_SCRUB_BUSY_SECONDS=120 TRACES_SCRUB_BUSY_MAX_SECONDS=1 bash "$SCRUB_SCRIPT" --since-stamp "$STAMP" || return 1
  grep -q 'alwaysbusysecret1234567890ab' "$TRACE" || return 2
  sleep 2
  perl -e 'my $t = time() - 30; utime($t, $t, $ARGV[0]) or exit 1' "$TRACE"
  env HOME="$TEMP_HOME" TRACES_SCRUB_BUSY_SECONDS=120 TRACES_SCRUB_BUSY_MAX_SECONDS=1 bash "$SCRUB_SCRIPT" --since-stamp "$STAMP" || return 3
}
When call force_busy
The status should be success
The output should include 'deferred'
The output should include 'forced'
The contents of file "$TRACE" should include '[REDACTED:openrouter-key]'
The contents of file "$TRACE" should not include 'alwaysbusysecret1234567890ab'
End

It 'does not leave NUL bytes when a non-append writer writes at a fixed offset'
TARGET="$TEMP_HOME/.pi/agent/sessions/proj/2026-12-24_fixed.jsonl"
printf '{"out":"sk-or-v1-secretkey1234567890abcdef"}\n' >"$TARGET"
fixed_offset_writer() {
  perl -e '
    open my $fh, "+<", $ARGV[0] or exit 1;
    seek($fh, 0, 2);
    my $pos = tell($fh);
    my $rc = system("bash", $ARGV[1], $ARGV[0]);
    exit 2 if $rc != 0;
    seek($fh, $pos, 0);
    print $fh "{\"later\":true}\n" or exit 3;
    close $fh or exit 4;
  ' "$TARGET" "$SCRUB_SCRIPT" || return $?
  python3 -c "import pathlib,sys; d=pathlib.Path(sys.argv[1]).read_bytes(); sys.exit(1 if b'\\x00' in d else 0)" "$TARGET" || return 10
}
When call fixed_offset_writer
The status should be success
The contents of file "$TARGET" should include '[REDACTED:openrouter-key]'
The contents of file "$TARGET" should include '{"later":true}'
The contents of file "$TARGET" should not include 'sk-or-v1-secretkey1234567890abcdef'
End

It 'redacts truncated PEM key material in doubly-escaped, indented, and diff-prefixed text'
TARGET="$TEMP_HOME/.pi/agent/sessions/proj/2026-12-24_pemctx.jsonl"
HEADER="$(printf '%s %s%s' '-----BEGIN RSA PRIVATE' 'KEY' '-----')"
{
  python3 -c "import sys; h=sys.argv[1]; sys.stdout.buffer.write(b'{\"a\":\"'+h.encode()+br'\\\\nMIIEowIBAAKCAQEAfakefakefakefake\\\\nfakefakefakefake\"}\n')" "$HEADER"
  printf '%s\n' "$HEADER" "    MIIEowIBAAKCAQEAindentfakefakefake" "    indentfakefakefakefake"
  printf '%s\n' "$HEADER" "-MIIEowIBAAKCAQEAdifffakefakefakefake" "-difffakefakefakefake"
  printf '%s\n' '{"keep":"yes"}'
} >"$TARGET"
When run env HOME="$TEMP_HOME" bash "$SCRUB_SCRIPT" --pi-session pemctx
The status should be success
The contents of file "$TARGET" should include '[REDACTED:pem-private-key]'
The contents of file "$TARGET" should include '{"keep":"yes"}'
The contents of file "$TARGET" should not include 'MIIEowIBAAKCAQEA'
The contents of file "$TARGET" should not include 'fakefakefake'
End

It 'hands --all files that hold only case-insensitive secret formats to the scrubber'
TARGET="$TEMP_HOME/.pi/agent/sessions/proj/2026-12-24_allci.jsonl"
printf '{"refresh_token":"%s"}\n' 'abcdefghijklmnopqrstuvwx' >"$TARGET"
When run env HOME="$TEMP_HOME" bash "$SCRUB_SCRIPT" --all
The status should be success
The output should equal ''
The contents of file "$TARGET" should include '{"refresh_token":"[REDACTED:json-secret]"}'
The contents of file "$TARGET" should not include 'abcdefghijklmnopqrstuvwx'
End

It 'hands files that hold only lowercase or newer secret formats to the scrubber'
TARGET="$TEMP_HOME/.pi/agent/sessions/proj/2026-12-23_formats.jsonl"
{
  printf '{"refresh_token":"%s"}\n' 'abcdefghijklmnopqrstuvwx'
  printf '{"client_secret":"%s"}\n' 'abcdefghijklmnopqrstuvwx'
  printf 'DB_PASSWD=%s\n' 'abcdefghijklmnopqrstuvwx'
  printf 'https://x.example/f?x-amz-security-token=%s\n' 'abcdefghijklmnopqrstuvwx'
  printf '%s-%s\n' 'GOCSPX' 'abcdefghijklmnopqrstuvwx'
} >"$TARGET"
When run env HOME="$TEMP_HOME" bash "$SCRUB_SCRIPT" --pi-session formats
The status should be success
The output should equal ''
The contents of file "$TARGET" should include '[REDACTED:json-secret]'
The contents of file "$TARGET" should include 'DB_PASSWD=[REDACTED:generic-secret]'
The contents of file "$TARGET" should include 'x-amz-security-token=[REDACTED:query-secret]'
The contents of file "$TARGET" should include '[REDACTED:google-oauth-secret]'
The contents of file "$TARGET" should not include 'abcdefghijklmnopqrstuvwx'
End

It 'hands files to the scrubber when each holds a different kind of secret'
SESSIONS="$TEMP_HOME/.pi/agent/sessions/proj"
VALUE='Zq7abcdefghijklmnopqrstuvwxyz0123456789AB'
write_kinds() {
  printf '%s-%s\n' 'sk-ant-api03' "$VALUE" >"$SESSIONS/anthropic.jsonl"
  printf '%s_%s\n' 'ghp' "$VALUE" >"$SESSIONS/github.jsonl"
  printf '%s_%s\n' 'npm' "$VALUE" >"$SESSIONS/npm.jsonl"
  printf '%s%s\n' 'AIzaSy' "$VALUE" >"$SESSIONS/google.jsonl"
  printf '%s %s\n' 'authorization: bearer' "$VALUE" >"$SESSIONS/bearer.jsonl"
  printf '%s://user:%s@db.example/x\n' 'postgres' "$VALUE" >"$SESSIONS/database.jsonl"
  printf 'https://x.example/?token=%s\n' "$VALUE" >"$SESSIONS/query.jsonl"
  printf 'Set-Cookie: session=%s\n' "$VALUE" >"$SESSIONS/cookie.jsonl"
  printf 'SERVICE_API_KEY=%s\n' "$VALUE" >"$SESSIONS/env.jsonl"
  printf '{"clientSecret":"%s"}\n' "$VALUE" >"$SESSIONS/json.jsonl"
  printf '{\\"password\\":\\"%s\\"}\n' "$VALUE" >"$SESSIONS/escaped-json.jsonl"
  printf '\0\n%s_%s\n' 'ghp' "$VALUE" >"$SESSIONS/after-nul.jsonl"
}
write_kinds
When run env HOME="$TEMP_HOME" bash "$SCRUB_SCRIPT" --all
The status should be success
The output should equal ''
The value "$(grep -alF "$VALUE" "$SESSIONS"/*.jsonl)" should equal ''
The value "$(grep -alF '[REDACTED:' "$SESSIONS"/*.jsonl | wc -l | tr -d ' ')" should equal 12
End

It 'does not hand files that only name secrets to the scrubber'
MOCK_BIN="$TEMP_HOME/mock-bin"
PERL_LOG="$TEMP_HOME/perl.log"
REAL_PERL="$(command -v perl)"
TARGET="$TEMP_HOME/.pi/agent/sessions/proj/2026-12-25_names.jsonl"
mkdir -p "$MOCK_BIN"
: >"$PERL_LOG"
printf '%s\n' '{"text":"set API_KEY, ACCESS_TOKEN and PASSWORD; the mnemonic and seed phrase stay offline"}' \
  '{"token":"","authorization":"none","sizes":[1,2,3,4,5,6,7,8,9]}' >"$TARGET"
cat >"$MOCK_BIN/perl" <<EOF
#!/usr/bin/env bash
printf '%s\n' "\${!#}" >>"$PERL_LOG"
exec "$REAL_PERL" "\$@"
EOF
chmod +x "$MOCK_BIN/perl"
When run env HOME="$TEMP_HOME" PATH="$MOCK_BIN:$PATH" bash "$SCRUB_SCRIPT" --all
The status should be success
The contents of file "$PERL_LOG" should not include "$TARGET"
End

It 'refuses to run when a redaction rule cannot be turned into a file filter'
BROKEN="$TEMP_HOME/broken-scrub.sh"
sed "s/^SCRUB_PROGRAM='\$/&\\
  \$changed += tr{x}{y};/" "$SCRUB_SCRIPT" >"$BROKEN"
When run env HOME="$TEMP_HOME" bash "$BROKEN" --all
The status should be failure
The stderr should include 'cannot derive the file filter'
End
End

Describe 'home-manager/services/trace-secret-scrub/default.nix'
MODULE="$PWD/home-manager/services/trace-secret-scrub/default.nix"

It 'assigns the Linux trace-secret-scrub service to background.slice'
When run bash -c "sed -n '/systemd\.user\.services\.trace-secret-scrub =/,/^  };/p' '$MODULE' | sed -n '/^    Service = {/,/^    };/p'"
The status should be success
The output should include 'Slice = "background.slice";'
End

It 'bounds Linux trace-secret-scrub memory and runtime'
When run bash -c "sed -n '/systemd\.user\.services\.trace-secret-scrub =/,/^  };/p' '$MODULE' | sed -n '/^    Service = {/,/^    };/p'"
The status should be success
The output should include 'MemoryHigh = "1G";'
The output should include 'MemoryMax = "2G";'
The output should include 'TimeoutStartSec = "2h";'
The output should include '"TRACES_SCRUB_TIME_BUDGET_SECONDS=480"'
The output should include '"TRACES_SCRUB_BUSY_MAX_SECONDS=900"'
End

It 'uses OnUnitInactiveSec without Persistent on the Linux timer to prevent failure restart storms'
When run bash -c "sed -n '/systemd\.user\.timers\.trace-secret-scrub =/,/^  };/p' '$MODULE' | sed -n '/^    Timer = {/,/^    };/p'"
The status should be success
The output should include 'OnStartupSec = "5m";'
The output should include 'OnUnitInactiveSec = "28m";'
The output should include 'RandomizedDelaySec = "60s";'
The output should not include 'Persistent = true;'
End

End
