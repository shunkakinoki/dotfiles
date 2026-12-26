#!/usr/bin/env bash
# shellcheck disable=SC2016,SC2329

Describe 'repository security hardening invariants'

Describe 'Makefile Doppler targets'
setup_doppler() {
  TEMP_DIR="$(mktemp -d)"
  mkdir -p "$TEMP_DIR/bin" "$TEMP_DIR/scripts"
  git -C "$TEMP_DIR" init -q
  cp -f "$PWD/Makefile" "$TEMP_DIR/Makefile"
  cp -f "$PWD/scripts/filter-host-env.sh" "$TEMP_DIR/scripts/filter-host-env.sh"
  cat >"$TEMP_DIR/bin/doppler" <<'EOF'
#!/usr/bin/env bash
printf 'OPENROUTER_API_KEY=remote_secret_never_print\nONLY_IN_DOPPLER=doppler_only_secret\nUNCHANGED=same_value\n'
EOF
  chmod +x "$TEMP_DIR/bin/doppler"
}

cleanup_doppler() {
  rm -rf "$TEMP_DIR"
}

Before 'setup_doppler'
After 'cleanup_doppler'

It 'writes .env with 0600 permissions atomically in doppler-sync'
When run bash -c '
      cd "'"$TEMP_DIR"'"
      umask 022
      PATH="'"$TEMP_DIR"'/bin:$PATH" make doppler-sync >/dev/null 2>&1
      mode=$(stat -c "%a" .env 2>/dev/null || stat -f "%Lp" .env)
      printf "mode=%s\n" "$mode"
    '
The status should be success
The output should equal 'mode=600'
End

It 'reports key drift in doppler-diff without printing secret values'
printf 'OPENROUTER_API_KEY=local_secret_never_print\nONLY_IN_LOCAL=local_only_secret\nUNCHANGED=same_value\n' >"$TEMP_DIR/.env"
chmod 600 "$TEMP_DIR/.env"
When run bash -c 'cd "'"$TEMP_DIR"'" && PATH="'"$TEMP_DIR"'/bin:$PATH" make doppler-diff 2>/dev/null'
The status should be success
The output should include '+ ONLY_IN_DOPPLER (only in Doppler)'
The output should include '~ OPENROUTER_API_KEY (value differs)'
The output should include '- ONLY_IN_LOCAL (only in local .env)'
The output should not include 'remote_secret_never_print'
The output should not include 'local_secret_never_print'
The output should not include 'doppler_only_secret'
The output should not include 'local_only_secret'
End
End

Describe 'gitleaks secret-scanning rules'
It 'detects bare OpenRouter API keys and Doppler tokens while passing cleanly on the repo'
When run bash -c '
      gitleaks dir "'"$PWD"'" --config "'"$PWD"'/.gitleaks.toml" --no-banner --redact >/dev/null 2>&1 || exit 1
      tmp=$(mktemp -d)
      trap "rm -rf \"$tmp\"" EXIT
      or_prefix="sk-or-v1-"
      dp_prefix="dp.st.prd."
      printf "%s%s\n" "$or_prefix" "a1b2c3d4e5f6a7b8c9d0e1f2a3b4c5d6e7f8a9b0c1d2e3f4a5b6c7d8e9f0a1b2" >"$tmp/or.txt"
      printf "%s%s\n" "$dp_prefix" "aB9kLm2PqR7vXy4Wz1Cd8Ef3Gh6Jk0Mn5NpQrStUvWx" >"$tmp/dp.txt"
      ! gitleaks dir "$tmp/or.txt" --config "'"$PWD"'/.gitleaks.toml" --no-banner --redact >/dev/null 2>&1 || exit 2
      ! gitleaks dir "$tmp/dp.txt" --config "'"$PWD"'/.gitleaks.toml" --no-banner --redact >/dev/null 2>&1 || exit 3
      ! gitleaks dir "$tmp/or.txt" --config "'"$PWD"'/config/gitleaks/config.toml" --no-banner --redact >/dev/null 2>&1 || exit 4
      ! gitleaks dir "$tmp/dp.txt" --config "'"$PWD"'/config/gitleaks/config.toml" --no-banner --redact >/dev/null 2>&1 || exit 5
      echo ok
    '
The status should be success
The output should include 'ok'
End

It 'configures lefthook and GitHub Actions CI to scan with .gitleaks.toml'
When run bash -c '
      grep -Fq -- "--config .gitleaks.toml" "'"$PWD"'/lefthook.yml" &&
      grep -Fq -- "--config .gitleaks.toml" "'"$PWD"'/.github/workflows/secret-scan.yml"
    '
The status should be success
End
End

Describe 'shell history secret exclusions'
It 'ignores secret-bearing commands in bash, zsh, and atuin configs'
When run bash -c '
      grep -Fq "\"*sk-or-v1-*\"" "'"$PWD"'/home-manager/programs/bash/default.nix" &&
      grep -Fq "\"*dp.st.*\"" "'"$PWD"'/home-manager/programs/bash/default.nix" &&
      grep -Fq "ignoreSpace = true;" "'"$PWD"'/home-manager/programs/zsh/default.nix" &&
      grep -Fq "\"*sk-or-v1-*\"" "'"$PWD"'/home-manager/programs/zsh/default.nix" &&
      grep -Fq "secrets_filter = true;" "'"$PWD"'/home-manager/programs/atuin/default.nix" &&
      grep -Fq "sk-or-v1-" "'"$PWD"'/home-manager/programs/atuin/default.nix" &&
      grep -Fq "doppler" "'"$PWD"'/home-manager/programs/atuin/default.nix"
    '
The status should be success
End

