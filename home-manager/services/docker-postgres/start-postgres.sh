#!/usr/bin/env bash
set -euo pipefail

CONTAINER_NAME="postgres"
IMAGE="postgres:18@sha256:64c8b0d31e4ab6ea665e8426ea406a94bf52de3c05b3a4a8bf713704eefa9328"
HOST_PORT="5432"
CONTAINER_PORT="5432"
DATA_VOLUME="${POSTGRES_DATA_VOLUME:-postgres-data}"
PASSWORD_FILE="${POSTGRES_PASSWORD_FILE:-${XDG_STATE_HOME:-$HOME/.local/state}/docker-postgres/password}"
MAX_RETRIES="${DOCKER_WAIT_RETRIES:-60}"
RETRY_INTERVAL=5
# Keep in sync with RestartPreventExitStatus in default.nix.
MIGRATION_REQUIRED_STATUS=78

log() {
  echo "$(date '+%Y-%m-%d %H:%M:%S') [docker-postgres] $*"
}

wait_for_docker() {
  log "Waiting for Docker daemon..."
  local attempt=0
  while [ "$attempt" -lt "$MAX_RETRIES" ]; do
    if docker info >/dev/null 2>&1; then
      log "Docker daemon is ready"
      return 0
    fi
    attempt=$((attempt + 1))
    log "Docker not ready (attempt $attempt/$MAX_RETRIES), retrying in ${RETRY_INTERVAL}s..."
    sleep "$RETRY_INTERVAL"
  done
  if [ "${DOCKER_SKIP_IF_UNAVAILABLE:-0}" = "1" ]; then
    log "Docker daemon not running after $((MAX_RETRIES * RETRY_INTERVAL))s; skipping PostgreSQL auto-start"
    exit 0
  fi
  log "ERROR: Docker daemon did not become available after $((MAX_RETRIES * RETRY_INTERVAL))s"
  return 1
}

ensure_container() {
  if docker container inspect "$CONTAINER_NAME" >/dev/null 2>&1; then
    local state binding trust cap_drop cap_add pids_limit core_ulimit
    local cap cap_drop_all=0 cap_add_ok=1
    binding=$(docker container inspect --format '{{range (index .HostConfig.PortBindings "5432/tcp")}}{{.HostIp}}:{{.HostPort}}{{"\n"}}{{end}}' "$CONTAINER_NAME")
    trust=$(docker container inspect --format '{{range .Config.Env}}{{if eq . "POSTGRES_HOST_AUTH_METHOD=trust"}}trust{{end}}{{end}}' "$CONTAINER_NAME")
    cap_drop=$(docker container inspect --format '{{range .HostConfig.CapDrop}}{{.}}{{"\n"}}{{end}}' "$CONTAINER_NAME")
    cap_add=$(docker container inspect --format '{{range .HostConfig.CapAdd}}{{.}}{{"\n"}}{{end}}' "$CONTAINER_NAME")
    pids_limit=$(docker container inspect --format '{{.HostConfig.PidsLimit}}' "$CONTAINER_NAME")
    core_ulimit=$(docker container inspect --format '{{range .HostConfig.Ulimits}}{{if eq .Name "core"}}{{.Soft}}:{{.Hard}}{{"\n"}}{{end}}{{end}}' "$CONTAINER_NAME")
    while IFS= read -r cap; do
      [ "$cap" = "ALL" ] && cap_drop_all=1
    done <<<"$cap_drop"
    while IFS= read -r cap; do
      [ -z "$cap" ] && continue
      case "$cap" in
      CHOWN | DAC_OVERRIDE | FOWNER | SETGID | SETUID | CAP_CHOWN | CAP_DAC_OVERRIDE | CAP_FOWNER | CAP_SETGID | CAP_SETUID) ;;
      *) cap_add_ok=0 ;;
      esac
    done <<<"$cap_add"
    if [ "$binding" != "127.0.0.1:${HOST_PORT}" ] ||
      [ "$trust" = trust ] ||
      [ "$cap_drop_all" -ne 1 ] ||
      [ "$cap_add_ok" -ne 1 ] ||
      ! [[ $pids_limit =~ ^[1-9][0-9]*$ ]] ||
      [ "$core_ulimit" != "0:0" ]; then
      log "ERROR: Existing container requires a storage-preserving security migration; see docker-postgres/README.md"
      return "$MIGRATION_REQUIRED_STATUS"
    fi
    state=$(docker container inspect --format '{{.State.Status}}' "$CONTAINER_NAME")
    if [ "$state" = "running" ]; then
      log "Container '$CONTAINER_NAME' is already running"
      return 0
    fi
    log "Container '$CONTAINER_NAME' exists but is $state, starting..."
    docker start "$CONTAINER_NAME"
    log "Container '$CONTAINER_NAME' started"
  else
    umask 077
    mkdir -p "$(dirname "$PASSWORD_FILE")"
    if [ ! -s "$PASSWORD_FILE" ]; then
      od -An -N32 -tx1 /dev/urandom | tr -d ' \n' >"$PASSWORD_FILE"
    fi
    chmod 600 "$PASSWORD_FILE"
    log "Container '$CONTAINER_NAME' does not exist, creating..."
    docker run -d \
      --name "$CONTAINER_NAME" \
      --restart=unless-stopped \
      --security-opt=no-new-privileges:true \
      --cap-drop=ALL \
      --cap-add=CHOWN \
      --cap-add=DAC_OVERRIDE \
      --cap-add=FOWNER \
      --cap-add=SETGID \
      --cap-add=SETUID \
      --pids-limit 512 \
      --ulimit core=0:0 \
      -p "127.0.0.1:${HOST_PORT}:${CONTAINER_PORT}" \
      --mount "type=volume,src=${DATA_VOLUME},dst=/var/lib/postgresql" \
      --mount "type=bind,src=${PASSWORD_FILE},dst=/run/secrets/postgres-password,readonly" \
      -e POSTGRES_DB=trails_api \
      -e POSTGRES_PASSWORD_FILE=/run/secrets/postgres-password \
      -e POSTGRES_HOST_AUTH_METHOD=scram-sha-256 \
      "$IMAGE"
    log "Container '$CONTAINER_NAME' created and started"
  fi
}

verify_postgres() {
  log "Verifying PostgreSQL is accepting connections..."
  local attempt=0
  local max_verify=12
  while [ "$attempt" -lt "$max_verify" ]; do
    if docker exec "$CONTAINER_NAME" pg_isready -U postgres >/dev/null 2>&1; then
      local trust_rules
      trust_rules=$(docker exec "$CONTAINER_NAME" psql -U postgres -d postgres -At -v ON_ERROR_STOP=1 \
        -c "SELECT count(*) FROM pg_hba_file_rules WHERE error IS NOT NULL OR (type IN ('host', 'hostssl', 'hostnossl') AND auth_method = 'trust');")
      if [ "$trust_rules" != 0 ]; then
        log "ERROR: PostgreSQL has unsafe or invalid network authentication rules; see docker-postgres/README.md"
        return 1
      fi
      log "PostgreSQL is ready and accepting connections"
      return 0
    fi
    attempt=$((attempt + 1))
    sleep 2
  done
  log "ERROR: PostgreSQL did not become ready"
  return 1
}

wait_for_docker
ensure_container
verify_postgres
log "Done"
