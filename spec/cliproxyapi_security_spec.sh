#!/usr/bin/env bash
# shellcheck disable=SC2329,SC2016

Describe 'cliproxyapi security audit'
AUDIT_SCRIPT="$PWD/scripts/cliproxy-security-audit.sh"
TEMPLATE_FILE="$PWD/config/cliproxyapi/config.template.yaml"
TPL_FILE="$PWD/config/cliproxyapi/config.tpl.yaml"
INGRESS_SCRIPT="$PWD/home-manager/services/cliproxyapi/scripts/ingress.sh"

setup() {
  TEMP_HOME="$(mktemp -d)"
  mkdir -p "$TEMP_HOME/dotfiles" "$TEMP_HOME/.cli-proxy-api"
  printf 'DUMMY_SECRET=should-never-be-printed\n' >"$TEMP_HOME/dotfiles/.env"
  printf 'secret-key: should-never-be-printed\n' >"$TEMP_HOME/.cli-proxy-api/config.yaml"
  chmod 600 "$TEMP_HOME/dotfiles/.env" "$TEMP_HOME/.cli-proxy-api/config.yaml"
}

cleanup() {
  rm -rf "$TEMP_HOME"
}

Before 'setup'
After 'cleanup'

Describe 'repository security invariants'
It 'passes on the repository templates and ingress with 0600 runtime files'
When run env HOME="$TEMP_HOME" CLIPROXY_AUDIT_OS=Darwin bash "$AUDIT_SCRIPT"
The status should be success
The output should include 'PASS: dotfiles .env permissions are 600'
The output should include 'PASS: cliproxyapi config.yaml permissions are 600'
The output should include 'PASS: config.template.yaml enforces provider.only=google-ai-studio'
The output should include 'PASS: config.template.yaml enforces provider.only=anthropic'
The output should include 'PASS: config.template.yaml enforces provider.only=openai'
The output should include 'PASS: config.tpl.yaml enforces provider.only=google-ai-studio'
The output should include 'PASS: config.tpl.yaml enforces provider.only=anthropic'
The output should include 'PASS: config.tpl.yaml enforces provider.only=openai'
The output should include 'PASS: config.template.yaml enforces ws-auth=true'
The output should include 'PASS: config.template.yaml disables management panel auto-update'
The output should include 'PASS: config.template.yaml applies zero-price ceiling to openrouter/free'
The output should include 'PASS: config.tpl.yaml enforces ws-auth=true'
The output should include 'PASS: config.tpl.yaml disables management panel auto-update'
The output should include 'PASS: config.tpl.yaml applies zero-price ceiling to openrouter/free'
The output should include 'PASS: ingress.sh blocks /management.html and /v0/management* with 403'
The output should include 'SKIP: ufw firewall check (non-Linux host: Darwin)'
The output should not include 'should-never-be-printed'
End

It 'prints the host firewall checklist with --checklist'
When run bash "$AUDIT_SCRIPT" --checklist
The status should be success
The output should include 'cliproxyapi Host Firewall & Security Checklist:'
The output should include 'chmod 600'
The output should include 'google-ai-studio'
The output should include '/v0/management*'
The output should include '8317'
End
End

Describe 'file permission checks'
It 'fails when dotfiles .env is world-readable and never leaks file contents'
chmod 644 "$TEMP_HOME/dotfiles/.env"
When run env HOME="$TEMP_HOME" CLIPROXY_AUDIT_OS=Darwin bash "$AUDIT_SCRIPT"
The status should be failure
The output should include 'fail=1'
The stderr should include 'FAIL: dotfiles .env permissions are 644, expected 600'
The output should not include 'should-never-be-printed'
The stderr should not include 'should-never-be-printed'
End

It 'fails when cliproxyapi config.yaml is group-readable and never leaks file contents'
chmod 640 "$TEMP_HOME/.cli-proxy-api/config.yaml"
When run env HOME="$TEMP_HOME" CLIPROXY_AUDIT_OS=Darwin bash "$AUDIT_SCRIPT"
The status should be failure
The output should include 'fail=1'
The stderr should include 'FAIL: cliproxyapi config.yaml permissions are 640, expected 600'
The output should not include 'should-never-be-printed'
The stderr should not include 'should-never-be-printed'
End

