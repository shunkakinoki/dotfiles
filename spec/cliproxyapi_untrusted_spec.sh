#!/usr/bin/env bash
# shellcheck disable=SC2329,SC2016

Describe 'cliproxyapi-untrusted'
SCRIPT="$PWD/home-manager/services/cliproxyapi/scripts/untrusted-start.sh"
TEMPLATE_SRC="$PWD/config/cliproxyapi/config.untrusted.template.yaml"

setup() {
  TEMP_HOME=$(mktemp -d)
  mkdir -p "$TEMP_HOME/.cli-proxy-api-untrusted" "$TEMP_HOME/dotfiles"
  cp "$TEMPLATE_SRC" "$TEMP_HOME/.cli-proxy-api-untrusted/config.template.yaml"
}

cleanup() {
  rm -rf "$TEMP_HOME"
}

Before 'setup'
After 'cleanup'

It 'renders port 8318 with dedicated SURPLUS_UNTRUSTED_API_KEY pool and canonical model IDs'
cat >"$TEMP_HOME/dotfiles/.env" <<'ENV'
CLIPROXY_API_KEY=test-client-key
CLIPROXY_MANAGEMENT_PASSWORD=test-mgmt-pw
SURPLUS_API_KEY=trusted-normal-key
SURPLUS_BULK_API_KEY=trusted-bulk-key
SURPLUS_UNTRUSTED_API_KEY=untrusted-key-1
SURPLUS_UNTRUSTED_API_KEY_2=untrusted-key-2
ENV

When run env HOME="$TEMP_HOME" CLIPROXY_UNTRUSTED_JQ="$(command -v jq)" CLIPROXY_UNTRUSTED_AWK="$(command -v awk)" bash "$SCRIPT" render
The status should be success
The contents of file "$TEMP_HOME/.cli-proxy-api-untrusted/config.yaml" should include 'host: "127.0.0.1"'
The contents of file "$TEMP_HOME/.cli-proxy-api-untrusted/config.yaml" should include 'port: 8318'
The contents of file "$TEMP_HOME/.cli-proxy-api-untrusted/config.yaml" should include 'session-affinity: true'
The contents of file "$TEMP_HOME/.cli-proxy-api-untrusted/config.yaml" should include 'request-retry: 0'
The contents of file "$TEMP_HOME/.cli-proxy-api-untrusted/config.yaml" should include 'base-url: "https://api.surplusintelligence.ai/min99/v1"'
The contents of file "$TEMP_HOME/.cli-proxy-api-untrusted/config.yaml" should include 'base-url: "https://api.surplusintelligence.ai/min98/v1"'
The contents of file "$TEMP_HOME/.cli-proxy-api-untrusted/config.yaml" should include 'base-url: "https://api.surplusintelligence.ai/min97/v1"'
The contents of file "$TEMP_HOME/.cli-proxy-api-untrusted/config.yaml" should include '- "test-client-key"'
The contents of file "$TEMP_HOME/.cli-proxy-api-untrusted/config.yaml" should include '- api-key: "untrusted-key-1"'
The contents of file "$TEMP_HOME/.cli-proxy-api-untrusted/config.yaml" should include '- api-key: "untrusted-key-2"'
The contents of file "$TEMP_HOME/.cli-proxy-api-untrusted/config.yaml" should not include 'trusted-normal-key'
The contents of file "$TEMP_HOME/.cli-proxy-api-untrusted/config.yaml" should not include 'trusted-bulk-key'
The contents of file "$TEMP_HOME/.cli-proxy-api-untrusted/config.yaml" should include 'alias: "gpt-6-luna"'
The contents of file "$TEMP_HOME/.cli-proxy-api-untrusted/config.yaml" should include 'alias: "gpt-5.6-luna"'
The contents of file "$TEMP_HOME/.cli-proxy-api-untrusted/config.yaml" should include 'alias: "glm-5.3-flash"'
The contents of file "$TEMP_HOME/.cli-proxy-api-untrusted/config.yaml" should not include '__SURPLUS_UNTRUSTED_API_KEY_ENTRIES__'
End

It 'falls back to SURPLUS_BULK_API_KEY when SURPLUS_UNTRUSTED_API_KEY is unset'
cat >"$TEMP_HOME/dotfiles/.env" <<'ENV'
CLIPROXY_API_KEY=test-client-key
SURPLUS_BULK_API_KEY=fallback-bulk-key
ENV

When run env HOME="$TEMP_HOME" CLIPROXY_UNTRUSTED_JQ="$(command -v jq)" CLIPROXY_UNTRUSTED_AWK="$(command -v awk)" bash "$SCRIPT" render
The status should be success
The contents of file "$TEMP_HOME/.cli-proxy-api-untrusted/config.yaml" should include '- api-key: "fallback-bulk-key"'
End
End
