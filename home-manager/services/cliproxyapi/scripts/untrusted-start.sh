#!/usr/bin/env bash
# Render and run the dedicated untrusted Surplus CLIProxyAPI listener on :8318.
# Isolated from :8317 (separate config dir, container, and upstream keys).
set -euo pipefail
umask 077

JQ="${CLIPROXY_UNTRUSTED_JQ:-@jq@}"
AWK="${CLIPROXY_UNTRUSTED_AWK:-@awk@}"

CONFIG_DIR="${CLIPROXY_UNTRUSTED_CONFIG_DIR:-${HOME}/.cli-proxy-api-untrusted}"
mkdir -p "$CONFIG_DIR" "$CONFIG_DIR/auths" "$CONFIG_DIR/logs"
chmod 700 "$CONFIG_DIR" "$CONFIG_DIR/auths" "$CONFIG_DIR/logs"
TEMPLATE="$CONFIG_DIR/config.template.yaml"
CONFIG="$CONFIG_DIR/config.yaml"

ENV_FILE="${CLIPROXY_UNTRUSTED_ENV_FILE:-${HOME}/dotfiles/.env}"
if [ -f "$ENV_FILE" ]; then
  set -a
  # shellcheck source=/dev/null
  . "$ENV_FILE"
  set +a
fi

if [ ! -f "$TEMPLATE" ]; then
  echo "ERROR: Missing template $TEMPLATE" >&2
  exit 1
fi

collect_surplus_untrusted_keys() {
  local -a parts=()
  local base var val check_ws
  # Prefer dedicated SURPLUS_UNTRUSTED_API_KEY* pool; fall back to normal Surplus
  # keys only if no dedicated untrusted key is configured yet.
  base="${SURPLUS_UNTRUSTED_API_KEYS:-}"
  check_ws="${base//[[:space:],]/}"
  if [ -z "$check_ws" ]; then
    base="${SURPLUS_UNTRUSTED_API_KEY:-}"
    check_ws="${base//[[:space:],]/}"
  fi
  [ -n "$check_ws" ] && parts+=("$base")
  while IFS= read -r var; do
    [ -n "$var" ] || continue
    val="${!var:-}"
    check_ws="${val//[[:space:],]/}"
    [ -n "$check_ws" ] && parts+=("$val")
  done < <(compgen -v "SURPLUS_UNTRUSTED_API_KEY_" | LC_ALL=C sort)

  if [ "${#parts[@]}" -eq 0 ]; then
    local fallback="${SURPLUS_BULK_API_KEYS:-${SURPLUS_BULK_API_KEY:-${SURPLUS_API_KEYS:-${SURPLUS_API_KEY:-}}}}"
    check_ws="${fallback//[[:space:],]/}"
    [ -n "$check_ws" ] && parts+=("$fallback")
  fi

  if [ "${#parts[@]}" -gt 0 ]; then
    (
      IFS=','
      printf '%s' "${parts[*]}"
    )
  fi
}

render_api_key_entries() {
  local placeholder="$1"
  local key_source="$2"
  local candidate existing_key trimmed escaped line
  local -a candidates=()
  local -a api_keys=()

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
  done

  while IFS= read -r line || [ -n "$line" ]; do
    if [ "$line" = "    api-key-entries: ${placeholder}" ]; then
      if [ "${#api_keys[@]}" -eq 0 ]; then
        printf '    api-key-entries: []\n'
      else
        printf '    api-key-entries:\n'
        for candidate in "${api_keys[@]}"; do
          escaped="$(printf '%s' "$candidate" | "$JQ" -Rs .)"
          printf '      - api-key: %s\n' "$escaped"
        done
      fi
    else
      printf '%s\n' "$line"
    fi
  done
}

