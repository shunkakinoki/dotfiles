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
unset CLAUDE_CONFIG_DIR CODEX_HOME XDG_CONFIG_HOME TOKSCALE_CONFIG_DIR
export HOME="$tokscale_home"
export TOKSCALE_API_TOKEN="$token"
export TOKSCALE_DEVICE_NAME="VM Pool"
export TOKSCALE_EXTRA_DIRS="claude:${root}/claude/projects,claude:${root}/claude-cliproxy/projects,codex:${root}/codex-cliproxy/sessions"
timeout 900 bun "$tokscale_bin" --no-spinner submit --client claude,codex </dev/null
