#!/usr/bin/env bash
# Filter a KEY=VALUE dotenv stream to strip secrets that do not belong on the
# target host role (least-privilege secret distribution across the fleet).
# Usage: filter-host-env.sh [host_name] < raw.env > filtered.env
set -euo pipefail

host_name="${1:-${HOST:-$(hostname 2>/dev/null || echo '')}}"
host_name="${host_name%%.*}"

should_drop() {
  local key="$1"
  case "$host_name" in
  kamino | kamino[0-9]*)
    case "$key" in
    HERMES_* | OPENCLAW_* | CPA_MANAGER_ADMIN_KEY | OBJECTSTORE_ACCESS_KEY | OBJECTSTORE_SECRET_KEY)
      return 0
      ;;
    GH_FLEET_APP_11_*)
      # kamino7 runs RoboRev with GitHub App 11.
      [ "$host_name" = "kamino7" ] && return 1
      return 0
      ;;
    GH_FLEET_APP_*_PRIVATE_KEY_B64)
      return 0
      ;;
    KAMINO7_TEST_POSTGRES_PASSWORD)
      # Only kamino7 hosts the RAM-backed test PostgreSQL server.
      [ "$host_name" = "kamino7" ] && return 1
      return 0
      ;;
    TEST_POSTGRES_URL)
      # All kamino workers (kamino1-6, kamino7, kamino8-15) consume TEST_POSTGRES_URL.
      return 1
      ;;
    esac
    ;;
  beskar)
    case "$key" in
    GH_FLEET_APP_*_PRIVATE_KEY_B64 | KAMINO7_TEST_POSTGRES_PASSWORD | TEST_POSTGRES_URL)
      return 0
      ;;
    esac
    ;;
  *)
    case "$key" in
    KAMINO7_TEST_POSTGRES_PASSWORD | TEST_POSTGRES_URL)
      return 0
      ;;
    esac
    ;;
  esac
  return 1
}

while IFS= read -r line || [ -n "$line" ]; do
  trimmed="${line#"${line%%[![:space:]]*}"}"
  key=""
  case "$trimmed" in
  '' | '#'*) ;;
  export[[:space:]]*)
    rest="${trimmed#export}"
    rest="${rest#"${rest%%[![:space:]]*}"}"
    case "$rest" in
    *=*) key="${rest%%=*}" ;;
    esac
    ;;
  *=*)
    key="${trimmed%%=*}"
    ;;
  esac
  key="${key%"${key##*[![:space:]]}"}"
  if [ -n "$key" ] && should_drop "$key"; then
    continue
  fi
  printf '%s\n' "$line"
done