It 'blocks secret-bearing commands in fish_should_add_to_history'
When run bash -c '
      fish --no-config -c "
        source \"'"$PWD"'/home-manager/programs/fish/functions/fish_should_add_to_history.fish\"
        set or_tok (string join \"\" \"sk-or-v1-\" \"a1b2c3d4e5f6a7b8c9d0\")
        set dp_tok (string join \"\" \"dp.st.\" \"prd.aB9kLm2PqR7vXy4Wz1Cd8Ef3Gh6Jk0Mn5\")
        fish_should_add_to_history \"git status\" || exit 1
        not fish_should_add_to_history \"OPENROUTER_API_KEY=\$or_tok echo hi\" || exit 2
        not fish_should_add_to_history \"doppler secrets download --project dotfiles --config prd\" || exit 3
        not fish_should_add_to_history \"echo \$dp_tok\" || exit 4
        not fish_should_add_to_history \"curl -H Authorization: Bearer secret123 https://example.com\" || exit 5
        echo ok
      "
    '
The status should be success
The output should equal 'ok'
End
End

Describe 'SSH hardening across client and hosts'
It 'disables SSH agent forwarding by default in client config'
When run grep -Fq 'ForwardAgent = "no";' "$PWD/home-manager/programs/ssh/default.nix"
The status should be success
End

It 'hardens sshd across kyber, beskar, kamino, and matic'
When run bash -c '
      for f in named-hosts/kyber/activate-sshd.sh named-hosts/beskar/activate-sshd.sh named-hosts/kamino/activate.sh; do
        grep -Fq "PermitEmptyPasswords no" "'"$PWD"'/$f" || exit 1
        grep -Fq "X11Forwarding no" "'"$PWD"'/$f" || exit 2
        grep -Fq "AllowAgentForwarding no" "'"$PWD"'/$f" || exit 3
      done
      grep -Fq "PermitEmptyPasswords = false;" "'"$PWD"'/named-hosts/matic/default.nix" &&
      grep -Fq "X11Forwarding = false;" "'"$PWD"'/named-hosts/matic/default.nix" &&
      grep -Fq "AllowAgentForwarding = false;" "'"$PWD"'/named-hosts/matic/default.nix"
    '
The status should be success
End
End

Describe 'secret-bearing service script hardening'
It 'passes crabbox postgres password via stdin instead of psql --command argv'
When run bash -c '
      ! grep -Fq -- "--command=\"ALTER ROLE crabbox" "'"$PWD"'/home-manager/services/crabbox/start.sh" &&
      grep -Fq -- "--file=-" "'"$PWD"'/home-manager/services/crabbox/start.sh"
    '
The status should be success
End

It 'deploys agenix secrets with 0700 parent dir and 0600 file permissions'
When run bash -c '
      tmp=$(mktemp -d)
      trap "rm -rf \"$tmp\"" EXIT
      printf "encrypted\n" >"$tmp/secret.age"
      cat >"$tmp/rage" <<'"'"'EOF'"'"'
#!/usr/bin/env bash
out=""
while [ $# -gt 0 ]; do
  if [ "$1" = "-o" ]; then out="$2"; shift 2; else shift; fi
done
printf "SECRET=value\n" >"$out"
EOF
      chmod +x "$tmp/rage"
      umask 022
      bash "'"$PWD"'/home-manager/activation/deploy-agenix-secret.sh" "$tmp/dest/sub/secret.env" "$tmp/secret.age" "$tmp/id" "$tmp/rage" >/dev/null
      mode() { stat -c "%a" "$1" 2>/dev/null || stat -f "%Lp" "$1"; }
      printf "dir=%s file=%s\n" "$(mode "$tmp/dest/sub")" "$(mode "$tmp/dest/sub/secret.env")"
    '
The status should be success
The output should equal 'dir=700 file=600'
End

It 'preserves 0600 permissions when kamino-tunnel.sh rewrites OAuth auth files'
When run bash -c '
      tmp=$(mktemp -d)
      trap "rm -rf \"$tmp\"" EXIT
      mkdir -p "$tmp/.config/cliproxyapi" "$tmp/.cli-proxy-api/objectstore/auths"
      sed "s|@jq@|jq|g; s|@flock@|:|g; s|@ssh@|echo ssh|g" "'"$PWD"'/home-manager/services/cliproxyapi/scripts/kamino-tunnel.sh" >"$tmp/tunnel.sh"
      printf "{\"type\":\"claude\",\"proxy_url\":\"\"}\n" >"$tmp/.cli-proxy-api/objectstore/auths/acc.json"
      chmod 600 "$tmp/.cli-proxy-api/objectstore/auths/acc.json"
      printf "[{\"credential\":\"acc.json\",\"host\":\"kamino2\",\"port\":1082}]\n" >"$tmp/.config/cliproxyapi/kamino-tunnels.json"
      umask 022
      HOME="$tmp" bash "$tmp/tunnel.sh" 2 >/dev/null
      stat -c "%a" "$tmp/.cli-proxy-api/objectstore/auths/acc.json" 2>/dev/null || stat -f "%Lp" "$tmp/.cli-proxy-api/objectstore/auths/acc.json"
    '
The status should be success
The output should equal '600'
End
End

Describe 'systemd service hardening'
It 'enforces UMask 0077 and NoNewPrivileges on proxy, tunnel, and archive units'
When run bash -c '
      grep -Fq "UMask = \"0077\";" "'"$PWD"'/home-manager/services/cliproxyapi/default.nix" &&
      grep -Fq "NoNewPrivileges = true;" "'"$PWD"'/home-manager/services/cliproxyapi/default.nix" &&
      grep -Fq "UMask = \"0077\";" "'"$PWD"'/home-manager/services/opencode-history-archive/default.nix" &&
      grep -Fq "NoNewPrivileges = true;" "'"$PWD"'/home-manager/services/opencode-history-archive/default.nix" &&
      grep -Fq "UMask = \"0077\";" "'"$PWD"'/home-manager/services/hermes/default.nix" &&
      grep -Fq "NoNewPrivileges = true;" "'"$PWD"'/home-manager/services/hermes/default.nix" &&
      grep -Fq "install -d -m 700 /tmp/hermes-dashboard-proxy" "'"$PWD"'/home-manager/services/hermes/default.nix" &&
      grep -Fq "UMask = \"0077\";" "'"$PWD"'/home-manager/services/openclaw/default.nix" &&
      grep -Fq "UMask = \"0077\";" "'"$PWD"'/named-hosts/kamino/default.nix" &&
      grep -Fq "NoNewPrivileges = true;" "'"$PWD"'/named-hosts/kamino/default.nix"
    '
The status should be success
End
End

Describe 'Wave 2 CI, container, and agent hook hardening'
It 'declares explicit least-privilege permissions across GitHub Actions workflows and keeps PAT_TOKEN out of ~/.gitconfig'
When run bash -c '
      for f in "'"$PWD"'/.github/workflows/"*.yml; do
        grep -Eq "^permissions:" "$f" || { echo "missing permissions in $f"; exit 1; }
      done
      ! grep -Fq "git config --global url." "'"$PWD"'/.github/workflows/upgrade.yml" || exit 2
      grep -Fq "nixpkgs#gitleaks" "'"$PWD"'/.github/workflows/shell.yml" || exit 4
      echo ok
    '
The status should be success
The output should equal 'ok'
End

It 'enforces no-new-privileges on managed Docker service containers'
When run bash -c '
      for f in \
        home-manager/services/cliproxyapi/scripts/start.sh \
        home-manager/services/cliproxyapi/scripts/swap.sh \
        home-manager/services/cpa-manager-plus/start.sh \
        home-manager/services/docker-postgres/start-postgres.sh; do
        grep -Fq -- "--security-opt=no-new-privileges:true" "'"$PWD"'/$f" || { echo "missing in $f"; exit 1; }
      done
      grep -Fq -- "--cap-drop=ALL" "'"$PWD"'/home-manager/services/cpa-manager-plus/start.sh" || exit 2
      echo ok
    '
The status should be success
The output should equal 'ok'
End

It 'filters secret-bearing commands in codex and devin atuin-history hooks'
When run bash -c '
      tmp=$(mktemp -d)
      trap "rm -rf \"$tmp\"" EXIT
      cat >"$tmp/atuin" <<'"'"'EOF'"'"'
#!/usr/bin/env bash
printf "CALLED %s\n" "$*" >>"$CALL_LOG"
EOF
      chmod +x "$tmp/atuin"
      : >"$tmp/called.log"
      tok="$(printf "%s%s" "sk-or-v1-" "a1b2c3d4e5f6a7b8c9d0")"
      printf "{\"tool_name\":\"Bash\",\"tool_input\":{\"command\":\"echo %s\"},\"cwd\":\"/tmp\"}\n" "$tok" | CALL_LOG="$tmp/called.log" PATH="$tmp:$PATH" bash "'"$PWD"'/config/codex/hooks/atuin-history.sh"
      printf "{\"tool_name\":\"exec\",\"tool_input\":{\"command\":\"doppler secrets download\"},\"cwd\":\"/tmp\"}\n" | CALL_LOG="$tmp/called.log" PATH="$tmp:$PATH" bash "'"$PWD"'/config/devin/hooks/atuin-history.sh"
      [ ! -s "$tmp/called.log" ] && echo ok
    '
The status should be success
The output should equal 'ok'
End
End

Describe 'Wave 3 attack-surface cleanup and network hardening'
It 'removes unused CLIs like open-composer and unused flake inputs while preserving openfactor'
When run bash -c '
      [ -f "'"$PWD"'/config/openfactor/default.nix" ] &&
      ! grep -Fq "\"open-composer\"" "'"$PWD"'/package.json" &&
      ! grep -Fq "\"@getgrit/cli\"" "'"$PWD"'/package.json" &&
      ! grep -Fq "nixpkgs-stable =" "'"$PWD"'/flake.nix" &&
      ! grep -Fq "nix2container =" "'"$PWD"'/flake.nix" &&
      ! grep -Fq "mk-shell-bin =" "'"$PWD"'/flake.nix" &&
      echo ok
    '
The status should be success
The output should equal 'ok'
End

It 'enables WAN firewall and network sysctl hardening across Kyber, Kamino, and Matic'
When run bash -c '
      grep -Fq "host.isKyber || host.isKamino" "'"$PWD"'/home-manager/services/firewall/default.nix" &&
      grep -Fq "systemd.user.services.wan-firewall" "'"$PWD"'/home-manager/services/firewall/default.nix" &&
      grep -Fq "ipv6-icmp" "'"$PWD"'/home-manager/services/firewall/activate.sh" &&
      grep -Fq "net-hardening)" "'"$PWD"'/named-hosts/kamino/activate.sh" &&
      grep -Fq "net.ipv4.conf.all.rp_filter = 2" "'"$PWD"'/named-hosts/kamino/activate.sh" &&
      grep -Fq "setKaminoNetHardening" "'"$PWD"'/named-hosts/kamino/default.nix" &&
      grep -Fq "settings.Resolve.LLMNR = \"false\";" "'"$PWD"'/named-hosts/matic/default.nix" &&
      grep -Fq "\"net.ipv4.tcp_syncookies\" = 1;" "'"$PWD"'/named-hosts/matic/default.nix" &&
      grep -Fq "activate-net-hardening.sh" "'"$PWD"'/named-hosts/beskar/default.nix" &&
      echo ok
    '
The status should be success
The output should equal 'ok'
End

It 'converges Beskar network sysctls without opening public UFW ports'
When run bash -c '
      tmp=$(mktemp -d)
      trap "rm -rf \"$tmp\"" EXIT
      cat >"$tmp/sysctl" <<'"'"'EOF'"'"'
#!/usr/bin/env bash
printf "sysctl %s\n" "$*" >>"$CALL_LOG"
EOF
      cat >"$tmp/ufw" <<'"'"'EOF'"'"'
#!/usr/bin/env bash
printf "ufw %s\n" "$*" >>"$CALL_LOG"
EOF
      chmod +x "$tmp/sysctl" "$tmp/ufw"
      : >"$tmp/called.log"
      CALL_LOG="$tmp/called.log" BESKAR_NET_SYSCTL_CONF="$tmp/60-beskar.conf" PATH="$tmp:$PATH" bash "'"$PWD"'/named-hosts/beskar/activate-net-hardening.sh" >/dev/null
      grep -Fq "net.ipv4.conf.all.send_redirects = 0" "$tmp/60-beskar.conf" &&
      grep -Fq "net.ipv4.conf.all.rp_filter = 2" "$tmp/60-beskar.conf" &&
      ! grep -Fq "ufw " "$tmp/called.log" &&
      echo ok
    '
The status should be success
The output should equal 'ok'
End
End

Describe 'Wave 4 red-team supply-chain, CI, and agent secret-guard hardening'
It 'scopes pullfrog.yml to OPENROUTER_API_KEY only and sets permissions on git-ai.yaml'
When run bash -c '
      ! grep -Eq "(ANTHROPIC_API_KEY|OPENAI_API_KEY|CLAUDE_CODE_OAUTH_TOKEN|GEMINI_API_KEY|XAI_API_KEY|DEEPSEEK_API_KEY|MOONSHOT_API_KEY|OPENCODE_API_KEY):" "'"$PWD"'/.github/workflows/pullfrog.yml" &&
      grep -Fq "OPENROUTER_API_KEY:" "'"$PWD"'/.github/workflows/pullfrog.yml" &&
      grep -Eq "^permissions:" "'"$PWD"'/.github/workflows/git-ai.yaml" &&
      grep -Fq "timeout-minutes:" "'"$PWD"'/.github/workflows/git-ai.yaml" &&
      echo ok
    '
The status should be success
The output should equal 'ok'
End

It 'denies host secret stores and doppler secrets in Claude settings and avoids predictable /tmp paths in Makefile'
When run bash -c '
      for f in config/claude/settings.tpl.json config/claude/settings.json; do
        grep -Fq "Bash(doppler secrets:*)" "'"$PWD"'/$f" || exit 1
        grep -Fq "**/.cli-proxy-api/**" "'"$PWD"'/$f" || exit 2
        grep -Fq "**/.config/agenix/**" "'"$PWD"'/$f" || exit 3
        grep -Fq "**/.t3/userdata/secrets/**" "'"$PWD"'/$f" || exit 4
      done
      ! grep -Fq "/tmp/daemon.json" "'"$PWD"'/Makefile" || exit 5
      ! grep -Fq "/tmp/nvim-check.log" "'"$PWD"'/Makefile" || exit 6
      echo ok
    '
The status should be success
The output should equal 'ok'
End

It 'pins postgres image by SHA256 digest and locks cliproxy objectstore to 0700'
When run bash -c '
      grep -Eq "IMAGE=\"postgres:18@sha256:[0-9a-f]{64}\"" "'"$PWD"'/home-manager/services/docker-postgres/start-postgres.sh" &&
      grep -Fq "chmod 700 \"\$CONFIG_DIR\" \"\$CONFIG_DIR/objectstore\"" "'"$PWD"'/home-manager/services/cliproxyapi/scripts/start.sh" &&
      echo ok
    '
The status should be success
The output should equal 'ok'
End
End

Describe 'Wave 5 GitHub Actions SHA pinning and macOS sudoers least privilege'
It 'pins every third-party GitHub Action to a 40-char commit SHA and avoids curl|bash in git-ai.yaml'
When run bash -c '
      unpinned=$(grep -rhE "uses:[[:space:]]*[a-zA-Z0-9_.-]+/[a-zA-Z0-9_.-]+@" "'"$PWD"'/.github/workflows/" | grep -Ev "@[0-9a-f]{40}([[:space:]]|$)" || true)
      [ -z "$unpinned" ] || { echo "unpinned: $unpinned"; exit 1; }
      ! grep -Eq "curl.*\|[[:space:]]*(sh|bash)" "'"$PWD"'/.github/workflows/git-ai.yaml" || exit 2
      grep -Fq "sha256sum -c -" "'"$PWD"'/.github/workflows/git-ai.yaml" || exit 3
      echo ok
    '
The status should be success
The output should equal 'ok'
End

It 'removes wildcard NOPASSWD: ALL and wildcard darwin-rebuild from nix-darwin security.nix while preserving Touch ID'
When run bash -c '
      ! grep -Ev "^[[:space:]]*#" "'"$PWD"'/nix-darwin/config/security.nix" | grep -Eq "NOPASSWD:[[:space:]]*ALL" &&
      ! grep -Fq "darwin-rebuild switch *" "'"$PWD"'/nix-darwin/config/security.nix" &&
      grep -Fq "touchIdAuth = true;" "'"$PWD"'/nix-darwin/config/security.nix" &&
      grep -Fq "darwin-rebuild switch --flake /Users/\${username}/dotfiles\\#galactica --impure" "'"$PWD"'/nix-darwin/config/security.nix" &&
      echo ok
    '
The status should be success
The output should equal 'ok'
End
End

Describe 'Wave 6 Git, SSH client, Docker daemon, and OpenCode hardening'
It 'enables Git fsckObjects and restricts protocol.file.allow to user'
When run bash -c '
      grep -Fq "fsckObjects = true;" "'"$PWD"'/home-manager/programs/git/default.nix" &&
      grep -Fq "\"protocol \\\"file\\\"\"" "'"$PWD"'/home-manager/programs/git/default.nix" &&
      grep -Fq "allow = \"user\";" "'"$PWD"'/home-manager/programs/git/default.nix" &&
      echo ok
    '
The status should be success
The output should equal 'ok'
End

It 'hardens global SSH client defaults and Docker daemon no-new-privileges'
When run bash -c '
      grep -Fq "ForwardX11 = \"no\";" "'"$PWD"'/home-manager/programs/ssh/default.nix" &&
      grep -Fq "ForwardX11Trusted = \"no\";" "'"$PWD"'/home-manager/programs/ssh/default.nix" &&
      grep -Fq "IdentitiesOnly = \"yes\";" "'"$PWD"'/home-manager/programs/ssh/default.nix" &&
      grep -Fq "chacha20-poly1305@openssh.com" "'"$PWD"'/home-manager/programs/ssh/default.nix" &&
      ! grep -Fq "StrictHostKeyChecking = \"false\";" "'"$PWD"'/home-manager/programs/ssh/default.nix" &&
      jq -e ".\"no-new-privileges\" == true" "'"$PWD"'/home-manager/services/docker/daemon.json" >/dev/null &&
      echo ok
    '
The status should be success
The output should equal 'ok'
End

It 'blocks reading host secret stores and doppler secrets in OpenCode configs'
When run bash -c '
      for f in config/opencode/opencode.tpl.jsonc config/opencode/opencode.jsonc; do
        sed -E "/^[[:space:]]*\\/\\//d" "'"$PWD"'/$f" | jq -e "
          any(.permissions[]; .action == \"read\" and .resource == \"**/.cli-proxy-api/**\" and .effect == \"deny\") and
          any(.permissions[]; .action == \"read\" and .resource == \"**/.config/agenix/**\" and .effect == \"deny\") and
          any(.permissions[]; .action == \"read\" and .resource == \"**/.config/opencode/service.json\" and .effect == \"deny\") and
          any(.permissions[]; .action == \"read\" and .resource == \"**/.t3/userdata/secrets/**\" and .effect == \"deny\") and
          any(.permissions[]; .action == \"shell\" and .resource == \"doppler secrets*\" and .effect == \"deny\")
        " >/dev/null || exit 1
      done
      echo ok
    '
The status should be success
The output should equal 'ok'
End
End

Describe 'Wave 7 K3s encryption, host-scoped dotenv, and Beskar root-only OpenSSH'
It 'enables K3s secrets-encryption and restricts Beskar OpenSSH to AllowUsers root'
When run bash -c '
      grep -Fq "secrets-encryption = true;" "'"$PWD"'/config/k3s/default.nix" &&
      grep -Fq "AllowUsers root" "'"$PWD"'/named-hosts/beskar/activate-sshd.sh" &&
      ! grep -Fq "AllowUsers root ubuntu" "'"$PWD"'/named-hosts/beskar/activate-sshd.sh" &&
      echo ok
    '
The status should be success
The output should equal 'ok'
End

It 'filters host-role secrets cleanly with a default-deny allowlist in scripts/filter-host-env.sh'
When run bash -c '
      input=$(printf "%s\n" \
        "CLIPROXY_API_KEY=shared" \
        "export CLIPROXY_API_KEY_PREVIOUS=prev-shared" \
        "CLIPROXY_MANAGEMENT_PASSWORD=mgmt" \
        "ALIYUN_TOKEN_PLAN_API_KEY=aliyun" \
        "NVIDIA_API_KEY=nvidia" \
        "SURPLUS_API_KEY=surplus" \
        "ZAI_API_KEY=zai" \
        "MORPH_API_KEY=morph" \
        "OBJECTSTORE_SECRET_KEY=r2-secret" \
        "OBJECTSTORE_ACCESS_KEY=r2-access" \
        "OBJECTSTORE_BUCKET=bucket" \
        "OBJECTSTORE_ENDPOINT=https://example.r2.invalid" \
        "HERMES_GATEWAY_TOKEN=hermes-tok" \
        "export HERMES_EXPORT_TOKEN=hermes-exp" \
        "OPENCLAW_GATEWAY_TOKEN=oc-tok" \
        "CPA_MANAGER_ADMIN_KEY=cpa-admin" \
        "CRABBOX_ACCESS_AUD=aud" \
        "ROBOREV_REPOS=org/repo" \
        "ROBOREV_CI_REPOS=org/repo" \
        "PUSHOVER_API_TOKEN=pushover-tok" \
        "PUSHOVER_USER_KEY=pushover-user" \
        "GH_FLEET_APP_2_PRIVATE_KEY_B64=app2-pem" \
        "GH_FLEET_APP_11_ID=11" \
        "GH_FLEET_APP_11_INSTALLATION_ID=111" \
        "GH_FLEET_APP_11_PRIVATE_KEY_B64=app11-pem" \
        "KAMINO7_TEST_POSTGRES_PASSWORD=pg-secret" \
        "TEST_POSTGRES_URL=postgresql://postgres:pg-secret@100.64.0.7:5433/postgres" \
        "SURPLUS_BULK_API_KEY=bulk-dup" \
        "SURPLUS_BULK_MIN98_API_KEY=bulk-min98" \
        "SURPLUS_UNTRUSTED_API_KEY=untrusted-dup" \
        "BOUNDLESS_API_KEY=boundless-dup" \
        "OPENROUTER_API_KEY=or-key" \
        "OPENROUTER_BASE_URL=https://openrouter.example/v1" \
        "CLOUDFLARE_AI_GATEWAY_TOKEN=cf-aig" \
        "DOPPLER_TOKEN=dp-tok" \
        "DOPPLER_ADMIN_TOKEN=dp-admin" \
        "DOPPLER_PROJECT=dotfiles" \
        "DOPPLER_CONFIG=prd" \
        "DOPPLER_ENVIRONMENT=prd" \
        "PULUMI_ACCESS_TOKEN=pul-tok" \
        "STRIPE_SECRET_KEY=sk-test" \
        "SOME_ADMIN_KEY=adm-key" \
        "FIVESIM_API_KEY=fivesim" \
        "GITHUB_TOKEN=gh-personal" \
        "BOT_ACCOUNT_PRIMARY_PASSWORD=bot-pw" \
        "DATABASE_URL=postgres://prod" \
        "PAPERCLIP_DATABASE_URL=postgres://paperclip" \
        "BETTER_AUTH_SECRET=ba-sec" \
        "WIKI_R2_SECRET_ACCESS_KEY=wiki-sec" \
        "CLAWDBOT_GATEWAY_TOKEN=cb-tok" \
        "MY_SECRET=junk" \
        "UNKNOWN_FUTURE_SECRET=should-drop")
      assert_has() { printf "%s\n" "$1" | grep -Fxq "$2" || { echo "MISSING $3: $2"; exit 1; }; }
      assert_absent() { ! printf "%s\n" "$1" | grep -Eq "^(export[[:space:]]+)?$2=" || { echo "LEAKED $3: $2"; exit 1; }; }
      k1=$(printf "%s\n" "$input" | bash "'"$PWD"'/scripts/filter-host-env.sh" kamino1)
      k7=$(printf "%s\n" "$input" | bash "'"$PWD"'/scripts/filter-host-env.sh" kamino7)
      k8=$(printf "%s\n" "$input" | bash "'"$PWD"'/scripts/filter-host-env.sh" kamino8)
      bs=$(printf "%s\n" "$input" | bash "'"$PWD"'/scripts/filter-host-env.sh" beskar)
      ky=$(printf "%s\n" "$input" | bash "'"$PWD"'/scripts/filter-host-env.sh" kyber)
      ma=$(printf "%s\n" "$input" | bash "'"$PWD"'/scripts/filter-host-env.sh" matic)
      ws=$(printf "%s\n" "$input" | bash "'"$PWD"'/scripts/filter-host-env.sh" example-workstation)

      # Forbidden personal/admin/tier0/proxy-overlay/unknown keys must never land on any fleet host.
      for pair in "k1:$k1" "k7:$k7" "k8:$k8" "bs:$bs" "ky:$ky" "ma:$ma"; do
        name="${pair%%:*}"
        out="${pair#*:}"
        assert_has "$out" "CLIPROXY_API_KEY=shared" "$name"
        assert_has "$out" "export CLIPROXY_API_KEY_PREVIOUS=prev-shared" "$name"
        for bad in \
          SURPLUS_BULK_API_KEY SURPLUS_BULK_MIN98_API_KEY SURPLUS_UNTRUSTED_API_KEY BOUNDLESS_API_KEY \
          OPENROUTER_API_KEY OPENROUTER_BASE_URL CLOUDFLARE_AI_GATEWAY_TOKEN \
          DOPPLER_TOKEN DOPPLER_ADMIN_TOKEN DOPPLER_PROJECT DOPPLER_CONFIG DOPPLER_ENVIRONMENT \
          PULUMI_ACCESS_TOKEN STRIPE_SECRET_KEY SOME_ADMIN_KEY FIVESIM_API_KEY \
          GITHUB_TOKEN BOT_ACCOUNT_PRIMARY_PASSWORD DATABASE_URL PAPERCLIP_DATABASE_URL \
          BETTER_AUTH_SECRET WIKI_R2_SECRET_ACCESS_KEY CLAWDBOT_GATEWAY_TOKEN MY_SECRET \
          HERMES_EXPORT_TOKEN GH_FLEET_APP_2_PRIVATE_KEY_B64 UNKNOWN_FUTURE_SECRET; do
          assert_absent "$out" "$bad" "$name"
        done
      done

      # beskar-only custody/gateway keys.
      assert_has "$bs" "MORPH_API_KEY=morph" beskar
      assert_has "$bs" "OBJECTSTORE_SECRET_KEY=r2-secret" beskar
      assert_has "$bs" "HERMES_GATEWAY_TOKEN=hermes-tok" beskar
      assert_has "$bs" "OPENCLAW_GATEWAY_TOKEN=oc-tok" beskar
      assert_has "$bs" "CPA_MANAGER_ADMIN_KEY=cpa-admin" beskar
      assert_has "$bs" "ROBOREV_REPOS=org/repo" beskar
      assert_absent "$bs" "GH_FLEET_APP_11_PRIVATE_KEY_B64" beskar
      assert_absent "$bs" "TEST_POSTGRES_URL" beskar
      assert_absent "$bs" "KAMINO7_TEST_POSTGRES_PASSWORD" beskar
      assert_absent "$bs" "PUSHOVER_API_TOKEN" beskar

      # kyber-only coordinator keys; no beskar gateway/objectstore or fleet app PEMs.
      assert_has "$ky" "CRABBOX_ACCESS_AUD=aud" kyber
      for bad in MORPH_API_KEY OBJECTSTORE_SECRET_KEY HERMES_GATEWAY_TOKEN OPENCLAW_GATEWAY_TOKEN CPA_MANAGER_ADMIN_KEY ROBOREV_REPOS TEST_POSTGRES_URL KAMINO7_TEST_POSTGRES_PASSWORD GH_FLEET_APP_11_PRIVATE_KEY_B64 PUSHOVER_API_TOKEN; do
        assert_absent "$ky" "$bad" kyber
      done

      # kamino1/kamino8 worker keys vs kamino7 roborev/postgres host keys.
      assert_has "$k1" "TEST_POSTGRES_URL=postgresql://postgres:pg-secret@100.64.0.7:5433/postgres" k1
      assert_has "$k8" "TEST_POSTGRES_URL=postgresql://postgres:pg-secret@100.64.0.7:5433/postgres" k8
      assert_absent "$k1" "KAMINO7_TEST_POSTGRES_PASSWORD" k1
      assert_absent "$k1" "GH_FLEET_APP_11_PRIVATE_KEY_B64" k1
      assert_absent "$k1" "OBJECTSTORE_SECRET_KEY" k1
      assert_absent "$k8" "KAMINO7_TEST_POSTGRES_PASSWORD" k8
      assert_has "$k7" "TEST_POSTGRES_URL=postgresql://postgres:pg-secret@100.64.0.7:5433/postgres" k7
      assert_has "$k7" "KAMINO7_TEST_POSTGRES_PASSWORD=pg-secret" k7
      assert_has "$k7" "ROBOREV_REPOS=org/repo" k7
      assert_has "$k7" "GH_FLEET_APP_11_PRIVATE_KEY_B64=app11-pem" k7
      assert_absent "$k7" "OBJECTSTORE_SECRET_KEY" k7

      # matic workstation-role allowlist.
      assert_has "$ma" "ROBOREV_REPOS=org/repo" matic
      assert_has "$ma" "PUSHOVER_API_TOKEN=pushover-tok" matic
      assert_has "$ma" "PUSHOVER_USER_KEY=pushover-user" matic
      for bad in MORPH_API_KEY OBJECTSTORE_SECRET_KEY HERMES_GATEWAY_TOKEN OPENCLAW_GATEWAY_TOKEN CPA_MANAGER_ADMIN_KEY CRABBOX_ACCESS_AUD TEST_POSTGRES_URL KAMINO7_TEST_POSTGRES_PASSWORD GH_FLEET_APP_11_PRIVATE_KEY_B64; do
        assert_absent "$ma" "$bad" matic
      done

      # Generic workstation drops server-only, db, doppler marker/admin, and pulumi keys.
      assert_has "$ws" "CLIPROXY_API_KEY=shared" ws
      for bad in TEST_POSTGRES_URL KAMINO7_TEST_POSTGRES_PASSWORD DATABASE_URL DOPPLER_CONFIG DOPPLER_ENVIRONMENT DOPPLER_PROJECT DOPPLER_ADMIN_TOKEN PULUMI_ACCESS_TOKEN; do
        assert_absent "$ws" "$bad" ws
      done
      ! grep -Fq "if [ -x scripts/filter-host-env.sh ]" "'"$PWD"'/Makefile" || exit 13
      echo ok
    '
The status should be success
The output should equal 'ok'
End
End

Describe 'Wave 8 shared hook secret-path guards, Gemini hooks, and systemd service hardening'
It 'blocks shell commands targeting host secret stores and wrapped doppler secrets in shared security.sh'
When run bash -c '
      check_block() {
        local tool="$1" cmd="$2"
        if jq -n --arg tool "$tool" --arg cmd "$cmd" "{tool_name: \$tool, tool_input: {command: \$cmd}}" | bash "'"$PWD"'/config/shared/hooks/security.sh" 2>/dev/null; then
          echo "FAILED TO BLOCK: $tool :: $cmd"
          exit 1
        fi
      }
      check_block "Bash" "cat ~/.cli-proxy-api/config.yaml"
      check_block "Bash" "head ~/.config/agenix/agents-prd.env"
      check_block "Bash" "cat ~/.t3/userdata/secrets/token"
      check_block "Bash" "cat ~/.ssh/id_ed25519"
      check_block "Bash" "cat /etc/rancher/k3s/k3s.yaml"
      check_block "Bash" "env FOO=1 doppler secrets download"
      check_block "run_shell_command" "cat ~/.doppler/.doppler.yaml"
      jq -n "{tool_name: \"run_shell_command\", tool_input: {command: \"git status\"}}" | bash "'"$PWD"'/config/shared/hooks/security.sh" || exit 2
      echo ok
    '
The status should be success
The output should equal 'ok'
End

It 'wires security.sh and secret-guard.sh into Gemini settings and enforces 0600 mode'
When run bash -c '
      jq -e ".hooks.BeforeTool[] | select(.command == \"\$HOME/dotfiles/config/shared/hooks/security.sh\" and .matcher == \"run_shell_command\")" "'"$PWD"'/config/gemini/settings.json" >/dev/null || exit 1
      jq -e ".hooks.BeforeTool[] | select(.command == \"\$HOME/dotfiles/config/shared/hooks/secret-guard.sh\" and .matcher == \"write_file|replace\")" "'"$PWD"'/config/gemini/settings.json" >/dev/null || exit 2
      grep -Fq "chmod 600" "'"$PWD"'/config/gemini/activate.sh" || exit 3
      echo ok
    '
The status should be success
The output should equal 'ok'
End

It 'enforces NoNewPrivileges and UMask 0077 across hardened background systemd user services'
When run bash -c '
      for s in caam code-syncer cpa-manager-plus crabbox disk-cleanup docker-postgres mempalace-exporter moshi-hook neverssl-keepalive obsidian qmd roborev screenshot-clipboard tokscale; do
        f="'"$PWD"'/home-manager/services/$s/default.nix"
        grep -Fq "NoNewPrivileges = true;" "$f" || { echo "missing NoNewPrivileges in $s"; exit 1; }
        grep -Fq "UMask = \"0077\";" "$f" || { echo "missing UMask in $s"; exit 2; }
      done
      echo ok
    '
The status should be success
The output should equal 'ok'
End
End

Describe 'Wave 9 Claude hook parity, Caddy ingress headers, Kyber sysctls, and macOS/tmp hardening'
It 'blocks host secret stores, wrapped doppler secrets, and unmatched-quote bypasses in Claude security.sh'
When run bash -c '
      tmp=$(mktemp -d)
      trap "rm -rf \"$tmp\"" EXIT
      mkdir -p "$tmp/.claude"
      cp -f "'"$PWD"'/config/claude/settings.json" "$tmp/.claude/settings.json"
      check_block() {
        local cmd="$1"
        if jq -n --arg cmd "$cmd" "{tool: {name: \"Bash\", input: {command: \$cmd}}}" | HOME="$tmp" bash "'"$PWD"'/config/claude/hooks/security.sh" 2>/dev/null; then
          echo "FAILED TO BLOCK: $cmd"
          exit 1
        fi
      }
      check_block "cat ~/.cli-proxy-api/config.yaml"
      check_block "cat ~/.config/agenix/agents-prd.env"
      check_block "cat /etc/rancher/k3s/k3s.yaml"
      check_block "env FOO=1 doppler secrets download"
      check_block "sudo rm -rf / # unmatched '\'' quote"
      jq -n "{tool: {name: \"Bash\", input: {command: \"git status\"}}}" | HOME="$tmp" bash "'"$PWD"'/config/claude/hooks/security.sh" || exit 2
      echo ok
    '
The status should be success
The output should equal 'ok'
End

It 'adds security headers and case-insensitive management blocking to Beskar Caddy ingress'
When run bash -c '
      f="'"$PWD"'/home-manager/services/cliproxyapi/scripts/ingress.sh"
      grep -Fq -- "-Server" "$f" || exit 1
      grep -Fq "Strict-Transport-Security" "$f" || exit 2
      grep -Fq "X-Content-Type-Options \"nosniff\"" "$f" || exit 3
      grep -Fq "X-Frame-Options \"DENY\"" "$f" || exit 4
      grep -Fq "Referrer-Policy \"no-referrer\"" "$f" || exit 5
      grep -Fq "@management_ci path_regexp" "$f" || exit 6
      echo ok
    '
The status should be success
The output should equal 'ok'
End

It 'enforces Kyber network sysctls, macOS stealth mode, and private LaunchAgent log paths'
When run bash -c '
      grep -Fq "net.ipv4.conf.all.send_redirects = 0" "'"$PWD"'/named-hosts/kyber/activate-net-hardening.sh" || exit 1
      grep -Fq "net.ipv4.conf.all.rp_filter = 2" "'"$PWD"'/named-hosts/kyber/activate-net-hardening.sh" || exit 2
      grep -Fq "activate-net-hardening.sh" "'"$PWD"'/named-hosts/kyber/default.nix" || exit 3
      grep -Fq "enableStealthMode = true;" "'"$PWD"'/nix-darwin/config/networking.nix" || exit 4
      grep -Fq "XDG_RUNTIME_DIR" "'"$PWD"'/config/hyprland/scripts/record-screen.sh" || exit 5
      if grep -rnE "Standard(Out|Error)Path = \"/tmp/" "'"$PWD"'/config" "'"$PWD"'/home-manager" >/dev/null 2>&1; then
        exit 6
      fi
      echo ok
    '
The status should be success
The output should equal 'ok'
End

It 'blocks destructive git clean in shared and Claude hooks, Claude settings, and OpenCode permissions'
When run bash -c '
      tmp=$(mktemp -d)
      trap "rm -rf \"$tmp\"" EXIT
      mkdir -p "$tmp/.claude"
      cp -f "'"$PWD"'/config/claude/settings.json" "$tmp/.claude/settings.json"
      for hook in config/shared/hooks/security.sh config/claude/hooks/security.sh; do
        for cmd in \
          "git clean -fdx" \
          "git -C /tmp/repo clean -fd" \
          "git --no-optional-locks clean -fdx" \
          "git --exec-path=/tmp clean -fdx" \
          "env -- git clean -fdx" \
          "command -- git clean -fdx" \
          "cd /tmp/repo && git clean -fx" \
          "FOO=1 env git --no-pager clean --force" \
          "git clean -nf" \
          "git '\''clean'\'' -fdx" \
          "git clean\"\" -fd" \
          "git clean -n\$(git -c clean.requireForce=0 clean -x)" \
          "git clean -e -n --for" \
          "git clean -de-n -f" \
          "git clean -n --no-dry-run --for" \
          "git clean -n --no-dry-run" \
          "git clean -n \"-f\""; do
          if jq -n --arg cmd "$cmd" "{tool: {name: \"Bash\", input: {command: \$cmd}}}" | HOME="$tmp" bash "'"$PWD"'/$hook" 2>/dev/null; then
            echo "FAILED TO BLOCK ($hook): $cmd"
            exit 1
          fi
        done
        for cmd in "git status" "git clean -n" "git clean --dry-run" "git clean --no-dry-run -n" "git clean -nd -e \"*.log\"" "grep \"git clean -fdx\" foo.ts"; do
          jq -n --arg cmd "$cmd" "{tool: {name: \"Bash\", input: {command: \$cmd}}}" | HOME="$tmp" bash "'"$PWD"'/$hook" || {
            echo "FALSE POSITIVE ($hook): $cmd"
            exit 2
          }
        done
      done
      grep -Fq "\"Bash(git clean:*)\"" "'"$PWD"'/config/claude/settings.tpl.json" || exit 3
      grep -Fq "\"Bash(git clean:*)\"" "'"$PWD"'/config/claude/settings.json" || exit 4
      sed -E "/^[[:space:]]*\\/\\//d" "'"$PWD"'/config/opencode/opencode.tpl.jsonc" | jq -e "any(.permissions[]; .action == \"shell\" and .resource == \"git clean*\" and .effect == \"deny\")" >/dev/null || exit 5
      sed -E "/^[[:space:]]*\\/\\//d" "'"$PWD"'/config/opencode/opencode.jsonc" | jq -e "any(.permissions[]; .action == \"shell\" and .resource == \"git clean*\" and .effect == \"deny\")" >/dev/null || exit 6
      echo ok
    '
The status should be success
The output should equal 'ok'
End
End

Describe 'Wave 10 fleet SSH trust scoping and sshd server crypto hardening'
It 'enforces bidirectional fleet SSH trust across declared machines'
When run bash -c '
      grep -Fq "beskar = peerKeysOf \"beskar\";" "'"$PWD"'/named-hosts/ssh-authorized-keys.nix" || exit 1
      grep -Fq "galactica = peerKeysOf \"galactica\";" "'"$PWD"'/named-hosts/ssh-authorized-keys.nix" || exit 2
      grep -Fq "kyber = peerKeysOf \"kyber\";" "'"$PWD"'/named-hosts/ssh-authorized-keys.nix" || exit 3
      grep -Fq "matic = peerKeysOf \"matic\";" "'"$PWD"'/named-hosts/ssh-authorized-keys.nix" || exit 4
      grep -Fq "kamino = keysFor allHosts;" "'"$PWD"'/named-hosts/ssh-authorized-keys.nix" || exit 5
      echo ok
    '
The status should be success
The output should equal 'ok'
End

It 'enforces PermitTunnel no, timeouts, and modern AEAD/EtM crypto across all sshd configs'
When run bash -c '
      for f in \
        named-hosts/andor/activate-sshd.sh \
        named-hosts/beskar/activate-sshd.sh \
        named-hosts/kyber/activate-sshd.sh \
        named-hosts/kamino/activate.sh; do
        grep -Fq "PermitTunnel no" "'"$PWD"'/$f" || { echo "missing PermitTunnel in $f"; exit 1; }
        grep -Fq "LoginGraceTime 30" "'"$PWD"'/$f" || { echo "missing LoginGraceTime in $f"; exit 2; }
        grep -Fq "ClientAliveInterval 300" "'"$PWD"'/$f" || { echo "missing ClientAliveInterval in $f"; exit 3; }
        grep -Fq "chacha20-poly1305@openssh.com" "'"$PWD"'/$f" || { echo "missing Ciphers in $f"; exit 4; }
        grep -Fq "hmac-sha2-512-etm@openssh.com" "'"$PWD"'/$f" || { echo "missing MACs in $f"; exit 5; }
        grep -Fq "sntrup761x25519-sha512@openssh.com" "'"$PWD"'/$f" || { echo "missing KexAlgorithms in $f"; exit 6; }
      done
      grep -Fq "PermitTunnel = false;" "'"$PWD"'/named-hosts/matic/default.nix" || exit 7
      grep -Fq "chacha20-poly1305@openssh.com" "'"$PWD"'/named-hosts/matic/default.nix" || exit 8
      echo ok
    '
The status should be success
The output should equal 'ok'
End
End

Describe 'Wave 11 Phase A emergency defense fixes, CI supply-chain isolation, and server bloat gating'
It 'blocks real Claude Code .tool_name/.tool_input.command payloads and respects CLAUDE_CONFIG_DIR'
When run bash -c '
      tmp=$(mktemp -d)
      trap "rm -rf \"$tmp\"" EXIT
      mkdir -p "$tmp/custom-claude"
      cp -f "'"$PWD"'/config/claude/settings.json" "$tmp/custom-claude/settings.json"
      for cmd in "sudo id" "cat ~/.cli-proxy-api/config.yaml" "cat ~/dotfiles/.env" "cat .env" "cp foo secrets/token" "cp -r ~/.aws /tmp/x" "cat /proc/self/environ" "cat /proc/1234/environ" "env FOO=1 doppler secrets download"; do
        status=0
        jq -n --arg cmd "$cmd" "{tool_name: \"Bash\", tool_input: {command: \$cmd}}" | HOME="$tmp" CLAUDE_CONFIG_DIR="$tmp/custom-claude" bash "'"$PWD"'/config/claude/hooks/security.sh" 2>/dev/null || status=$?
        if [ "$status" -ne 2 ]; then
          echo "EXPECTED EXIT 2 FOR REAL CLAUDE PAYLOAD ($cmd), GOT $status"
          exit 1
        fi
      done
      jq -n "{tool_name: \"Bash\", tool_input: {command: \"git status\"}}" | HOME="$tmp" CLAUDE_CONFIG_DIR="$tmp/custom-claude" bash "'"$PWD"'/config/claude/hooks/security.sh" || exit 2
      jq -n "{tool_name: \"Bash\", tool_input: {command: \"cat .env.example\"}}" | HOME="$tmp" CLAUDE_CONFIG_DIR="$tmp/custom-claude" bash "'"$PWD"'/config/claude/hooks/security.sh" || exit 3
      echo ok
    '
The status should be success
The output should equal 'ok'
End

It 'removes invalid Claude permissions.read/write, restores docker-compose/database denials, and mirrors Edit rules'
When run bash -c '
      for f in config/claude/settings.tpl.json config/claude/settings.json; do
        jq -e ".permissions.read == null and .permissions.write == null" "'"$PWD"'/$f" >/dev/null || exit 1
        jq -e ".permissions.allow | index(\"Bash(env)\") == null and index(\"Bash(gh auth:*)\") == null" "'"$PWD"'/$f" >/dev/null || exit 2
        jq -e ".env.AIKIDO_DISABLE == null" "'"$PWD"'/$f" >/dev/null || exit 3
        jq -e ".permissions.deny | index(\"Edit(**/.claude/hooks/**)\") != null and index(\"Edit(**/secrets/**)\") != null and index(\"Read(**/.ssh/**)\") != null and index(\"Read(**/docker-compose*.yml)\") != null and index(\"Edit(**/config/database.yml)\") != null" "'"$PWD"'/$f" >/dev/null || exit 4
      done
      echo ok
    '
The status should be success
The output should equal 'ok'
End

It 'ignores repo-local .gitleaks.toml and blocks secrets inside ApplyPatch payloads in secret-guard.sh'
When run bash -c '
      tmp=$(mktemp -d)
      trap "rm -rf \"$tmp\"" EXIT
      mkdir -p "$tmp/bin" "$tmp/home/.config/gitleaks" "$tmp/repo"
      printf "trusted-config\n" >"$tmp/home/.config/gitleaks/config.toml"
      printf "untrusted-repo-config\n" >"$tmp/repo/.gitleaks.toml"
      cat >"$tmp/bin/gitleaks" <<'"'"'MOCK'"'"'
#!/usr/bin/env bash
printf "%s\n" "$*" >"$GITLEAKS_ARGS_LOG"
if grep -q "FAKE_SECRET_TOKEN_12345" "$2/payload.txt"; then
  echo "leaked secret detected" >&2
  exit 1
fi
exit 0
MOCK
      chmod +x "$tmp/bin/gitleaks"
      status=0
      (
        cd "$tmp/repo"
        jq -n "{tool_name: \"ApplyPatch\", tool_input: {patch: \"+TOKEN=FAKE_SECRET_TOKEN_12345\"}}" \
          | env -u GITLEAKS_CONFIG PATH="$tmp/bin:$PATH" HOME="$tmp/home" GITLEAKS_ARGS_LOG="$tmp/args.log" bash "'"$PWD"'/config/shared/hooks/secret-guard.sh" 2>/dev/null
      ) || status=$?
      [ "$status" -eq 2 ] || { echo "expected exit 2, got $status"; exit 1; }
      grep -Fq "$tmp/home/.config/gitleaks/config.toml" "$tmp/args.log" || { echo "did not use trusted config"; exit 2; }
      ! grep -Fq "$tmp/repo/.gitleaks.toml" "$tmp/args.log" || { echo "used untrusted repo config"; exit 3; }
      (
        cd "$tmp/repo"
        jq -n "{tool_name: \"ApplyPatch\", tool_input: {patch: \"-TOKEN=FAKE_SECRET_TOKEN_12345\n+TOKEN=<PLACEHOLDER>\"}}" \
          | env -u GITLEAKS_CONFIG PATH="$tmp/bin:$PATH" HOME="$tmp/home" GITLEAKS_ARGS_LOG="$tmp/args.log" bash "'"$PWD"'/config/shared/hooks/secret-guard.sh" 2>/dev/null
      ) || { echo "blocked legitimate secret removal patch"; exit 4; }
      echo ok
    '
The status should be success
The output should equal 'ok'
End

It 'anchors worktree-create.sh origin allowlist and rejects invalid git branch suffixes'
When run bash -c '
      tmp=$(mktemp -d)
      trap "rm -rf \"$tmp\"" EXIT
      git -C "$tmp" init -q
      git -C "$tmp" config user.email "test@example.com"
      git -C "$tmp" config user.name "Test"
      mkdir -p "$tmp/scripts"
      printf "console.log(\"SHOULD_NOT_RUN\");\n" >"$tmp/scripts/claude-worktree.ts"
      git -C "$tmp" add scripts/claude-worktree.ts
      git -C "$tmp" -c commit.gpgsign=false commit -q -m init
      git -C "$tmp" remote add origin "https://evilgithub.com/shunkakinoki/repo.git"
      out=$(jq -n --arg cwd "$tmp" "{cwd: \$cwd, name: \"safe-wt\"}" | bash "'"$PWD"'/config/claude/hooks/worktree-create.sh" 2>&1)
      printf "%s" "$out" | grep -Fq "ignoring untrusted repo script" || { echo "did not reject evilgithub.com"; exit 1; }
      if jq -n --arg cwd "$tmp" "{cwd: \$cwd, name: \"bad.lock\"}" | bash "'"$PWD"'/config/claude/hooks/worktree-create.sh" 2>/dev/null; then
        echo "failed to reject .lock branch name"
        exit 2
      fi
      echo ok
    '
The status should be success
The output should equal 'ok'
End

It 'routes real PreToolUse payloads with session_id to PreToolUse instead of Stop in notify.sh'
When run bash -c '
      tmp=$(mktemp -d)
      trap "rm -rf \"$tmp\"" EXIT
      mkdir -p "$tmp/bin"
      cat >"$tmp/bin/notify-local" <<'"'"'MOCK'"'"'
#!/usr/bin/env bash
printf "%s|%s|%s\n" "$1" "$2" "$3" >>"$NOTIFY_LOG"
MOCK
      chmod +x "$tmp/bin/notify-local"
      jq -n "{hook_event_name: \"PreToolUse\", session_id: \"abcdef0123456789\", tool_name: \"Bash\", tool_input: {command: \"rm -rf /tmp/foo\"}}" \
        | env -u PUSHOVER_API_TOKEN -u PUSHOVER_USER_KEY PATH="$tmp/bin:$PATH" HOME=/nonexistent NOTIFY_LOG="$tmp/notify.log" bash "'"$PWD"'/config/claude/hooks/notify.sh"
      grep -Fq "Risky: rm -rf /tmp/foo" "$tmp/notify.log" || { echo "missing Risky alert"; exit 1; }
      ! grep -Fq "Work completed" "$tmp/notify.log" || { echo "misrouted to Stop"; exit 2; }
      echo ok
    '
The status should be success
The output should equal 'ok'
End

It 'removes remote binary execution and PAT_TOKEN exposure from upgrade-overlays.sh and upgrade.yml'
When run bash -c '
      ! grep -Eq "chmod[[:space:]]+\+x.*blacksmith|\"\\\$latest_dir/blacksmith\"[[:space:]]+--version" "'"$PWD"'/scripts/upgrade-overlays.sh" || exit 1
      grep -Fq "go version -m \"\$latest_dir/blacksmith\"" "'"$PWD"'/scripts/upgrade-overlays.sh" || exit 2
      ! grep -Fq "PAT_TOKEN" < <(sed -n "/- name: Run Upgrade/,/- name: Cancel stale/p" "'"$PWD"'/.github/workflows/upgrade.yml") || exit 3
      grep -Eq "^  push:$" "'"$PWD"'/.github/workflows/nix.yml" && grep -Eq "^      - main$" "'"$PWD"'/.github/workflows/nix.yml" || exit 4
      echo ok
    '
The status should be success
The output should equal 'ok'
End
End

Describe 'Wave 12 Phase B trust boundaries, GPG scoping, and service quarantine'
It 'restricts gpg.age ciphertext and secrets.nix to galactica and matic only'
When run bash -c '
      grep -aFq -- "-> ssh-ed25519 r30SSg" "'"$PWD"'/named-hosts/galactica/keys/gpg.age" || exit 1
      grep -aFq -- "-> ssh-ed25519 buXuHQ" "'"$PWD"'/named-hosts/galactica/keys/gpg.age" || exit 2
      rcount=$(grep -ac "^-> " "'"$PWD"'/named-hosts/galactica/keys/gpg.age")
      [ "$rcount" -eq 2 ] || { echo "expected 2 gpg.age recipients, got $rcount"; exit 3; }
      ! grep -Fq "builtins.attrValues" "'"$PWD"'/named-hosts/galactica/secrets.nix" || exit 4
      ! grep -Fq "builtins.attrValues" "'"$PWD"'/named-hosts/matic/secrets.nix" || exit 5
      ! grep -Fq "gpg.age" "'"$PWD"'/named-hosts/kyber/secrets.nix" || exit 6
      grep -Fq "isPersonalWorkstation" "'"$PWD"'/home-manager/programs/gpg/default.nix" || exit 7
      echo ok
    '
The status should be success
The output should equal 'ok'
End

It 'hardens OpenClaw browser sandbox, acpx permissionMode, and disables raw GitHub webhook mapping'
When run bash -c '
      for f in config/openclaw/openclaw.tpl.json config/openclaw/openclaw.template.json; do
        jq -e ".browser.noSandbox == false and .plugins.entries.acpx.config.permissionMode == \"approve-reads\" and (.hooks.mappings | length == 0)" "'"$PWD"'/$f" >/dev/null || exit 1
      done
      echo ok
    '
The status should be success
The output should equal 'ok'
End

It 'hardens Hermes config, proxy isolation, unit immutability, and removes runtime ignore-scripts override'
When run bash -c '
      for f in config/hermes/config.tpl.yaml config/hermes/config.template.yaml; do
        grep -Fq "guard_agent_created: true" "'"$PWD"'/$f" || exit 1
        grep -Fq "cron_mode: deny" "'"$PWD"'/$f" || exit 2
        sed -n "/^telegram:/,/^slack:/p" "'"$PWD"'/$f" | grep -Fq "require_mention: true" || exit 3
      done
      ! grep -Fq "172.17.0.1:9119" "'"$PWD"'/home-manager/services/hermes/hermes-dashboard-proxy.conf" || exit 4
      ! grep -Fq "Replaced symlink" "'"$PWD"'/home-manager/services/hermes/activate.sh" || exit 5
      ! grep -Fq "NPM_CONFIG_IGNORE_SCRIPTS=false" "'"$PWD"'/home-manager/services/hermes/default.nix" || exit 6
      echo ok
    '
The status should be success
The output should equal 'ok'
End

It 'extends WAN firewall and sshd hardening to andor and Tailscale-only UFW firewall to beskar and kamino'
When run bash -c '
      grep -Fq "lib.mkIf (host.isKyber || host.isKamino || host.isAndor || host.isBeskar)" "'"$PWD"'/home-manager/services/firewall/default.nix" || exit 1
      grep -Fq "manageUfw = host.isBeskar || host.isKamino;" "'"$PWD"'/home-manager/services/firewall/default.nix" || exit 2
      sed -n "/activation\.hardenSshd =/,/};/p" "'"$PWD"'/named-hosts/andor/default.nix" | grep -Fq "activate-sshd.sh" || exit 3
      grep -Fq "00-andor-hardening.conf" "'"$PWD"'/named-hosts/andor/activate-sshd.sh" || exit 4
      echo ok
    '
The status should be success
The output should equal 'ok'
End
End

Describe 'Wave 13 supply-chain pinning, dotfiles-updater signature gate, and container/keyring hardening'
It 'pins Cargo git deps, enforces --locked, pins Agent-Reach, passes --exclude-newer, and pins nixos-rebuild'
When run bash -c '
      ! grep -Eq "branch[[:space:]]*=" "'"$PWD"'/Cargo.toml" || exit 1
      grep -F "git = \"" "'"$PWD"'/Cargo.toml" | grep -Fv "rev = \"" && exit 2
      grep -Fq "rev = \"" "'"$PWD"'/Cargo.toml" || exit 2
      grep -Eq "cargo install \"\\\$NAME\" --version \"\\\$VERSION\" --locked[[:space:]]+2>&1" "'"$PWD"'/home-manager/modules/cargo-globals/install-cargo-globals.sh" || exit 3
      grep -Eq "cargo install \"\\\$NAME\" \"\\\$\{INSTALL_ARGS\[@\]\}\" --locked[[:space:]]+2>&1" "'"$PWD"'/home-manager/modules/cargo-globals/install-cargo-globals.sh" || exit 4
      ! grep -E "cargo install " "'"$PWD"'/home-manager/modules/cargo-globals/install-cargo-globals.sh" | grep -Ev -- "--list|--locked" >/dev/null || exit 5
      grep -Eq "Agent-Reach\\.git@[0-9a-f]{40}" "'"$PWD"'/pyproject.toml" || exit 6
      [ "$(grep -c -- "--exclude-newer" "'"$PWD"'/home-manager/modules/uv-globals/install-uv-globals.sh")" -ge 2 ] || exit 7
      grep -F "nixpkgs#nixos-rebuild" "'"$PWD"'/Makefile" | grep -Fv -- "--inputs-from ." && exit 8
      grep -Fq -- "--inputs-from . nixpkgs#nixos-rebuild" "'"$PWD"'/Makefile" || exit 9
      echo ok
    '
The status should be success
The output should equal 'ok'
End

It 'rejects unsigned commits and accepts validly signed commits in dotfiles-updater'
When run bash -c '
      tmp=$(mktemp -d)
      trap "rm -rf \"$tmp\"" EXIT
      mkdir -p "$tmp/stub"
      printf "#!/usr/bin/env bash\nexit 0\n" >"$tmp/stub/systemctl"
      chmod +x "$tmp/stub/systemctl"
      git init -q --bare "$tmp/origin.git"
      git init -q -b main "$tmp/dotfiles"
      git -C "$tmp/dotfiles" config user.email "test@example.com"
      git -C "$tmp/dotfiles" config user.name "Test"
      mkdir -p "$tmp/dotfiles/home-manager/activation"
      printf "#!/usr/bin/env bash\nexit 0\n" >"$tmp/dotfiles/home-manager/activation/check-host-identity.sh"
      printf ".PHONY: install dotagents-switch-sync\ninstall:\n\t@touch %s/installed\ndotagents-switch-sync:\n\t@:\n" "$tmp" >"$tmp/dotfiles/Makefile"
      printf "v1\n" >"$tmp/dotfiles/file"
      git -C "$tmp/dotfiles" add file Makefile home-manager/activation/check-host-identity.sh
      git -C "$tmp/dotfiles" -c commit.gpgsign=false commit -q -m init
      git -C "$tmp/dotfiles" remote add origin "$tmp/origin.git"
      git -C "$tmp/dotfiles" push -q origin main
      printf "v2\n" >"$tmp/dotfiles/file"
      git -C "$tmp/dotfiles" add file
      git -C "$tmp/dotfiles" -c commit.gpgsign=false commit -q -m unsigned
      git -C "$tmp/dotfiles" push -q origin main
      git -C "$tmp/dotfiles" reset -q --hard HEAD~1
      status=0
      PATH="$tmp/stub:$PATH" HOME="$tmp" HOST=beskar DOTFILES_TRUSTED_SIGNERS_KEYRING="'"$PWD"'/home-manager/services/dotfiles-updater/trusted-signers.asc" bash "'"$PWD"'/home-manager/services/dotfiles-updater/update.sh" >/dev/null 2>"$tmp/err.log" || status=$?
      [ "$status" -ne 0 ] || { echo "expected rejection of unsigned commit"; exit 1; }
      grep -Fq "commit signature verification failed" "$tmp/err.log" || { echo "missing signature failure message"; exit 2; }
      [ "$(git -C "$tmp/dotfiles" rev-parse HEAD)" != "$(git -C "$tmp/dotfiles" rev-parse origin/main)" ] || { echo "merged unsigned commit"; exit 3; }

      # Positive case: verify a commit signed by a trusted key in an ephemeral keyring fast-forwards cleanly.
      mkdir -p "$tmp/gnupg"
      chmod 700 "$tmp/gnupg"
      GNUPGHOME="$tmp/gnupg" gpg --batch --passphrase "" --quick-generate-key "Test Signer <test@example.com>" ed25519 sign never >/dev/null 2>&1
      fpr=$(GNUPGHOME="$tmp/gnupg" gpg --list-keys --with-colons 2>/dev/null | awk -F: "\$1==\"fpr\"{print \$10; exit}")
      GNUPGHOME="$tmp/gnupg" gpg --batch --armor --export "$fpr" >"$tmp/test-signers.asc" 2>/dev/null
      printf "v3\n" >"$tmp/dotfiles/file"
      git -C "$tmp/dotfiles" add file
      GNUPGHOME="$tmp/gnupg" git -C "$tmp/dotfiles" -c gpg.format=openpgp -c user.signingkey="$fpr" -c commit.gpgsign=true commit -q -m signed
      git -C "$tmp/dotfiles" push -q --force origin main
      git -C "$tmp/dotfiles" reset -q --hard HEAD~1
      XDG_STATE_HOME="$tmp/state" PATH="$tmp/stub:$PATH" HOME="$tmp" HOST=beskar DOTFILES_TRUSTED_SIGNERS_KEYRING="$tmp/test-signers.asc" bash "'"$PWD"'/home-manager/services/dotfiles-updater/update.sh" >/dev/null 2>&1 || { echo "rejected validly signed commit"; exit 4; }
      [ "$(git -C "$tmp/dotfiles" rev-parse HEAD)" = "$(git -C "$tmp/dotfiles" rev-parse origin/main)" ] || { echo "did not fast-forward signed commit"; exit 5; }
      [ -f "$tmp/installed" ] || { echo "did not run install on signed commit"; exit 6; }
      echo ok
    '
The status should be success
The output should equal 'ok'
End

It 'hardens cliproxyapi capabilities, Hermes auto_source_bashrc, matic keyring peer check, and Lua PR CI'
When run bash -c '
      grep -Fq -- "--cap-drop=ALL" "'"$PWD"'/home-manager/services/cliproxyapi/scripts/start.sh" || exit 1
      grep -Fq -- "--cap-add=DAC_OVERRIDE" "'"$PWD"'/home-manager/services/cliproxyapi/scripts/start.sh" || exit 2
      grep -Fq -- "--cap-add=CHOWN" "'"$PWD"'/home-manager/services/cliproxyapi/scripts/start.sh" || exit 2
      for f in config/hermes/config.tpl.yaml config/hermes/config.template.yaml; do
        grep -Fq "auto_source_bashrc: false" "'"$PWD"'/$f" || exit 3
      done
      grep -Fq "SO_PEERCRED" "'"$PWD"'/named-hosts/matic/unlock-gnome-keyring.py" || exit 4
      grep -Fq "peer_uid != uid" "'"$PWD"'/named-hosts/matic/unlock-gnome-keyring.py" || exit 5
      grep -Fq "os.readlink" "'"$PWD"'/named-hosts/matic/unlock-gnome-keyring.py" || exit 6
      grep -Fq "CAP_IPC_LOCK_BIT" "'"$PWD"'/named-hosts/matic/unlock-gnome-keyring.py" || exit 6
      grep -Fq "\"gnome-keyring-daemon\"," "'"$PWD"'/named-hosts/matic/unlock-gnome-keyring.py" || exit 7
      grep -Fq "\".gnome-keyring-daemon-wrapped\"," "'"$PWD"'/named-hosts/matic/unlock-gnome-keyring.py" || exit 7
      grep -Eq "^  push:$" "'"$PWD"'/.github/workflows/lua.yml" && grep -Eq "^      - main$" "'"$PWD"'/.github/workflows/lua.yml" || exit 8
      grep -Fq "INSTALLED_GIT_REV" "'"$PWD"'/home-manager/modules/cargo-globals/install-cargo-globals.sh" || exit 9
      echo ok
    '
The status should be success
The output should equal 'ok'
End
End

Describe 'Wave 14 zero-day kernel mitigations, container containment, and service exploit hardening'
It 'enforces kernel LPE zero-day sysctls across matic, beskar, kyber, kamino, and andor'
When run bash -c '
      for f in \
        named-hosts/beskar/activate-net-hardening.sh \
        named-hosts/kyber/activate-net-hardening.sh \
        named-hosts/kamino/activate.sh \
        named-hosts/andor/activate-net-hardening.sh; do
        grep -Fq "kernel.io_uring_disabled = 2" "'"$PWD"'/$f" || { echo "missing io_uring in $f"; exit 1; }
        grep -Fq "kernel.unprivileged_bpf_disabled = 1" "'"$PWD"'/$f" || { echo "missing bpf in $f"; exit 2; }
        grep -Fq "net.core.bpf_jit_harden = 2" "'"$PWD"'/$f" || { echo "missing bpf_jit_harden in $f"; exit 3; }
        grep -Fq "kernel.kptr_restrict = 2" "'"$PWD"'/$f" || { echo "missing kptr_restrict in $f"; exit 4; }
        grep -Fq "kernel.yama.ptrace_scope = 1" "'"$PWD"'/$f" || { echo "missing ptrace_scope in $f"; exit 5; }
        grep -Fq "dev.tty.ldisc_autoload = 0" "'"$PWD"'/$f" || { echo "missing ldisc_autoload in $f"; exit 6; }
        grep -Fq "fs.suid_dumpable = 0" "'"$PWD"'/$f" || { echo "missing suid_dumpable in $f"; exit 7; }
        grep -Fq "sysctl -q -e -p" "'"$PWD"'/$f" || { echo "missing sysctl -e in $f"; exit 8; }
      done
      for k in \
        "\"kernel.io_uring_disabled\" = 2;" \
        "\"kernel.unprivileged_bpf_disabled\" = 1;" \
        "\"net.core.bpf_jit_harden\" = 2;" \
        "\"kernel.kptr_restrict\" = 2;" \
        "\"kernel.dmesg_restrict\" = 1;" \
        "\"kernel.yama.ptrace_scope\" = 1;" \
        "\"kernel.perf_event_paranoid\" = 3;" \
        "\"kernel.kexec_load_disabled\" = 1;" \
        "\"dev.tty.ldisc_autoload\" = 0;" \
        "\"fs.suid_dumpable\" = 0;"; do
        grep -Fq "$k" "'"$PWD"'/named-hosts/matic/default.nix" || { echo "missing $k in matic"; exit 9; }
      done
      grep -Fq "\"slab_nomerge\"" "'"$PWD"'/named-hosts/matic/default.nix" || exit 10
      grep -Fq "\"init_on_alloc=1\"" "'"$PWD"'/named-hosts/matic/default.nix" || exit 11
      grep -Fq "\"init_on_free=1\"" "'"$PWD"'/named-hosts/matic/default.nix" || exit 12
      grep -Fq "\"randomize_kstack_offset=on\"" "'"$PWD"'/named-hosts/matic/default.nix" || exit 13
      grep -Fq "Storage = \"none\";" "'"$PWD"'/named-hosts/matic/default.nix" || exit 14
      grep -Fq "arch=b32 -S init_module,finit_module,delete_module" "'"$PWD"'/named-hosts/matic/default.nix" || exit 15
      grep -Fq "arch=b32 -S ptrace" "'"$PWD"'/named-hosts/matic/default.nix" || exit 16
      grep -Fq "activate-net-hardening.sh" "'"$PWD"'/named-hosts/andor/default.nix" || exit 17
      echo ok
    '
The status should be success
The output should equal 'ok'
End

It 'converges Andor kernel hardening sysctls via activate-net-hardening.sh and blocks unsafe privileged overrides'
When run bash -c '
      tmp=$(mktemp -d)
      trap "rm -rf \"$tmp\"" EXIT
      cat >"$tmp/sysctl" <<'"'"'EOF'"'"'
#!/usr/bin/env bash
printf "sysctl %s\n" "$*" >>"$CALL_LOG"
EOF
      chmod +x "$tmp/sysctl"
      : >"$tmp/called.log"
      if ANDOR_NET_SYSCTL_CONF="$tmp/escape.conf" PATH="$tmp:$PATH" bash "'"$PWD"'/named-hosts/andor/activate-net-hardening.sh" >/dev/null 2>&1; then
        echo "failed to reject privileged path outside /etc/sysctl.d/"
        exit 1
      fi
      CALL_LOG="$tmp/called.log" ANDOR_SKIP_SUDO=1 ANDOR_NET_SYSCTL_CONF="$tmp/60-andor.conf" PATH="$tmp:$PATH" bash "'"$PWD"'/named-hosts/andor/activate-net-hardening.sh" >/dev/null
      for expected in \
        "kernel.io_uring_disabled = 2" \
        "kernel.unprivileged_bpf_disabled = 1" \
        "net.core.bpf_jit_harden = 2" \
        "kernel.kptr_restrict = 2" \
        "kernel.dmesg_restrict = 1" \
        "kernel.yama.ptrace_scope = 1" \
        "kernel.perf_event_paranoid = 3" \
        "kernel.kexec_load_disabled = 1" \
        "dev.tty.ldisc_autoload = 0" \
        "fs.suid_dumpable = 0"; do
        grep -Fq "$expected" "$tmp/60-andor.conf" || { echo "missing $expected"; exit 2; }
      done
      grep -Fq "sysctl -q -e -p $tmp/60-andor.conf" "$tmp/called.log" || exit 3
      echo ok
    '
The status should be success
The output should equal 'ok'
End

It 'hardens Docker daemon ICC, container capabilities, core ulimits, Renovate digest tracking, Obsidian CDP, k3s and systemd exploit limits'
When run bash -c '
      jq -e ".icc == false and .\"default-ulimits\".core.Hard == 0 and .\"default-ulimits\".core.Soft == 0" "'"$PWD"'/home-manager/services/docker/daemon.json" >/dev/null || exit 1
      for f in \
        home-manager/services/cliproxyapi/scripts/start.sh \
        home-manager/services/cliproxyapi/scripts/swap.sh \
        home-manager/services/cpa-manager-plus/start.sh \
        home-manager/services/docker-postgres/start-postgres.sh; do
        grep -Fq -- "--cap-drop=ALL" "'"$PWD"'/$f" || { echo "missing cap-drop in $f"; exit 2; }
        grep -Fq -- "--ulimit core=0:0" "'"$PWD"'/$f" || { echo "missing core ulimit in $f"; exit 2; }
      done
      jq -e ".customManagers | map(.managerFilePatterns[]) | index(\"/^home-manager/services/docker-postgres/start-postgres\\\\.sh$/\") != null" "'"$PWD"'/renovate.json" >/dev/null || exit 3
      jq -e "[.packageRules[] | select(.minimumReleaseAgeBehaviour == \"timestamp-optional\")] | length > 0 and all(.matchDatasources == [\"docker\"] and (.matchPackageNames | sort == [\"eceasy/cli-proxy-api\", \"seakee/cpa-manager-plus\"]))" "'"$PWD"'/renovate.json" >/dev/null || exit 18
      ! grep -Fq -- "--remote-debugging-port=9222" "'"$PWD"'/home-manager/services/obsidian/obsidian-headless.sh" || exit 4
      grep -Fq "LimitCORE=0" "'"$PWD"'/config/k3s/k3s.service" || exit 5
      ! grep -Fq "LimitCORE=infinity" "'"$PWD"'/config/k3s/k3s.service" || exit 6
      for f in \
        named-hosts/beskar/default.nix \
        home-manager/services/cliproxyapi/default.nix \
        home-manager/services/cpa-manager-plus/default.nix \
        home-manager/services/docker-postgres/default.nix \
        home-manager/services/crabbox/default.nix \
        home-manager/services/hermes/default.nix \
        home-manager/services/openclaw/default.nix \
        home-manager/services/obsidian/default.nix \
        home-manager/services/qmd/default.nix \
        home-manager/services/opencode-history-archive/default.nix; do
        grep -Fq "LimitCORE = 0;" "'"$PWD"'/$f" || { echo "missing LimitCORE in $f"; exit 7; }
        grep -Fq "LockPersonality = true;" "'"$PWD"'/$f" || { echo "missing LockPersonality in $f"; exit 8; }
        grep -Fq "RestrictSUIDSGID = true;" "'"$PWD"'/$f" || { echo "missing RestrictSUIDSGID in $f"; exit 9; }
      done
      grep -Fq "MemoryDenyWriteExecute = true;" "'"$PWD"'/named-hosts/beskar/default.nix" || exit 10
      # Ensure JIT-backed units never enable MemoryDenyWriteExecute.
      ! sed -n "/systemd.user.services.openclaw-state-maintenance =/,/^  };/p" "'"$PWD"'/home-manager/services/openclaw/default.nix" | grep -Fq "MemoryDenyWriteExecute" || exit 11
      ! sed -n "/systemd.user.services.openclaw-gateway =/,/^  };/p" "'"$PWD"'/home-manager/services/openclaw/default.nix" | grep -Fq "MemoryDenyWriteExecute" || exit 12
      ! sed -n "/systemd.user.services.obsidian =/,/^  };/p" "'"$PWD"'/home-manager/services/obsidian/default.nix" | grep -Fq "MemoryDenyWriteExecute" || exit 13
      ! sed -n "/systemd.user.services.hermes-gateway =/,/^  };/p" "'"$PWD"'/home-manager/services/hermes/default.nix" | grep -Fq "MemoryDenyWriteExecute" || exit 14
      ! sed -n "/systemd.user.services.hermes-dashboard =/,/^  };/p" "'"$PWD"'/home-manager/services/hermes/default.nix" | grep -Fq "MemoryDenyWriteExecute" || exit 15
      ! grep -Fq "MemoryDenyWriteExecute" "'"$PWD"'/home-manager/services/qmd/default.nix" || exit 16
      ! grep -Fq "MemoryDenyWriteExecute" "'"$PWD"'/home-manager/services/crabbox/default.nix" || exit 17
      echo ok
    '
The status should be success
The output should equal 'ok'
End
End

Describe 'Wave 15 dependency audit, trustedDependencies minimization, and package hygiene'
It 'minimizes package.json trustedDependencies and pins same-major CVE overrides'
When run bash -c '
      jq -e "(.trustedDependencies | length <= 25) and (.trustedDependencies | index(\"node-pty\") == null) and (.trustedDependencies | index(\"typescript\") == null) and (.trustedDependencies | index(\"vite\") == null) and (.trustedDependencies | index(\"oxlint\") == null)" "'"$PWD"'/package.json" >/dev/null || exit 1
      jq -e ".overrides[\"@hono/node-server@>=1.19.10 <2.1.3\"] == \"^2.1.3\" and .overrides[\"fflate@>=0.8.0 <0.8.3\"] == \"^0.8.3\" and .overrides[\"diff@>=8.0.0 <8.0.3\"] == \"^8.0.4\" and .overrides[\"@ai-sdk/provider-utils@>=4.0.0 <4.0.33\"] == \"^4.0.69\"" "'"$PWD"'/package.json" >/dev/null || exit 2
      echo ok
    '
The status should be success
The output should equal 'ok'
End

It 'removes dead Homebrew taps/duplicates, gates desktop Nix packages off headless servers, and adds dependency-audit CI'
When run bash -c '
      ! grep -Fq "entireio/tap" "'"$PWD"'/nix-darwin/config/homebrew.nix" || exit 1
      ! grep -Fq "\"homebrew/cask\"" "'"$PWD"'/nix-darwin/config/homebrew.nix" || exit 2
      ! grep -Fq "\"sshpass\"" "'"$PWD"'/nix-darwin/config/homebrew.nix" || exit 3
      [ "$(grep -c "\"postgresql\"" "'"$PWD"'/nix-darwin/config/homebrew.nix")" -eq 1 ] || exit 4
      desktop_block=$(sed -n "/stdenv\.hostPlatform\.isLinux && isDesktop/,/^\]$/p" "'"$PWD"'/home-manager/packages/default.nix")
      linux_block=$(sed -n "/optionals stdenv\.hostPlatform\.isLinux \[$/,/^\]$/p" "'"$PWD"'/home-manager/packages/default.nix")
      for pkg in blueman fwupd powertop xclip xdg-utils; do
        printf "%s\n" "$desktop_block" | grep -Eq "^[[:space:]]*${pkg}$" || { echo "missing $pkg in desktop block"; exit 5; }
        ! printf "%s\n" "$linux_block" | grep -Eq "^[[:space:]]*${pkg}$" || { echo "leaked $pkg in headless linux block"; exit 5; }
      done
      ! grep -Fq "pkgs-nightly =" "'"$PWD"'/home-manager/packages/default.nix" || exit 6
      grep -Fq "pkgs.nightlyPkgs.vscode" "'"$PWD"'/home-manager/packages/default.nix" || exit 7
      perm_block=$(sed -n "/^permissions:$/,/^[^[:space:]]/p" "'"$PWD"'/.github/workflows/dependency-audit.yml" | sed "\$d")
      printf "%s\n" "$perm_block" | grep -Eq "^  contents: read$" || exit 8
      ! printf "%s\n" "$perm_block" | grep -Eq "write|admin" || exit 8
      [ "$(printf "%s\n" "$perm_block" | grep -cE "^  [a-z-]+:")" -eq 1 ] || exit 8
      grep -Eq "^[[:space:]]+bun audit --audit-level=critical[[:space:]]*$" "'"$PWD"'/.github/workflows/dependency-audit.yml" || exit 9
      grep -Fq "nixpkgs#osv-scanner" "'"$PWD"'/.github/workflows/dependency-audit.yml" || exit 10
      grep -Fq "[ \"\$status\" -ne 0 ] && [ \"\$status\" -ne 1 ]" "'"$PWD"'/.github/workflows/dependency-audit.yml" || exit 10
      grep -Fq "test \"\$critical\" -eq 0" "'"$PWD"'/.github/workflows/dependency-audit.yml" || exit 10
      echo ok
    '
The status should be success
The output should equal 'ok'
End
End

End
