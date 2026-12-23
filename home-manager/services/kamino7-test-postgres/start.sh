#!/usr/bin/env bash
# Start or reconcile the RAM-backed kamino7-test-postgres container bound strictly
# to the host's Tailscale IPv4 address (never 0.0.0.0).
set -euo pipefail

CONTAINER_NAME="${KAMINO7_TEST_POSTGRES_CONTAINER:-kamino7-test-postgres}"
IMAGE="${KAMINO7_TEST_POSTGRES_IMAGE:-postgres:16-alpine}"
PORT="${KAMINO7_TEST_POSTGRES_PORT:-5433}"
TMPFS_SIZE="${KAMINO7_TEST_POSTGRES_TMPFS_SIZE:-16g}"
SHM_SIZE="${KAMINO7_TEST_POSTGRES_SHM_SIZE:-8g}"
ENV_FILE="${KAMINO7_TEST_POSTGRES_ENV_FILE:-/etc/kamino7-test-postgres.env}"

strip_quotes() {
  local v="$1"
  v="${v#\"}"
  v="${v%\"}"
  v="${v#\'}"
  v="${v%\'}"
  printf '%s' "$v"
}

resolve_tailscale_ip() {
  local ip
  ip="$(tailscale ip -4 2>/dev/null | head -n 1 || true)"
  if [[ ! $ip =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$ ]] || [ "$ip" = "0.0.0.0" ]; then
    echo "kamino7-test-postgres: refusing to start without a valid non-wildcard Tailscale IPv4 address" >&2
    return 1
  fi
  printf '%s' "$ip"
}

read_env_key() {
  local file="$1"
  local key="$2"
  [ -r "$file" ] || return 1
  local val
  val="$(sed -n "s/^${key}=//p" "$file" 2>/dev/null | head -n 1 || true)"
  val="$(strip_quotes "$val")"
  [ -n "$val" ] || return 1
  printf '%s' "$val"
}

resolve_password() {
  if [ -n "${KAMINO7_TEST_POSTGRES_PASSWORD:-}" ]; then
    printf '%s' "$KAMINO7_TEST_POSTGRES_PASSWORD"
    return 0
  fi
  if [ -n "${TEST_POSTGRES_PASSWORD:-}" ]; then
    printf '%s' "$TEST_POSTGRES_PASSWORD"
    return 0
  fi

  local val=""
  val="$(read_env_key "$ENV_FILE" KAMINO7_TEST_POSTGRES_PASSWORD || true)"
  if [ -z "$val" ]; then
    val="$(read_env_key "$ENV_FILE" TEST_POSTGRES_PASSWORD || true)"
  fi
  if [ -n "$val" ]; then
    printf '%s' "$val"
    return 0
  fi

  if command -v doppler >/dev/null 2>&1; then
    val="$(env -u DOPPLER_PROJECT -u DOPPLER_CONFIG doppler secrets get KAMINO7_TEST_POSTGRES_PASSWORD --plain --project agents --config prd 2>/dev/null || true)"
    if [ -n "$val" ]; then
      printf '%s' "$val"
      return 0
    fi
  fi

  echo "kamino7-test-postgres: missing KAMINO7_TEST_POSTGRES_PASSWORD (checked env, ${ENV_FILE}, and Doppler agents/prd)" >&2
  return 1
}

main() {
  local tailscale_ip
  tailscale_ip="$(resolve_tailscale_ip)"

  if docker ps --format '{{.Names}}' | grep -qx "$CONTAINER_NAME"; then
    local bound
    bound="$(docker port "$CONTAINER_NAME" 5432/tcp 2>/dev/null | head -n 1 || true)"
    if [ "$bound" = "${tailscale_ip}:${PORT}" ]; then
      exit 0
    fi
    echo "kamino7-test-postgres: container ${CONTAINER_NAME} is already running (bound=${bound:-unknown}); skipping disruptive recreate" >&2
    exit 0
  fi

  if docker ps -a --format '{{.Names}}' | grep -qx "$CONTAINER_NAME"; then
    docker rm -f "$CONTAINER_NAME" >/dev/null
  fi

  local password
  password="$(resolve_password)"

  docker run -d \
    --name "$CONTAINER_NAME" \
    --restart unless-stopped \
    -p "${tailscale_ip}:${PORT}:5432" \
    --shm-size="$SHM_SIZE" \
    --mount "type=tmpfs,destination=/var/lib/postgresql/data,tmpfs-size=${TMPFS_SIZE}" \
    -e "POSTGRES_PASSWORD=${password}" \
    -e "POSTGRES_INITDB_ARGS=--no-sync" \
    "$IMAGE" \
    postgres \
    -c fsync=off \
    -c synchronous_commit=off \
    -c full_page_writes=off \
    -c shared_buffers=8GB \
    -c max_connections=400 \
    -c work_mem=32MB \
    -c maintenance_work_mem=512MB \
    -c max_locks_per_transaction=256 \
    -c checkpoint_timeout=30min \
    -c max_wal_size=4GB \
    -c autovacuum=off \
    -c log_min_duration_statement=10000 >/dev/null
}

main "$@"
