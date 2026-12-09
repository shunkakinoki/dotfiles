#!/usr/bin/env bash
# Pull VM Pool session archives (harvested when each VM is reaped) into a local
# root that Tokscale and the harness history archiver scan. Only Kyber runs it,
# so each VM's usage is counted once.
set -euo pipefail

base_url="${VM_POOL_URL:-https://vm-pool.shunkakinoki.com}"
root="${VM_POOL_SESSIONS_ROOT:?VM_POOL_SESSIONS_ROOT is required}"
state="${VM_POOL_SESSIONS_STATE:-${HOME}/.local/state/vm-pool-sessions/ingested}"

token="${VM_POOL_USAGE_TOKEN:-}"
if [ -z "$token" ]; then
  env_file="${AGENTS_PRD_ENV_FILE:-${HOME}/.config/agenix/agents-prd.env}"
  doppler_token="$(sed -n 's/^DOPPLER_TOKEN=//p' "$env_file" 2>/dev/null | head -n 1 | tr -d "\"'" || true)"
  if [ -z "$doppler_token" ]; then
    echo "no agents/prd Doppler token; skipping VM Pool session pull" >&2
    exit 0
  fi
  token="$(
    env -u DOPPLER_PROJECT -u DOPPLER_CONFIG DOPPLER_TOKEN="$doppler_token" \
      doppler secrets get VM_POOL_USAGE_TOKEN --plain --project agents --config prd
  )"
fi

mkdir -p "$root" "$(dirname "$state")"
touch "$state"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

# A header file keeps the token out of the process list.
printf 'authorization: Bearer %s\n' "$token" >"$work/auth"

cursor=""
: >"$work/ids"
while :; do
  url="${base_url}/internal/sessions"
  if [ -n "$cursor" ]; then
    url="${url}?cursor=$(jq -rn --arg c "$cursor" '$c | @uri')"
  fi
  curl -fsS --max-time 60 -H @"$work/auth" "$url" -o "$work/page.json"
  jq -r '.sessions[].vmId' "$work/page.json" >>"$work/ids"
  cursor="$(jq -r '.cursor // empty' "$work/page.json")"
  [ -n "$cursor" ] || break
done

# The archive comes from an agent-controlled VM: extract into a scratch dir and
# copy back only regular files, so planted links cannot write outside the root.
# Existing files are never overwritten, so one VM cannot clobber another's
# sessions. Returns 2 for an archive over the size caps, which is never retried.
max_archive_bytes=$((256 * 1024 * 1024))
max_extracted_bytes=$((2 * 1024 * 1024 * 1024))
ingest() {
  local vm="$1" extract="$work/extract" size
  rm -rf "$extract" && mkdir "$extract" || return 1
  curl -fsS --max-time 600 --max-filesize "$max_archive_bytes" -H @"$work/auth" \
    "${base_url}/internal/sessions/${vm}" -o "$work/archive.tar.gz" || return 1
  # head closing early SIGPIPEs gzip; a corrupt archive still fails in tar below.
  size="$(gzip -dc "$work/archive.tar.gz" 2>/dev/null | head -c "$((max_extracted_bytes + 1))" | wc -c || true)"
  [ "$size" -le "$max_extracted_bytes" ] || return 2
  tar -xzf "$work/archive.tar.gz" -C "$extract" --no-same-owner --no-same-permissions || return 1
  # Hardlinked and sparse members expand past the stream size, so cap the
  # logical bytes that would be copied and drop multiply-linked files.
  (cd "$extract" && find . -type f -links 1 -print0) >"$work/files" || return 1
  local total=0 file
  while IFS= read -r -d '' file; do
    total=$((total + $(wc -c <"$extract/$file")))
    [ "$total" -le "$max_extracted_bytes" ] || return 2
  done <"$work/files"
  while IFS= read -r -d '' file; do
    [ -e "$root/$file" ] && continue
    mkdir -p "$root/$(dirname "$file")" || return 1
    cp "$extract/$file" "$root/$file" || return 1
  done <"$work/files"
}

ingested=0
failed=0
rejected=0
while IFS= read -r vm; do
  [[ "$vm" =~ ^[A-Za-z0-9_-]+$ ]] || continue
  grep -qxF "$vm" "$state" && continue
  status=0
  ingest "$vm" || status=$?
  case "$status" in
    0)
      echo "$vm" >>"$state"
      ingested=$((ingested + 1))
      ;;
    2)
      echo "VM Pool session archive ${vm} exceeds size cap; skipping permanently" >&2
      echo "$vm" >>"$state"
      rejected=$((rejected + 1))
      ;;
    *)
      echo "VM Pool session archive ${vm} failed; retrying next run" >&2
      failed=$((failed + 1))
      ;;
  esac
done <"$work/ids"

echo "VM Pool sessions: ingested=${ingested} failed=${failed} rejected=${rejected}"
