#!/usr/bin/env bash
# shellcheck source=/dev/null
set -euo pipefail
umask 077
. "@common@"

CONFIG_DIR="${HOME}/.cli-proxy-api"
mkdir -p "$CONFIG_DIR" "$CONFIG_DIR/objectstore" "$CONFIG_DIR/objectstore/auths"
chmod 700 "$CONFIG_DIR" "$CONFIG_DIR/objectstore" "$CONFIG_DIR/objectstore/auths"
TEMPLATE="$CONFIG_DIR/config.template.yaml"
CONFIG="$CONFIG_DIR/config.yaml"
AUTH_DIR="${CONFIG_DIR}/objectstore/auths"
USAGE_EXPORT_FILE="${CONFIG_DIR}/usage-export.json"
MANAGEMENT_URL="${CLIPROXY_MANAGEMENT_URL:-http://127.0.0.1:8317/v0/management}"
KAMINO_MAPPING_FILE="${HOME}/.config/cliproxyapi/kamino-tunnels.json"
PROXY_SECRETS_FILE="${HOME}/.config/cliproxyapi/proxy-secrets.env"
REMOVED_MODELS_FILE="${HOME}/.config/cliproxyapi/removed-models"
CLAUDE_MODELS_FILE="${HOME}/.config/cliproxyapi/claude-models.json"
MODEL_CATALOG_URLS="${CLIPROXY_MODEL_CATALOG_URLS:-https://raw.githubusercontent.com/router-for-me/models/refs/heads/main/models.json https://models.router-for.me/models.json}"

cliproxy_init_objectstore_env
# Overlay freshly synced proxy keys after ~/dotfiles/.env so rotated keys win.
if [ -f "$PROXY_SECRETS_FILE" ]; then
  set -a
  # shellcheck source=/dev/null
  . "$PROXY_SECRETS_FILE"
  set +a
fi
OBJECTSTORE_LOCAL_PATH="$CONFIG_DIR"
MANAGEMENT_PASSWORD="${CLIPROXY_MANAGEMENT_PASSWORD:-}"
MANAGEMENT_KEY="${CLIPROXY_MANAGEMENT_PASSWORD:-${CLIPROXY_MANAGEMENT_KEY:-}}"
export OBJECTSTORE_ENDPOINT OBJECTSTORE_BUCKET OBJECTSTORE_ACCESS_KEY OBJECTSTORE_SECRET_KEY OBJECTSTORE_LOCAL_PATH MANAGEMENT_PASSWORD

resolve_bind_host() {
  if [ -n "${CLIPROXY_HOST:-}" ]; then
    printf '%s' "$CLIPROXY_HOST"
  elif [ -n "${KUBERNETES_SERVICE_HOST:-}" ]; then
    printf '%s' '0.0.0.0'
  else
    printf '%s' '127.0.0.1'
  fi
}

resolve_allow_remote_management() {
  local bind_host="$1"
  if [ -n "${CLIPROXY_ALLOW_REMOTE_MANAGEMENT:-}" ]; then
    case "${CLIPROXY_ALLOW_REMOTE_MANAGEMENT,,}" in
    true | false)
      printf '%s' "${CLIPROXY_ALLOW_REMOTE_MANAGEMENT,,}"
      return 0
      ;;
    *)
      echo "⚠️  CLIPROXY_ALLOW_REMOTE_MANAGEMENT must be true or false, got: ${CLIPROXY_ALLOW_REMOTE_MANAGEMENT}" >&2
      return 1
      ;;
    esac
  fi

  case "$bind_host" in
  127.0.0.1 | localhost | ::1)
    printf '%s' 'false'
    ;;
  *)
    printf '%s' 'true'
    ;;
  esac
}

render_bind_settings() {
  local bind_host quoted_host allow_remote line in_remote_management=0
  bind_host="$(resolve_bind_host)" || return
  quoted_host="$(printf '%s' "$bind_host" | @jq@ -Rs .)" || return
  allow_remote="$(resolve_allow_remote_management "$bind_host")" || return

  while IFS= read -r line || [ -n "$line" ]; do
    case "$line" in
    host:*)
      in_remote_management=0
      printf 'host: %s\n' "$quoted_host"
      ;;
    remote-management:)
      in_remote_management=1
      printf '%s\n' "$line"
      ;;
    '  allow-remote:'*)
      if [ "$in_remote_management" -eq 1 ]; then
        printf '  allow-remote: %s\n' "$allow_remote"
      else
        printf '%s\n' "$line"
      fi
      ;;
    [a-zA-Z0-9_-]*:*)
      in_remote_management=0
      printf '%s\n' "$line"
      ;;
    *)
      printf '%s\n' "$line"
      ;;
    esac
  done
}

render_proxy_url() {
  local line proxy_url
  proxy_url=$(printf '%s' "${CLIPROXY_PROXY_URL:-}" | @jq@ -Rs .) || return
  while IFS= read -r line || [ -n "$line" ]; do
    if [ "$line" = 'proxy-url: "__CLIPROXY_PROXY_URL__"' ]; then
      printf 'proxy-url: %s\n' "$proxy_url"
    else
      printf '%s\n' "$line"
    fi
  done
}

