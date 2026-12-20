#!/usr/bin/env bash
# Zero-secret, atomic in-place scrubber for agent trace files and Codex shell
# snapshots. Fast-paths clean files via grep (no disk write when clean), refuses
# symlinks, uses mktemp with cleanup trap, verifies non-empty output before
# replacing, and writes atomically with mode 0600. Never prints secret values.
set -euo pipefail

# Broad fast-path trigger regex (POSIX ERE / Rust regex) covering all redacted
# families. Prefers ripgrep (linear-time DFA, ~10ms on 1MB) over grep.
SECRET_TRIGGER_REGEX='(sk-or-v1-[A-Za-z0-9]{16,}|sk-ant-(api|admin)[A-Za-z0-9_-]{20,}|sk-(proj|svcacct|live|test)-[A-Za-z0-9_-]{20,}|gsk_[A-Za-z0-9]{20,}|hf_[A-Za-z0-9]{20,}|r8_[A-Za-z0-9]{20,}|pplx-[A-Za-z0-9]{20,}|xai-[A-Za-z0-9]{20,}|dp\.(st|pt|sa|ct|audit)\.[A-Za-z0-9._-]{20,}|(AKIA|ASIA)[0-9A-Z]{16}|AIzaSy[A-Za-z0-9_-]{30,}|tskey-(auth|api|client|oauth)-[A-Za-z0-9_-]{16,}|pscale_(tkn|pw|oauth)_[A-Za-z0-9._-]{20,}|vcp_[A-Za-z0-9]{20,}|sbp_[A-Fa-f0-9]{30,}|npm_[A-Za-z0-9]{30,}|pypi-[A-Za-z0-9_-]{30,}|(ghp|gho|ghu|ghs|ghr)_[A-Za-z0-9]{30,}|github_pat_[A-Za-z0-9_]{30,}|glpat-[A-Za-z0-9_-]{20,}|xox[baprs]-[A-Za-z0-9-]{20,}|(sk|rk)_(live|test)_[A-Za-z0-9]{20,}|whsec_[A-Za-z0-9]{20,}|lin_api_[A-Za-z0-9]{20,}|ph[cx]_[A-Za-z0-9]{20,}|re_[A-Za-z0-9]{20,}|SG\.[A-Za-z0-9_-]{20,}\.[A-Za-z0-9_-]{20,}|AGE-SECRET-KEY-1[A-Z0-9]{58}|(xprv|tprv|yprv|zprv)[1-9A-HJ-NP-Za-km-z]{100,112}|-----BEGIN [A-Z0-9 ]*PRIVATE KEY-----|Bearer[[:space:]]+eyJ[A-Za-z0-9_-]{10,}\.eyJ[A-Za-z0-9_-]{10,}\.|(postgres|postgresql|mysql|mongodb|mongodb\+srv|redis|rediss)://[^/:[:space:]@]+:[^/@[:space:]]{8,}@|\[([[:space:]]*[0-9]{1,3}[[:space:]]*,){7}[[:space:]]*[0-9]{1,3}|[Mm][Nn][Ee][Mm][Oo][Nn][Ii][Cc]|[Ss][Ee][Ee][Dd][[:space:]_-]?[Pp][Hh][Rr][Aa][Ss][Ee]|[Rr][Ee][Cc][Oo][Vv][Ee][Rr][Yy][[:space:]_-]?[Pp][Hh][Rr][Aa][Ss][Ee]|(PRIVATE_KEY|SECRET_KEY|API_SECRET|CLIENT_SECRET|SIGNING_KEY|ENCRYPTION_KEY|MASTER_KEY|WALLET_SECRET|private[_-]?key|priv[_-]?key|wallet[_-]?key|signer[_-]?key|secret[_-]?key))'

HAS_RG=0
if command -v rg >/dev/null 2>&1; then
  HAS_RG=1
fi

has_secret_trigger() {
  local target="$1"
  if [ "$HAS_RG" -eq 1 ]; then
    rg -j 1 -q --no-config --no-messages -e "$SECRET_TRIGGER_REGEX" "$target" 2>/dev/null
  else
    grep -Eq "$SECRET_TRIGGER_REGEX" "$target" 2>/dev/null
  fi
}

