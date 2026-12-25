#!/usr/bin/env bash
# Merge the managed T3 Code provider instances into the app-owned server
# settings file. T3 rewrites this file on every load and setting change, so this
# only ever adds or updates the managed instances and leaves the rest alone.
#
# Provider health also refreshes every minute instead of every five: T3 gives
# OpenCode 2 five seconds, cold start included, to list its models, and a busy
# host that misses it leaves the provider "Limited" until the next refresh.
#
# Usage: activate-settings.sh <managed_settings_json> <jq_bin> <env_file> <state_dir> [systemctl_bin] [grok_bin] [cliproxy_base_url]
set -euo pipefail

MANAGED_SETTINGS="$1"
JQ_BIN="$2"
ENV_FILE="$3"
STATE_DIR="$4"
SYSTEMCTL_BIN="${5:-}"
GROK_BIN="${6:-grok}"
# Host-only: Claude Code appends /v1/messages, so a trailing /v1 would produce
# /v1/v1/messages.
CLIPROXY_BASE_URL="${7:-https://cliproxy.shunkakinoki.com}"
AGY_BIN="${HOME}/.local/bin/agy"
AGY_CLIPROXY_BIN="${HOME}/.local/bin/agy-cliproxy"
# T3 agent launchers run outside the login shell and can resolve CLIs by name.
AGENT_LAUNCH_PATH="${HOME}/.local/bin:${HOME}/.bun/bin:${HOME}/.nix-profile/bin:/etc/profiles/per-user/$(id -un)/bin:/run/current-system/sw/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
CODEX_HOME_DIR="${HOME}/.codex-t3/cliproxy"

SETTINGS="${STATE_DIR}/settings.json"
SECRETS_DIR="${STATE_DIR}/secrets"
KEY_PLACEHOLDER='__CLIPROXY_API_KEY__'
TEMP_SETTINGS=""
TEMP_CODEX_AUTH=""

cleanup() {
  if [ -n "$TEMP_SETTINGS" ]; then
    rm -f "$TEMP_SETTINGS"
  fi
  if [ -n "$TEMP_CODEX_AUTH" ]; then
    rm -f "$TEMP_CODEX_AUTH"
  fi
}
trap cleanup EXIT

# T3 reloads its providers when these files change, and both that and a restart
# end every running session. While it runs, name what differs and write nothing:
# the unit runs this script again, without systemctl_bin, before T3 starts.
# Without an answer from the user manager a running T3 cannot be ruled out, so
# only a host that has no T3 settings yet is written to.
t3_running=false
differing=()
fresh=false
[ -f "$SETTINGS" ] || fresh=true
if [ -n "$SYSTEMCTL_BIN" ]; then
  export XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"
  case "$("$SYSTEMCTL_BIN" --user is-active t3code.service || true)" in
  inactive | failed | unknown) ;;
  "") [ ! -f "$SETTINGS" ] || t3_running=true ;;
  *) t3_running=true ;;
  esac
fi

report_differing() {
  [ "${#differing[@]}" -gt 0 ] || return 0
  local names
  names="$(printf ', %s' "${differing[@]}")"
  if [ "$t3_running" = true ]; then
    echo "T3 Code may have running sessions; its next start applies what differs: ${names:2}"
  elif [ "$fresh" = false ]; then
    echo "Applied to the T3 Code settings: ${names:2}"
  fi
}

mkdir -p "$STATE_DIR"
TEMP_SETTINGS="$(mktemp "${STATE_DIR}/settings.json.XXXXXX")"

# The managed template injects the CLIProxy credential at activation time; never
# commit the value itself. A switch can run from a T3 session, a login shell or a
# timer, so a value from the environment would make the result depend on which.
unset CLIPROXY_API_KEY
CLIPROXY_API_KEY=""
if [ -f "$ENV_FILE" ]; then
  CLIPROXY_API_KEY="$(
    set -a
    # shellcheck source=/dev/null
    . "$ENV_FILE" >/dev/null 2>&1
    set +a
    printf '%s' "${CLIPROXY_API_KEY:-}"
  )"
fi

# T3 Code keeps every `sensitive` instance value in its own secret store, one
# file per instance and variable named from their base64url without padding, and
# serves the provider from there rather than from the settings value. Render both
# or the instance runs on whatever the store already holds.
b64url() { printf '%s' "$1" | base64 | tr -d '\n=' | tr '+/' '-_'; }

