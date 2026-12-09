#!/usr/bin/env bash
# Pull VM Pool session transcripts (harvested when each VM is reaped) from the
# vm-pool-sessions R2 bucket into a local root that Tokscale and the harness
# history archiver scan. Only Kyber runs it, so each VM's usage is counted once.
set -euo pipefail

root="${VM_POOL_SESSIONS_ROOT:?VM_POOL_SESSIONS_ROOT is required}"
state="${VM_POOL_SESSIONS_STATE:-${HOME}/.local/state/vm-pool-sessions/ingested}"

key_id="${VM_POOL_SESSIONS_R2_ACCESS_KEY_ID:-}"
secret_key="${VM_POOL_SESSIONS_R2_SECRET_ACCESS_KEY:-}"
if [ -z "$key_id" ] || [ -z "$secret_key" ]; then
  env_file="${AGENTS_PRD_ENV_FILE:-${HOME}/.config/agenix/agents-prd.env}"
  doppler_token="$(sed -n 's/^DOPPLER_TOKEN=//p' "$env_file" 2>/dev/null | head -n 1 | tr -d "\"'" || true)"
  if [ -z "$doppler_token" ]; then
    echo "no agents/prd Doppler token; skipping VM Pool session pull" >&2
    exit 0
  fi
  agents_secret() {
    env -u DOPPLER_PROJECT -u DOPPLER_CONFIG DOPPLER_TOKEN="$doppler_token" \
      doppler secrets get "$1" --plain --project agents --config prd
  }
  key_id="$(agents_secret VM_POOL_SESSIONS_R2_ACCESS_KEY_ID)"
  secret_key="$(agents_secret VM_POOL_SESSIONS_R2_SECRET_ACCESS_KEY)"
fi

# An env-defined rclone remote keeps the read-only R2 key out of argv and disk.
export RCLONE_CONFIG_VMPOOL_TYPE=s3
export RCLONE_CONFIG_VMPOOL_PROVIDER=Cloudflare
export RCLONE_CONFIG_VMPOOL_ENDPOINT="${VM_POOL_SESSIONS_R2_ENDPOINT:-https://121992ad6957cb0370fbda3384957564.r2.cloudflarestorage.com}"
export RCLONE_CONFIG_VMPOOL_ACCESS_KEY_ID="$key_id"
export RCLONE_CONFIG_VMPOOL_SECRET_ACCESS_KEY="$secret_key"
bucket="vmpool:vm-pool-sessions"

mkdir -p "$root" "$(dirname "$state")"
touch "$state"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

# The Worker writes a VM's manifest last, so it marks a finished harvest.
rclone lsf --files-only "${bucket}/manifests/" >"$work/manifests"

ingested=0
failed=0
while IFS= read -r name; do
  vm="${name%.json}"
  [[ "$vm" =~ ^[A-Za-z0-9_-]+$ ]] || continue
  grep -qxF "$vm" "$state" && continue
  # Every VM merges into one root; --ignore-existing keeps one VM from
  # clobbering another's sessions. Exit 8 means --max-transfer was reached.
  status=0
  rclone copy "${bucket}/sessions/${vm}" "$root" --ignore-existing \
    --include '/claude/projects/**.jsonl' \
    --include '/claude-cliproxy/projects/**.jsonl' \
    --include '/codex-cliproxy/sessions/**.jsonl' \
    --max-size 256M --max-transfer 2G --cutoff-mode cautious || status=$?
  if [ "$status" -eq 0 ]; then
    echo "$vm" >>"$state"
    ingested=$((ingested + 1))
  elif [ "$status" -eq 8 ]; then
    echo "$vm" >>"$state"
    echo "VM Pool sessions for ${vm} exceed the size cap; skipped" >&2
    failed=$((failed + 1))
  else
    echo "VM Pool sessions for ${vm} failed; retrying next run" >&2
    failed=$((failed + 1))
  fi
done <"$work/manifests"

echo "VM Pool sessions: ingested=${ingested} failed=${failed}"