render_client_api_key() {
  local line client_key="${CLIPROXY_API_KEY:-}" escaped
  while IFS= read -r line || [ -n "$line" ]; do
    if [ -n "$client_key" ] && [ "$line" = '# api-keys:' ]; then
      printf 'api-keys:\n'
    elif [ -n "$client_key" ] && [ "$line" = '#   - "__CLIPROXY_API_KEY__"' ]; then
      escaped="$(printf '%s' "$client_key" | "$JQ" -Rs .)"
      printf '  - %s\n' "$escaped"
    else
      printf '%s\n' "$line"
    fi
  done
}

render_scalars() {
  local mgmt_pw="${CLIPROXY_MANAGEMENT_PASSWORD:-}"
  local proxy_url="${CLIPROXY_PROXY_URL:-}"
  local mgmt_json proxy_json
  mgmt_json="$(printf '%s' "$mgmt_pw" | "$JQ" -Rs .)"
  proxy_json="$(printf '%s' "$proxy_url" | "$JQ" -Rs .)"
  # shellcheck disable=SC2016
  "$AWK" -v mgmt="$mgmt_json" -v proxy="$proxy_json" '
    {
      if ($0 == "  secret-key: \"__CLIPROXY_MANAGEMENT_PASSWORD__\"") {
        print "  secret-key: " mgmt
      } else if ($0 == "proxy-url: \"__CLIPROXY_PROXY_URL__\"") {
        print "proxy-url: " proxy
      } else {
        print $0
      }
    }
  '
}

render_config() {
  local key_source tmp
  key_source="$(collect_surplus_untrusted_keys)"
  tmp="$(mktemp "${CONFIG}.XXXXXX")"
  chmod 600 "$tmp"
  render_client_api_key <"$TEMPLATE" |
    render_scalars |
    render_api_key_entries __SURPLUS_UNTRUSTED_API_KEY_ENTRIES__ "$key_source" >"$tmp"
  mv -f "$tmp" "$CONFIG"
}

render_config

if [ "${1:-}" = "render" ]; then
  exit 0
fi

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
trap '
  docker stop --time 15 cliproxyapi-untrusted 2>/dev/null || docker rm -f cliproxyapi-untrusted 2>/dev/null || true
  if [ -n "$child_pid" ]; then
    wait "$child_pid" 2>/dev/null || true
  fi
' TERM INT

if [ "$(uname)" = "Linux" ] && command -v docker >/dev/null 2>&1; then
  docker_image="${CLIPROXYAPI_IMAGE:-eceasy/cli-proxy-api:latest@sha256:f5b2697cf0e36c1194cd2c9ce0ae95525f14a7ba96018df59b9983f7be97af32}"

  if ! ensure_container_removed cliproxyapi-untrusted; then
    echo "ERROR: Failed to remove stale cliproxyapi-untrusted container; aborting" >&2
    exit 1
  fi

  GAI_CONF="$CONFIG_DIR/gai.conf"
  printf 'precedence ::ffff:0:0/96  100\n' >"$GAI_CONF"

  docker run -d --rm \
    --name cliproxyapi-untrusted \
    --network host \
    --security-opt=no-new-privileges:true \
    --cap-drop=ALL \
    --cap-add=DAC_OVERRIDE \
    --cap-add=CHOWN \
    --pids-limit 512 \
    --ulimit core=0:0 \
    --ulimit nofile=65536:65536 \
    -v "$CONFIG:/CLIProxyAPI/config.yaml" \
    -v "$GAI_CONF:/etc/gai.conf:ro" \
    -v "$CONFIG_DIR:/root/.cli-proxy-api-untrusted" \
    -v "$CONFIG_DIR/logs:/CLIProxyAPI/logs" \
    -e GODEBUG=netdns=cgo \
    "$docker_image" >/dev/null

  supervise_container cliproxyapi-untrusted &
  child_pid=$!
  wait "$child_pid"
  exit $?
fi

echo "ERROR: cliproxyapi-untrusted requires Linux with Docker" >&2
exit 1
