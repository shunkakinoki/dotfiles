# shellcheck shell=bash disable=SC2016
Describe 'Herdr server environment'
SCRIPT="$PWD/home-manager/services/herdr/start.sh"
PACKAGE_CONFIG="$PWD/home-manager/packages/default.nix"
SERVICE_CONFIG="$PWD/home-manager/services/herdr/default.nix"
HERDR_CONFIG="$PWD/config/herdr/default.nix"
HOMEBREW_CONFIG="$PWD/nix-darwin/config/homebrew.nix"

setup() {
  TEMP_HOME=$(mktemp -d)
  mkdir -p "$TEMP_HOME/dotfiles" "$TEMP_HOME/.config/shell"
  cp -f home-manager/modules/dotenv/load-env-file.sh home-manager/modules/dotenv/print-env-file.sh "$TEMP_HOME/.config/shell/"
  cat >"$TEMP_HOME/dotfiles/.env" <<'ENV'
HERDR_TEST_VALUE="value with spaces"
HERDR_TEST_LITERAL=$(touch should-not-exist)
ENV
  cat >"$TEMP_HOME/herdr" <<'CLI'
#!/usr/bin/env bash
printf '%s\n' "$HERDR_TEST_VALUE" "$HERDR_TEST_LITERAL" "$*"
CLI
  chmod +x "$TEMP_HOME/herdr"
}

cleanup() {
  rm -rf "$TEMP_HOME"
}

Before 'setup'
After 'cleanup'

It 'loads values through the shared parser without evaluating shell expressions'
When run env -u DOTFILES_ENV_FILE -u HM_PRINT_ENV_FILE HOME="$TEMP_HOME" bash "$SCRIPT" "$TEMP_HOME/herdr"
The status should be success
The line 1 of output should equal 'value with spaces'
# shellcheck disable=SC2016
The line 2 of output should equal '$(touch should-not-exist)'
The line 3 of output should equal 'server'
End

It 'scrubs daemon-only secrets inherited from systemd EnvironmentFile'
cat >"$TEMP_HOME/herdr-check" <<'CLI'
#!/usr/bin/env bash
printf 'or=%s cf=%s mgmt=%s obj=%s app=%s sp=%s sps=%s sp2=%s m98=%s m98s=%s m98_2=%s m97=%s m97s=%s m97_2=%s su=%s sus=%s su2=%s um98=%s um98s=%s um98_2=%s um97=%s um97s=%s um97_2=%s bot=%s ok=%s\n' \
  "${OPENROUTER_API_KEY:-unset}" \
  "${CLOUDFLARE_AI_GATEWAY_TOKEN:-unset}" \
  "${CLIPROXY_MANAGEMENT_PASSWORD:-unset}" \
  "${OBJECTSTORE_SECRET_KEY:-unset}" \
  "${GH_FLEET_APP_TEST_PRIVATE_KEY_B64:-unset}" \
  "${SURPLUS_BULK_PRIMARY_API_KEY:-unset}" \
  "${SURPLUS_BULK_PRIMARY_API_KEYS:-unset}" \
  "${SURPLUS_BULK_PRIMARY_API_KEY_2:-unset}" \
  "${SURPLUS_BULK_MIN98_API_KEY:-unset}" \
  "${SURPLUS_BULK_MIN98_API_KEYS:-unset}" \
  "${SURPLUS_BULK_MIN98_API_KEY_2:-unset}" \
  "${SURPLUS_BULK_MIN97_API_KEY:-unset}" \
  "${SURPLUS_BULK_MIN97_API_KEYS:-unset}" \
  "${SURPLUS_BULK_MIN97_API_KEY_2:-unset}" \
  "${SURPLUS_UNTRUSTED_API_KEY:-unset}" \
  "${SURPLUS_UNTRUSTED_API_KEYS:-unset}" \
  "${SURPLUS_UNTRUSTED_API_KEY_2:-unset}" \
  "${SURPLUS_UNTRUSTED_MIN98_API_KEY:-unset}" \
  "${SURPLUS_UNTRUSTED_MIN98_API_KEYS:-unset}" \
  "${SURPLUS_UNTRUSTED_MIN98_API_KEY_2:-unset}" \
  "${SURPLUS_UNTRUSTED_MIN97_API_KEY:-unset}" \
  "${SURPLUS_UNTRUSTED_MIN97_API_KEYS:-unset}" \
  "${SURPLUS_UNTRUSTED_MIN97_API_KEY_2:-unset}" \
  "${BOT_ACCOUNT_SERVICE_01_PASSWORD:-unset}" \
  "${HERDR_TEST_VALUE:-unset}"
