#!/usr/bin/env bash
# shellcheck disable=SC2329,SC2016

Describe 'home-manager/modules/dotenv/print-env-file.sh'
SCRIPT="$PWD/home-manager/modules/dotenv/print-env-file.sh"

setup() {
  TEST_HOME="$(mktemp -d)"
  export TEST_HOME
}
cleanup() {
  rm -rf "$TEST_HOME"
  unset TEST_HOME
}
Before 'setup'
After 'cleanup'

print_env() {
  printf '%s\n' "$1" >"$TEST_HOME/env"
  DOTFILES_ENV_FILE="$TEST_HOME/env" HOME="$TEST_HOME" sh "$SCRIPT"
}

Describe 'script properties'
It 'uses sh shebang'
When run bash -c "head -1 '$SCRIPT'"
The output should include '#!/usr/bin/env sh'
End

It 'passes sh syntax check'
When run bash -c "sh -n '$SCRIPT'"
The status should be success
End
End

Describe 'parsing'
It 'prints a plain assignment'
When call print_env 'AMP_API_KEY=amp-value'
The output should equal 'AMP_API_KEY=amp-value'
End

It 'strips double quotes'
When call print_env 'OPENCODE_API_KEY="sk-quoted"'
The output should equal 'OPENCODE_API_KEY=sk-quoted'
End

It 'strips single quotes'
When call print_env "OPENCODE_API_KEY='sk-single'"
The output should equal 'OPENCODE_API_KEY=sk-single'
End

It 'strips an export prefix'
When call print_env 'export AMP_API_KEY=exported'
The output should equal 'AMP_API_KEY=exported'
End

It 'keeps values containing spaces'
When call print_env 'AMP_API_KEY="two words"'
The output should equal 'AMP_API_KEY=two words'
End

It 'keeps equals signs inside the value'
When call print_env 'AMP_API_KEY=a=b'
The output should equal 'AMP_API_KEY=a=b'
End

It 'trims surrounding whitespace'
When call print_env '  AMP_API_KEY = spaced  '
The output should equal 'AMP_API_KEY=spaced'
End

It 'skips comments'
When call print_env '# AMP_API_KEY=commented'
The output should equal ''
End

It 'skips lines without an assignment'
When call print_env 'not-an-assignment'
The output should equal ''
End

It 'skips keys that are not identifiers'
When call print_env 'AMP-API-KEY=dashed'
The output should equal ''
End

It 'prints every valid line'
When call print_env 'AMP_API_KEY=amp
# comment
OPENCODE_API_KEY=opencode'
The line 1 of output should equal 'AMP_API_KEY=amp'
The line 2 of output should equal 'OPENCODE_API_KEY=opencode'
End

It 'drops the config markers that doppler secrets download adds'
When call print_env 'DOPPLER_PROJECT=dotfiles
DOPPLER_CONFIG=prd
DOPPLER_ENVIRONMENT=prd
CLIPROXY_API_KEY=cliproxy-value'
The output should equal 'CLIPROXY_API_KEY=cliproxy-value'
End

