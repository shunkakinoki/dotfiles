#!/usr/bin/env bash
# Pull VM Pool session transcripts (harvested when each VM is reaped) from the
# vm-pool-sessions R2 bucket into Beskar's private Tokscale usage cache. The
# source bucket retains raw history; the host does not re-export those files.
set -euo pipefail
umask 077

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

# Bound each pull before copying data, and keep staging outside the roots
# Tokscale scans. A completed marker means every listed object was checked.
max_manifest_bytes=$((2 * 1024 * 1024))
max_file_bytes=$((256 * 1024 * 1024))
max_total_bytes=$((2 * 1024 * 1024 * 1024))
max_files=5000

[ ! -L "$root" ] && [ ! -L "$root/.staging" ] && [ ! -L "$state" ] || exit 1
mkdir -p "$root/.staging" "$(dirname "$state")"
touch "$state"
work="$(mktemp -d "$root/.staging/pull.XXXXXXXX")"
trap 'rm -rf "$work"' EXIT

rclone lsf --files-only "${bucket}/manifests/" >"$work/manifests"

vm_path() {
  local vm="$1" path="$2" remainder prefix
  remainder="${path#*/}"
  prefix="${path%%/*}/${remainder%%/*}"
  printf '%s/%s/%s' "$prefix" "$vm" "${path#"$prefix"/}"
}

safe_parent() {
  local relative="$1" parent="$root" segment
  while [ -n "$relative" ]; do
    segment="${relative%%/*}"
    parent="$parent/$segment"
    [ ! -L "$parent" ] || return 1
    [ ! -e "$parent" ] || [ -d "$parent" ] || return 1
    [ "$relative" != "$segment" ] || break
    relative="${relative#*/}"
  done
}

pull_vm() {
  local vm="$1" path size relative dest file
  if ! rclone cat --count "$((max_manifest_bytes + 1))" "${bucket}/manifests/$vm.json" >"$work/manifest.json" ||
    [ "$(wc -c <"$work/manifest.json")" -gt "$max_manifest_bytes" ]; then
    return 1
  fi
  if ! jq -e -r --argjson max_files "$max_files" --argjson max_file "$max_file_bytes" --argjson max_total "$max_total_bytes" '
    .files as $files
    | if ($files | type) != "array" then error("invalid files") else $files end
    | if length > $max_files or ([.[].path] | unique | length) != length
      then error("too many or duplicate files") else . end
    | if all(.[];
      ((.path | type) == "string") and
      (.path | test("^(claude/projects|claude-cliproxy/projects|codex-cliproxy/sessions|pi-cliproxy/sessions|opencode/sessions|fx-cliproxy/sessions)(/[A-Za-z0-9._-]+)+\\.jsonl$")) and
      (.path | split("/") | all(. != "." and . != "..")) and
      ((.size | type) == "number") and (.size >= 0 and .size == (.size | floor) and .size <= $max_file))
      then . else error("invalid manifest entry") end
    | if (map(.size) | add // 0) > $max_total then error("too many bytes") else . end
    | (map([.path, .size] | @tsv) | join("\n"))
  ' "$work/manifest.json" >"$work/entries" 2>/dev/null; then
    return 1
  fi

  rm -rf "$work/objects" || return 1
  mkdir -p "$work/objects" || return 1
  cut -f1 "$work/entries" >"$work/paths" || return 1
  if [ -s "$work/paths" ] && ! rclone copy "${bucket}/sessions/${vm}" "$work/objects" \
    --files-from-raw "$work/paths" --max-transfer 2G --cutoff-mode cautious; then
    return 1
  fi

  # Verify the entire set before exposing any file to the Tokscale scan.
  while IFS=$'\t' read -r path size; do
    [ -n "$path" ] || continue
    file="$work/objects/$path"
    if [ ! -f "$file" ] || [ -L "$file" ] || [ "$(wc -c <"$file")" -ne "$size" ]; then
      return 1
    fi
    relative="$(vm_path "$vm" "$path")"
    safe_parent "${relative%/*}" || return 1
    dest="$root/$relative"
    if [ -e "$dest" ] || [ -L "$dest" ]; then
      [ -f "$dest" ] && [ ! -L "$dest" ] && cmp -s "$file" "$dest" || return 1
    fi
  done <"$work/entries"

  while IFS=$'\t' read -r path size; do
    [ -n "$path" ] || continue
    relative="$(vm_path "$vm" "$path")"
    safe_parent "${relative%/*}" || return 1
    dest="$root/$relative"
    [ ! -e "$dest" ] || continue
    file="$work/objects/$path"
    mkdir -p "$(dirname "$dest")" && mv -n "$file" "$dest" || return 1
    if [ -f "$file" ]; then
      [ ! -L "$dest" ] && cmp -s "$file" "$dest" || return 1
    fi
  done <"$work/entries"
}

ingested=0
failed=0
while IFS= read -r name; do
  [[ $name =~ ^([A-Za-z0-9_-]+)\.json$ ]] || continue
  vm="${BASH_REMATCH[1]}"
  grep -qxF "$vm" "$state" && continue
  if pull_vm "$vm"; then
    echo "$vm" >>"$state"
    ingested=$((ingested + 1))
  else
    echo "VM Pool sessions for ${vm} incomplete; not recorded as ingested" >&2
    failed=$((failed + 1))
  fi
done <"$work/manifests"

echo "VM Pool sessions: ingested=${ingested} failed=${failed}"
[ "$failed" -eq 0 ]
