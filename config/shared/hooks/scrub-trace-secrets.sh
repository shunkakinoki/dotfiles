#!/usr/bin/env bash
# Zero-secret, atomic in-place scrubber for agent trace files and Codex shell
# snapshots. Fast-paths clean files via grep (no disk write when clean), refuses
# symlinks, uses mktemp with cleanup trap, verifies non-empty output before
# replacing, and writes atomically with mode 0600. Never prints secret values.
set -euo pipefail

# Broad fast-path trigger regex (POSIX ERE / Rust regex) covering all redacted
# families. Prefers ripgrep (linear-time DFA, ~10ms on 1MB) over grep.
SECRET_TRIGGER_REGEX='(sk-or-v1-[A-Za-z0-9]{16,}|sk-ant-(api|admin)[A-Za-z0-9_-]{20,}|sk-(proj|svcacct|live|test)-[A-Za-z0-9_-]{20,}|sk-[A-Za-z0-9_-]{32,}|gsk_[A-Za-z0-9]{20,}|hf_[A-Za-z0-9]{20,}|r8_[A-Za-z0-9]{20,}|pplx-[A-Za-z0-9]{20,}|xai-[A-Za-z0-9]{20,}|cf(ut|at)_[A-Za-z0-9_-]{20,}|[0-9]{8,10}:AA[A-Za-z0-9_-]{33}|dp\.(st|pt|sa|ct|audit|scim|cli)\.[A-Za-z0-9._-]{20,}|(AKIA|ASIA)[0-9A-Z]{16}|AIzaSy[A-Za-z0-9_-]{30,}|tskey-(auth|api|client|oauth)-[A-Za-z0-9_-]{16,}|pscale_(tkn|pw|oauth)_[A-Za-z0-9._-]{20,}|vcp_[A-Za-z0-9]{20,}|sbp_[A-Fa-f0-9]{30,}|npm_[A-Za-z0-9]{30,}|pypi-[A-Za-z0-9_-]{30,}|gh[pousrh]_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{20,}|glpat-[A-Za-z0-9_-]{20,}|xox[baprs]-[A-Za-z0-9-]{20,}|(sk|rk)_(live|test)_[A-Za-z0-9]{20,}|whsec_[A-Za-z0-9]{20,}|lin_api_[A-Za-z0-9]{20,}|ph[cx]_[A-Za-z0-9]{20,}|re_[A-Za-z0-9]{20,}|SG\.[A-Za-z0-9_-]{20,}\.[A-Za-z0-9_-]{20,}|AGE-SECRET-KEY-1[A-Z0-9]{58}|(xprv|tprv|yprv|zprv)[1-9A-HJ-NP-Za-km-z]{100,112}|-----BEGIN [A-Z0-9 ]*PRIVATE KEY-----|eyJ[A-Za-z0-9_-]{10,}\.eyJ[A-Za-z0-9_-]{10,}\.|[Bb][Ee][Aa][Rr][Ee][Rr][[:space:]]+[A-Za-z0-9._~+/-]{16,}|[Bb][Aa][Ss][Ii][Cc][[:space:]]+[A-Za-z0-9._~+/-]{16,}|x-access-token:[^/[:space:]@]{10,}@|:_auth(Token)?=[^[:space:]]{12,}|[?&]([Xx]-[Aa][Mm][Zz]-[Ss]ignature|key|token|api_key|apikey|access_token|sig|secret|auth|password)=[^&[:space:]]{16,}|([Ss][Ee][Tt]-)?[Cc][Oo][Oo][Kk][Ii][Ee]\\?"?[[:space:]]*:[[:space:]]*\\?"?[^\r\n]{12,}|(postgres|postgresql|mysql|mongodb|mongodb\+srv|redis|rediss|amqps?|clickhouse|nats|libsql)://[^/:[:space:]@]+:[^/@[:space:]]{8,}@|\[([[:space:]]*[0-9]{1,3}[[:space:]]*,){7}[[:space:]]*[0-9]{1,3}|[Mm][Nn][Ee][Mm][Oo][Nn][Ii][Cc]|[Ss][Ee][Ee][Dd][[:space:]_-]?[Pp][Hh][Rr][Aa][Ss][Ee]|[Rr][Ee][Cc][Oo][Vv][Ee][Rr][Yy][[:space:]_-]?[Pp][Hh][Rr][Aa][Ss][Ee]|(PRIVATE_KEY|SECRET_KEY|API_KEY|API_SECRET|CLIENT_SECRET|ACCESS_TOKEN|AUTH_TOKEN|BEARER_TOKEN|BOT_TOKEN|TELEGRAM_TOKEN|SIGNING_KEY|ENCRYPTION_KEY|MASTER_KEY|WALLET_SECRET|WEBHOOK_SECRET|SESSION_SECRET|PASSWORD|TOKEN|SECRET|api[_-]?key|apikey|access[_-]?token|authorization|private[_-]?key|priv[_-]?key|wallet[_-]?key|signer[_-]?key|secret[_-]?key))'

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

validate_non_negative_int() {
  local value="$1"
  [[ $value =~ ^[0-9]+$ ]]
}