It 'filters out upstream OpenRouter and daemon-only keys while keeping other vars'
When call print_env 'CLIPROXY_API_KEY=cliproxy-value
OPENROUTER_API_KEY=or-val
OPENROUTER_BYOK_API_KEY=or-byok
OPENROUTER_BILLING_MANAGEMENT_KEY=or-mgmt
export OPENROUTER_API_KEY=or-exported
CLOUDFLARE_AI_GATEWAY_TOKEN=cf-aig-token
export CLOUDFLARE_AI_GATEWAY_TOKEN=cf-aig-exported
CLIPROXY_MANAGEMENT_PASSWORD=mgmt-pass
CLIPROXY_MANAGEMENT_KEY=mgmt-key
CPA_MANAGER_ADMIN_KEY=cpa-admin
OBJECTSTORE_ACCESS_KEY=obj-ak
OBJECTSTORE_SECRET_KEY=obj-sk
ALIYUN_TOKEN_PLAN_API_KEY=aliyun-key
VERBOO_API_KEY=verboo-key
SURPLUS_API_KEY=surplus-key
SURPLUS_API_KEYS=surplus-csv
SURPLUS_API_KEY_2=surplus-2
SURPLUS_BULK_API_KEYS=surplus-bulk
SURPLUS_BULK_API_KEY_2=surplus-bulk-2
SURPLUS_BULK_PRIMARY_API_KEY=surplus-pri
SURPLUS_BULK_PRIMARY_API_KEYS=surplus-pri-csv
SURPLUS_BULK_PRIMARY_API_KEY_2=surplus-pri-2
SURPLUS_UNTRUSTED_API_KEY=surplus-untrusted
SURPLUS_UNTRUSTED_API_KEYS=surplus-untrusted-csv
SURPLUS_UNTRUSTED_API_KEY_2=surplus-untrusted-2
SURPLUS_UNTRUSTED_MIN98_API_KEY=surplus-untrusted-min98
SURPLUS_UNTRUSTED_MIN98_API_KEYS=surplus-untrusted-min98-csv
SURPLUS_UNTRUSTED_MIN98_API_KEY_2=surplus-untrusted-min98-2
SURPLUS_UNTRUSTED_MIN97_API_KEY=surplus-untrusted-min97
SURPLUS_UNTRUSTED_MIN97_API_KEYS=surplus-untrusted-min97-csv
SURPLUS_UNTRUSTED_MIN97_API_KEY_2=surplus-untrusted-min97-2
SURPLUS_UNTRUSTED_MIN96_API_KEY=surplus-untrusted-min96
SURPLUS_UNTRUSTED_MIN96_API_KEYS=surplus-untrusted-min96-csv
SURPLUS_UNTRUSTED_MIN96_API_KEY_2=surplus-untrusted-min96-2
SURPLUS_DEEPSEEK_API_KEYS=surplus-ds
SURPLUS_DEEPSEEK_API_KEY_2=surplus-ds-2
SURPLUS_BILLING_API_KEY=surplus-bill
SURPLUS_BILLING_API_KEYS=surplus-bill-csv
SURPLUS_BILLING_API_KEY_2=surplus-bill-2
BOUNDLESS_API_KEY=boundless-key
BOUNDLESS_API_KEYS=boundless-csv
BOUNDLESS_API_KEY_2=boundless-2
HERMES_GATEWAY_TOKEN=hermes-gw
OPENCLAW_GATEWAY_TOKEN=openclaw-gw
OPENCLAW_HOOKS_TOKEN=openclaw-hooks
GH_FLEET_APP_BOT_PRIVATE_KEY_B64=pem-b64
AMP_API_KEY=amp-value'
The line 1 of output should equal 'CLIPROXY_API_KEY=cliproxy-value'
The line 2 of output should equal 'AMP_API_KEY=amp-value'
The lines of output should equal 2
End

It 'filters out BOT_ACCOUNT_* mailbox credentials while keeping other vars'
When call print_env 'CLIPROXY_API_KEY=cliproxy-value
BOT_ACCOUNT_SERVICE_01_EMAIL=team+service-01@example.com
BOT_ACCOUNT_SERVICE_01_PASSWORD=bot-password
export BOT_ACCOUNT_SERVICE_02_PASSWORD=bot-password-2
AMP_API_KEY=amp-value'
The line 1 of output should equal 'CLIPROXY_API_KEY=cliproxy-value'
The line 2 of output should equal 'AMP_API_KEY=amp-value'
The lines of output should equal 2
End
End

Describe 'candidate resolution'
It 'falls back to $HOME/dotfiles/.env'
When run bash -c "mkdir -p '$TEST_HOME/dotfiles' && printf 'AMP_API_KEY=from-dotfiles\n' >'$TEST_HOME/dotfiles/.env' && HOME='$TEST_HOME' sh '$SCRIPT'"
The output should equal 'AMP_API_KEY=from-dotfiles'
End

It 'falls back to $HOME/.env'
When run bash -c "printf 'AMP_API_KEY=from-home\n' >'$TEST_HOME/.env' && HOME='$TEST_HOME' sh '$SCRIPT'"
The output should equal 'AMP_API_KEY=from-home'
End

It 'succeeds when no env file exists'
When run bash -c "HOME='$TEST_HOME' sh '$SCRIPT'"
The status should be success
The output should equal ''
End
End
End