It 'skips missing runtime files without failing'
rm -f "$TEMP_HOME/dotfiles/.env" "$TEMP_HOME/.cli-proxy-api/config.yaml"
When run env HOME="$TEMP_HOME" CLIPROXY_AUDIT_OS=Darwin bash "$AUDIT_SCRIPT"
The status should be success
The output should include 'SKIP: dotfiles .env not present'
The output should include 'SKIP: cliproxyapi config.yaml not present'
End
It 'fails when an OAuth credential file in objectstore/auths is world-readable'
mkdir -p "$TEMP_HOME/.cli-proxy-api/objectstore/auths"
printf '{"refresh_token":"should-never-be-printed"}\n' >"$TEMP_HOME/.cli-proxy-api/objectstore/auths/codex.json"
chmod 644 "$TEMP_HOME/.cli-proxy-api/objectstore/auths/codex.json"
When run env HOME="$TEMP_HOME" CLIPROXY_AUDIT_OS=Darwin bash "$AUDIT_SCRIPT"
The status should be failure
The output should include 'fail=1'
The stderr should include 'FAIL: cliproxyapi auth file permissions are 644, expected 600 (codex.json)'
The output should not include 'should-never-be-printed'
The stderr should not include 'should-never-be-printed'
End

It 'fails when ws-auth is disabled in config.template.yaml'
BAD_TEMPLATE="$TEMP_HOME/config.template.yaml"
sed 's/^ws-auth: true$/ws-auth: false/' "$TEMPLATE_FILE" >"$BAD_TEMPLATE"
When run env HOME="$TEMP_HOME" CLIPROXY_AUDIT_OS=Darwin CLIPROXY_AUDIT_TEMPLATE_FILE="$BAD_TEMPLATE" bash "$AUDIT_SCRIPT"
The status should be failure
The output should include 'fail=1'
The stderr should include 'FAIL: config.template.yaml must set ws-auth: true'
End
End

Describe 'template provider.only regression checks'
It 'fails when google-ai-studio provider.only rule is missing from config.template.yaml'
BAD_TEMPLATE="$TEMP_HOME/config.template.yaml"
grep -v 'google-ai-studio' "$TEMPLATE_FILE" >"$BAD_TEMPLATE"
When run env HOME="$TEMP_HOME" CLIPROXY_AUDIT_OS=Darwin CLIPROXY_AUDIT_TEMPLATE_FILE="$BAD_TEMPLATE" bash "$AUDIT_SCRIPT"
The status should be failure
The output should include 'fail=1'
The stderr should include 'FAIL: config.template.yaml missing provider.only rule for google-ai-studio'
End

It 'fails when anthropic and openai provider.only rules are commented out in config.tpl.yaml'
BAD_TPL="$TEMP_HOME/config.tpl.yaml"
sed -e 's|"provider.only": '\''\["anthropic"\]'\''|# "provider.only": '\''["anthropic"]'\''|' \
  -e 's|"provider.only": '\''\["openai"\]'\''|# "provider.only": '\''["openai"]'\''|' \
  "$TPL_FILE" >"$BAD_TPL"
When run env HOME="$TEMP_HOME" CLIPROXY_AUDIT_OS=Darwin CLIPROXY_AUDIT_TPL_FILE="$BAD_TPL" bash "$AUDIT_SCRIPT"
The status should be failure
The output should include 'fail=2'
The stderr should include 'FAIL: config.tpl.yaml missing provider.only rule for anthropic'
The stderr should include 'FAIL: config.tpl.yaml missing provider.only rule for openai'
End
End

