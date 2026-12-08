#!/usr/bin/env bash
# Zero-secret, atomic in-place scrubber for agent trace files and Codex shell
# snapshots. Fast-paths clean files via grep (no disk write when clean), refuses
# symlinks, uses mktemp with cleanup trap, verifies non-empty output before
# replacing, and writes atomically with mode 0600. Never prints secret values.
set -euo pipefail

# Broad fast-path trigger regex (POSIX ERE) covering all redacted families.
SECRET_TRIGGER_REGEX='(sk-or-v1-[A-Za-z0-9]{16,}|sk-ant-(api|admin)[A-Za-z0-9_-]{20,}|sk-(proj|svcacct|live|test)-[A-Za-z0-9_-]{20,}|gsk_[A-Za-z0-9]{20,}|hf_[A-Za-z0-9]{20,}|r8_[A-Za-z0-9]{20,}|pplx-[A-Za-z0-9]{20,}|xai-[A-Za-z0-9]{20,}|dp\.(st|pt|sa|ct|audit)\.[A-Za-z0-9._-]{20,}|(AKIA|ASIA)[0-9A-Z]{16}|AIzaSy[A-Za-z0-9_-]{30,}|tskey-(auth|api|client|oauth)-[A-Za-z0-9_-]{16,}|pscale_(tkn|pw|oauth)_[A-Za-z0-9._-]{20,}|vcp_[A-Za-z0-9]{20,}|sbp_[A-Fa-f0-9]{30,}|npm_[A-Za-z0-9]{30,}|pypi-[A-Za-z0-9_-]{30,}|(ghp|gho|ghu|ghs|ghr)_[A-Za-z0-9]{30,}|github_pat_[A-Za-z0-9_]{30,}|glpat-[A-Za-z0-9_-]{20,}|xox[baprs]-[A-Za-z0-9-]{20,}|(sk|rk)_(live|test)_[A-Za-z0-9]{20,}|whsec_[A-Za-z0-9]{20,}|lin_api_[A-Za-z0-9]{20,}|ph[cx]_[A-Za-z0-9]{20,}|re_[A-Za-z0-9]{20,}|SG\.[A-Za-z0-9_-]{20,}\.[A-Za-z0-9_-]{20,}|AGE-SECRET-KEY-1[A-Z0-9]{58}|-----BEGIN (RSA |EC |DSA |OPENSSH |PGP )?PRIVATE KEY-----|Bearer[[:space:]]+eyJ[A-Za-z0-9_-]{10,}\.eyJ[A-Za-z0-9_-]{10,}\.|(postgres|postgresql|mysql|mongodb|mongodb\+srv|redis|rediss)://[^/:[:space:]@]+:[^/@[:space:]]{8,}@)'

CURRENT_TMP=""
cleanup_tmp() {
  if [ -n "$CURRENT_TMP" ] && [ -e "$CURRENT_TMP" ]; then
    rm -f "$CURRENT_TMP" 2>/dev/null || true
  fi
  CURRENT_TMP=""
}
trap cleanup_tmp EXIT HUP INT TERM

