#!/usr/bin/env bash
# shellcheck disable=SC2329,SC2016

Describe 'non-interactive bash and zsh load .env'
BASH_ENV_FILE="$PWD/home-manager/programs/bash/bash_env.sh"
ZSH_CONFIG="$PWD/home-manager/programs/zsh/default.nix"
LOADER="$PWD/home-manager/modules/dotenv/load-env-file.sh"
PRINTER="$PWD/home-manager/modules/dotenv/print-env-file.sh"

setup() {
  TEST_HOME="$(mktemp -d)"
  mkdir -p "$TEST_HOME/.config/shell" "$TEST_HOME/.config/agenix" "$TEST_HOME/dotfiles"
  cp "$LOADER" "$TEST_HOME/.config/shell/load-env-file.sh"
  cp "$PRINTER" "$TEST_HOME/.config/shell/print-env-file.sh"
  printf '%s\n' 'CLIPROXY_API_KEY=from-dotenv' >"$TEST_HOME/dotfiles/.env"
  BASH_BIN="$(command -v bash)"
  export TEST_HOME BASH_BIN
}
cleanup() {
  rm -rf "$TEST_HOME"
  unset TEST_HOME BASH_BIN
}
Before 'setup'
After 'cleanup'

run_bash_env() {
  env -i HOME="$TEST_HOME" PATH="$PATH" BASH_ENV="$BASH_ENV_FILE" "$BASH_BIN" -c "$1"
}

run_bash_env_with_override() {
  env -i HOME="$TEST_HOME" PATH="$PATH" BASH_ENV="$BASH_ENV_FILE" \
    DOTFILES_ENV_FILE="$TEST_HOME/override.env" "$BASH_BIN" -c "$1"
}

Describe 'bash via BASH_ENV'
It 'exports .env keys to plain bash -c'
When call run_bash_env 'printf "%s" "${CLIPROXY_API_KEY:-<unset>}"'
The output should equal 'from-dotenv'
End

It 'prefers the host identity over a stale shared dotenv token'
setup_agents_identity() {
  printf '%s\n' 'DOPPLER_TOKEN=stale-token' >>"$TEST_HOME/dotfiles/.env"
  printf '%s\n' 'DOPPLER_TOKEN=scoped-token' 'UNRELATED=ignored' >"$TEST_HOME/.config/agenix/agents-prd.env"
}
BeforeCall 'setup_agents_identity'
When call run_bash_env 'printf "%s:%s" "${DOPPLER_TOKEN:-<unset>}" "${UNRELATED:-<unset>}"'
The output should equal 'scoped-token:<unset>'
End

It 'keeps the host identity out of macOS shells so the personal Doppler login wins'
setup_darwin_identity() {
  mkdir -p "$TEST_HOME/bin"
  printf '#!/bin/sh\necho Darwin\n' >"$TEST_HOME/bin/uname"
  chmod +x "$TEST_HOME/bin/uname"
  printf '%s\n' 'DOPPLER_TOKEN=scoped-token' >"$TEST_HOME/.config/agenix/agents-prd.env"
}
run_darwin_bash_env() {
  env -i HOME="$TEST_HOME" PATH="$TEST_HOME/bin:$PATH" BASH_ENV="$BASH_ENV_FILE" "$BASH_BIN" -c "$1"
}
BeforeCall 'setup_darwin_identity'
When call run_darwin_bash_env 'printf "%s:%s" "${DOPPLER_TOKEN:-<unset>}" "${CLIPROXY_API_KEY:-<unset>}"'
The output should equal '<unset>:from-dotenv'
End

It 'loads the host identity without a shared dotenv file'
setup_only_agents_identity() {
  rm -f "$TEST_HOME/dotfiles/.env"
  printf '%s\n' 'DOPPLER_TOKEN=scoped-token' >"$TEST_HOME/.config/agenix/agents-prd.env"
}
BeforeCall 'setup_only_agents_identity'
When call run_bash_env 'printf "%s" "${DOPPLER_TOKEN:-<unset>}"'
The output should equal 'scoped-token'
End