# Keys mapped to a kamino tunnel get that tunnel as their proxy-url and the rest
# connect directly. Pass the provider name as the third argument to look up
# {provider, key_index, port} entries, where key_index is the 1-based position
# in the deduplicated pool. Pass colon- or '+'-separated env prefixes as the
# fourth argument to pool plural <PREFIX>S (preferred over singular <PREFIX>)
# plus any sorted suffixed <PREFIX>_* variables across all matching prefixes in
# order. Pass "omit-provider" as the fifth argument to strip any
# openai-compatibility provider block referencing the placeholder when no keys
# are configured instead of emitting an empty api-key-entries list. Pass a
# positive integer as the sixth argument to cap the number of rendered
# deduplicated keys.
render_api_key_entries() {
  local placeholder="$1"
  local key_source="$2"
  local provider="${3:-}"
  local env_prefixes="${4:-}"
  local empty_mode="${5:-}"
  local max_keys="${6:-0}"
  local candidate existing_key trimmed escaped line index mapped_index mapped_proxy proxy
  local key_proxies=''
  local -a candidates=()
  local -a api_keys=()

  if [ -n "$env_prefixes" ]; then
    local -a prefix_list=()
    local -a parts=()
    local prefix plural_var base var val check_ws
    IFS=':+' read -r -a prefix_list <<<"$env_prefixes"
    for prefix in "${prefix_list[@]}"; do
      [ -n "$prefix" ] || continue
      plural_var="${prefix}S"
      base="${!plural_var:-}"
      check_ws="${base//[[:space:],]/}"
      if [ -z "$check_ws" ]; then
        base="${!prefix:-}"
        check_ws="${base//[[:space:],]/}"
      fi
      [ -n "$check_ws" ] && parts+=("$base")
      while IFS= read -r var; do
        [ -n "$var" ] || continue
        val="${!var:-}"
        check_ws="${val//[[:space:],]/}"
        [ -n "$check_ws" ] && parts+=("$val")
      done < <(compgen -v "${prefix}_" | LC_ALL=C sort)
    done
    if [ "${#parts[@]}" -gt 0 ]; then
      key_source=$(
        IFS=','
        printf '%s' "${parts[*]}"
      )
    fi
  fi

  if [ -n "$provider" ] && [ -f "$KAMINO_MAPPING_FILE" ]; then
    # shellcheck disable=SC2016
    key_proxies="$(@jq@ -r --arg provider "$provider" \
      '.[] | select(.provider == $provider and .key_index and .port) | "\(.key_index) socks5://127.0.0.1:\(.port)"' \
      "$KAMINO_MAPPING_FILE")" || {
        echo "⚠️  Invalid kamino tunnel mapping: $KAMINO_MAPPING_FILE" >&2
        return 1
      }
  fi

  if [ -n "$key_source" ]; then
    IFS=',' read -r -a candidates <<<"$key_source"
  fi

  for candidate in "${candidates[@]}"; do
    trimmed="${candidate#"${candidate%%[![:space:]]*}"}"
    trimmed="${trimmed%"${trimmed##*[![:space:]]}"}"
    [ -n "$trimmed" ] || continue

    for existing_key in "${api_keys[@]}"; do
      if [ "$existing_key" = "$trimmed" ]; then
        trimmed=""
        break
      fi
    done
    [ -n "$trimmed" ] && api_keys+=("$trimmed")
    if [ "$max_keys" -gt 0 ] && [ "${#api_keys[@]}" -ge "$max_keys" ]; then
      break
    fi
  done

  if [ "${#api_keys[@]}" -eq 0 ] && [ "$empty_mode" = "omit-provider" ]; then
    # shellcheck disable=SC2016
    @awk@ -v placeholder="$placeholder" '
      function flush_entry(    i) {
        if (!in_entry) return
        if (!entry_drop) {
          for (i = 1; i <= lc_n; i++) print leading_comments[i]
          for (i = 1; i <= entry_n; i++) print entry_lines[i]
        }
        in_entry = 0
        entry_drop = 0
        entry_n = 0
        lc_n = 0
      }
      function flush_tc_to_stdout(    i) {
        for (i = 1; i <= tc_n; i++) print tc_lines[i]
        tc_n = 0
      }
      function flush_tc_to_entry(    i) {
        for (i = 1; i <= tc_n; i++) entry_lines[++entry_n] = tc_lines[i]
        tc_n = 0
      }
      BEGIN {
        target = "    api-key-entries: " placeholder
        in_compat = 0
        in_entry = 0
        entry_drop = 0
        entry_n = 0
        lc_n = 0
        tc_n = 0
      }
      {
        line = $0
        if (!in_compat) {
          if (line ~ /^openai-compatibility:/) in_compat = 1
          print line
          next
        }
        if (line ~ /^[^ #]/) {
          flush_entry()
          flush_tc_to_stdout()
          in_compat = 0
          print line
          next
        }
        if (line ~ /^  - name: "/) {
          flush_entry()
          for (i = 1; i <= tc_n; i++) leading_comments[++lc_n] = tc_lines[i]
          tc_n = 0
          in_entry = 1
          entry_drop = 0
          entry_n = 0
          entry_lines[++entry_n] = line
          next
        }
        if (in_entry) {
          if (line ~ /^[ \t]*(#.*)?$/) {
            tc_lines[++tc_n] = line
            next
          }
          flush_tc_to_entry()
          entry_lines[++entry_n] = line
          if (line == target) entry_drop = 1
          next
        }
        if (line ~ /^[ \t]*(#.*)?$/) {
          tc_lines[++tc_n] = line
          next
        }
        flush_tc_to_stdout()
        print line
      }
      END {
        flush_entry()
        flush_tc_to_stdout()
      }
    '
    return
  fi

  while IFS= read -r line || [ -n "$line" ]; do
    if [ "$line" != "    api-key-entries: $placeholder" ]; then
      printf '%s\n' "$line"
      continue
    fi

    if [ "${#api_keys[@]}" -eq 0 ]; then
      printf '%s\n' '    api-key-entries: []'
      continue
    fi

    printf '%s\n' '    api-key-entries:'
    index=0
    for candidate in "${api_keys[@]}"; do
      index=$((index + 1))
      escaped="${candidate//\\/\\\\}"
      escaped="${escaped//\"/\\\"}"
      printf '      - api-key: "%s"\n' "$escaped"
      proxy='direct'
      while read -r mapped_index mapped_proxy; do
        if [ "$mapped_index" = "$index" ]; then
          proxy="$mapped_proxy"
          break
        fi
      done <<<"$key_proxies"
      printf '        proxy-url: "%s"\n' "$proxy"
    done
  done
}

# OAuth credentials default to priority 0, which loses to openai-compatibility
# providers like surplus (150). Pin all auth files to the given priority so native
# executors are selected first for cold bindings.
ensure_oauth_priority() {
  local auth_dir="$1" target_priority="$2"
  local f current
  for f in "$auth_dir"/*.json; do
    [ -f "$f" ] || continue
    current="$(@jq@ -r '.priority // 0' "$f" 2>/dev/null)" || continue
    if [ "$current" != "$target_priority" ]; then
      # shellcheck disable=SC2016
      (umask 077 && @jq@ --argjson p "$target_priority" '.priority = $p' "$f" >"$f.tmp" && chmod 600 "$f.tmp" && mv -f "$f.tmp" "$f")
    fi
  done
}

# Kamino tunnels stamp the same auth files, so both writers take this lock.
PROXY_URL_LOCK_FILE="${CONFIG_DIR}/proxy-url.lock"

# A model-family policy is an allow-list expressed as the complement of the
# Claude families that must never use this credential. CLIProxy applies
# `excluded_models` per OAuth auth file, so the restriction follows the
# credential even when a session is rebound. A claimed family is exclusive:
# credentials without the same family are also excluded from it.
model_policy_exclusions() {
  case "${1,,}" in
  haiku)
    printf '%s\n' '*opus*' '*sonnet*' '*fable*'
    ;;
  sonnet)
    printf '%s\n' '*opus*' '*haiku*' '*fable*'
    ;;
  opus)
    printf '%s\n' '*sonnet*' '*haiku*' '*fable*'
    ;;
  fable)
    printf '%s\n' '*opus*' '*sonnet*' '*haiku*'
    ;;
  '')
    return 0
    ;;
  *)
    echo "⚠️  Unknown Kamino model policy: $1" >&2
    return 1
    ;;
  esac
}

model_family_exclusion() {
  case "${1,,}" in
  haiku | sonnet | opus | fable) printf '*%s*\n' "${1,,}" ;;
  *)
    echo "⚠️  Unknown Kamino model family: $1" >&2
    return 1
    ;;
  esac
}

model_family_aliases() {
  case "${1,,}" in
  haiku) printf '%s\n' '{"name":"claude-haiku-5-5","alias":"claude-haiku","fork":true}' ;;
  *) : ;;
  esac
}

# Apply model-family policies from kamino-tunnels.json to the matching OAuth
# auth files. The fleet mapping owns the policy; generated fields are marked so
# removing a policy later can clear only what this pass wrote. A credential with
# no family receives exclusions for every family claimed by another credential.
apply_model_policies() {
  local auth_dir="$1" mapping="$KAMINO_MAPPING_FILE" f credential policy exclusions_json claimed_families aliases_json family_exclusion_json
  [ -f "$mapping" ] || return 0

  @jq@ -e 'type == "array" and all(.[]; (.credential == null or (.credential | type == "string")) and (.model_family == null or (.model_family | type == "string")))' "$mapping" >/dev/null || {
    echo "⚠️  Invalid kamino tunnel mapping: $mapping" >&2
    return 1
  }

  claimed_families="$(@jq@ -r '[.[] | .model_family? // empty | ascii_downcase] | unique | .[]' "$mapping")" || return 1
  while IFS= read -r family; do
    [ -n "$family" ] || continue
    model_family_exclusion "$family" >/dev/null || return 1
  done <<<"$claimed_families"

  (
    @flock@ -w 30 200 || {
      echo "⚠️  Timed out waiting for the proxy URL lock" >&2
      exit 1
    }
    for f in "$auth_dir"/*.json; do
      [ -f "$f" ] || continue
      credential="$(basename "$f")"
      # shellcheck disable=SC2016 # jq variables are evaluated by jq.
      policy="$(@jq@ -r --arg credential "$credential" 'first(.[] | select(.credential == $credential) | .model_family // empty)' "$mapping")"
      if [ -n "$policy" ]; then
        exclusions_json="$(model_policy_exclusions "$policy" | @jq@ -Rsc 'split("\n") | map(select(length > 0))')" || exit 1
        aliases_json="$(model_family_aliases "$policy" | @jq@ -sc '.')" || exit 1
        family_exclusion_json="$(model_family_exclusion "$policy" | @jq@ -Rsc 'split("\n") | map(select(length > 0))')" || exit 1
        generated_policy="${policy,,}"
      else
        exclusions_json="$(while IFS= read -r family; do
          [ -n "$family" ] || continue
          model_family_exclusion "$family" || exit 1
        done <<<"$claimed_families" | @jq@ -Rsc 'split("\n") | map(select(length > 0))')" || exit 1
        aliases_json='[]'
        family_exclusion_json='[]'
        if [ "$exclusions_json" = '[]' ]; then
          generated_policy=''
        else
          generated_policy='shared-exclusions'
        fi
      fi

      if [ -n "${generated_policy:-}" ]; then
        # shellcheck disable=SC2016
        (umask 077 && @jq@ --arg policy "$generated_policy" --argjson exclusions "$exclusions_json" --argjson aliases "$aliases_json" --argjson family_exclusion "$family_exclusion_json" \
          'if has("fleet_model_previous_excluded_models") then .excluded_models = (((.excluded_models // []) - (.fleet_model_excluded_models // []) - $family_exclusion) + .fleet_model_previous_excluded_models + $exclusions | unique) elif has("fleet_model_excluded_models") then .excluded_models = (((.excluded_models // []) - (.fleet_model_excluded_models // []) - $family_exclusion) + $exclusions | unique) elif has("excluded_models") then .fleet_model_previous_excluded_models = .excluded_models | .excluded_models = ((.excluded_models // []) + $exclusions | unique) else .excluded_models = $exclusions end | if ($aliases | length) > 0 then .model_aliases = $aliases | .fleet_model_model_aliases = $aliases else . end | .fleet_model_policy = $policy | .fleet_model_excluded_models = $exclusions' \
          "$f" >"$f.tmp" && chmod 600 "$f.tmp" && mv -f "$f.tmp" "$f")
        continue
      fi

      # Remove only exclusions previously generated by this policy.
      if @jq@ -e 'has("fleet_model_policy") and has("fleet_model_excluded_models")' "$f" >/dev/null 2>&1; then
        # shellcheck disable=SC2016
        (umask 077 && @jq@ 'if has("fleet_model_previous_excluded_models") then .excluded_models = .fleet_model_previous_excluded_models elif .excluded_models == .fleet_model_excluded_models then del(.excluded_models) else . end | if has("fleet_model_previous_model_aliases") then .model_aliases = .fleet_model_previous_model_aliases elif has("fleet_model_model_aliases") and .model_aliases == .fleet_model_model_aliases then del(.model_aliases) else . end | del(.fleet_model_policy, .fleet_model_excluded_models, .fleet_model_previous_excluded_models, .fleet_model_model_aliases, .fleet_model_previous_model_aliases, .["model-aliases"])' "$f" >"$f.tmp" && chmod 600 "$f.tmp" && mv -f "$f.tmp" "$f")
      fi
    done
  ) 200>"$PROXY_URL_LOCK_FILE"
}

# Tunnel-mapped credentials get their SOCKS port here as well as from the
# tunnel, so whichever writer runs last leaves the same value behind. A
# credential the egress rotation moved keeps the node it was moved to: the
# mapping is the baseline, not the current placement.
assign_proxy_urls() {
  local auth_dir="$1"
  local mapping_file="$KAMINO_MAPPING_FILE"
  local mapping='[]'
  local f existing_proxy target_proxy moved
  local egress_state="${HOME}/.local/state/cliproxyapi/egress.json"
  local egress_bindings='{}'

  if [ -f "$mapping_file" ]; then
    mapping="$(@jq@ -c 'map(select(.host and .port))' "$mapping_file")" || {
      echo "⚠️  Invalid kamino tunnel mapping: $mapping_file" >&2
      return 1
    }
  fi

  if [ -r "$egress_state" ]; then
    egress_bindings="$(@jq@ -c '.bindings // {}' "$egress_state" 2>/dev/null || echo '{}')"
  fi

  (
    @flock@ -w 30 200 || {
      echo "⚠️  Timed out waiting for the proxy URL lock" >&2
      exit 1
    }

    for f in "$auth_dir"/*.json; do
      [ -f "$f" ] || continue

      existing_proxy="$(@jq@ -r '.proxy_url // ""' "$f" 2>/dev/null)" || continue
      if [ "$existing_proxy" = "none" ]; then
        continue
      fi

      # shellcheck disable=SC2016
      moved="$(@jq@ -r --arg name "$(basename "$f")" '.[$name] // ""' <<<"$egress_bindings")"
      target_proxy=""
      if [ -n "$moved" ]; then
        # shellcheck disable=SC2016
        target_proxy="$(@jq@ -r --arg host "$moved" \
          'first(.[] | select(.host == $host) | "socks5://127.0.0.1:\(.port)") // ""' <<<"$mapping")"
      fi
      if [ -z "$target_proxy" ]; then
        # shellcheck disable=SC2016
        target_proxy="$(@jq@ -r --arg name "$(basename "$f")" \
          'first(.[] | select(.credential == $name) | "socks5://127.0.0.1:\(.port)") // "direct"' <<<"$mapping")"
      fi

      if [ "$existing_proxy" != "$target_proxy" ]; then
        # shellcheck disable=SC2016
        (umask 077 && @jq@ --arg p "$target_proxy" '.proxy_url = $p' "$f" >"$f.tmp" && chmod 600 "$f.tmp" && mv -f "$f.tmp" "$f")
      fi
    done
  ) 200>"$PROXY_URL_LOCK_FILE"
}

if cliproxy_has_objectstore_credentials; then
  mkdir -p "$AUTH_DIR"
  chmod 700 "$AUTH_DIR"

  if [ -z "$(ls -A "$AUTH_DIR" 2>/dev/null)" ]; then
    echo "⚠️  Local auth cache empty; hydrating from S3" >&2
    cliproxy_sync_auth_from_s3 "$AUTH_DIR"
  fi

  apply_model_policies "$AUTH_DIR"
  ensure_oauth_priority "$AUTH_DIR" 300

  assign_proxy_urls "$AUTH_DIR"

  if [ ! -f "$USAGE_EXPORT_FILE" ]; then
    echo "⚠️  Usage export missing locally; hydrating from S3" >&2
    cliproxy_download_usage_from_s3 "$USAGE_EXPORT_FILE"
  fi
fi

# Drop the "<provider> <model alias or name>" pairs listed in a host-local file
# from the openai-compatibility block, so an upstream that cannot answer on this
# host stays out of every later render. Text after # is a comment; record the
# reason there. Indented template comments travel with the model entry below
# them, and a provider left with no models renders "models: []".
remove_listed_models() {
  local list="$1"
  # shellcheck disable=SC2016
  @awk@ -v list="$list" '
    function flush_entry() {
      if (entry == "") return
      if (!((provider SUBSEP alias) in drop) && !((provider SUBSEP name) in drop)) {
        if (models_pending) { print "    models:"; models_pending = 0 }
        printf "%s", entry
      }
      entry = ""; alias = ""; name = ""
    }
    function close_models() {
      flush_entry()
      if (models_pending) { print "    models: []"; models_pending = 0 }
      if (comments != "") { printf "%s", comments; comments = "" }
    }
    function unquote(s, prefix) { sub(prefix, "", s); sub(/".*/, "", s); return s }
    BEGIN {
      while ((getline line < list) > 0) {
        sub(/\r$/, "", line); sub(/#.*/, "", line); gsub(/^[ \t]+|[ \t]+$/, "", line)
        if (line == "") continue
        split(line, f, /[ \t]+/)
        drop[f[1] SUBSEP f[2]] = 1
      }
    }
    /^[^ #]/ { close_models(); in_block = ($0 ~ /^openai-compatibility:/); print; next }
    !in_block { print; next }
    (models_pending || entry != "") && /^[ \t]+#/ { flush_entry(); comments = comments $0 "\n"; next }
    /^  - name: "/ { close_models(); provider = unquote($0, "^  - name: \""); print; next }
    /^    models:[ \t]*$/ { close_models(); models_pending = 1; next }
    /^      - name: "/ { flush_entry(); entry = comments $0 "\n"; comments = ""; name = unquote($0, "^      - name: \""); next }
    entry != "" && /^        / {
      entry = entry $0 "\n"
      if ($0 ~ /^        alias: "/) alias = unquote($0, "^        alias: \"")
      next
    }
    { close_models(); print }
    END { close_models() }
  '
}

