#!/usr/bin/env bash
set -euo pipefail

# Opt-in local FreeLLMAPI container (https://github.com/tashfeenahmed/freellmapi)
# serving aggregated $0 free-tier LLM providers behind CLIProxyAPI.
# Binds strictly to loopback (127.0.0.1) and exits cleanly when unconfigured.

DOTFILES_ENV="${DOTFILES_ENV_FILE:-$HOME/dotfiles/.env}"
SERVICE_DIR="${FREELLMAPI_DIR:-$HOME/.freellmapi}"
SERVICE_ENV="$SERVICE_DIR/.env"
DATA_DIR="$SERVICE_DIR/data"
CONFIG_FILE="${FREELLMAPI_CONFIG_FILE:-$SERVICE_DIR/config.json}"
CONTAINER_NAME="${FREELLMAPI_CONTAINER_NAME:-freellmapi}"
MODE="${1:-run}"

load_env_file() {
  local file="$1"
  if [ -f "$file" ]; then
    set -a
    # shellcheck disable=SC1090
    source "$file"
    set +a
  fi
}

load_env_file "$DOTFILES_ENV"
load_env_file "$SERVICE_ENV"

if [ "${FREELLMAPI_ENABLED:-auto}" = "false" ] || [ "${FREELLMAPI_ENABLED:-auto}" = "0" ]; then
  if [ "$MODE" = "--is-enabled" ]; then
    echo "no"
    exit 0
  fi
  [ "$MODE" = "--check-enabled" ] && exit 0
  echo "FreeLLMAPI disabled via FREELLMAPI_ENABLED=${FREELLMAPI_ENABLED}; skipping."
  exit 0
fi

ENCRYPTION_KEY="${FREELLMAPI_ENCRYPTION_KEY:-${ENCRYPTION_KEY:-}}"
if [ -z "$ENCRYPTION_KEY" ]; then
  if [ "${FREELLMAPI_ENABLED:-auto}" = "true" ] || [ "${FREELLMAPI_ENABLED:-auto}" = "1" ]; then
    echo "ERROR: FREELLMAPI_ENCRYPTION_KEY is required when FREELLMAPI_ENABLED=true." >&2
    exit 1
  fi
  if [ "$MODE" = "--is-enabled" ]; then
    echo "no"
    exit 0
  fi
  [ "$MODE" = "--check-enabled" ] && exit 0
  echo "FreeLLMAPI not configured (FREELLMAPI_ENCRYPTION_KEY unset); skipping."
  exit 0
fi

if [ "$MODE" = "--check-enabled" ]; then
  exit 0
fi
if [ "$MODE" = "--is-enabled" ]; then
  echo "yes"
  exit 0
fi

if ! command -v docker >/dev/null 2>&1; then
  echo "ERROR: docker is required to run FreeLLMAPI." >&2
  exit 1
fi

PORT="${FREELLMAPI_PORT:-3001}"
IMAGE="${FREELLMAPI_IMAGE:-ghcr.io/tashfeenahmed/freellmapi:latest@sha256:98bfe870c08b266a4494206738f872ea2662b3efd5331a42c8ebf56835e27c1c}"

case "$PORT" in
'' | *[!0-9]*)
  echo "ERROR: FREELLMAPI_PORT must be numeric (1-65535), got: $PORT" >&2
  exit 1
  ;;
esac
if [ "$PORT" -lt 1 ] || [ "$PORT" -gt 65535 ]; then
  echo "ERROR: FREELLMAPI_PORT must be between 1 and 65535, got: $PORT" >&2
  exit 1
fi

install -d -m 700 "$SERVICE_DIR" "$DATA_DIR"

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

cleanup() {
  docker stop --time 15 "$CONTAINER_NAME" 2>/dev/null || docker rm -f "$CONTAINER_NAME" 2>/dev/null || true
}
trap cleanup TERM INT

if ! ensure_container_removed "$CONTAINER_NAME"; then
  echo "ERROR: Failed to remove stale $CONTAINER_NAME container." >&2
  exit 1
fi

docker_args=(
  run --rm
  --name "$CONTAINER_NAME"
  -p "127.0.0.1:${PORT}:3001"
  --add-host=host.docker.internal:host-gateway
  --security-opt=no-new-privileges:true
  --cap-drop=ALL
  --cap-add=CHOWN
  --cap-add=DAC_OVERRIDE
  --cap-add=SETUID
  --cap-add=SETGID
  --pids-limit 256
  --ulimit core=0:0
  -v "${DATA_DIR}:/app/server/data"
  -e "ENCRYPTION_KEY"
  -e "NODE_ENV=production"
  -e "PORT=3001"
  -e "FREELLMAPI_HOST_BIND=127.0.0.1"
)

if [ -f "$CONFIG_FILE" ]; then
  chmod 600 "$CONFIG_FILE" 2>/dev/null || true
  docker_args+=(
    -v "${CONFIG_FILE}:/app/freellmapi.config.json:ro"
    -e "FREEAPI_CONFIG_PATH=/app/freellmapi.config.json"
  )
fi

if [ -n "${FREELLMAPI_PROXY_URL:-}" ]; then
  docker_args+=(-e "PROXY_URL=${FREELLMAPI_PROXY_URL}")
fi

export ENCRYPTION_KEY
exec docker "${docker_args[@]}" "$IMAGE"