It 'exports only the Traces API key from the shared agenix file'
setup_traces_key() {
  printf '%s\n' 'TRACES_API_KEY=traces-key' 'UNRELATED=ignored' >"$TEST_HOME/.config/agenix/traces.env"
}
BeforeCall 'setup_traces_key'
When call run_bash_env 'printf "%s:%s" "${TRACES_API_KEY:-<unset>}" "${UNRELATED:-<unset>}"'
The output should equal 'traces-key:<unset>'
End

It 'keeps an explicit env file as the sole source'
setup_override() {
  printf '%s\n' 'DOPPLER_TOKEN=override-token' >"$TEST_HOME/override.env"
  printf '%s\n' 'DOPPLER_TOKEN=scoped-token' >"$TEST_HOME/.config/agenix/agents-prd.env"
}
BeforeCall 'setup_override'
When call run_bash_env_with_override 'printf "%s" "${DOPPLER_TOKEN:-<unset>}"'
The output should equal 'override-token'
End

It 'does not reload .env in nested bash, keeping per-command overrides'
When call run_bash_env 'CLIPROXY_API_KEY=override bash -c "printf %s \"\$CLIPROXY_API_KEY\""'
The output should equal 'override'
End

It 'succeeds when the loader is absent from the start'
setup_missing() { rm "$TEST_HOME/.config/shell/load-env-file.sh"; }
BeforeCall 'setup_missing'
When call run_bash_env 'printf "%s" "${CLIPROXY_API_KEY:-<unset>}"'
The status should be success
The output should equal '<unset>'
End

It 'sets per-host CAAM_CODEX_PROFILE by default and preserves dotenv override'
setup_codex_override() {
  printf '%s\n' 'CAAM_CODEX_PROFILE=dotenv@example.com' >>"$TEST_HOME/dotfiles/.env"
}
BeforeCall 'setup_codex_override'
When call run_bash_env 'printf "%s" "${CAAM_CODEX_PROFILE:-<unset>}"'
The status should be success
The output should equal 'dotenv@example.com'
End

It 'preserves caller CAAM_CODEX_PROFILE over dotenv'
setup_codex_caller_override() {
  printf '%s\n' 'CAAM_CODEX_PROFILE=dotenv@example.com' >>"$TEST_HOME/dotfiles/.env"
}
BeforeCall 'setup_codex_caller_override'
When run env -i HOME="$TEST_HOME" PATH="$PATH" CAAM_CODEX_PROFILE=caller@example.com BASH_ENV="$BASH_ENV_FILE" "$BASH_BIN" -c 'printf "%s" "${CAAM_CODEX_PROFILE:-<unset>}"'
The status should be success
The output should equal 'caller@example.com'
End

Describe 'CAAM_CODEX_PROFILE hostname defaults'
Parameters
matic.example.test shunkakinoki@shunkakinoki.com
galactica.example.test shunkakinoki@gmail.com
worker.example.test admin@openfactor.ai
End

It "defaults CAAM_CODEX_PROFILE for $1"
When run env -i HOME="$TEST_HOME" PATH="$PATH" HOSTNAME="$1" BASH_ENV="$BASH_ENV_FILE" "$BASH_BIN" -c 'printf "%s" "${CAAM_CODEX_PROFILE:-<unset>}"'
The status should be success
The output should equal "$2"
End
End
End

Describe 'zsh loader placement'
It 'loads .env from envExtra (.zshenv) before initContent'
When run bash -c "awk '/envExtra = /{env=NR} /initContent = /{init=NR} /_hm_load_env_file\$/{n++; load=NR} END{ if (n == 1 && env < load && load < init) print \"ok\"; else print \"bad env=\" env \" load=\" load \" init=\" init \" n=\" n }' '$ZSH_CONFIG'"
The output should equal 'ok'
End
End
End