# T3 owns this file and re-renders it in its own shape: it moves sensitive values
# into its secret store and blanks the settings copy, masks a key it owns, and
# drops schema defaults. Comparing raw bytes therefore sees a change on every
# activation, and each write reloads provider state and retires every live
# session on the instance. Compare what activation can actually decide instead.
# A binary path is deliberately not normalized: a rebuilt wrapper lands on a new
# store path, and the instance has to be repointed at it.
settings_fingerprint() {
  "$JQ_BIN" -S '
    .providerInstances[]?.environment[]? |= (
      if .sensitive == true then .value = "__managed_secret__" else . end
    )
    | walk(if type == "object" then del(.sensitive, .valueRedacted) else . end)
    | if has("providerInstances") then
        .providerInstances[]? |= (
          if (.config | type) == "object" and (.config | has("apiKey"))
          then .config.apiKey = "__managed_secret__"
          else . end
        )
      else . end
    | .providers = ((.providers // {}) | with_entries(select(.value != {enabled: true})))
    | if .providers == {} then del(.providers) else . end
  ' "$1"
}

# Paths of the settings that differ between two files, never their values.
changed_fields() {
  # shellcheck disable=SC2016
  "$JQ_BIN" -rn --slurpfile old <(settings_fingerprint "$1") --slurpfile new <(settings_fingerprint "$2") '
    def by_name:
      if type == "array" and length > 0 and all(.[]; type == "object" and has("name"))
      then map({key: .name, value: .}) | from_entries
      else . end;
    def changed($path; $a; $b):
      ($a | by_name) as $x | ($b | by_name) as $y
      | if $a == $b then empty
        elif $x != $y and ($x | type) == "object" and ($y | type) == "object" then
          (($x | keys) + ($y | keys) | unique[]) as $key
          | changed($path + [$key]; $x[$key]; $y[$key])
        else $path | join(".") end;
    changed([]; $old[0] // {}; $new[0])
  '
}

managed_secrets=()
managed_secret_names=()
while IFS="$(printf '\t')" read -r instance variable; do
  [ -n "$instance" ] || continue
  managed_secrets+=("$SECRETS_DIR/provider-env-$(b64url "$instance")-$(b64url "$variable").bin")
  managed_secret_names+=("${instance}.${variable}")
done < <(
  # shellcheck disable=SC2016
  "$JQ_BIN" -r --arg placeholder "$KEY_PLACEHOLDER" '
    .providerInstances | to_entries[]
    | .key as $instance
    | .value.environment[]?
    | select(.sensitive == true and .value == $placeholder)
    | "\($instance)\t\(.name)"
  ' "$MANAGED_SETTINGS"
)

# A render that left the placeholder behind is kept as if it were a credential
# and every CLIProxy request fails. Drop those files whatever instance wrote
# them; the value is ours and is never a usable secret.
purged_secret=false
if [ -d "$SECRETS_DIR" ]; then
  for secret in "$SECRETS_DIR"/provider-env-*.bin; do
    [ -f "$secret" ] || continue
    [ "$(cat "$secret")" = "$KEY_PLACEHOLDER" ] || continue
    differing+=("${secret##*/}")
    [ "$t3_running" = false ] || continue
    rm -f "$secret"
    purged_secret=true
  done
fi

# The dotenv is hydrated out of band, so a host can activate before it lands.
# Reuse the credential T3 already holds rather than blanking a working instance.
previous_key=''
if [ -f "$SETTINGS" ] && "$JQ_BIN" empty "$SETTINGS" >/dev/null 2>&1; then
  # shellcheck disable=SC2016
  previous_key="$("$JQ_BIN" -r --arg placeholder "$KEY_PLACEHOLDER" '
    [.providerInstances[]?.environment[]?
     | select(.name == "ANTHROPIC_AUTH_TOKEN" or .name == "CLIPROXY_API_KEY")
     | .value
     | select(type == "string" and . != "" and . != $placeholder)]
    | first // ""
  ' "$SETTINGS")"
fi
# T3 strips the value from the settings once it owns the secret, so the store is
# the only remaining copy on a host whose dotenv has since gone missing.
if [ -z "$previous_key" ]; then
  for secret in ${managed_secrets[@]+"${managed_secrets[@]}"}; do
    [ -f "$secret" ] || continue
    previous_key="$(cat "$secret")"
    [ "$previous_key" != "$KEY_PLACEHOLDER" ] || previous_key=''
    [ -n "$previous_key" ] && break
  done
fi
if [ -z "$CLIPROXY_API_KEY" ]; then
  CLIPROXY_API_KEY="$previous_key"
fi

if [ -z "$CLIPROXY_API_KEY" ]; then
  echo "Warning: CLIPROXY_API_KEY not found; the T3 Code CLIProxy instances stay unauthenticated" >&2
fi

# T3 maps its "full-access" runtime mode to Claude's --dangerously-skip-permissions,
# which the CLI refuses under uid 0; every Kamino worker runs as root, so the
# provider there would fail every turn before its first message. Root hosts fall
# back to the `auto` mode the orchestration lanes already use; every other host
# keeps T3's unrestricted default.
if [ "$(id -u)" = "0" ]; then
  CLAUDE_PERMISSION_ARGS="--permission-mode auto"
else
  CLAUDE_PERMISSION_ARGS=""
fi

# Codex refuses to start a session unless CODEX_HOME holds an auth record, and
# that check runs before model_provider resolves, so the cliproxyapi provider's
# env_key alone leaves the instance reported as logged out. This value is never
# sent upstream: requests authenticate with CLIPROXY_API_KEY from the instance
# environment. config/codex/activate.sh owns the config.toml beside it.
if [ -n "$CLIPROXY_API_KEY" ]; then
  mkdir -p "$CODEX_HOME_DIR"
  CODEX_AUTH="${CODEX_HOME_DIR}/auth.json"
  TEMP_CODEX_AUTH="$(mktemp "${CODEX_AUTH}.XXXXXX")"
  # shellcheck disable=SC2016
  "$JQ_BIN" -n --arg key "$CLIPROXY_API_KEY" \
    '{OPENAI_API_KEY: $key, tokens: null, last_refresh: null}' >"$TEMP_CODEX_AUTH"
  chmod 600 "$TEMP_CODEX_AUTH"
  if [ ! -f "$CODEX_AUTH" ] || [ "$(<"$TEMP_CODEX_AUTH")" != "$(<"$CODEX_AUTH")" ]; then
    differing+=("${CODEX_AUTH#"$HOME"/}")
    if [ "$t3_running" = true ]; then
      rm -f "$TEMP_CODEX_AUTH"
    else
      mv -f "$TEMP_CODEX_AUTH" "$CODEX_AUTH"
    fi
  else
    rm -f "$TEMP_CODEX_AUTH"
  fi
  TEMP_CODEX_AUTH=""
fi

if [ -f "$SETTINGS" ] && ! "$JQ_BIN" empty "$SETTINGS" >/dev/null 2>&1; then
  echo "Warning: T3 Code server settings are malformed, leaving them unchanged: $SETTINGS" >&2
  report_differing
  exit 0
fi

settings_input=/dev/null
if [ -f "$SETTINGS" ]; then
  settings_input="$SETTINGS"
fi

# shellcheck disable=SC2016
"$JQ_BIN" --slurp --slurpfile managed "$MANAGED_SETTINGS" \
  --arg key "$CLIPROXY_API_KEY" --arg base "$CLIPROXY_BASE_URL" \
  --arg perm "$CLAUDE_PERMISSION_ARGS" --arg grok "$GROK_BIN" \
  --arg agy "$AGY_BIN" --arg agy_cliproxy "$AGY_CLIPROXY_BIN" \
  --arg agent_path "$AGENT_LAUNCH_PATH" '
    ($managed[0]) as $managed_settings
    | (.[0] // {})
    | .backgroundActivity = ((.backgroundActivity // {}) * ($managed_settings.backgroundActivity // {}))
    | (if $managed_settings | has("favorites") then .favorites = $managed_settings.favorites else . end)
    | (if $managed_settings | has("providerModelPreferences") then .providerModelPreferences = $managed_settings.providerModelPreferences else . end)
    | (if $managed_settings | has("defaultModelSelection") then .defaultModelSelection = $managed_settings.defaultModelSelection else . end)
    | (if $managed_settings | has("fallbackModelSelection") then .fallbackModelSelection = $managed_settings.fallbackModelSelection else . end)
    | (if $managed_settings | has("textGenerationModelSelection") then .textGenerationModelSelection = $managed_settings.textGenerationModelSelection else . end)
    | (if $managed_settings | has("reviewGuideModelSelection") then .reviewGuideModelSelection = $managed_settings.reviewGuideModelSelection else . end)
    | .providers = ((.providers // {}) * ($managed_settings.providers // {}))
    | .providerInstances =
        ((.providerInstances // {})
         * ($managed_settings.providerInstances
            | walk(
                if type == "string" then
                  if . == "__CLIPROXY_API_KEY__" then $key
                  elif . == "__CLIPROXY_BASE_URL__" then $base
                  elif . == "__CLAUDE_PERMISSION_ARGS__" then $perm
                  elif . == "__GROK_BINARY_PATH__" then $grok
                  elif . == "__AGY_BINARY_PATH__" then $agy
                  elif . == "__AGY_CLIPROXY_BINARY_PATH__" then $agy_cliproxy
                  else . end
                else . end
              )))
    | .providerInstances[] |= (
        .environment = (
          [.environment[]? | select(.name != "PATH")]
          + [{name: "PATH", value: $agent_path}]
        )
      )
  ' "$settings_input" >"$TEMP_SETTINGS"

# The store is what the provider actually runs on. Write it only when the value
# differs so an unchanged render touches nothing and triggers no restart.
secrets_changed=false
if [ -n "$CLIPROXY_API_KEY" ]; then
  [ "$t3_running" = true ] || mkdir -p "$SECRETS_DIR"
  for i in ${managed_secrets[@]+"${!managed_secrets[@]}"}; do
    secret="${managed_secrets[i]}"
    if [ -f "$secret" ] && [ "$(cat "$secret")" = "$CLIPROXY_API_KEY" ]; then
      continue
    fi
    differing+=("${managed_secret_names[i]}")
    [ "$t3_running" = false ] || continue
    (
      umask 077
      printf '%s' "$CLIPROXY_API_KEY" >"${secret}.tmp"
    )
    mv -f "${secret}.tmp" "$secret"
    secrets_changed=true
  done
fi

# T3 Code watches this file and reloads provider state when it changes, so an
# activation that renders the same content must leave it alone. A switch that
# changes nothing then writes nothing and restarts nothing. A rotated credential
# is the exception: the settings copy of an instance key is masked once T3 owns
# it, so the render only differs when the written value is the new key.
settings_changed="$secrets_changed"
if [ ! -f "$SETTINGS" ]; then
  settings_changed=true
  differing+=("${SETTINGS##*/}")
elif [ "$(settings_fingerprint "$TEMP_SETTINGS")" != "$(settings_fingerprint "$SETTINGS")" ]; then
  settings_changed=true
  fields="$(changed_fields "$SETTINGS" "$TEMP_SETTINGS" || true)"
  while IFS= read -r field; do
    differing+=("${field:-${SETTINGS##*/}}")
  done <<<"$fields"
fi
if [ "$settings_changed" = true ] && [ "$t3_running" = false ]; then
  mv -f "$TEMP_SETTINGS" "$SETTINGS"
  chmod 600 "$SETTINGS"
else
  settings_changed=false
  rm -f "$TEMP_SETTINGS"
fi
TEMP_SETTINGS=""
trap - EXIT
report_differing

# T3 Code reads the instance environment and provider config when it loads a
# provider instance. A launchArg change (for example the root permission mode)
# only reaches a session after the server reloads it, so a settings change has
# to restart the unit the same way a credential change does. Steady-state
# activations change nothing and leave running sessions be.
if [ -n "$SYSTEMCTL_BIN" ] && [ -x "$SYSTEMCTL_BIN" ] &&
  { [ "$purged_secret" = true ] || [ "$secrets_changed" = true ] || [ "$settings_changed" = true ]; }; then
  "$SYSTEMCTL_BIN" --user restart t3code.service >/dev/null 2>&1 ||
    echo "Warning: could not restart t3code.service to pick up the CLIProxy credential" >&2
fi
