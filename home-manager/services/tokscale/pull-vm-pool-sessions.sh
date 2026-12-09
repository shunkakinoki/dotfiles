#!/usr/bin/env bash
# Pull VM Pool session transcripts (harvested when each VM is reaped) into a
# local root that Tokscale and the harness history archiver scan. Only Kyber
# runs it, so each VM's usage is counted once.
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

# Paths come from an agent-controlled VM. The Worker already restricts them, but
# they are rechecked here before touching disk, and existing files are never
# overwritten so one VM cannot clobber another's sessions.
max_file_bytes=$((256 * 1024 * 1024))
max_vm_bytes=$((2 * 1024 * 1024 * 1024))
max_vm_files=5000
path_pattern='^(claude/projects|claude-cliproxy/projects|codex-cliproxy/sessions)(/[A-Za-z0-9._-]+)+\.jsonl$'
ingest() {
  local vm="$1" path total=0 size
  curl -fsS --max-time 60 --max-filesize $((4 * 1024 * 1024)) -H @"$work/auth" \
    "${base_url}/internal/sessions/${vm}" -o "$work/manifest.json" || return 1
  # Over-cap VMs return 2 so they are recorded and never retried.
  [ "$(jq '.files | length' "$work/manifest.json")" -le "$max_vm_files" ] || return 2
  [ "$(jq '[.files[].size] | add // 0' "$work/manifest.json")" -le "$max_vm_bytes" ] || return 2
  jq -r '.files[].path' "$work/manifest.json" >"$work/paths" || return 1
  while IFS= read -r path; do
    [[ "$path" =~ $path_pattern ]] || continue
    [[ "/$path/" == */../* || "/$path/" == */./* ]] && continue
    [ -e "$root/$path" ] && continue
    mkdir -p "$root/$(dirname "$path")" || return 1
    curl -fsS --max-time 600 --max-filesize "$max_file_bytes" -H @"$work/auth" \
      "${base_url}/internal/sessions/${vm}/${path}" -o "$work/file" || return 1
    size="$(wc -c <"$work/file")"
    total=$((total + size))
    [ "$total" -le "$max_vm_bytes" ] || return 2
    mv "$work/file" "$root/$path" || return 1
  done <"$work/paths"
}

ingested=0
failed=0
while IFS= read -r vm; do
  [[ "$vm" =~ ^[A-Za-z0-9_-]+$ ]] || continue
  grep -qxF "$vm" "$state" && continue
  status=0
  ingest "$vm" || status=$?
  if [ "$status" -eq 0 ]; then
    echo "$vm" >>"$state"
    ingested=$((ingested + 1))
  elif [ "$status" -eq 2 ]; then
    echo "$vm" >>"$state"
    echo "VM Pool sessions for ${vm} exceed the size cap; skipped" >&2
    failed=$((failed + 1))
  else
    echo "VM Pool sessions for ${vm} failed; retrying next run" >&2
    failed=$((failed + 1))
  fi
done <"$work/ids"

echo "VM Pool sessions: ingested=${ingested} failed=${failed}"