Describe 'ingress management block checks'
It 'fails when ingress.sh does not block /v0/management* with 403'
BAD_INGRESS="$TEMP_HOME/ingress.sh"
grep -v '@management' "$INGRESS_SCRIPT" >"$BAD_INGRESS"
When run env HOME="$TEMP_HOME" CLIPROXY_AUDIT_OS=Darwin CLIPROXY_AUDIT_INGRESS_SCRIPT="$BAD_INGRESS" bash "$AUDIT_SCRIPT"
The status should be failure
The output should include 'fail=1'
The stderr should include 'FAIL: ingress.sh must block /management.html and /v0/management* with 403'
End
End

Describe 'Linux ufw firewall checks'
ufw_setup() {
  mock_bin_setup ufw ss
}

ufw_cleanup() {
  mock_bin_cleanup
}

Before 'ufw_setup'
After 'ufw_cleanup'

It 'passes when ufw is active'
cat >"$MOCK_BIN/ufw" <<'EOF'
#!/usr/bin/env bash
echo "Status: active"
EOF
chmod +x "$MOCK_BIN/ufw"
When run env HOME="$TEMP_HOME" CLIPROXY_AUDIT_OS=Linux bash "$AUDIT_SCRIPT"
The status should be success
The output should include 'PASS: ufw is active'
The output should include 'warn=0'
End

It 'warns when ufw is inactive while port 8317 listens on non-loopback'
cat >"$MOCK_BIN/ufw" <<'EOF'
#!/usr/bin/env bash
echo "Status: inactive"
EOF
cat >"$MOCK_BIN/ss" <<'EOF'
#!/usr/bin/env bash
echo "LISTEN 0 4096 0.0.0.0:8317 0.0.0.0:*"
echo "LISTEN 0 4096 [::]:8317 [::]:*"
EOF
chmod +x "$MOCK_BIN/ufw" "$MOCK_BIN/ss"
When run env HOME="$TEMP_HOME" CLIPROXY_AUDIT_OS=Linux bash "$AUDIT_SCRIPT"
The status should be success
The output should include 'warn=1 fail=0'
The stderr should include 'WARN: ufw is inactive while port 8317 is listening on non-loopback (0.0.0.0:8317,[::]:8317)'
End

It 'exits non-zero under --strict when ufw is inactive with exposed port 8317'
cat >"$MOCK_BIN/ufw" <<'EOF'
#!/usr/bin/env bash
echo "Status: inactive"
EOF
cat >"$MOCK_BIN/ss" <<'EOF'
#!/usr/bin/env bash
echo "LISTEN 0 4096 *:8317 *:*"
EOF
chmod +x "$MOCK_BIN/ufw" "$MOCK_BIN/ss"
When run env HOME="$TEMP_HOME" CLIPROXY_AUDIT_OS=Linux bash "$AUDIT_SCRIPT" --strict
The status should be failure
The output should include 'warn=1 fail=0'
The stderr should include 'WARN: ufw is inactive while port 8317 is listening on non-loopback (*:8317)'
End

It 'passes when ufw is inactive but port 8317 listens only on loopback'
cat >"$MOCK_BIN/ufw" <<'EOF'
#!/usr/bin/env bash
echo "Status: inactive"
EOF
cat >"$MOCK_BIN/ss" <<'EOF'
#!/usr/bin/env bash
echo "LISTEN 0 4096 127.0.0.1:8317 0.0.0.0:*"
echo "LISTEN 0 4096 [::1]:8317 [::]:*"
EOF
chmod +x "$MOCK_BIN/ufw" "$MOCK_BIN/ss"
When run env HOME="$TEMP_HOME" CLIPROXY_AUDIT_OS=Linux bash "$AUDIT_SCRIPT"
The status should be success
The output should include 'PASS: ufw is inactive, but port 8317 is not listening on non-loopback'
The output should include 'warn=0 fail=0'
End