validate_positive_int() {
  local value="$1"
  [[ $value =~ ^[1-9][0-9]*$ ]]
}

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

  has_secret_trigger "$target" || return 0
  command -v perl >/dev/null 2>&1 || return 0

  local dir base tmp
  dir="$(dirname "$target")"
  base="$(basename "$target")"

  umask 077
  tmp="$(mktemp "${dir}/.${base}.scrub-XXXXXX")"
  CURRENT_TMP="$tmp"

  local perl_rc=0
  perl -0777 -ne '
    my $changed = 0;

    # PEM private keys (any algorithm, multiline and JSON-escaped single-line)
    $changed += (s/-----BEGIN [A-Z0-9 ]*PRIVATE KEY-----[\s\S]*?-----END [A-Z0-9 ]*PRIVATE KEY-----/[REDACTED:pem-private-key]/g || 0);
    $changed += (s/-----BEGIN [A-Z0-9 ]*PRIVATE KEY-----\\n[^"]*?-----END [A-Z0-9 ]*PRIVATE KEY-----/[REDACTED:pem-private-key]/g || 0);

    # Crypto seed phrases (12 or 24 lowercase words in mnemonic/seed-phrase context)
    $changed += (s/((?:mnemonic|seed[\s_-]?phrase|recovery[\s_-]?phrase|backup[\s_-]?phrase|wallet[\s_-]?seed)["\x27]?\s*[:=]\s*["\x27]?)([a-z]{3,8}(?:[ \t]+[a-z]{3,8}){11}(?:(?:[ \t]+[a-z]{3,8}){12})?)/${1}[REDACTED:seed-phrase]/gi || 0);

    # Solana 64-byte JSON integer array keypairs (~/.config/solana/id.json)
    $changed += (s/\[(?:\s*(?:25[0-5]|2[0-4]\d|1\d\d|[1-9]?\d)\s*,){63}\s*(?:25[0-5]|2[0-4]\d|1\d\d|[1-9]?\d)\s*\]/[REDACTED:solana-keypair]/g || 0);

    # BIP-32 extended private keys (xprv/tprv/yprv/zprv)
    $changed += (s/\b(?:xprv|tprv|yprv|zprv)[1-9A-HJ-NP-Za-km-z]{100,112}\b/[REDACTED:bip32-xprv]/g || 0);

    # Context-keyed EVM/crypto hex private keys (64 hex chars, optional 0x)
    $changed += (s/((?:private[\s_-]?key|priv[\s_-]?key|wallet[\s_-]?key|signer[\s_-]?key|eth[\s_-]?key|evm[\s_-]?key|deployer[\s_-]?key|secret[\s_-]?key)["\x27]?\s*[:=]\s*["\x27]?)(?:0x)?[0-9a-fA-F]{64}\b/${1}[REDACTED:hex-private-key]/gi || 0);

    # Context-keyed base58 Solana/WIF private keys (51-88 base58 chars)
    $changed += (s/((?:solana[\s_-]?(?:private|secret)[\s_-]?key|private[\s_-]?key|secret[\s_-]?key|wif)["\x27]?\s*[:=]\s*["\x27]?)[1-9A-HJ-NP-Za-km-z]{51,88}\b/${1}[REDACTED:private-key]/gi || 0);

    # AI / LLM providers
    $changed += (s/\bsk-or-v1-[A-Za-z0-9]{16,}\b/[REDACTED:openrouter-key]/g || 0);
    $changed += (s/\bsk-ant-(?:api|admin)[A-Za-z0-9_-]{20,}\b/[REDACTED:anthropic-key]/g || 0);
    $changed += (s/\bsk-(?:proj|svcacct|live|test)-[A-Za-z0-9_-]{20,}\b/[REDACTED:openai-key]/g || 0);
    $changed += (s/\bgsk_[A-Za-z0-9]{20,}\b/[REDACTED:groq-key]/g || 0);
    $changed += (s/\bhf_[A-Za-z0-9]{20,}\b/[REDACTED:huggingface-token]/g || 0);
    $changed += (s/\br8_[A-Za-z0-9]{20,}\b/[REDACTED:replicate-token]/g || 0);
    $changed += (s/\bpplx-[A-Za-z0-9]{20,}\b/[REDACTED:perplexity-key]/g || 0);
    $changed += (s/\bxai-[A-Za-z0-9]{20,}\b/[REDACTED:xai-key]/g || 0);

    # Cloud / infra / secrets / package registries
    $changed += (s/\bdp\.(?:st|pt|sa|ct|audit)\.[A-Za-z0-9._-]{20,}\b/[REDACTED:doppler-token]/g || 0);
    $changed += (s/\b(?:AKIA|ASIA)[0-9A-Z]{16}\b/[REDACTED:aws-access-key]/g || 0);
    $changed += (s/\bAIzaSy[A-Za-z0-9_-]{30,}\b/[REDACTED:google-api-key]/g || 0);
    $changed += (s/\btskey-(?:auth|api|client|oauth)-[A-Za-z0-9_-]{16,}\b/[REDACTED:tailscale-key]/g || 0);
    $changed += (s/\bpscale_(?:tkn|pw|oauth)_[A-Za-z0-9._-]{20,}\b/[REDACTED:planetscale-token]/g || 0);
    $changed += (s/\bvcp_[A-Za-z0-9]{20,}\b/[REDACTED:vercel-token]/g || 0);
    $changed += (s/\bsbp_[A-Fa-f0-9]{30,}\b/[REDACTED:supabase-token]/g || 0);
    $changed += (s/\bnpm_[A-Za-z0-9]{30,}\b/[REDACTED:npm-token]/g || 0);
    $changed += (s/\bpypi-[A-Za-z0-9_-]{30,}\b/[REDACTED:pypi-token]/g || 0);
    $changed += (s/\bAGE-SECRET-KEY-1[QPZRY9X8GF2TVDW0S3JN54KHCE6MUA7L]{58}\b/[REDACTED:age-secret-key]/g || 0);

    # VCS / messaging / payments / analytics / email
    $changed += (s/\b(?:(?:ghp|gho|ghu|ghs|ghr)_[A-Za-z0-9]{30,}|github_pat_[A-Za-z0-9_]{30,})\b/[REDACTED:github-pat]/g || 0);
    $changed += (s/\bglpat-[A-Za-z0-9_-]{20,}\b/[REDACTED:gitlab-token]/g || 0);
    $changed += (s/\bxox[baprs]-[A-Za-z0-9-]{20,}\b/[REDACTED:slack-token]/g || 0);
    $changed += (s/\b(?:(?:sk|rk)_(?:live|test)_[A-Za-z0-9]{20,}|whsec_[A-Za-z0-9]{20,})\b/[REDACTED:stripe-key]/g || 0);
    $changed += (s/\blin_api_[A-Za-z0-9]{20,}\b/[REDACTED:linear-key]/g || 0);
    $changed += (s/\bph[cx]_[A-Za-z0-9]{20,}\b/[REDACTED:posthog-key]/g || 0);
    $changed += (s/\bre_[A-Za-z0-9]{20,}\b/[REDACTED:resend-key]/g || 0);
    $changed += (s/\bSG\.[A-Za-z0-9_-]{20,}\.[A-Za-z0-9_-]{20,}\b/[REDACTED:sendgrid-key]/g || 0);

    # Bearer JWTs and DB connection URL passwords
    $changed += (s/\bBearer([ \t]+)eyJ[A-Za-z0-9_-]{10,}\.eyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}\b/Bearer${1}[REDACTED:jwt]/g || 0);
    $changed += (s/((?:postgres(?:ql)?|mysql|mongodb(?:\+srv)?|redis|rediss):\/\/[^\/\s:@"\x27`]+:)[^\/\s@"\x27`]{8,}(\@)/${1}[REDACTED:db-password]${2}/g || 0);

    # Generic high-sensitivity env/JSON secret assignments (excluding already-redacted & template vars)
    $changed += (s/(\b[A-Z0-9_]*(?:PRIVATE_KEY|SECRET_KEY|API_SECRET|CLIENT_SECRET|SIGNING_KEY|ENCRYPTION_KEY|MASTER_KEY|WALLET_SECRET)\b["\x27]?\s*[:=]\s*["\x27]?)(?!\[REDACTED:|<|\$\{?)[A-Za-z0-9_\/+.-]{16,}/${1}[REDACTED:generic-secret]/g || 0);

    if ($changed > 0) {
      print or exit 1;
    } else {
      exit 42;
    }
  ' "$target" >"$tmp" || perl_rc=$?

  if [ "$perl_rc" -eq 42 ]; then
    cleanup_tmp
    return 0
  fi

  if [ "$perl_rc" -ne 0 ]; then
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
  local max_age_minutes="${1:-}"
  local snap_dir="${CODEX_SNAPSHOTS_DIR:-${HOME}/.codex/shell_snapshots}"
  [ -d "$snap_dir" ] || return 0
  local -a find_args=("$snap_dir" -maxdepth 1 -type f -name '*.sh')
  if [ -n "$max_age_minutes" ]; then
    find_args+=(-mmin "-${max_age_minutes}")
  fi
  find_args+=(-print0)
  local f=""
  while IFS= read -r -d '' f; do
    scrub_file "$f"
  done < <(find "${find_args[@]}" 2>/dev/null)
}

scrub_pi_session_by_id() {
  local session_id="$1"
  # Reject empty, path-traversal, or glob characters in session_id.
  [[ $session_id =~ ^[A-Za-z0-9._-]+$ ]] || return 0
  local sessions_dir="${PI_SESSIONS_DIR:-${HOME}/.pi/agent/sessions}"
  [ -d "$sessions_dir" ] || return 0
  local f=""
  while IFS= read -r -d '' f; do
    scrub_file "$f"
  done < <(find "$sessions_dir" -type f -name "*${session_id}*.jsonl" -print0 2>/dev/null)
}

scrub_claude_session_by_id() {
  local session_id="$1"
  [[ $session_id =~ ^[A-Za-z0-9._-]+$ ]] || return 0
  local projects_dir="${CLAUDE_PROJECTS_DIR:-${HOME}/.claude/projects}"
  [ -d "$projects_dir" ] || return 0
  local f=""
  while IFS= read -r -d '' f; do
    scrub_file "$f"
  done < <(find "$projects_dir" -maxdepth 2 -type f -name "${session_id}.jsonl" -print0 2>/dev/null)
}

scrub_codex_session_by_id() {
  local session_id="$1"
  [[ $session_id =~ ^[A-Za-z0-9._-]+$ ]] || return 0
  local sessions_dir="${CODEX_SESSIONS_DIR:-${HOME}/.codex/sessions}"
  [ -d "$sessions_dir" ] || return 0
  local f=""
  while IFS= read -r -d '' f; do
    scrub_file "$f"
  done < <(find "$sessions_dir" -maxdepth 4 -type f -name "*${session_id}.jsonl" -print0 2>/dev/null)
}

scrub_openclaw_session_by_id() {
  local session_id="$1"
  [[ $session_id =~ ^[A-Za-z0-9._-]+$ ]] || return 0
  local state_dir="${OPENCLAW_STATE_DIR:-${HOME}/.openclaw}"
  local agents_dir="${state_dir}/agents"
  [ -d "$agents_dir" ] || return 0
  local f=""
  while IFS= read -r -d '' f; do
    scrub_file "$f"
  done < <(find "$agents_dir" -maxdepth 3 -type f -name "*${session_id}*.jsonl" -print0 2>/dev/null)
}

scrub_all_traces() {
  local max_age_minutes="${1:-}"
  scrub_codex_snapshots "$max_age_minutes"
  local dir f
  for dir in \
    "${PI_SESSIONS_DIR:-${HOME}/.pi/agent/sessions}" \
    "${CLAUDE_PROJECTS_DIR:-${HOME}/.claude/projects}" \
    "${CODEX_SESSIONS_DIR:-${HOME}/.codex/sessions}" \
    "${OPENCLAW_STATE_DIR:-${HOME}/.openclaw}/agents"; do
    [ -d "$dir" ] || continue
    if [ -n "$max_age_minutes" ]; then
      while IFS= read -r -d '' f; do
        scrub_file "$f"
      done < <(find "$dir" -type f -name '*.jsonl' -mmin "-${max_age_minutes}" -print0 2>/dev/null)
    elif [ "$HAS_RG" -eq 1 ]; then
      while IFS= read -r -d '' f; do
        scrub_file "$f"
      done < <(rg -j 1 -l -0 --no-config --no-messages -g '*.jsonl' -e "$SECRET_TRIGGER_REGEX" "$dir" 2>/dev/null || true)
    else
      while IFS= read -r -d '' f; do
        scrub_file "$f"
      done < <(find "$dir" -type f -name '*.jsonl' -print0 2>/dev/null)
    fi
  done
}

MAX_AGE_MINUTES="${TRACES_SCRUB_MAX_AGE_MINUTES:-}"
if [ -n "$MAX_AGE_MINUTES" ] && ! validate_positive_int "$MAX_AGE_MINUTES"; then
  printf 'scrub-trace-secrets: invalid TRACES_SCRUB_MAX_AGE_MINUTES: %s\n' "$MAX_AGE_MINUTES" >&2
  exit 1
fi

RUN_ALL=0
RUN_CODEX_SNAPSHOTS=0
EXPLICIT_ACTION=0
RECENT_FLAG_SEEN=0
declare -a POSITIONAL_FILES=()
declare -a CODEX_SESSIONS=()
declare -a CLAUDE_SESSIONS=()
declare -a OPENCLAW_SESSIONS=()
declare -a PI_SESSIONS=()

while [ "$#" -gt 0 ]; do
  case "$1" in
  --recent-minutes)
    shift
    if [ "$#" -eq 0 ] || ! validate_positive_int "$1"; then
      printf 'scrub-trace-secrets: --recent-minutes requires a positive integer\n' >&2
      exit 1
    fi
    MAX_AGE_MINUTES="$1"
    RECENT_FLAG_SEEN=1
    shift
    ;;
  --recent-minutes=*)
    val="${1#--recent-minutes=}"
    if ! validate_positive_int "$val"; then
      printf 'scrub-trace-secrets: --recent-minutes requires a positive integer\n' >&2
      exit 1
    fi
    MAX_AGE_MINUTES="$val"
    RECENT_FLAG_SEEN=1
    shift
    ;;
  --all)
    RUN_ALL=1
    EXPLICIT_ACTION=1
    shift
    ;;
  --codex-snapshots)
    RUN_CODEX_SNAPSHOTS=1
    EXPLICIT_ACTION=1
    shift
    ;;
  --codex-session)
    EXPLICIT_ACTION=1
    shift
    if [ "$#" -gt 0 ]; then
      CODEX_SESSIONS+=("$1")
      shift
    fi
    ;;
  --claude-session)
    EXPLICIT_ACTION=1
    shift
    if [ "$#" -gt 0 ]; then
      CLAUDE_SESSIONS+=("$1")
      shift
    fi
    ;;
  --openclaw-session)
    EXPLICIT_ACTION=1
    shift
    if [ "$#" -gt 0 ]; then
      OPENCLAW_SESSIONS+=("$1")
      shift
    fi
    ;;
  --pi-session)
    EXPLICIT_ACTION=1
    shift
    if [ "$#" -gt 0 ]; then
      PI_SESSIONS+=("$1")
      shift
    fi
    ;;
  *)
    EXPLICIT_ACTION=1
    POSITIONAL_FILES+=("$1")
    shift
    ;;
  esac
done

if [ "$RUN_ALL" -eq 1 ] || { [ "$RECENT_FLAG_SEEN" -eq 1 ] && [ "$EXPLICIT_ACTION" -eq 0 ]; }; then
  scrub_all_traces "$MAX_AGE_MINUTES"
elif [ "$RUN_CODEX_SNAPSHOTS" -eq 1 ]; then
  scrub_codex_snapshots "$MAX_AGE_MINUTES"
fi

if [ "${#CODEX_SESSIONS[@]}" -gt 0 ]; then
  for session_id in "${CODEX_SESSIONS[@]}"; do
    scrub_codex_session_by_id "$session_id"
  done
fi

if [ "${#CLAUDE_SESSIONS[@]}" -gt 0 ]; then
  for session_id in "${CLAUDE_SESSIONS[@]}"; do
    scrub_claude_session_by_id "$session_id"
  done
fi

if [ "${#OPENCLAW_SESSIONS[@]}" -gt 0 ]; then
  for session_id in "${OPENCLAW_SESSIONS[@]}"; do
    scrub_openclaw_session_by_id "$session_id"
  done
fi

if [ "${#PI_SESSIONS[@]}" -gt 0 ]; then
  for session_id in "${PI_SESSIONS[@]}"; do
    scrub_pi_session_by_id "$session_id"
  done
fi

if [ "${#POSITIONAL_FILES[@]}" -gt 0 ]; then
  for target in "${POSITIONAL_FILES[@]}"; do
    scrub_file "$target"
  done
fi
