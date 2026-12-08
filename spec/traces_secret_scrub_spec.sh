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
printf '{"out":"sk-or-v1-secretkey1234567890abcdef dp.st.prd.1234567890abcdefghijklmnop ghp_123456789012345678901234567890123456"}\n' >"$TARGET"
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
printf 'export DOPPLER_TOKEN=dp.st.prd.1234567890abcdefghijklmnop\nexport PATH=/usr/bin\n' >"$SNAP"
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
cat >"$TARGET" <<'EOF'
-----BEGIN OPENSSH PRIVATE KEY-----
b3BlbnNzaC1rZXktdjEAAAAABG5vbmU=
-----END OPENSSH PRIVATE KEY-----
postgres://admin:supersecretpass99@db.example.com:5432/prod
Authorization: Bearer eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxMjM0NTY3ODkwIn0.abcdefghijklmno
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
cat >"$TARGET" <<EOF
MNEMONIC="abandon ability able about above absent absorb abstract absurd abuse access accident"
WALLET_PRIVATE_KEY=0x0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef
SIGNING_KEY=aBcDeFgHiJkLmNoPqRsTuVwXyZ123456
solana_keypair=${SOLANA_ARR}
image=nginx:latest@sha256:0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef
EOF
When run env HOME="$TEMP_HOME" bash "$SCRUB_SCRIPT" --pi-session crypto
The status should be success
The output should equal ''
The contents of file "$TARGET" should include 'MNEMONIC="[REDACTED:seed-phrase]"'
The contents of file "$TARGET" should include 'WALLET_PRIVATE_KEY=[REDACTED:hex-private-key]'
The contents of file "$TARGET" should include 'SIGNING_KEY=[REDACTED:generic-secret]'
The contents of file "$TARGET" should include 'solana_keypair=[REDACTED:solana-keypair]'
The contents of file "$TARGET" should include 'image=nginx:latest@sha256:0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef'
The contents of file "$TARGET" should not include 'abandon ability able'
The contents of file "$TARGET" should not include 'aBcDeFgHiJkLmNoPqRsTuVwXyZ123456'
End
End