# Substitute secret placeholders from process environment via awk ENVIRON so
# API keys and management passwords never appear in child process argv or
# execve audit logs. Control characters (CR/LF) are stripped so pasted newlines
# cannot split YAML entries.
render_secret_placeholders() {
  local qwen_key="${QWEN_API_KEY:-${DASHSCOPE_API_KEY:-}}"
  # shellcheck disable=SC2016
  OPENROUTER_API_KEY="${OPENROUTER_API_KEY:-}" \
    OPENROUTER_BYOK_API_KEY="${OPENROUTER_BYOK_API_KEY:-}" \
    OPENROUTER_BASE_URL="${OPENROUTER_BASE_URL:-}" \
    BOUNDLESS_GATE_UPSTREAM_URL="${BOUNDLESS_GATE_UPSTREAM_URL:-}" \
    SURPLUS_GATE_UPSTREAM_URL="${SURPLUS_GATE_UPSTREAM_URL:-}" \
    CLOUDFLARE_AI_GATEWAY_TOKEN="${CLOUDFLARE_AI_GATEWAY_TOKEN:-}" \
    OPENAI_API_KEY="${OPENAI_API_KEY:-}" \
    CLIPROXY_MANAGEMENT_PASSWORD="${CLIPROXY_MANAGEMENT_PASSWORD:-}" \
    ZAI_API_KEY="${ZAI_API_KEY:-}" \
    QWEN_API_KEY="$qwen_key" \
    ALIYUN_TOKEN_PLAN_API_KEY="${ALIYUN_TOKEN_PLAN_API_KEY:-}" \
    MORPH_API_KEY="${MORPH_API_KEY:-}" \
    VERBOO_API_KEY="${VERBOO_API_KEY:-}" \
    SURPLUS_API_KEY="${SURPLUS_API_KEY:-}" \
    COMMANDCODE_API_KEY="${COMMANDCODE_API_KEY:-}" \
    AMP_UPSTREAM_API_KEY="${AMP_UPSTREAM_API_KEY:-}" \
    CLIPROXY_API_KEY="${CLIPROXY_API_KEY:-}" \
    CLIPROXY_API_KEY_PREVIOUS="${CLIPROXY_API_KEY_PREVIOUS:-}" \
    @awk@ '
      function clean(s) {
        gsub(/[\r\n]/, "", s)
        return s
      }
      function yaml_escape(s) {
        gsub(/\\/, "\\\\", s)
        gsub(/"/, "\\\"", s)
        return s
      }
      function clean_base_url(s, fallback) {
        s = clean(s)
        sub(/\/+$/, "", s)
        return (s == "" ? fallback : s)
      }
      function replace_lit(str, needle, val,    pos, out, nlen) {
        nlen = length(needle)
        out = ""
        while ((pos = index(str, needle)) > 0) {
          out = out substr(str, 1, pos - 1) val
          str = substr(str, pos + nlen)
        }
        return out str
      }
      function is_openrouter_provider(name) {
        return (name == "openrouter" || index(name, "openrouter-") == 1)
      }
      function surplus_gate_trust_tier(name) {
        if (name == "surplus-bulk" || name == "surplus-bulk-cooled" || name == "surplus-bulk-min98" || name == "surplus-bulk-min97" || name == "surplus-bulk-min96") {
          return "trusted"
        }
        if (name == "surplus-bulk-untrusted" || name == "surplus-bulk-untrusted-min98" || name == "surplus-bulk-untrusted-min97" || name == "surplus-bulk-untrusted-min96") {
          return "untrusted"
        }
        return ""
      }
      function flush_trailing_to_entry(    i) {
        for (i = 1; i <= tc_n; i++) {
          entry_lines[++entry_n] = tc_lines[i]
        }
        tc_n = 0
      }
      function flush_openrouter_entry(    i, inserted, out_line) {
        if (!in_openrouter) return
        if (!has_headers) {
          inserted = 0
          for (i = 1; i <= entry_n; i++) {
            out_line = entry_lines[i]
            if (!inserted && (out_line ~ /^    api-key-entries:/ || out_line ~ /^    models:/)) {
              print "    headers:"
              print cf_aig_header_line
              inserted = 1
            }
            print out_line
          }
          if (!inserted) {
            print "    headers:"
            print cf_aig_header_line
          }
        } else {
          for (i = 1; i <= entry_n; i++) {
            print entry_lines[i]
          }
        }
        for (i = 1; i <= tc_n; i++) {
          print tc_lines[i]
        }
        in_openrouter = 0
        has_headers = 0
        in_headers = 0
        entry_n = 0
        tc_n = 0
      }
      BEGIN {
        n = 0
        openrouter_base_url = clean_base_url(ENVIRON["OPENROUTER_BASE_URL"], "https://openrouter.ai/api/v1")
        boundless_gate_upstream_url = clean_base_url(ENVIRON["BOUNDLESS_GATE_UPSTREAM_URL"], "http://127.0.0.1:8319/v1")
        surplus_gate_upstream_url = clean_base_url(ENVIRON["SURPLUS_GATE_UPSTREAM_URL"], "")
        cf_aig_token = clean(ENVIRON["CLOUDFLARE_AI_GATEWAY_TOKEN"])
        inject_cf_aig = (cf_aig_token != "" && index(openrouter_base_url, "https://gateway.ai.cloudflare.com/") == 1)
        cf_aig_header_line = "      cf-aig-authorization: \"Bearer " yaml_escape(cf_aig_token) "\""
        in_compat = 0
        current_compat_provider = ""
        in_openrouter = 0
        has_headers = 0
        in_headers = 0
        entry_n = 0
        tc_n = 0

        keys[++n] = "__OPENROUTER_API_KEY__";           vals[n] = clean(ENVIRON["OPENROUTER_API_KEY"])
        keys[++n] = "__OPENROUTER_BYOK_API_KEY__";      vals[n] = clean(ENVIRON["OPENROUTER_BYOK_API_KEY"])
        keys[++n] = "__OPENROUTER_BASE_URL__";          vals[n] = yaml_escape(openrouter_base_url)
        keys[++n] = "__BOUNDLESS_GATE_UPSTREAM_URL__";  vals[n] = yaml_escape(boundless_gate_upstream_url)
        keys[++n] = "__OPENAI_API_KEY__";               vals[n] = clean(ENVIRON["OPENAI_API_KEY"])
        keys[++n] = "__CLIPROXY_MANAGEMENT_PASSWORD__"; vals[n] = clean(ENVIRON["CLIPROXY_MANAGEMENT_PASSWORD"])
        keys[++n] = "__ZAI_API_KEY__";                  vals[n] = clean(ENVIRON["ZAI_API_KEY"])
        keys[++n] = "__QWEN_API_KEY__";                 vals[n] = clean(ENVIRON["QWEN_API_KEY"])
        keys[++n] = "__ALIYUN_TOKEN_PLAN_API_KEY__";    vals[n] = clean(ENVIRON["ALIYUN_TOKEN_PLAN_API_KEY"])
        keys[++n] = "__MORPH_API_KEY__";                vals[n] = clean(ENVIRON["MORPH_API_KEY"])
        keys[++n] = "__VERBOO_API_KEY__";               vals[n] = clean(ENVIRON["VERBOO_API_KEY"])
        keys[++n] = "__SURPLUS_API_KEY__";              vals[n] = clean(ENVIRON["SURPLUS_API_KEY"])
        keys[++n] = "__COMMANDCODE_API_KEY__";          vals[n] = clean(ENVIRON["COMMANDCODE_API_KEY"])
        keys[++n] = "__AMP_UPSTREAM_API_KEY__";         vals[n] = clean(ENVIRON["AMP_UPSTREAM_API_KEY"])
        client_key = clean(ENVIRON["CLIPROXY_API_KEY"])
        previous_client_key = clean(ENVIRON["CLIPROXY_API_KEY_PREVIOUS"])
      }
      {
        line = $0
        if (client_key != "") {
          if (line == "# api-keys:") {
            line = "api-keys:"
          } else if (line == "#   - \"__CLIPROXY_API_KEY__\"") {
            line = "  - \"" client_key "\""
            if (previous_client_key != "" && previous_client_key != client_key) {
              line = line "\n  - \"" previous_client_key "\""
            }
          }
        }
        for (i = 1; i <= n; i++) {
          if (index(line, keys[i]) > 0) {
            line = replace_lit(line, keys[i], vals[i])
          }
        }
        if (line ~ /^[^ #]/) {
          if (inject_cf_aig) {
            flush_openrouter_entry()
          }
          in_compat = (line ~ /^openai-compatibility:/)
          current_compat_provider = ""
          print line
          next
        }
        if (in_compat && line ~ /^  - name: "/) {
          current_compat_provider = line
          sub(/^  - name: "/, "", current_compat_provider)
          sub(/".*/, "", current_compat_provider)
        }
        if (surplus_gate_upstream_url != "" && in_compat) {
          trust_tier = surplus_gate_trust_tier(current_compat_provider)
          if (trust_tier != "" && line ~ /^    base-url: "https:\/\/api\.surplusintelligence\.ai\/min9[6789]\/v1"/) {
            line = replace_lit(line, "https://api.surplusintelligence.ai/", yaml_escape(surplus_gate_upstream_url) "/" trust_tier "/")
          }
        }
        if (inject_cf_aig) {
          if (in_compat && line ~ /^  - name: "/) {
            flush_openrouter_entry()
            provider = current_compat_provider
            if (is_openrouter_provider(provider)) {
              in_openrouter = 1
              has_headers = 0
              in_headers = 0
              entry_n = 0
              tc_n = 0
              entry_lines[++entry_n] = line
              next
            }
          }
          if (in_openrouter) {
            if (line ~ /^[ \t]*(#.*)?$/) {
              tc_lines[++tc_n] = line
              next
            }
            flush_trailing_to_entry()
            if (in_headers && line !~ /^      /) {
              in_headers = 0
            }
            if (line ~ /^    headers:[ \t]*$/) {
              has_headers = 1
              in_headers = 1
              entry_lines[++entry_n] = line
              entry_lines[++entry_n] = cf_aig_header_line
              next
            }
            if (line ~ /^    headers:[ \t]*\{\}[ \t]*$/) {
              has_headers = 1
              entry_lines[++entry_n] = "    headers:"
              entry_lines[++entry_n] = cf_aig_header_line
              next
            }
            if (in_headers && line ~ /^      cf-aig-authorization:/) {
              next
            }
            entry_lines[++entry_n] = line
            next
          }
        }
        print line
      }
      END {
        if (inject_cf_aig) {
          flush_openrouter_entry()
        }
      }
    '
}

# CLIProxyAPI only routes Claude ids listed in its model catalog, and the
# official one can lag a release. When claude-models.json names an id it lacks,
# write a copy that adds the id, cloned from the newest listed model of its family, and
# print the copy's name. Print nothing when the official catalog is enough.
# The name carries a content hash because the server re-reads a catalog at once
# only when its path changes.
render_model_catalog() {
  local work url base="" fetched=0 existing hash name
  [ -f "$CLAUDE_MODELS_FILE" ] || return 0
  work="$(mktemp -d)" || return 0

  for url in $MODEL_CATALOG_URLS; do
    if curl -fsSL --connect-timeout 3 --max-time 8 "$url" -o "$work/official.json" 2>/dev/null &&
      @jq@ -e '(.claude | type) == "array" and (.claude | length) > 0' "$work/official.json" >/dev/null 2>&1; then
      base="$work/official.json"
      fetched=1
      break
    fi
  done
  if [ -z "$base" ]; then
    for existing in "$CONFIG_DIR"/model-catalog-*.json; do
      [ -f "$existing" ] && base="$existing"
    done
  fi
  if [ -z "$base" ]; then
    echo "⚠️  Could not fetch the CLIProxyAPI model catalog; Claude ids it does not list stay unavailable" >&2
    rm -rf "$work"
    return 0
  fi

  # shellcheck disable=SC2016 # $models and $id are jq variables
  if ! @jq@ --slurpfile models "$CLAUDE_MODELS_FILE" '
    def version:
      capture("^claude-(?<family>[a-z]+)-(?<major>[0-9]{1,2})(-(?<minor>[0-9]{1,2}))?$")
      | { family, number: [(.major | tonumber), ((.minor // "0") | tonumber)] };
    reduce $models[0][] as $id (.;
      if any(.claude[]; .id == $id) then .
      else
        ([$id | version][0]) as $wanted
        | ([.claude[] | . as $entry | (.id | version) | select(.family == $wanted.family) | { number, entry: $entry }]
            | max_by(.number)) as $newest
        | if $wanted == null or $newest == null then .
          else .claude += [
            $newest.entry
            | .id = $id
            | .display_name = "Claude \($wanted.family[0:1] | ascii_upcase)\($wanted.family[1:]) \($wanted.number | map(tostring) | join("."))"
            # The new model may reject disabled thinking, so never send it.
            | if .thinking then .thinking.zero_allowed = false | del(.thinking.disable_type) else . end
          ]
          end
      end)
  ' "$base" >"$work/merged.json"; then
    echo "⚠️  Could not extend the CLIProxyAPI model catalog" >&2
    rm -rf "$work"
    return 0
  fi

  # shellcheck disable=SC2016 # $merged is a jq variable
  if [ "$fetched" -eq 1 ] && @jq@ -e --slurpfile merged "$work/merged.json" '. == $merged[0]' "$base" >/dev/null; then
    rm -rf "$work"
    return 0
  fi
  hash="$(cksum <"$work/merged.json")"
  name="model-catalog-${hash%% *}.json"
  chmod 600 "$work/merged.json"
  if mv -f "$work/merged.json" "$CONFIG_DIR/$name"; then
    printf '%s' "$name"
  fi
  rm -rf "$work"
}

# The Linux server runs in a container that mounts CONFIG_DIR elsewhere.
model_catalog_dir() {
  if [ "$(uname)" = "Linux" ] && command -v docker >/dev/null 2>&1; then
    printf '%s' "/root/.cli-proxy-api"
  else
    printf '%s' "$CONFIG_DIR"
  fi
}

# Generate config from template
if [ -f "$TEMPLATE" ]; then
  bind_host="$(resolve_bind_host)"
  case "$bind_host" in
  127.0.0.1 | localhost | ::1) ;;
  *)
    if [ -z "${CLIPROXY_API_KEY:-}" ]; then
      echo "ERROR: CLIPROXY_API_KEY is required when binding non-loopback host (${bind_host})" >&2
      exit 1
    fi
    ;;
  esac

  # Cap the primary bulk pool to 3 keys by default so newly added keys can
  # share load without automatically pulling in stale suffixed keys.
  surplus_bulk_primary_max_keys="${SURPLUS_BULK_PRIMARY_MAX_KEYS:-3}"
  if [[ ! $surplus_bulk_primary_max_keys =~ ^[1-9][0-9]{0,2}$ ]]; then
    echo "ERROR: SURPLUS_BULK_PRIMARY_MAX_KEYS must be a positive integer between 1 and 999, got: ${surplus_bulk_primary_max_keys}" >&2
    exit 1
  fi
  resolve_surplus_tier_pool() {
    local _prefix _plural _plural_val _single_val _var _val
    _resolved_surplus_prefix=""
    _resolved_surplus_source=""
    for _prefix in "$@"; do
      _plural="${_prefix}S"
      _plural_val="${!_plural:-}"
      _single_val="${!_prefix:-}"
      if [ -n "${_plural_val//[[:space:],]/}" ]; then
        _resolved_surplus_prefix="$_prefix"
        _resolved_surplus_source="$_plural_val"
        return 0
      elif [ -n "${_single_val//[[:space:],]/}" ]; then
        _resolved_surplus_prefix="$_prefix"
        _resolved_surplus_source="$_single_val"
        return 0
      fi
      while IFS= read -r _var; do
        [ -n "$_var" ] || continue
        _val="${!_var:-}"
        if [ -n "${_val//[[:space:],]/}" ]; then
          _resolved_surplus_prefix="$_prefix"
          return 0
        fi
      done < <(compgen -v "${_prefix}_" || true)
    done
  }

  resolve_surplus_tier_pool SURPLUS_BULK_PRIMARY_API_KEY SURPLUS_BULK_API_KEY SURPLUS_API_KEY
  surplus_bulk_primary_prefixes="$_resolved_surplus_prefix"
  surplus_bulk_primary_source="$_resolved_surplus_source"

  resolve_surplus_tier_pool SURPLUS_BULK_MIN98_API_KEY SURPLUS_BULK_PRIMARY_API_KEY SURPLUS_BULK_API_KEY SURPLUS_API_KEY
  surplus_bulk_min98_prefixes="$_resolved_surplus_prefix"
  surplus_bulk_min98_source="$_resolved_surplus_source"

  resolve_surplus_tier_pool SURPLUS_BULK_MIN97_API_KEY SURPLUS_BULK_PRIMARY_API_KEY SURPLUS_BULK_API_KEY SURPLUS_API_KEY
  surplus_bulk_min97_prefixes="$_resolved_surplus_prefix"
  surplus_bulk_min97_source="$_resolved_surplus_source"

  resolve_surplus_tier_pool SURPLUS_BULK_MIN96_API_KEY SURPLUS_BULK_PRIMARY_API_KEY SURPLUS_BULK_API_KEY SURPLUS_API_KEY
  surplus_bulk_min96_prefixes="$_resolved_surplus_prefix"
  surplus_bulk_min96_source="$_resolved_surplus_source"

  resolve_surplus_tier_pool SURPLUS_UNTRUSTED_MIN98_API_KEY SURPLUS_UNTRUSTED_API_KEY
  surplus_untrusted_min98_prefixes="$_resolved_surplus_prefix"
  surplus_untrusted_min98_source="$_resolved_surplus_source"

  resolve_surplus_tier_pool SURPLUS_UNTRUSTED_MIN97_API_KEY SURPLUS_UNTRUSTED_API_KEY
  surplus_untrusted_min97_prefixes="$_resolved_surplus_prefix"
  surplus_untrusted_min97_source="$_resolved_surplus_source"

  resolve_surplus_tier_pool SURPLUS_UNTRUSTED_MIN96_API_KEY SURPLUS_UNTRUSTED_API_KEY
  surplus_untrusted_min96_prefixes="$_resolved_surplus_prefix"
  surplus_untrusted_min96_source="$_resolved_surplus_source"
  unset _resolved_surplus_prefix _resolved_surplus_source

  # Read the declarative gate URL file so ExecReload picks up topology shifts
  # without waiting for a service restart to refresh Service.Environment.
  boundless_gate_upstream_url_file="${HOME}/.config/cliproxyapi/boundless-gate-upstream-url"
  if [ -f "$boundless_gate_upstream_url_file" ] && [ -r "$boundless_gate_upstream_url_file" ]; then
    file_boundless_gate_url=""
    IFS= read -r file_boundless_gate_url <"$boundless_gate_upstream_url_file" || true
    if [ -n "$file_boundless_gate_url" ]; then
      BOUNDLESS_GATE_UPSTREAM_URL="$file_boundless_gate_url"
    fi
    unset file_boundless_gate_url
  fi
  unset boundless_gate_upstream_url_file

  surplus_gate_upstream_url_file="${HOME}/.config/cliproxyapi/surplus-gate-upstream-url"
  if [ -f "$surplus_gate_upstream_url_file" ] && [ -r "$surplus_gate_upstream_url_file" ]; then
    file_surplus_gate_url=""
    IFS= read -r file_surplus_gate_url <"$surplus_gate_upstream_url_file" || true
    if [ -n "$file_surplus_gate_url" ]; then
      SURPLUS_GATE_UPSTREAM_URL="$file_surplus_gate_url"
    fi
    unset file_surplus_gate_url
  fi
  unset surplus_gate_upstream_url_file

  # Pool NVIDIA_API_KEYS, NVIDIA_API_KEY, NVIDIA_API_KEY_*, and
  # BOT_ACCOUNT_*_NVIDIA_API_KEY(S) in deterministic order.
  nvidia_key_parts=()
  for _nvidia_var in NVIDIA_API_KEYS NVIDIA_API_KEY; do
    _nvidia_val="${!_nvidia_var:-}"
    if [ -n "${_nvidia_val//[[:space:],]/}" ]; then
      nvidia_key_parts+=("$_nvidia_val")
    fi
  done
  while IFS= read -r _nvidia_var; do
    [ -n "$_nvidia_var" ] || continue
    _nvidia_val="${!_nvidia_var:-}"
    if [ -n "${_nvidia_val//[[:space:],]/}" ]; then
      nvidia_key_parts+=("$_nvidia_val")
    fi
  done < <((compgen -v NVIDIA_API_KEY_ || true) | LC_ALL=C sort)
  while IFS= read -r _nvidia_var; do
    case "$_nvidia_var" in
    BOT_ACCOUNT_?*_NVIDIA_API_KEY | BOT_ACCOUNT_?*_NVIDIA_API_KEYS)
      _nvidia_val="${!_nvidia_var:-}"
      if [ -n "${_nvidia_val//[[:space:],]/}" ]; then
        nvidia_key_parts+=("$_nvidia_val")
      fi
      ;;
    esac
  done < <((compgen -v BOT_ACCOUNT_ || true) | LC_ALL=C sort)
  nvidia_key_source=""
  if [ "${#nvidia_key_parts[@]}" -gt 0 ]; then
    nvidia_key_source="$(
      IFS=','
      printf '%s' "${nvidia_key_parts[*]}"
    )"
  fi
  unset nvidia_key_parts _nvidia_var _nvidia_val

  old_umask="$(umask)"
  umask 077
  RENDERED_CONFIG="$CONFIG.rendered"
  rm -f "$RENDERED_CONFIG" "$RENDERED_CONFIG.filtered"
  # The server can bind every interface, so require the client key on every host.
  render_api_key_entries __OPENCODE_API_KEY_ENTRIES__ "${OPENCODE_API_KEYS:-${OPENCODE_API_KEY:-}}" "" "OPENCODE_API_KEY" <"$TEMPLATE" |
    render_api_key_entries __NVIDIA_API_KEY_ENTRIES__ "$nvidia_key_source" "" "" |
    render_api_key_entries __OLLAMA_API_KEY_ENTRIES__ "${OLLAMA_API_KEYS:-},${OLLAMA_API_KEY:-}" ollama-cloud |
    render_api_key_entries __SURPLUS_API_KEY_ENTRIES__ "${SURPLUS_API_KEYS:-${SURPLUS_API_KEY:-}}" "" "SURPLUS_API_KEY:SURPLUS_BULK_API_KEY:SURPLUS_DEEPSEEK_API_KEY" |
    render_api_key_entries __SURPLUS_BULK_API_KEY_ENTRIES__ "${SURPLUS_BULK_API_KEYS:-${SURPLUS_BULK_API_KEY:-${SURPLUS_API_KEYS:-${SURPLUS_API_KEY:-}}}}" "" "SURPLUS_BULK_API_KEY" |
    render_api_key_entries __SURPLUS_BULK_PRIMARY_API_KEY_ENTRIES__ "$surplus_bulk_primary_source" "" "$surplus_bulk_primary_prefixes" "" "$surplus_bulk_primary_max_keys" |
    render_api_key_entries __SURPLUS_BULK_MIN98_API_KEY_ENTRIES__ "$surplus_bulk_min98_source" "" "$surplus_bulk_min98_prefixes" "" "$surplus_bulk_primary_max_keys" |
    render_api_key_entries __SURPLUS_BULK_MIN97_API_KEY_ENTRIES__ "$surplus_bulk_min97_source" "" "$surplus_bulk_min97_prefixes" "" "$surplus_bulk_primary_max_keys" |
    render_api_key_entries __SURPLUS_BULK_MIN96_API_KEY_ENTRIES__ "$surplus_bulk_min96_source" "" "$surplus_bulk_min96_prefixes" "" "$surplus_bulk_primary_max_keys" |
    render_api_key_entries __SURPLUS_DEEPSEEK_API_KEY_ENTRIES__ "${SURPLUS_DEEPSEEK_API_KEYS:-${SURPLUS_DEEPSEEK_API_KEY:-${SURPLUS_API_KEYS:-${SURPLUS_API_KEY:-}}}}" "" "SURPLUS_DEEPSEEK_API_KEY:SURPLUS_BULK_API_KEY" |
    render_api_key_entries __SURPLUS_UNTRUSTED_API_KEY_ENTRIES__ "${SURPLUS_UNTRUSTED_API_KEYS:-${SURPLUS_UNTRUSTED_API_KEY:-}}" "" "SURPLUS_UNTRUSTED_API_KEY" "omit-provider" |
    render_api_key_entries __SURPLUS_UNTRUSTED_MIN98_API_KEY_ENTRIES__ "$surplus_untrusted_min98_source" "" "$surplus_untrusted_min98_prefixes" "omit-provider" |
    render_api_key_entries __SURPLUS_UNTRUSTED_MIN97_API_KEY_ENTRIES__ "$surplus_untrusted_min97_source" "" "$surplus_untrusted_min97_prefixes" "omit-provider" |
    render_api_key_entries __SURPLUS_UNTRUSTED_MIN96_API_KEY_ENTRIES__ "$surplus_untrusted_min96_source" "" "$surplus_untrusted_min96_prefixes" "omit-provider" |
    render_api_key_entries __BOUNDLESS_API_KEY_ENTRIES__ "${BOUNDLESS_API_KEYS:-${BOUNDLESS_API_KEY:-}}" "" "BOUNDLESS_API_KEY" "omit-provider" |
    render_secret_placeholders |
    render_bind_settings |
    render_proxy_url >"$RENDERED_CONFIG"

  # Disable AMP on Linux (causes routing issues with antigravity provider)
  if [ "$(uname)" = "Linux" ]; then
    @sed@ -i \
      -e "s|^ampcode:|# ampcode:|" \
      -e "s|^  upstream-url:|#   upstream-url:|" \
      -e "s|^  upstream-api-key:|#   upstream-api-key:|" \
      -e "s|^  restrict-management-to-localhost:|#   restrict-management-to-localhost:|" \
      -e "s|^  # Map non-prefixed|#   # Map non-prefixed|" \
      -e "s|^  model-mappings:|#   model-mappings:|" \
      -e "s|^    - from:|#     - from:|" \
      -e "s|^      to:|#       to:|" \
      "$RENDERED_CONFIG"
  fi

  if [ -n "${REMOVED_MODELS_FILE:-}" ] && [ -s "$REMOVED_MODELS_FILE" ]; then
    remove_listed_models "$REMOVED_MODELS_FILE" <"$RENDERED_CONFIG" >"$RENDERED_CONFIG.filtered"
    chmod 600 "$RENDERED_CONFIG.filtered"
    mv -f "$RENDERED_CONFIG.filtered" "$RENDERED_CONFIG"
  fi
  model_catalog="$(render_model_catalog)"
  if [ -n "$model_catalog" ]; then
    printf '\nmodels:\n  catalog: "%s/%s"\n' "$(model_catalog_dir)" "$model_catalog" >>"$RENDERED_CONFIG"
  fi
  chmod 600 "$RENDERED_CONFIG"

  # The container bind-mounts this single file, so replacing its inode would
  # hide the new config from the running server. Rewrite it in place so the
  # server's file watcher hot-reloads it, and skip unchanged renders.
  if [ ! -f "$CONFIG" ] || [ "$(<"$RENDERED_CONFIG")" != "$(<"$CONFIG")" ]; then
    cat "$RENDERED_CONFIG" >"$CONFIG"
  fi
  chmod 600 "$CONFIG"
  rm -f "$RENDERED_CONFIG"
  for stale_catalog in "$CONFIG_DIR"/model-catalog-*.json; do
    [ "$stale_catalog" = "$CONFIG_DIR/$model_catalog" ] || rm -f "$stale_catalog"
  done
  umask "$old_umask"
fi

# Keep objectstore-backed config in sync for management UI
OBJECTSTORE_CONFIG_DIR="$CONFIG_DIR/objectstore/config"
OBJECTSTORE_CONFIG="$OBJECTSTORE_CONFIG_DIR/config.yaml"
BACKUP_CONFIG_DIR="$CONFIG_DIR/backup/config"
BACKUP_CONFIG="$BACKUP_CONFIG_DIR/config.yaml"
install -d -m 700 "$OBJECTSTORE_CONFIG_DIR" "$BACKUP_CONFIG_DIR"
rm -f "$OBJECTSTORE_CONFIG" "$BACKUP_CONFIG"
chmod 600 "$CONFIG"
install -m 600 "$CONFIG" "$OBJECTSTORE_CONFIG"
install -m 600 "$CONFIG" "$BACKUP_CONFIG"

# Push auths and config to objectstore so remote-backed config doesn't revert
# locally. Nothing here gates startup, so it runs alongside the server.
push_to_objectstore() {
  cliproxy_has_objectstore_credentials || return 0

  if [ -n "$(ls -A "$AUTH_DIR" 2>/dev/null)" ]; then
    cliproxy_sync_auth_to_s3 "$AUTH_DIR"
  fi

  AWS_ACCESS_KEY_ID="$OBJECTSTORE_ACCESS_KEY" \
    AWS_SECRET_ACCESS_KEY="$OBJECTSTORE_SECRET_KEY" \
    @aws@ s3 sync \
    --endpoint-url="$OBJECTSTORE_ENDPOINT" \
    --no-progress \
    "$OBJECTSTORE_CONFIG_DIR/" \
    "s3://${OBJECTSTORE_BUCKET}/${OBJECTSTORE_PREFIX:-}config/" || true

  AWS_ACCESS_KEY_ID="$OBJECTSTORE_ACCESS_KEY" \
    AWS_SECRET_ACCESS_KEY="$OBJECTSTORE_SECRET_KEY" \
    @aws@ s3 sync \
    --endpoint-url="$OBJECTSTORE_ENDPOINT" \
    --no-progress \
    "$BACKUP_CONFIG_DIR/" \
    "s3://${OBJECTSTORE_BUCKET}/${OBJECTSTORE_PREFIX:-}backup/config/" || true
}

# systemd ExecReload: the running server hot-reloads the re-rendered config and
# auth files, so a home-manager switch does not have to restart it.
if [ "${1:-}" = "render" ]; then
  push_to_objectstore
  exit 0
fi

cd "$CONFIG_DIR"

# Linux: Docker
usage_import() {
  if [ -z "$MANAGEMENT_KEY" ] || [ ! -f "$USAGE_EXPORT_FILE" ]; then
    return 0
  fi
  local escaped_key="${MANAGEMENT_KEY//\\/\\\\}"
  escaped_key="${escaped_key//\"/\\\"}"
  curl -sS --max-time 10 \
    --config <(printf 'header = "Authorization: Bearer %s"\n' "$escaped_key") \
    -H "Content-Type: application/json" \
    -X POST \
    --data-binary @"$USAGE_EXPORT_FILE" \
    "${MANAGEMENT_URL}/usage/import" >/dev/null || true
}

# shellcheck disable=SC2329 # Invoked via trap
usage_export() {
  if [ -z "${MANAGEMENT_KEY:-}" ] || [ -z "${USAGE_EXPORT_FILE:-}" ]; then
    return 0
  fi
  mkdir -p "$(dirname "$USAGE_EXPORT_FILE")"
  # Shutdown runs this from both the TERM and EXIT traps, and the second call
  # finds the container stopped. Only a successful, non-empty export may
  # replace the saved snapshot, or that failure would wipe it locally and in
  # the object store.
  local tmp="${USAGE_EXPORT_FILE}.tmp"
  local escaped_key="${MANAGEMENT_KEY//\\/\\\\}"
  escaped_key="${escaped_key//\"/\\\"}"
  if (umask 077 && curl -fsS --max-time 5 \
    --config <(printf 'header = "Authorization: Bearer %s"\n' "$escaped_key" 2>/dev/null || true) \
    "${MANAGEMENT_URL}/usage/export" \
    -o "$tmp") && [ -s "$tmp" ]; then
    chmod 600 "$tmp"
    mv -f "$tmp" "$USAGE_EXPORT_FILE"
    cliproxy_upload_usage_to_s3 "$USAGE_EXPORT_FILE"
  else
    rm -f "$tmp"
  fi
}

apply_systemd_cgroup_weights() {
  local container_id=""
  local unit=""
  local attempts=50
  local -a root_cmd=()

  command -v systemctl >/dev/null 2>&1 || return 0
  if [ "$(id -u)" -ne 0 ]; then
    if command -v sudo >/dev/null 2>&1; then
      root_cmd=(sudo -n)
    else
      echo "⚠️  Cannot apply CLIProxy cgroup-v2 weights without non-interactive root access" >&2
      return 0
    fi
  fi

  while [ "$attempts" -gt 0 ]; do
    container_id="$(docker inspect --format '{{.Id}}' cliproxyapi 2>/dev/null || true)"
    if [ -n "$container_id" ]; then
      unit="docker-${container_id}.scope"
      if "${root_cmd[@]}" systemctl set-property --runtime "$unit" \
        CPUWeight=10000 IOWeight=10000 2>/dev/null; then
        echo "Applied CLIProxy cgroup-v2 CPU and I/O weights to $unit"
        return 0
      fi
    fi
    attempts=$((attempts - 1))
    sleep 0.1
  done

  echo "⚠️  Could not apply CLIProxy cgroup-v2 weights; Docker limits remain in effect" >&2
}

wait_for_management() {
  if [ -z "$MANAGEMENT_KEY" ]; then
    return 0
  fi
  local attempts=60
  local escaped_key="${MANAGEMENT_KEY//\\/\\\\}"
  escaped_key="${escaped_key//\"/\\\"}"
  for _ in $(seq 1 "$attempts"); do
    if curl -sS --max-time 3 \
      --config <(printf 'header = "Authorization: Bearer %s"\n' "$escaped_key") \
      "${MANAGEMENT_URL}/usage/export" \
      -o /dev/null; then
      return 0
    fi
    sleep 3
  done
  return 1
}

# Remove any stale cliproxyapi container and verify dockerd has released the name.
# Previous SIGKILL of the service can leave the container running inside dockerd
# even though the docker client went away, causing "name already in use" on restart.
ensure_container_removed() {
  local name="$1"
  docker rm -f "$name" 2>/dev/null || true
  for _ in 1 2 3 4 5; do
    if ! docker inspect "$name" >/dev/null 2>&1; then
      return 0
    fi
    sleep 1
    docker rm -f "$name" 2>/dev/null || true
  done
  docker inspect "$name" >/dev/null 2>&1 && return 1
  return 0
}

# Streams the container's logs into the journal until the server is gone. A
# follow that ends while dockerd is unreachable is a daemon restart, which
# live-restore survives, so it waits for dockerd and follows again.
supervise_container() {
  local name="$1" since=0
  while :; do
    docker logs -f --since "$since" "$name" 2>&1 || true
    since="$(date +%s)"
    if docker info >/dev/null 2>&1; then
      [ "$(docker inspect --format '{{.State.Running}}' "$name" 2>/dev/null || true)" = true ] || return 1
    else
      sleep 2
    fi
  done
}

child_pid=""
helper_pid=""
trap 'usage_export' EXIT
# On shutdown, stop the container via dockerd (not kill on the client PID), so
# --rm cleanup runs and the name is freed before the next start.
trap '
  usage_export
  if [ -n "$helper_pid" ]; then
    kill -TERM "$helper_pid" 2>/dev/null || true
  fi
  docker stop --time 15 cliproxyapi 2>/dev/null || docker rm -f cliproxyapi 2>/dev/null || true
  if [ -n "$child_pid" ]; then
    wait "$child_pid" 2>/dev/null || true
  fi
' TERM INT

if [ "$(uname)" = "Linux" ] && command -v docker >/dev/null 2>&1; then
  docker_image="${CLIPROXYAPI_IMAGE:-eceasy/cli-proxy-api:latest@sha256:46474397d01c8c1e982a252e4abda1def7bd07f4f342629dc9d8c4b9a71b1155}"

  # Pulling before docker run kept the port closed for the whole download, so
  # pull alongside the server and let the next restart pick up the new image.
  pull_image() {
    if docker info >/dev/null 2>&1; then
      if [ "${CLIPROXYAPI_SKIP_PULL:-false}" != "true" ]; then
        echo "🔄 Pulling cliproxyapi image ${docker_image} for the next restart..."
        docker pull "$docker_image" || true
      fi
    else
      echo "⏭️ Skipping docker pull (docker not accessible)"
    fi
  }

  if ! ensure_container_removed cliproxyapi; then
    echo "⚠️  Failed to remove stale cliproxyapi container; aborting" >&2
    exit 1
  fi
  install -d -m 700 "$CONFIG_DIR/logs"
  chmod 600 "$CONFIG_DIR/logs/"*.log 2>/dev/null || true

  # Probe management endpoint and import usage in a background helper so the
  # main shell can wait on docker run without the poll loop blocking signals.
  (
    wait_for_management || exit 0
    usage_import
  ) &
  helper_pid=$!

  # Prefer IPv4 inside the --network host container so Cloudflare-fronted
  # upstreams avoid intermittent IPv6 mid-stream drops ("read: no route to host").
  GAI_CONF="$CONFIG_DIR/gai.conf"
  printf 'precedence ::ffff:0:0/96  100\n' >"$GAI_CONF"

  # Detached: an attached client dies with dockerd, and the restart that
  # follows would replace a server that live-restore kept running.
  docker run -d --rm \
    --name cliproxyapi \
    --network host \
    --security-opt=no-new-privileges:true \
    --cap-drop=ALL \
    --cap-add=DAC_OVERRIDE \
    --cap-add=CHOWN \
    --pids-limit 512 \
    --cpu-shares 262144 \
    --blkio-weight 1000 \
    --ulimit core=0:0 \
    --ulimit nofile=65536:65536 \
    -v "$CONFIG:/CLIProxyAPI/config.yaml" \
    -v "$GAI_CONF:/etc/gai.conf:ro" \
    -v "$CONFIG_DIR:/root/.cli-proxy-api" \
    -v "$CONFIG_DIR/logs:/CLIProxyAPI/logs" \
    -e GODEBUG=netdns=cgo \
    -e MANAGEMENT_PASSWORD \
    "$docker_image" >/dev/null
  supervise_container cliproxyapi &
  child_pid=$!
  apply_systemd_cgroup_weights
  push_to_objectstore &

  pull_image &

  wait "$child_pid"
  exit $?
fi

# macOS: Homebrew binary
if [ -x /opt/homebrew/bin/cliproxyapi ]; then
  /opt/homebrew/bin/cliproxyapi -config "$CONFIG" "$@" &
  child_pid=$!
  wait_for_management || true
  usage_import
  wait "$child_pid"
  exit $?
elif [ -x /usr/local/bin/cliproxyapi ]; then
  /usr/local/bin/cliproxyapi -config "$CONFIG" "$@" &
  child_pid=$!
  wait_for_management || true
  usage_import
  wait "$child_pid"
  exit $?
else
  echo "cliproxyapi not found" >&2
  exit 1
fi