scrub_file() {
  local target="$1"
  # Refuse symlinks, non-regular files, and empty files.
  [ ! -L "$target" ] || return 0
  [ -f "$target" ] || return 0
  [ -s "$target" ] || return 0

  grep -Eq "$SECRET_TRIGGER_REGEX" "$target" 2>/dev/null || return 0
  command -v perl >/dev/null 2>&1 || return 0

  local dir base tmp
  dir="$(dirname "$target")"
  base="$(basename "$target")"

  umask 077
  tmp="$(mktemp "${dir}/.${base}.scrub-XXXXXX")"
  CURRENT_TMP="$tmp"

  if ! perl -0777 -pe '
    # PEM private keys (multiline and JSON-escaped single-line)
    s/-----BEGIN (?:RSA |EC |DSA |OPENSSH |PGP )?PRIVATE KEY-----[\s\S]*?-----END (?:RSA |EC |DSA |OPENSSH |PGP )?PRIVATE KEY-----/[REDACTED:pem-private-key]/g;
    s/-----BEGIN (?:RSA |EC |DSA |OPENSSH |PGP )?PRIVATE KEY-----\\n[^"]*?-----END (?:RSA |EC |DSA |OPENSSH |PGP )?PRIVATE KEY-----/[REDACTED:pem-private-key]/g;

    # AI / LLM providers
    s/\bsk-or-v1-[A-Za-z0-9]{16,}\b/[REDACTED:openrouter-key]/g;
    s/\bsk-ant-(?:api|admin)[A-Za-z0-9_-]{20,}\b/[REDACTED:anthropic-key]/g;
    s/\bsk-(?:proj|svcacct|live|test)-[A-Za-z0-9_-]{20,}\b/[REDACTED:openai-key]/g;
    s/\bgsk_[A-Za-z0-9]{20,}\b/[REDACTED:groq-key]/g;
    s/\bhf_[A-Za-z0-9]{20,}\b/[REDACTED:huggingface-token]/g;
    s/\br8_[A-Za-z0-9]{20,}\b/[REDACTED:replicate-token]/g;
    s/\bpplx-[A-Za-z0-9]{20,}\b/[REDACTED:perplexity-key]/g;
    s/\bxai-[A-Za-z0-9]{20,}\b/[REDACTED:xai-key]/g;

    # Cloud / infra / secrets / package registries
    s/\bdp\.(?:st|pt|sa|ct|audit)\.[A-Za-z0-9._-]{20,}\b/[REDACTED:doppler-token]/g;
    s/\b(?:AKIA|ASIA)[0-9A-Z]{16}\b/[REDACTED:aws-access-key]/g;
    s/\bAIzaSy[A-Za-z0-9_-]{30,}\b/[REDACTED:google-api-key]/g;
    s/\btskey-(?:auth|api|client|oauth)-[A-Za-z0-9_-]{16,}\b/[REDACTED:tailscale-key]/g;
    s/\bpscale_(?:tkn|pw|oauth)_[A-Za-z0-9._-]{20,}\b/[REDACTED:planetscale-token]/g;
    s/\bvcp_[A-Za-z0-9]{20,}\b/[REDACTED:vercel-token]/g;
    s/\bsbp_[A-Fa-f0-9]{30,}\b/[REDACTED:supabase-token]/g;
    s/\bnpm_[A-Za-z0-9]{30,}\b/[REDACTED:npm-token]/g;
    s/\bpypi-[A-Za-z0-9_-]{30,}\b/[REDACTED:pypi-token]/g;
    s/\bAGE-SECRET-KEY-1[QPZRY9X8GF2TVDW0S3JN54KHCE6MUA7L]{58}\b/[REDACTED:age-secret-key]/g;

    # VCS / messaging / payments / analytics / email
    s/\b(?:(?:ghp|gho|ghu|ghs|ghr)_[A-Za-z0-9]{30,}|github_pat_[A-Za-z0-9_]{30,})\b/[REDACTED:github-pat]/g;
    s/\bglpat-[A-Za-z0-9_-]{20,}\b/[REDACTED:gitlab-token]/g;
    s/\bxox[baprs]-[A-Za-z0-9-]{20,}\b/[REDACTED:slack-token]/g;
    s/\b(?:(?:sk|rk)_(?:live|test)_[A-Za-z0-9]{20,}|whsec_[A-Za-z0-9]{20,})\b/[REDACTED:stripe-key]/g;
    s/\blin_api_[A-Za-z0-9]{20,}\b/[REDACTED:linear-key]/g;
    s/\bph[cx]_[A-Za-z0-9]{20,}\b/[REDACTED:posthog-key]/g;
    s/\bre_[A-Za-z0-9]{20,}\b/[REDACTED:resend-key]/g;
    s/\bSG\.[A-Za-z0-9_-]{20,}\.[A-Za-z0-9_-]{20,}\b/[REDACTED:sendgrid-key]/g;

    # Bearer JWTs and DB connection URL passwords
    s/\bBearer([ \t]+)eyJ[A-Za-z0-9_-]{10,}\.eyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}\b/Bearer${1}[REDACTED:jwt]/g;
    s/((?:postgres(?:ql)?|mysql|mongodb(?:\+srv)?|redis|rediss):\/\/[^\/\s:@"\x27`]+:)[^\/\s@"\x27`]{8,}(\@)/${1}[REDACTED:db-password]${2}/g;
  ' "$target" >"$tmp"; then
    cleanup_tmp
    return 1
  fi

  # Guard against truncating a non-empty file on unexpected failure.
  if [ ! -s "$tmp" ]; then
    cleanup_tmp
    return 1
  fi

  chmod 600 "$tmp"
  mv -f "$tmp" "$target"
  CURRENT_TMP=""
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
  # Reject empty, path-traversal, or glob characters in session_id.
  [[ "$session_id" =~ ^[A-Za-z0-9._-]+$ ]] || return 0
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