set_file_mtime_offset() {
  local path="$1"
  local overlap_seconds="$2"
  if command -v perl >/dev/null 2>&1; then
    perl -e 'my ($p, $o) = @ARGV; my $t = time() - $o; $t = 0 if $t < 0; utime($t, $t, $p) or exit 1;' "$path" "$overlap_seconds"
    return $?
  fi
  local now target_epoch
  now="$(date +%s)"
  target_epoch=$((now - 10#$overlap_seconds))
  if [ "$target_epoch" -lt 0 ]; then
    target_epoch=0
  fi
  touch -d "@${target_epoch}" "$path" 2>/dev/null || touch -t "$(date -r "$target_epoch" +%Y%m%d%H%M.%S)" "$path"
}

CURRENT_TMP=""
STAMP_TMP=""
SWEEP_LIST=""
cleanup_tmp() {
  if [ -n "$CURRENT_TMP" ] && [ -e "$CURRENT_TMP" ]; then
    rm -f "$CURRENT_TMP" 2>/dev/null || true
  fi
  CURRENT_TMP=""
}
# shellcheck disable=SC2329
cleanup_on_exit() {
  cleanup_tmp
  if [ -n "$STAMP_TMP" ] && [ -e "$STAMP_TMP" ]; then
    rm -f "$STAMP_TMP" 2>/dev/null || true
  fi
  STAMP_TMP=""
  if [ -n "$SWEEP_LIST" ]; then
    rm -f "$SWEEP_LIST" 2>/dev/null || true
  fi
  SWEEP_LIST=""
}
trap cleanup_on_exit EXIT
# A signal trap that returns lets the sweep carry on until systemd kills it.
trap 'exit 143' HUP INT TERM

scrub_file() {
  local target="$1"
  local trigger_found="${2:-0}"
  # Refuse symlinks, non-regular files, and empty files.
  [ ! -L "$target" ] || return 0
  [ -f "$target" ] || return 0
  [ -s "$target" ] || return 0

  local trigger_rc=0
  [ "$trigger_found" -eq 1 ] || has_secret_trigger "$target" || trigger_rc=$?
  if [ "$trigger_rc" -eq 1 ]; then
    return 0
  fi
  if [ "$trigger_rc" -ne 0 ]; then
    # Ignore files that vanished mid-sweep; propagate real scanner errors.
    [ -e "$target" ] || return 0
    return 1
  fi
  command -v perl >/dev/null 2>&1 || return 1

  local dir base tmp
  dir="$(dirname "$target")"
  base="$(basename "$target")"

  umask 077
  tmp="$(mktemp "${dir}/.${base}.scrub-XXXXXX")" || return 1
  CURRENT_TMP="$tmp"

  local perl_rc=0
  perl -0777 -ne '
    my $changed = 0;

    # PEM private keys (complete or truncated, multiline and JSON-escaped single-line)
    $changed += (s/-----BEGIN [A-Z0-9 ]*PRIVATE KEY(?: BLOCK)?-----[\s\S]*?(?:-----END [A-Z0-9 ]*PRIVATE KEY(?: BLOCK)?-----|$)/[REDACTED:pem-private-key]/g || 0);
    $changed += (s/-----BEGIN [A-Z0-9 ]*PRIVATE KEY(?: BLOCK)?-----\\n[^"]*?(?:-----END [A-Z0-9 ]*PRIVATE KEY(?: BLOCK)?-----|(?="))/[REDACTED:pem-private-key]/g || 0);

    # Only the PEM patterns can match across the "}\n{" between two JSONL records,
    # so the rest run on one record at a time. Each slow pattern is skipped when the
    # record lacks the text it needs. Running all of them over a whole large trace
    # takes longer than one sweep, which then never gets past that file.
    my ($trace, $out, $at) = ($_, "", 0);
    while ($at < length $trace) {
      my $end = index($trace, "}\n{", $at);
      $end = $end < 0 ? length $trace : $end + 2;
      $_ = substr($trace, $at, $end - $at);
      $at = $end;
      my $lower = lc;

      # Crypto seed phrases (12 or 24 lowercase words in mnemonic/seed-phrase context)
      $changed += (s/((?:mnemonic|seed[\s_-]?phrase|recovery[\s_-]?phrase|backup[\s_-]?phrase|wallet[\s_-]?seed)["\x27]?\s*[:=]\s*["\x27]?)([a-z]{3,8}(?:[ \t]+[a-z]{3,8}){11}(?:(?:[ \t]+[a-z]{3,8}){12})?)/${1}[REDACTED:seed-phrase]/gi || 0) if index($lower, "mnemonic") >= 0 || index($lower, "phrase") >= 0 || index($lower, "seed") >= 0;

      # Solana 64-byte JSON integer array keypairs (~/.config/solana/id.json)
      $changed += (s/\[(?:\s*(?:25[0-5]|2[0-4]\d|1\d\d|[1-9]?\d)\s*,){63}\s*(?:25[0-5]|2[0-4]\d|1\d\d|[1-9]?\d)\s*\]/[REDACTED:solana-keypair]/g || 0);

      # BIP-32 extended private keys (xprv/tprv/yprv/zprv)
      $changed += (s/\b(?:xprv|tprv|yprv|zprv)[1-9A-HJ-NP-Za-km-z]{100,112}\b/[REDACTED:bip32-xprv]/g || 0) if index($_, "prv") >= 0;

      # Context-keyed EVM/crypto hex private keys (64 hex chars, optional 0x)
      $changed += (s/((?:private[\s_-]?key|priv[\s_-]?key|wallet[\s_-]?key|signer[\s_-]?key|eth[\s_-]?key|evm[\s_-]?key|deployer[\s_-]?key|secret[\s_-]?key)["\x27]?\s*[:=]\s*["\x27]?)(?:0x)?[0-9a-fA-F]{64}\b/${1}[REDACTED:hex-private-key]/gi || 0) if index($lower, "key") >= 0;

      # Context-keyed base58 Solana/WIF private keys (51-88 base58 chars)
      $changed += (s/((?:solana[\s_-]?(?:private|secret)[\s_-]?key|private[\s_-]?key|secret[\s_-]?key|wif)["\x27]?\s*[:=]\s*["\x27]?)[1-9A-HJ-NP-Za-km-z]{51,88}\b/${1}[REDACTED:private-key]/gi || 0) if index($lower, "key") >= 0 || index($lower, "wif") >= 0;

      # AI / LLM providers
      $changed += (s/\bsk-or-v1-[A-Za-z0-9]{16,}\b/[REDACTED:openrouter-key]/g || 0);
      $changed += (s/\bsk-ant-(?:api|admin)[A-Za-z0-9_-]{20,}\b/[REDACTED:anthropic-key]/g || 0);
      $changed += (s/\bsk-(?:proj|svcacct|live|test)-[A-Za-z0-9_-]{20,}\b/[REDACTED:openai-key]/g || 0);
      $changed += (s/\bgsk_[A-Za-z0-9]{20,}\b/[REDACTED:groq-key]/g || 0);
      $changed += (s/\bhf_[A-Za-z0-9]{20,}\b/[REDACTED:huggingface-token]/g || 0);
      $changed += (s/\br8_[A-Za-z0-9]{20,}\b/[REDACTED:replicate-token]/g || 0);
      $changed += (s/\bpplx-[A-Za-z0-9]{20,}\b/[REDACTED:perplexity-key]/g || 0);
      $changed += (s/\bxai-[A-Za-z0-9]{20,}\b/[REDACTED:xai-key]/g || 0);
      $changed += (s/\bsk-[A-Za-z0-9_-]{32,}\b/[REDACTED:api-key]/g || 0);

      # Cloud / infra / secrets / package registries
      $changed += (s/\bdp\.(?:st|pt|sa|ct|audit|scim|cli)\.[A-Za-z0-9._-]{20,}\b/[REDACTED:doppler-token]/g || 0);
      $changed += (s/\b(?:AKIA|ASIA)[0-9A-Z]{16}\b/[REDACTED:aws-access-key]/g || 0);
      $changed += (s/\bAIzaSy[A-Za-z0-9_-]{30,}\b/[REDACTED:google-api-key]/g || 0);
      $changed += (s/\b(?:ya29\.[A-Za-z0-9._-]{30,}|GOCSPX-[A-Za-z0-9_-]{20,})\b/[REDACTED:google-oauth-secret]/g || 0) if index($_, "ya29.") >= 0 || index($_, "GOCSPX-") >= 0;
      $changed += (s/\btskey-(?:auth|api|client|oauth|ephemeral)-[A-Za-z0-9_-]{16,}\b/[REDACTED:tailscale-key]/g || 0);
      $changed += (s/\bpscale_(?:tkn|pw|oauth)_[A-Za-z0-9._-]{20,}\b/[REDACTED:planetscale-token]/g || 0);
      $changed += (s/\b(?:vcp|vck|vercel)_[A-Za-z0-9_-]{20,}\b/[REDACTED:vercel-token]/g || 0);
      $changed += (s/\b(?:sbp_[A-Fa-f0-9]{30,}|sb_secret_[A-Za-z0-9_-]{20,})\b/[REDACTED:supabase-token]/g || 0) if index($_, "sbp_") >= 0 || index($_, "sb_secret_") >= 0;
      $changed += (s/\bsntry[su]_[A-Za-z0-9_-]{20,}\b/[REDACTED:sentry-token]/g || 0);
      $changed += (s/\bhttps:\/\/(?:hooks\.slack\.com\/services\/T[A-Za-z0-9]+\/B[A-Za-z0-9]+\/[A-Za-z0-9]+|discord(?:app)?\.com\/api\/webhooks\/\d+\/[A-Za-z0-9_-]{30,})\b/[REDACTED:webhook-url]/g || 0);
      $changed += (s/\bnpm_[A-Za-z0-9]{30,}\b/[REDACTED:npm-token]/g || 0);
      $changed += (s/\bpypi-[A-Za-z0-9_-]{30,}\b/[REDACTED:pypi-token]/g || 0);
      $changed += (s/\bAGE-SECRET-KEY-1[QPZRY9X8GF2TVDW0S3JN54KHCE6MUA7L]{58}\b/[REDACTED:age-secret-key]/g || 0);

      # VCS / messaging / payments / analytics / email
      $changed += (s/\b(?:gh[pousrh]_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{20,})\b/[REDACTED:github-pat]/g || 0) if index($_, "ghp_") >= 0 || index($_, "gho_") >= 0 || index($_, "ghu_") >= 0 || index($_, "ghs_") >= 0 || index($_, "ghr_") >= 0 || index($_, "github_pat_") >= 0;
      $changed += (s/\bcf(?:ut|at)_[A-Za-z0-9_-]{20,}\b/[REDACTED:cloudflare-token]/g || 0);
      $changed += (s/\b\d{8,10}:AA[A-Za-z0-9_-]{33}\b/[REDACTED:telegram-bot-token]/g || 0);
      $changed += (s/\bglpat-[A-Za-z0-9_-]{20,}\b/[REDACTED:gitlab-token]/g || 0);
      $changed += (s/\bxox[baprs]-[A-Za-z0-9-]{20,}\b/[REDACTED:slack-token]/g || 0);
      $changed += (s/\b(?:(?:sk|rk)_(?:live|test)_[A-Za-z0-9]{20,}|whsec_[A-Za-z0-9]{20,})\b/[REDACTED:stripe-key]/g || 0) if index($_, "_live_") >= 0 || index($_, "_test_") >= 0 || index($_, "whsec_") >= 0;
      $changed += (s/\blin_api_[A-Za-z0-9]{20,}\b/[REDACTED:linear-key]/g || 0);
      $changed += (s/\bph[cx]_[A-Za-z0-9]{20,}\b/[REDACTED:posthog-key]/g || 0);
      $changed += (s/\bre_[A-Za-z0-9]{20,}\b/[REDACTED:resend-key]/g || 0);
      $changed += (s/\bSG\.[A-Za-z0-9_-]{20,}\.[A-Za-z0-9_-]{20,}\b/[REDACTED:sendgrid-key]/g || 0);

      # Bare JWTs, auth headers, git/npmrc/query/cookie/DB credentials
      $changed += (s/\beyJ[A-Za-z0-9_-]{10,}\.eyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}\b/[REDACTED:jwt]/g || 0);
      $changed += (s/\b((?:Bearer|Basic)[ \t]+)(?!\[REDACTED:)[A-Za-z0-9._~+\/-]{16,}=*/${1}[REDACTED:auth-token]/gi || 0) if index($lower, "bearer") >= 0 || index($lower, "basic") >= 0;
      $changed += (s/\bx-access-token:[^\/\s@"\x27`\\]{10,}(\@)/x-access-token:[REDACTED:git-token]${1}/g || 0);
      # When the first // in a word leads to no token, no later // in it can, so skip
      # the word. Retrying each // is quadratic on a base64 image.
      $changed += (s/(\/\/[^\s]+\/:_authToken=)[^\s\x27"\\]{12,}|\/\/[^\s]*(*SKIP)(*FAIL)/${1}[REDACTED:npmrc-token]/g || 0) if index($_, "/:_authToken=") >= 0;
      $changed += (s/(:_auth=)[^\s\x27"\\]{12,}/${1}[REDACTED:npmrc-token]/g || 0);
      $changed += (s/([?&](?:key|token|api_key|apikey|access_token|refresh_token|sig|signature|secret|client_secret|auth|password|x-amz-signature|x-amz-security-token|x-goog-signature)=)[^&\s"\x27`<>\\]{16,}/${1}[REDACTED:query-secret]/gi || 0);
      $changed += (s/(\b(?:set-cookie|cookie)\\?"?[ \t]*:[ \t]*\\?"?)[^\r\n"\x27`\\]{12,}/${1}[REDACTED:cookie]/gi || 0) if index($lower, "cookie") >= 0;
      $changed += (s/((?:postgres(?:ql)?|mysql|mongodb(?:\+srv)?|redis|rediss|amqps?|clickhouse|nats|libsql):\/\/[^\/\s:@"\x27`]+:)[^\/\s@"\x27`\\]{8,}(\@)/${1}[REDACTED:db-password]${2}/g || 0);

      # Lowercase / quoted / JSON-escaped secret fields
      $changed += (s/(\\?"(?:[A-Za-z0-9_.-]*(?:api[_-]?key|apikey|access[_-]?token|refresh[_-]?token|id[_-]?token|auth[_-]?token|service[_-]?token|client[_-]?secret|webhook[_-]?secret|signing[_-]?secret|session[_-]?secret|private[_-]?key|secret[_-]?key|encryption[_-]?key|master[_-]?key|password|passwd|x-api-key|x-auth-token|x-goog-api-key|authorization))\\?"\s*:\s*\\?")(?!\[REDACTED:|<|\$\{?|\{env:|DUMMY|EXAMPLE|PLACEHOLDER)(?:(?:Bearer|Basic|Token|ApiKey|Bot)\s+)?[A-Za-z0-9._~+\/=-]{16,}/${1}[REDACTED:json-secret]/gi || 0) if index($lower, "key") >= 0 || index($lower, "token") >= 0 || index($lower, "secret") >= 0 || index($lower, "passw") >= 0 || index($lower, "authorization") >= 0;

      # Generic high-sensitivity env/JSON secret assignments (excluding already-redacted & template vars)
      $changed += (s/(\b[A-Z0-9_]*(?:PRIVATE_KEY|SECRET_ACCESS_KEY|SECRET_KEY|API_KEY|API_SECRET|ACCESS_KEY|CLIENT_SECRET|ACCESS_TOKEN|AUTH_TOKEN|BEARER_TOKEN|BOT_TOKEN|TELEGRAM_TOKEN|SIGNING_KEY|ENCRYPTION_KEY|USER_KEY|MASTER_KEY|WALLET_SECRET|WEBHOOK_SECRET|SESSION_SECRET|TOKEN|SECRET|PASSWORD|PASSWD|CREDENTIAL|PAT)\b["\x27]?\s*[:=]\s*\\?["\x27]?)(?!\[REDACTED:|<|\$\{?|\{env:|process\.env|DUMMY|EXAMPLE|PLACEHOLDER|your_|(?:true|false|null|undefined|none)(?:$|[\s,"\x27}]))[A-Za-z0-9_\/+.-]{16,}/${1}[REDACTED:generic-secret]/g || 0) if index($_, "KEY") >= 0 || index($_, "SECRET") >= 0 || index($_, "TOKEN") >= 0 || index($_, "PASSW") >= 0 || index($_, "CREDENTIAL") >= 0 || index($_, "PAT") >= 0;

      $out .= $_;
    }

    if ($changed > 0) {
      print $out or exit 1;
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

  if ! chmod 600 "$tmp" || ! mv -f "$tmp" "$target"; then
    cleanup_tmp
    return 1
  fi
  CURRENT_TMP=""
}

scrub_batch_with_rg() {
  local -a batch=("$@")
  [ "${#batch[@]}" -gt 0 ] || return 0
  local rg_pid=0 rg_rc=0 sub_rc=0 f=""
  # Batch candidate files into one rg invocation to avoid spawning thousands of
  # processes under CPUQuota on hosts with large session directories.
  exec 3< <(
    rg -j 1 --files-with-matches -0 --no-config --no-messages -e "$SECRET_TRIGGER_REGEX" -- "${batch[@]}" 2>/dev/null
  )
  rg_pid=$!
  while IFS= read -r -d '' f <&3; do
    scrub_file "$f" 1 || sub_rc=1
  done
  exec 3<&-
  wait "$rg_pid" || rg_rc=$?
  if [ "$rg_rc" -ne 0 ] && [ "$rg_rc" -ne 1 ]; then
    # rg reports one vanished file as an error for the whole batch. Checking
    # each file tells that apart from a file that cannot be scanned.
    for f in "${batch[@]}"; do
      scrub_file "$f" || sub_rc=1
    done
  fi
  return "$sub_rc"
}

scrub_null_delimited() {
  local sub_rc=0 f=""
  local -a batch=()
  STAMP_TMP=""
  SWEEP_LIST=""
  trap cleanup_tmp EXIT
  while IFS= read -r -d '' f; do
    if [ "$HAS_RG" -eq 1 ]; then
      # Skip symlinks / non-regular / empty files before batching.
      [ ! -L "$f" ] && [ -f "$f" ] && [ -s "$f" ] || continue
      batch+=("$f")
      if [ "${#batch[@]}" -ge 100 ]; then
        scrub_batch_with_rg "${batch[@]}" || sub_rc=1
        batch=()
      fi
    else
      scrub_file "$f" || sub_rc=1
    fi
  done
  if [ "$HAS_RG" -eq 1 ] && [ "${#batch[@]}" -gt 0 ]; then
    scrub_batch_with_rg "${batch[@]}" || sub_rc=1
  fi
  return "$sub_rc"
}

scrub_find_matches() {
  if [ -n "$SWEEP_LIST" ]; then
    find "$@" 2>/dev/null >>"$SWEEP_LIST"
    return
  fi
  if ! find "$@" 2>/dev/null | (scrub_null_delimited); then
    return 1
  fi
  return 0
}

rg_list_matches() {
  local dir="$1"
  local max_depth="${2:-}"
  local -a rg_args=(-j 1 -l -0 --no-config --no-messages -g '*.jsonl')
  if [ -n "$max_depth" ]; then
    rg_args+=(--max-depth "$max_depth")
  fi
  local rg_rc=0
  rg "${rg_args[@]}" -e "$SECRET_TRIGGER_REGEX" "$dir" 2>/dev/null || rg_rc=$?
  if [ "$rg_rc" -eq 0 ] || [ "$rg_rc" -eq 1 ]; then
    return 0
  fi
  return "$rg_rc"
}

scrub_rg_matches() {
  if ! rg_list_matches "$1" "${2:-}" | (scrub_null_delimited); then
    return 1
  fi
  return 0
}

scrub_codex_snapshots() {
  local max_age_minutes="${1:-}"
  local ref_stamp="${2:-}"
  local snap_dir="${CODEX_SNAPSHOTS_DIR:-${HOME}/.codex/shell_snapshots}"
  [ -d "$snap_dir" ] || return 0
  local -a find_args=("$snap_dir" -maxdepth 1 -type f -name '*.sh')
  if [ -n "$ref_stamp" ]; then
    find_args+=(-newer "$ref_stamp")
  elif [ -n "$max_age_minutes" ]; then
    find_args+=(-mmin "-${max_age_minutes}")
  fi
  find_args+=(-print0)
  scrub_find_matches "${find_args[@]}"
}

scrub_pi_session_by_id() {
  local session_id="$1"
  # Reject empty, path-traversal, or glob characters in session_id.
  [[ $session_id =~ ^[A-Za-z0-9._-]+$ ]] || return 0
  local sessions_dir="${PI_SESSIONS_DIR:-${HOME}/.pi/agent/sessions}"
  [ -d "$sessions_dir" ] || return 0
  scrub_find_matches "$sessions_dir" -maxdepth 2 -type f -name "*${session_id}*.jsonl" -print0 -quit
}

scrub_claude_session_by_id() {
  local session_id="$1"
  [[ $session_id =~ ^[A-Za-z0-9._-]+$ ]] || return 0
  local projects_dir="${CLAUDE_PROJECTS_DIR:-${HOME}/.claude/projects}"
  [ -d "$projects_dir" ] || return 0
  scrub_find_matches "$projects_dir" -maxdepth 2 -type f -name "${session_id}.jsonl" -print0
}

scrub_codex_session_by_id() {
  local session_id="$1"
  [[ $session_id =~ ^[A-Za-z0-9._-]+$ ]] || return 0
  local sessions_dir="${CODEX_SESSIONS_DIR:-${HOME}/.codex/sessions}"
  [ -d "$sessions_dir" ] || return 0
  scrub_find_matches "$sessions_dir" -maxdepth 4 -type f -name "*${session_id}.jsonl" -print0
}

scrub_openclaw_session_by_id() {
  local session_id="$1"
  [[ $session_id =~ ^[A-Za-z0-9._-]+$ ]] || return 0
  local state_dir="${OPENCLAW_STATE_DIR:-${HOME}/.openclaw}"
  local agents_dir="${state_dir}/agents"
  [ -d "$agents_dir" ] || return 0
  scrub_find_matches "$agents_dir" -maxdepth 3 -type f -name "*${session_id}*.jsonl" -print0
}

scrub_all_traces() {
  local max_age_minutes="${1:-}"
  local ref_stamp="${2:-}"
  local rc=0 spec max_depth dir
  for spec in \
    "2:${PI_SESSIONS_DIR:-${HOME}/.pi/agent/sessions}" \
    "3:${FX_HOME:-${HOME}/.fx}/sessions" \
    ":${CLAUDE_PROJECTS_DIR:-${HOME}/.claude/projects}" \
    "4:${CODEX_SESSIONS_DIR:-${HOME}/.codex/sessions}" \
    ":${OPENCLAW_STATE_DIR:-${HOME}/.openclaw}/agents"; do
    max_depth="${spec%%:*}"
    dir="${spec#*:}"
    [ -d "$dir" ] || continue
    local -a find_args=("$dir")
    if [ -n "$max_depth" ]; then
      find_args+=(-maxdepth "$max_depth")
    fi
    if [ -n "$ref_stamp" ]; then
      scrub_find_matches "${find_args[@]}" -type f -name '*.jsonl' -newer "$ref_stamp" -print0 || rc=1
    elif [ -n "$max_age_minutes" ]; then
      scrub_find_matches "${find_args[@]}" -type f -name '*.jsonl' -mmin "-${max_age_minutes}" -print0 || rc=1
    elif [ "$HAS_RG" -eq 1 ]; then
      scrub_rg_matches "$dir" "$max_depth" || rc=1
    else
      scrub_find_matches "${find_args[@]}" -type f -name '*.jsonl' -print0 || rc=1
    fi
  done
  scrub_codex_snapshots "$max_age_minutes" "$ref_stamp" || rc=1
  return "$rc"
}

# Moves the stamp up to, but not including, the second a finished batch ended on,
# because files the sweep has not reached can share that second.
advance_stamp() {
  local reached="$(($1 - 1))"
  local limit="$2"
  local tmp
  [ "$reached" -le "$limit" ] || reached="$limit"
  [ "$reached" -gt "$STAMP_AT" ] || return 0
  tmp="$(mktemp "${stamp_dir}/.${stamp_base}.tmp-XXXXXX")" || return 1
  if perl -e 'utime($ARGV[0], $ARGV[0], $ARGV[1]) or exit 1' "$reached" "$tmp" && chmod 600 "$tmp" && mv -f "$tmp" "$STAMP_FILE"; then
    STAMP_AT="$reached"
    return 0
  fi
  rm -f "$tmp"
  return 1
}

# Sweeps oldest first and saves the stamp after each clean batch, so a sweep that
# hits its time limit resumes where it stopped. Once a listing or a file fails,
# the stamp stays put and the failure is retried next time.
sweep_since_stamp() {
  local rc=0 limit entry rest mtime=0 size f
  local batch_bytes=0
  local -a batch=()
  limit="$(($(date +%s) - 10#$STAMP_OVERLAP_SECONDS))"
  SWEEP_LIST="$(mktemp "${stamp_dir}/.${stamp_base}.list-XXXXXX")" || return 1
  scrub_all_traces "$MAX_AGE_MINUTES" "$EFFECTIVE_STAMP" || rc=1
  [ -s "$SWEEP_LIST" ] || return "$rc"
  command -v perl >/dev/null 2>&1 || return 1
  if [ -f "$STAMP_FILE" ]; then
    STAMP_AT="$(perl -e 'print((stat($ARGV[0]))[9])' "$STAMP_FILE")"
  fi

  sweep_batch() {
    [ "${#batch[@]}" -gt 0 ] || return 0
    if [ "$HAS_RG" -eq 1 ]; then
      scrub_batch_with_rg "${batch[@]}" || rc=1
    else
      for f in "${batch[@]}"; do
        scrub_file "$f" || rc=1
      done
    fi
    if [ "$rc" -eq 0 ]; then
      advance_stamp "$mtime" "$limit" || rc=1
    fi
    batch=()
    batch_bytes=0
  }

  while IFS= read -r -d '' entry; do
    mtime="${entry%% *}"
    rest="${entry#* }"
    size="${rest%% *}"
    batch+=("${rest#* }")
    batch_bytes=$((batch_bytes + size))
    if [ "${#batch[@]}" -ge 100 ] || [ "$batch_bytes" -ge "$SWEEP_BATCH_BYTES" ]; then
      sweep_batch
    fi
  done < <(
    perl -0 -ne '
      chomp;
      my @s = lstat($_) or next;
      push @f, [$s[9], $s[7], $_] if -f _ && $s[7] > 0;
      END { printf "%d %d %s\0", @$_ for sort { $a->[0] <=> $b->[0] } @f }
    ' "$SWEEP_LIST"
  )
  sweep_batch
  return "$rc"
}

MAX_AGE_MINUTES="${TRACES_SCRUB_MAX_AGE_MINUTES:-}"
if [ -n "$MAX_AGE_MINUTES" ] && ! validate_positive_int "$MAX_AGE_MINUTES"; then
  printf 'scrub-trace-secrets: invalid TRACES_SCRUB_MAX_AGE_MINUTES: %s\n' "$MAX_AGE_MINUTES" >&2
  exit 1
fi

STAMP_OVERLAP_SECONDS="${TRACES_SCRUB_STAMP_OVERLAP_SECONDS:-60}"
if ! validate_non_negative_int "$STAMP_OVERLAP_SECONDS"; then
  printf 'scrub-trace-secrets: invalid TRACES_SCRUB_STAMP_OVERLAP_SECONDS: %s\n' "$STAMP_OVERLAP_SECONDS" >&2
  exit 1
fi

INITIAL_WINDOW_HOURS="${TRACES_SCRUB_INITIAL_WINDOW_HOURS:-24}"
if ! validate_positive_int "$INITIAL_WINDOW_HOURS"; then
  printf 'scrub-trace-secrets: invalid TRACES_SCRUB_INITIAL_WINDOW_HOURS: %s\n' "$INITIAL_WINDOW_HOURS" >&2
  exit 1
fi

SWEEP_BATCH_BYTES="${TRACES_SCRUB_BATCH_BYTES:-67108864}"
if ! validate_positive_int "$SWEEP_BATCH_BYTES"; then
  printf 'scrub-trace-secrets: invalid TRACES_SCRUB_BATCH_BYTES: %s\n' "$SWEEP_BATCH_BYTES" >&2
  exit 1
fi

STAMP_FILE=""
STAMP_AT=0
EXPLICIT_ACTION=0
RECENT_FLAG_SEEN=0
declare -a ACTION_KINDS=()
declare -a ACTION_ARGS=()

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
  --since-stamp)
    shift
    if [ "$#" -eq 0 ] || [ -z "$1" ]; then
      printf 'scrub-trace-secrets: --since-stamp requires a file path\n' >&2
      exit 1
    fi
    STAMP_FILE="$1"
    shift
    ;;
  --since-stamp=*)
    val="${1#--since-stamp=}"
    if [ -z "$val" ]; then
      printf 'scrub-trace-secrets: --since-stamp requires a file path\n' >&2
      exit 1
    fi
    STAMP_FILE="$val"
    shift
    ;;
  --all)
    EXPLICIT_ACTION=1
    ACTION_KINDS+=("all")
    ACTION_ARGS+=("")
    shift
    ;;
  --codex-snapshots)
    EXPLICIT_ACTION=1
    ACTION_KINDS+=("codex-snapshots")
    ACTION_ARGS+=("")
    shift
    ;;
  --codex-session)
    EXPLICIT_ACTION=1
    shift
    if [ "$#" -gt 0 ]; then
      ACTION_KINDS+=("codex-session")
      ACTION_ARGS+=("$1")
      shift
    fi
    ;;
  --claude-session)
    EXPLICIT_ACTION=1
    shift
    if [ "$#" -gt 0 ]; then
      ACTION_KINDS+=("claude-session")
      ACTION_ARGS+=("$1")
      shift
    fi
    ;;
  --openclaw-session)
    EXPLICIT_ACTION=1
    shift
    if [ "$#" -gt 0 ]; then
      ACTION_KINDS+=("openclaw-session")
      ACTION_ARGS+=("$1")
      shift
    fi
    ;;
  --pi-session)
    EXPLICIT_ACTION=1
    shift
    if [ "$#" -gt 0 ]; then
      ACTION_KINDS+=("pi-session")
      ACTION_ARGS+=("$1")
      shift
    fi
    ;;
  *)
    EXPLICIT_ACTION=1
    ACTION_KINDS+=("file")
    ACTION_ARGS+=("$1")
    shift
    ;;
  esac
done

EFFECTIVE_STAMP=""
if [ -n "$STAMP_FILE" ]; then
  if [ "$RECENT_FLAG_SEEN" -eq 1 ]; then
    printf 'scrub-trace-secrets: --since-stamp cannot be combined with --recent-minutes\n' >&2
    exit 1
  fi
  case "$STAMP_FILE" in
  */)
    printf 'scrub-trace-secrets: --since-stamp path must be a regular file: %s\n' "$STAMP_FILE" >&2
    exit 1
    ;;
  esac
  if [ -L "$STAMP_FILE" ] || { [ -e "$STAMP_FILE" ] && [ ! -f "$STAMP_FILE" ]; }; then
    printf 'scrub-trace-secrets: refusing non-regular or symlink stamp file: %s\n' "$STAMP_FILE" >&2
    exit 1
  fi
  # Stamp mode owns incremental catch-up selection rather than env lookback.
  MAX_AGE_MINUTES=""
  stamp_dir="$(dirname "$STAMP_FILE")"
  stamp_base="$(basename "$STAMP_FILE")"
  umask 077
  mkdir -p "$stamp_dir"
  # A killed sweep cannot remove its own temporary files.
  find "$stamp_dir" -maxdepth 1 -type f \( -name ".${stamp_base}.tmp-*" -o -name ".${stamp_base}.list-*" \) -mmin +1440 -exec rm -f {} + 2>/dev/null || true
  STAMP_TMP="$(mktemp "${stamp_dir}/.${stamp_base}.tmp-XXXXXX")"
  set_file_mtime_offset "$STAMP_TMP" "$STAMP_OVERLAP_SECONDS"
  if [ -f "$STAMP_FILE" ]; then
    EFFECTIVE_STAMP="$STAMP_FILE"
  else
    # Bound cold-start bootstrap sweeps so a missing stamp never triggers an
    # unbounded full-history scan before the stamp can be committed.
    MAX_AGE_MINUTES="$((INITIAL_WINDOW_HOURS * 60))"
  fi
fi

if [ "$EXPLICIT_ACTION" -eq 0 ] && { [ "$RECENT_FLAG_SEEN" -eq 1 ] || [ -n "$STAMP_FILE" ]; }; then
  ACTION_KINDS+=("all")
  ACTION_ARGS+=("")
fi

rc=0
STAMP_SWEEP_RAN=0
for ((i = 0; i < ${#ACTION_KINDS[@]}; i++)); do
  case "${ACTION_KINDS[$i]}" in
  all)
    STAMP_SWEEP_RAN=1
    if [ -n "$STAMP_FILE" ]; then
      sweep_since_stamp || rc=1
    else
      scrub_all_traces "$MAX_AGE_MINUTES" "$EFFECTIVE_STAMP" || rc=1
    fi
    ;;
  codex-snapshots)
    STAMP_SWEEP_RAN=1
    scrub_codex_snapshots "$MAX_AGE_MINUTES" "$EFFECTIVE_STAMP" || rc=1
    ;;
  codex-session)
    scrub_codex_session_by_id "${ACTION_ARGS[$i]}" || rc=1
    ;;
  claude-session)
    scrub_claude_session_by_id "${ACTION_ARGS[$i]}" || rc=1
    ;;
  openclaw-session)
    scrub_openclaw_session_by_id "${ACTION_ARGS[$i]}" || rc=1
    ;;
  pi-session)
    scrub_pi_session_by_id "${ACTION_ARGS[$i]}" || rc=1
    ;;
  file)
    scrub_file "${ACTION_ARGS[$i]}" || rc=1
    ;;
  esac
done

if [ -n "$STAMP_FILE" ] && [ "$STAMP_SWEEP_RAN" -eq 1 ] && [ "$rc" -eq 0 ]; then
  if ! chmod 600 "$STAMP_TMP" || ! mv -f "$STAMP_TMP" "$STAMP_FILE"; then
    rc=1
  else
    STAMP_TMP=""
  fi
fi

exit "$rc"
