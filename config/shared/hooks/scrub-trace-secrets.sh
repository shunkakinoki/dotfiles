#!/usr/bin/env bash
# Zero-secret, atomic in-place scrubber for agent trace files and Codex shell
# snapshots. Fast-paths clean files via grep (no disk write when clean) and
# rewrites matched files atomically with mode 0600. Never prints secret values.
set -euo pipefail

SECRET_REGEX='(sk-or-v1-[A-Za-z0-9]{16,}|sk-ant-(api|admin)[A-Za-z0-9_-]{20,}|sk-(proj|svcacct|live)-[A-Za-z0-9_-]{20,}|dp\.(st|pt|sa|ct)\.[A-Za-z0-9._-]{20,}|ghp_[A-Za-z0-9]{30,}|github_pat_[A-Za-z0-9_]{30,}|AIzaSy[A-Za-z0-9_-]{30,}|xox[baprs]-[A-Za-z0-9-]{20,}|AKIA[0-9A-Z]{16})'

scrub_file() {
  local target="$1"
  [ -f "$target" ] || return 0
  grep -Eq "$SECRET_REGEX" "$target" 2>/dev/null || return 0
  command -v perl >/dev/null 2>&1 || return 0

  local dir base tmp
  dir="$(dirname "$target")"
  base="$(basename "$target")"
  tmp="${dir}/.${base}.scrub-$$.tmp"

  umask 077
  perl -pe '
    s/\bsk-or-v1-[A-Za-z0-9]{16,}\b/[REDACTED:openrouter-key]/g;
    s/\bsk-ant-(?:api|admin)[A-Za-z0-9_-]{20,}\b/[REDACTED:anthropic-key]/g;
    s/\bsk-(?:proj|svcacct|live)-[A-Za-z0-9_-]{20,}\b/[REDACTED:openai-key]/g;
    s/\bdp\.(?:st|pt|sa|ct)\.[A-Za-z0-9._-]{20,}\b/[REDACTED:doppler-token]/g;
    s/\b(?:ghp_[A-Za-z0-9]{30,}|github_pat_[A-Za-z0-9_]{30,})\b/[REDACTED:github-pat]/g;
    s/\bAIzaSy[A-Za-z0-9_-]{30,}\b/[REDACTED:google-api-key]/g;
    s/\bxox[baprs]-[A-Za-z0-9-]{20,}\b/[REDACTED:slack-token]/g;
    s/\bAKIA[0-9A-Z]{16}\b/[REDACTED:aws-access-key]/g;
  ' "$target" >"$tmp"
  chmod 600 "$tmp"
  mv -f "$tmp" "$target"
}

scrub_codex_snapshots() {
  local snap_dir="${CODEX_SNAPSHOTS_DIR:-${HOME}/.codex/shell_snapshots}"
  [ -d "$snap_dir" ] || return 0
  local f=""
  while IFS= read -r -d '' f; do
    scrub_file "$f"
  done < <(find "$snap_dir" -maxdepth 1 -type f -name '*.sh' -print0 2>/dev/null)
}

scrub_pi_session_by_id() {
  local session_id="$1"
  [ -n "$session_id" ] || return 0
  local sessions_dir="${PI_SESSIONS_DIR:-${HOME}/.pi/agent/sessions}"
  [ -d "$sessions_dir" ] || return 0
  local f=""
  while IFS= read -r -d '' f; do
    scrub_file "$f"
  done < <(find "$sessions_dir" -type f -name "*_${session_id}.jsonl" -print0 2>/dev/null)
}

while [ "$#" -gt 0 ]; do
  case "$1" in
  --codex-snapshots)
    scrub_codex_snapshots
    shift
    ;;
  --pi-session)
    shift
    if [ "$#" -gt 0 ]; then
      scrub_pi_session_by_id "$1"
      shift
    fi
    ;;
  *)
    scrub_file "$1"
    shift
    ;;
  esac
done
