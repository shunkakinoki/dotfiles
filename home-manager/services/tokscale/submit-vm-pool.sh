#!/usr/bin/env bash
# Submit VM Pool session usage to Tokscale under the dedicated "VM Pool" API
# token and device, separate from the host's own usage.
set -euo pipefail
umask 077

tokscale_bin="${1:?usage: submit-vm-pool.sh <tokscale bin.js>}"
root="${VM_POOL_SESSIONS_ROOT:?VM_POOL_SESSIONS_ROOT is required}"
pull="${VM_POOL_SESSIONS_PULL:?VM_POOL_SESSIONS_PULL is required}"
tokscale_home="${VM_POOL_TOKSCALE_HOME:-${HOME}/.local/state/tokscale-vm-pool}"

if ! timeout 900 bash "$pull" </dev/null; then
  echo "VM Pool session pull failed; submitting sessions already pulled" >&2
fi

token="${TOKSCALE_VM_POOL_API_TOKEN:-}"
if [ -z "$token" ]; then
  env_file="${AGENTS_PRD_ENV_FILE:-${HOME}/.config/agenix/agents-prd.env}"
  doppler_token="$(sed -n 's/^DOPPLER_TOKEN=//p' "$env_file" 2>/dev/null | head -n 1 | tr -d "\"'" || true)"
  if [ -n "$doppler_token" ]; then
    token="$(
      unset DOPPLER_PROJECT DOPPLER_CONFIG
      export DOPPLER_TOKEN="$doppler_token"
      doppler secrets get TOKSCALE_VM_POOL_API_TOKEN --plain --project agents --config prd 2>/dev/null || true
    )"
  fi
fi
if [ -z "$token" ]; then
  echo "no VM Pool Tokscale token; skipping VM Pool submit" >&2
  exit 0
fi

# An empty dedicated HOME leaves Tokscale's default client scans with nothing
# to read, so only the pulled sessions below are counted, and keeps the VM Pool
# device's credentials and device id apart from the host's.
mkdir -p "$tokscale_home"
# Client stores also resolve through variables such as XDG_DATA_HOME that the
# systemd user manager points at the host, bypassing HOME, so keep only an
# allowlist instead of chasing each one.
while IFS= read -r var; do
  case "$var" in
  PATH | LANG | LC_ALL | TZ | SSL_CERT_FILE | NIX_SSL_CERT_FILE | RAYON_NUM_THREADS) ;;
  *) unset "$var" ;;
  esac
done < <(compgen -e)
export HOME="$tokscale_home"
export TOKSCALE_API_TOKEN="$token"
export TOKSCALE_DEVICE_NAME="VM Pool"

# VM Pool OpenCode sessions arrive as one JSONL of message rows per session,
# while Tokscale reads OpenCode's per-message layout, so rebuild that view.
# Session dirs are prefixed by VM so one VM's rows cannot replace another's.
opencode_messages="${tokscale_home}/opencode-messages"
max_opencode_messages=500000
rm -rf "$opencode_messages"
mkdir -p "$opencode_messages"
if [ -d "$root/opencode/sessions" ]; then
  find "$root/opencode/sessions" -mindepth 2 -maxdepth 2 -type f -name '*.jsonl' -print0 |
    while IFS= read -r -d '' file; do
      vm="$(basename "$(dirname "$file")")"
      jq -r --arg vm "$vm" 'select((.sessionID | type) == "string" and (.id | type) == "string")
        | select((.sessionID | test("\\A[A-Za-z0-9_-]+\\z")) and (.id | test("\\A[A-Za-z0-9_-]+\\z")))
        | "\($vm)-\(.sessionID)\t\(.id)\t\(tojson)"' "$file" ||
        echo "skipping unreadable OpenCode session ${file}" >&2
    done |
    {
      count=0
      while IFS=$'\t' read -r session id message; do
        [[ $session =~ ^[A-Za-z0-9_-]+$ && $id =~ ^[A-Za-z0-9_-]+$ ]] || continue
        if [ "$count" -ge "$max_opencode_messages" ]; then
          echo "OpenCode message cap ${max_opencode_messages} reached; skipping the rest" >&2
          break
        fi
        mkdir -p "$opencode_messages/$session"
        printf '%s\n' "$message" >"$opencode_messages/$session/$id.json"
        count=$((count + 1))
      done
    }
fi

# VM Pool fx sessions land under fx-cliproxy/sessions/<vm>/v2/<session>/log.jsonl,
# while Tokscale scans fx:<dir>/v2/<session>/log.jsonl directly without a VM layer.
# Prefix each session directory by VM so sessions from different VMs never collide,
# and hard-link when possible so Tokscale keeps its parsed-file cache warm.
fx_sessions="${tokscale_home}/fx-sessions"
rm -rf "$fx_sessions"
mkdir -p "$fx_sessions/v2"
if [ -d "$root/fx-cliproxy/sessions" ]; then
  find "$root/fx-cliproxy/sessions" -mindepth 4 -maxdepth 4 -type f -name 'log.jsonl' -print0 |
    while IFS= read -r -d '' file; do
      session_dir="$(dirname "$file")"
      session="$(basename "$session_dir")"
      v2_dir="$(dirname "$session_dir")"
      [ "$(basename "$v2_dir")" = "v2" ] || continue
      vm="$(basename "$(dirname "$v2_dir")")"
      [[ $vm =~ ^[A-Za-z0-9_-]+$ && $session =~ ^[A-Za-z0-9._-]+$ && $session != "." && $session != ".." ]] || continue
      mkdir -p "$fx_sessions/v2/${vm}-${session}" &&
        { ln -f "$file" "$fx_sessions/v2/${vm}-${session}/log.jsonl" 2>/dev/null ||
          cp -pf "$file" "$fx_sessions/v2/${vm}-${session}/log.jsonl"; } ||
        echo "skipping unreadable fx session ${file}" >&2
    done
fi

export TOKSCALE_EXTRA_DIRS="claude:${root}/claude/projects,claude:${root}/claude-cliproxy/projects,codex:${root}/codex-cliproxy/sessions,pi:${root}/pi-cliproxy/sessions,opencode:${opencode_messages},fx:${fx_sessions}"
timeout 900 bun "$tokscale_bin" --no-spinner submit --client claude,codex,opencode,pi,fx </dev/null