CLI
chmod +x "$TEMP_HOME/herdr-check"
When run env -u DOTFILES_ENV_FILE -u HM_PRINT_ENV_FILE \
  HOME="$TEMP_HOME" \
  OPENROUTER_API_KEY=leaked-or \
  CLOUDFLARE_AI_GATEWAY_TOKEN=leaked-cf \
  CLIPROXY_MANAGEMENT_PASSWORD=leaked-mgmt \
  OBJECTSTORE_SECRET_KEY=leaked-obj \
  GH_FLEET_APP_TEST_PRIVATE_KEY_B64=leaked-pem \
  SURPLUS_BULK_PRIMARY_API_KEY=leaked-sp \
  SURPLUS_BULK_PRIMARY_API_KEYS=leaked-sps \
  SURPLUS_BULK_PRIMARY_API_KEY_2=leaked-sp2 \
  SURPLUS_BULK_MIN98_API_KEY=leaked-a \
  SURPLUS_BULK_MIN98_API_KEYS=leaked-b \
  SURPLUS_BULK_MIN98_API_KEY_2=leaked-c \
  SURPLUS_BULK_MIN97_API_KEY=leaked-d \
  SURPLUS_BULK_MIN97_API_KEYS=leaked-e \
  SURPLUS_BULK_MIN97_API_KEY_2=leaked-f \
  SURPLUS_UNTRUSTED_API_KEY=leaked-su \
  SURPLUS_UNTRUSTED_API_KEYS=leaked-sus \
  SURPLUS_UNTRUSTED_API_KEY_2=leaked-su2 \
  SURPLUS_UNTRUSTED_MIN98_API_KEY=leaked-g \
  SURPLUS_UNTRUSTED_MIN98_API_KEYS=leaked-h \
  SURPLUS_UNTRUSTED_MIN98_API_KEY_2=leaked-i \
  SURPLUS_UNTRUSTED_MIN97_API_KEY=leaked-j \
  SURPLUS_UNTRUSTED_MIN97_API_KEYS=leaked-k \
  SURPLUS_UNTRUSTED_MIN97_API_KEY_2=leaked-l \
  BOT_ACCOUNT_SERVICE_01_PASSWORD=leaked-bot \
  bash "$SCRIPT" "$TEMP_HOME/herdr-check"
The status should be success
The output should equal 'or=unset cf=unset mgmt=unset obj=unset app=unset sp=unset sps=unset sp2=unset m98=unset m98s=unset m98_2=unset m97=unset m97s=unset m97_2=unset su=unset sus=unset su2=unset um98=unset um98s=unset um98_2=unset um97=unset um97s=unset um97_2=unset bot=unset ok=value with spaces'
End

Describe 'Herdr package ownership'
It 'keeps Herdr in the Nix Home Manager package set'
When run grep -Fx '  pkgs.llm-agents.herdr' "$PACKAGE_CONFIG"
The output should include '  pkgs.llm-agents.herdr'
End

It 'does not declare Herdr as a Homebrew formula'
When run grep -Fx '      "herdr"' "$HOMEBREW_CONFIG"
The status should not be success
End

It 'launches the Nix-backed Herdr package on Darwin'
When run grep -F 'herdrBin = "${pkgs.llm-agents.herdr}/bin/herdr";' "$SERVICE_CONFIG"
The output should include 'herdrBin = "${pkgs.llm-agents.herdr}/bin/herdr";'
End

It 'exports the managed Herdr binary to hooks and services'
When run grep -F 'HERDR_BIN_PATH = herdrBin;' "$SERVICE_CONFIG"
The output should include 'HERDR_BIN_PATH = herdrBin;'
End

It 'exports the managed Herdr binary to interactive hooks'
When run grep -F 'home.sessionVariables.HERDR_BIN_PATH = "${pkgs.llm-agents.herdr}/bin/herdr";' "$HERDR_CONFIG"
The output should include 'home.sessionVariables.HERDR_BIN_PATH = "${pkgs.llm-agents.herdr}/bin/herdr";'
End
End
End