It 'warns when ufw is inactive and internal port 18317 listens on wildcard'
cat >"$MOCK_BIN/ufw" <<'EOF'
#!/usr/bin/env bash
echo "Status: inactive"
EOF
cat >"$MOCK_BIN/ss" <<'EOF'
#!/usr/bin/env bash
echo "LISTEN 0 4096 127.0.0.1:8317 0.0.0.0:*"
echo "LISTEN 0 4096 *:18317 *:*"
EOF
chmod +x "$MOCK_BIN/ufw" "$MOCK_BIN/ss"
When run env HOME="$TEMP_HOME" CLIPROXY_AUDIT_OS=Linux bash "$AUDIT_SCRIPT" --strict
The status should be failure
The output should include 'warn=1 fail=0'
The stderr should include 'WARN: ufw is inactive while internal port 18317 is listening on non-loopback (*:18317)'
End
End

Describe 'Linux iptables firewall fallback checks'
ipt_setup() {
  mock_bin_setup iptables ss
}

ipt_cleanup() {
  mock_bin_cleanup
}

Before 'ipt_setup'
After 'ipt_cleanup'

It 'passes when ufw is absent and an external-interface iptables firewall chain is active'
cat >"$MOCK_BIN/iptables" <<'EOF'
#!/usr/bin/env bash
echo "-P INPUT ACCEPT"
echo "-A INPUT -i eno1 -j kyber-firewall"
EOF
chmod +x "$MOCK_BIN/iptables"
When run env HOME="$TEMP_HOME" CLIPROXY_AUDIT_OS=Linux CLIPROXY_AUDIT_UFW_CMD=/nonexistent/ufw bash "$AUDIT_SCRIPT" --strict
The status should be success
The output should include 'PASS: iptables external-interface firewall chain is active'
The output should include 'warn=0 fail=0'
End

It 'fails under --strict when ufw is absent and iptables INPUT has no firewall chain'
cat >"$MOCK_BIN/iptables" <<'EOF'
#!/usr/bin/env bash
echo "-P INPUT ACCEPT"
EOF
cat >"$MOCK_BIN/ss" <<'EOF'
#!/usr/bin/env bash
echo "LISTEN 0 4096 *:8317 *:*"
EOF
chmod +x "$MOCK_BIN/iptables" "$MOCK_BIN/ss"
When run env HOME="$TEMP_HOME" CLIPROXY_AUDIT_OS=Linux CLIPROXY_AUDIT_UFW_CMD=/nonexistent/ufw bash "$AUDIT_SCRIPT" --strict
The status should be failure
The output should include 'warn=1 fail=0'
The stderr should include 'WARN: iptables firewall is inactive while port 8317 is listening on non-loopback (*:8317)'
End
End

Describe 'trace and shell-snapshot raw-secret checks'
It 'fails when codex shell snapshots contain a raw OpenRouter key without printing the key'
mkdir -p "$TEMP_HOME/.codex/shell_snapshots"
printf 'export OPENROUTER_API_KEY=sk-or-v1-shouldneverbeprinted12345678\n' >"$TEMP_HOME/.codex/shell_snapshots/snap.sh"
When run env HOME="$TEMP_HOME" CLIPROXY_AUDIT_OS=Darwin bash "$AUDIT_SCRIPT"
The status should be failure
The output should include 'fail=1'
The stderr should include 'FAIL: codex shell snapshots contains raw secrets in 1/1 files'
The output should not include 'sk-or-v1-shouldneverbeprinted12345678'
The stderr should not include 'sk-or-v1-shouldneverbeprinted12345678'
End

It 'passes when trace directories exist with no raw secrets'
mkdir -p "$TEMP_HOME/.codex/shell_snapshots" "$TEMP_HOME/.pi/agent/sessions"
printf 'export PATH=/usr/bin\n' >"$TEMP_HOME/.codex/shell_snapshots/clean.sh"
printf '{"ok":true}\n' >"$TEMP_HOME/.pi/agent/sessions/session.jsonl"
When run env HOME="$TEMP_HOME" CLIPROXY_AUDIT_OS=Darwin bash "$AUDIT_SCRIPT"
The status should be success
The output should include 'PASS: codex shell snapshots contains no raw secrets (1 files checked)'
The output should include 'PASS: pi agent sessions contains no raw secrets (1 files checked)'
End
End
End
