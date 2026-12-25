#!/usr/bin/env bash
# Zero-secret in-place scrubber for agent trace files and Codex shell snapshots.
# Fast-paths clean files via ripgrep (no disk write when clean), refuses symlinks,
# uses mktemp with cleanup trap, verifies non-empty output before writing, and
# writes back into the same file (mode 0600) only if it did not change while it
# was read. Never prints secret values.
set -euo pipefail

HAS_RG=0
if command -v rg >/dev/null 2>&1 && command -v perl >/dev/null 2>&1; then
  HAS_RG=1
fi

# Lists or tests the files that some SCRUB_PROGRAM rule could change. It reads raw
# bytes across lines, as perl does, so NUL bytes, BOMs and newlines hide nothing.
rg_secret_filter() {
  rg -j 1 --no-config --no-messages --text --multiline --no-unicode --encoding none --dfa-size-limit 200M \
    -e "$SECRET_FILTER" "$@" 2>/dev/null
}

# Without ripgrep every file goes to perl, which leaves clean ones untouched.
has_secret_trigger() {
  [ "$HAS_RG" -eq 1 ] || return 0
  rg_secret_filter -q -- "$1"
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
SWEEP_ORDERED=""
SWEEP_PASS=""
HISTORY_TMP=""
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
  if [ -n "$SWEEP_ORDERED" ]; then
    rm -f "$SWEEP_ORDERED" 2>/dev/null || true
  fi
  SWEEP_ORDERED=""
  if [ -n "$SWEEP_PASS" ]; then
    rm -f "$SWEEP_PASS" 2>/dev/null || true
  fi
  SWEEP_PASS=""
  if [ -n "$HISTORY_TMP" ]; then
    rm -f "$HISTORY_TMP" 2>/dev/null || true
  fi
  HISTORY_TMP=""
}
trap cleanup_on_exit EXIT
# A signal trap that returns lets the sweep carry on until systemd kills it.
trap 'exit 143' HUP INT TERM

# Kept out of the perl command line because bash prints that text to the journal
# when a signal ends perl.
# shellcheck disable=SC2016
SCRUB_PROGRAM='
  my $changed = 0;
  my $original = $_;

  # PEM private keys (complete or truncated, multiline and JSON-escaped single-line).
  # A complete key is matched up to its END line within 64 KiB. A header with no
  # END line loses only the key text that follows it, never the rest of the file.
  # Truncated continuations also allow indent, unified-diff prefixes, and one or
  # more backslashes before n/r (doubly-escaped JSON), but stop before a DQUOTE.
  $changed += (s/-----BEGIN [A-Z0-9 ]*PRIVATE KEY(?: BLOCK)?-----[\s\S]{0,65536}?-----END [A-Z0-9 ]*PRIVATE KEY(?: BLOCK)?-----/[REDACTED:pem-private-key]/g || 0);
  $changed += (s/-----BEGIN [A-Z0-9 ]*PRIVATE KEY(?: BLOCK)?-----\\n[^"]*?(?:-----END [A-Z0-9 ]*PRIVATE KEY(?: BLOCK)?-----|(?="))/[REDACTED:pem-private-key]/g || 0);
  $changed += (s/-----BEGIN [A-Z0-9 ]*PRIVATE KEY(?: BLOCK)?-----(?:[A-Za-z0-9+\/=]|[\r\n\t ]|[+\-@]|(?:\\+[rn])|(?:Proc-Type|DEK-Info):[^\r\n"\\]*){0,65536}/[REDACTED:pem-private-key]/g || 0);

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
  $changed += (s/\bsk-[A-Za-z0-9_-]{32,}\b/[REDACTED:api-key]/g || 0);

  # Cloud / infra / secrets / package registries
  $changed += (s/\bdp\.(?:st|pt|sa|ct|audit|scim|cli)\.[A-Za-z0-9._-]{20,}\b/[REDACTED:doppler-token]/g || 0);
  $changed += (s/\b(?:AKIA|ASIA)[0-9A-Z]{16}\b/[REDACTED:aws-access-key]/g || 0);
  $changed += (s/\bAIzaSy[A-Za-z0-9_-]{30,}\b/[REDACTED:google-api-key]/g || 0);
  $changed += (s/\b(?:ya29\.[A-Za-z0-9._-]{30,}|GOCSPX-[A-Za-z0-9_-]{20,})\b/[REDACTED:google-oauth-secret]/g || 0);
  $changed += (s/\btskey-(?:auth|api|client|oauth|ephemeral)-[A-Za-z0-9_-]{16,}\b/[REDACTED:tailscale-key]/g || 0);
  $changed += (s/\bpscale_(?:tkn|pw|oauth)_[A-Za-z0-9._-]{20,}\b/[REDACTED:planetscale-token]/g || 0);
  $changed += (s/\b(?:vcp|vck|vercel)_[A-Za-z0-9_-]{20,}\b/[REDACTED:vercel-token]/g || 0);
  $changed += (s/\b(?:sbp_[A-Fa-f0-9]{30,}|sb_secret_[A-Za-z0-9_-]{20,})\b/[REDACTED:supabase-token]/g || 0);
  $changed += (s/\bsntry[su]_[A-Za-z0-9_-]{20,}\b/[REDACTED:sentry-token]/g || 0);
  $changed += (s/\bhttps:\/\/(?:hooks\.slack\.com\/services\/T[A-Za-z0-9]+\/B[A-Za-z0-9]+\/[A-Za-z0-9]+|discord(?:app)?\.com\/api\/webhooks\/\d+\/[A-Za-z0-9_-]{30,})\b/[REDACTED:webhook-url]/g || 0);
  $changed += (s/\bnpm_[A-Za-z0-9]{30,}\b/[REDACTED:npm-token]/g || 0);
  $changed += (s/\bpypi-[A-Za-z0-9_-]{30,}\b/[REDACTED:pypi-token]/g || 0);
  $changed += (s/\bAGE-SECRET-KEY-1[QPZRY9X8GF2TVDW0S3JN54KHCE6MUA7L]{58}\b/[REDACTED:age-secret-key]/g || 0);

  # VCS / messaging / payments / analytics / email
  $changed += (s/\b(?:gh[pousrh]_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{20,})\b/[REDACTED:github-pat]/g || 0);
  $changed += (s/\bcf(?:ut|at)_[A-Za-z0-9_-]{20,}\b/[REDACTED:cloudflare-token]/g || 0);
  $changed += (s/\b\d{8,10}:AA[A-Za-z0-9_-]{33}\b/[REDACTED:telegram-bot-token]/g || 0);
  $changed += (s/\bglpat-[A-Za-z0-9_-]{20,}\b/[REDACTED:gitlab-token]/g || 0);
  $changed += (s/\bxox[baprs]-[A-Za-z0-9-]{20,}\b/[REDACTED:slack-token]/g || 0);
  $changed += (s/\b(?:(?:sk|rk)_(?:live|test)_[A-Za-z0-9]{20,}|whsec_[A-Za-z0-9]{20,})\b/[REDACTED:stripe-key]/g || 0);
  $changed += (s/\blin_api_[A-Za-z0-9]{20,}\b/[REDACTED:linear-key]/g || 0);
  $changed += (s/\bph[cx]_[A-Za-z0-9]{20,}\b/[REDACTED:posthog-key]/g || 0);
  $changed += (s/\bre_[A-Za-z0-9]{20,}\b/[REDACTED:resend-key]/g || 0);
  $changed += (s/\bSG\.[A-Za-z0-9_-]{20,}\.[A-Za-z0-9_-]{20,}\b/[REDACTED:sendgrid-key]/g || 0);

  # Bare JWTs, auth headers, git/npmrc/query/cookie/DB credentials
  $changed += (s/\beyJ[A-Za-z0-9_-]{10,}\.eyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}\b/[REDACTED:jwt]/g || 0);
  $changed += (s/\b((?:Bearer|Basic)[ \t]+)(?!\[REDACTED:)[A-Za-z0-9._~+\/-]{16,}=*/${1}[REDACTED:auth-token]/gi || 0);
  $changed += (s/\bx-access-token:[^\/\s@"\x27`\\]{10,}(\@)/x-access-token:[REDACTED:git-token]${1}/g || 0);
  # Anchoring on the registry URL would retry every "//" in a long base64 run.
  $changed += (s/(:_auth(?:Token)?=)[^\s\x27"\\]{12,}/${1}[REDACTED:npmrc-token]/g || 0);
  $changed += (s/([?&](?:key|token|api_key|apikey|access_token|refresh_token|sig|signature|secret|client_secret|auth|password|x-amz-signature|x-amz-security-token|x-goog-signature)=)[^&\s"\x27`<>\\]{16,}/${1}[REDACTED:query-secret]/gi || 0);
  $changed += (s/(\b(?:set-cookie|cookie)\\?"?[ \t]*:[ \t]*\\?"?)[^\r\n"\x27`\\]{12,}/${1}[REDACTED:cookie]/gi || 0);
  $changed += (s/((?:postgres(?:ql)?|mysql|mongodb(?:\+srv)?|redis|rediss|amqps?|clickhouse|nats|libsql):\/\/[^\/\s:@"\x27`]+:)[^\/\s@"\x27`\\]{8,}(\@)/${1}[REDACTED:db-password]${2}/g || 0);

  # Lowercase / quoted / JSON-escaped secret fields
  $changed += (s/(\\?"(?:[A-Za-z0-9_.-]*(?:api[_-]?key|apikey|access[_-]?token|refresh[_-]?token|id[_-]?token|auth[_-]?token|service[_-]?token|client[_-]?secret|webhook[_-]?secret|signing[_-]?secret|session[_-]?secret|private[_-]?key|secret[_-]?key|encryption[_-]?key|master[_-]?key|password|passwd|x-api-key|x-auth-token|x-goog-api-key|authorization))\\?"\s*:\s*\\?")(?!\[REDACTED:|<|\$\{?|\{env:|DUMMY|EXAMPLE|PLACEHOLDER)(?:(?:Bearer|Basic|Token|ApiKey|Bot)\s+)?[A-Za-z0-9._~+\/=-]{16,}/${1}[REDACTED:json-secret]/gi || 0);

  # Generic high-sensitivity env/JSON secret assignments (excluding already-redacted & template vars)
  $changed += (s/(\b[A-Z0-9_]*(?:PRIVATE_KEY|SECRET_ACCESS_KEY|SECRET_KEY|API_KEY|API_SECRET|ACCESS_KEY|CLIENT_SECRET|ACCESS_TOKEN|AUTH_TOKEN|BEARER_TOKEN|BOT_TOKEN|TELEGRAM_TOKEN|SIGNING_KEY|ENCRYPTION_KEY|USER_KEY|MASTER_KEY|WALLET_SECRET|WEBHOOK_SECRET|SESSION_SECRET|TOKEN|SECRET|PASSWORD|PASSWD|CREDENTIAL|PAT)\b["\x27]?\s*[:=]\s*\\?["\x27]?)(?!\[REDACTED:|<|\$\{?|\{env:|process\.env|DUMMY|EXAMPLE|PLACEHOLDER|your_|(?:true|false|null|undefined|none)(?:$|[\s,"\x27}]))[A-Za-z0-9_\/+.-]{16,}/${1}[REDACTED:generic-secret]/g || 0);

  # Some rules match their own marker. Rewriting such a file would give it a new
  # mtime, and so another scan, on every sweep.
  if ($changed > 0 && $_ ne $original) {
    print or exit 1;
  } else {
    exit 42;
  }
'

# Prints one ripgrep pattern that matches wherever a rule on stdin could match.
# ripgrep has no lookaround, so lookarounds and word boundaries are dropped, which
# only widens a rule. A rule written in a form this cannot read is an error, since
# files holding only that kind of secret would never reach perl.
# shellcheck disable=SC2016
FILTER_PROGRAM='
  my ($atom, $group, @patterns);
  $atom = qr/[^()\\\[]|\\.|\[(?:[^\]\\]|\\.)*\]/s;
  $group = qr/\((?:$atom|(??{ $group }))*\)/s;
  while (m{\(s/((?:[^/\\]|\\.)*)/(?:[^/\\]|\\.)*/([a-z]*)\s*\|\|}sg) {
    my ($rule, $flags) = ($1, $2);
    $flags =~ tr/imsx//cd;
    $rule =~ s/\(\?<?[!=](?:$atom|$group)*\)//sg;
    $rule =~ s/\\[bB]//g;
    $rule =~ s/\{0,65536\}/*/g;
    $rule =~ s/\\([\/"])/$1/g;
    push @patterns, "(?$flags:$rule)";
  }
  my $rules = () = /\$changed\s*\+=/g;
  exit 1 if !@patterns || @patterns != $rules;
  print join("|", @patterns);
'
SECRET_FILTER=""
if [ "$HAS_RG" -eq 1 ]; then
  SECRET_FILTER="$(printf '%s' "$SCRUB_PROGRAM" | perl -0777 -ne "$FILTER_PROGRAM")" || {
    printf 'scrub-trace-secrets: cannot derive the file filter from the redaction rules\n' >&2
    exit 1
  }
fi

busy_marker_path() {
  local target="$1"
  [ -n "$BUSY_STATE_DIR" ] || return 1
  local digest
  # Prefer sha256sum/shasum; fall back to cksum so markers still work.
  if command -v sha256sum >/dev/null 2>&1; then
    digest="$(printf '%s' "$target" | sha256sum | cut -d ' ' -f 1)"
  elif command -v shasum >/dev/null 2>&1; then
    digest="$(printf '%s' "$target" | shasum -a 256 | cut -d ' ' -f 1)"
  else
    digest="$(printf '%s' "$target" | cksum | awk '{print $1"-"$2}')"
  fi
  printf '%s/%s' "$BUSY_STATE_DIR" "$digest"
}

note_scrub_deferred() {
  local target="$1"
  DEFERRED_COUNT=$((DEFERRED_COUNT + 1))
  [ -n "$BUSY_STATE_DIR" ] || return 0
  mkdir -p "$BUSY_STATE_DIR" 2>/dev/null || return 0
  local marker
  marker="$(busy_marker_path "$target")" || return 0
  if [ ! -f "$marker" ]; then
    printf '%s\n' "$(date +%s)" >"$marker" 2>/dev/null || true
  fi
}

clear_scrub_deferred() {
  local target="$1"
  [ -n "$BUSY_STATE_DIR" ] || return 0
  local marker
  marker="$(busy_marker_path "$target")" || return 0
  rm -f "$marker" 2>/dev/null || true
}

# True when this path has been deferred at least BUSY_MAX_SECONDS.
should_force_busy() {
  local target="$1"
  [ "$((10#${BUSY_MAX_SECONDS:-0}))" -gt 0 ] || return 1
  [ -n "$BUSY_STATE_DIR" ] || return 1
  local marker first now
  marker="$(busy_marker_path "$target")" || return 1
  [ -f "$marker" ] || return 1
  first="$(cat "$marker" 2>/dev/null || true)"
  [[ $first =~ ^[0-9]+$ ]] || return 1
  now="$(date +%s)"
  [ "$((now - first))" -ge "$((10#$BUSY_MAX_SECONDS))" ]
}

# A second argument of 1 says the filter already matched this file.
scrub_file() {
  local target="$1"
  local matched="${2:-0}"
  # Refuse symlinks, non-regular files, and empty files.
  [ ! -L "$target" ] || return 0
  [ -f "$target" ] || return 0
  [ -s "$target" ] || return 0

  local trigger_rc=0
  [ "$matched" -eq 1 ] || has_secret_trigger "$target" || trigger_rc=$?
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

  # Device, inode, size and mtime before the read. Agents may still be
  # appending to a session file, so it is only rewritten if none of these moved.
  local before=""
  before="$(perl -e '@s = stat($ARGV[0]) or exit 1; print "$s[0]:$s[1]:$s[7]:$s[9]"' "$target")" || {
    cleanup_tmp
    [ -e "$target" ] || return 0
    return 1
  }

  local perl_rc=0
  perl -0777 -ne "$SCRUB_PROGRAM" "$target" >"$tmp" || perl_rc=$?

  if [ "$perl_rc" -eq 42 ]; then
    cleanup_tmp
    clear_scrub_deferred "$target"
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

  # Write back into the same file rather than renaming over it. A writer that
  # still holds the file open keeps appending to it; after a rename its writes
  # would go to the replaced copy and be lost.
  #
  # The new text goes out padded with spaces before its last newline to the old
  # length when shorter, so a kill before truncate leaves only whitespace, never
  # old secret bytes. Appended lines past the old end are moved down before the
  # cut. Non-append writers (fixed offsets) must not see a truncate — that would
  # leave NUL holes — so those files keep trailing padding until they go quiet.
  local write_rc=0
  local force_busy=0
  if should_force_busy "$target"; then
    force_busy=1
    FORCED_COUNT=$((FORCED_COUNT + 1))
  fi
  perl -e '
    use Fcntl qw(SEEK_SET);
    my ($src, $dst, $want, $busy, $force_busy) = @ARGV;
    local $SIG{TERM} = "IGNORE";
    local $SIG{INT} = "IGNORE";
    local $SIG{HUP} = "IGNORE";

    sub parse_flags {
      my ($raw) = @_;
      return hex($raw) if $raw =~ /^0x/i;
      return oct($raw) if $raw =~ /^0/;
      return 0 + $raw;
    }

    # Writable openers of $path other than this process. append => 1 when O_APPEND.
    sub writers_of {
      my ($path, $dev, $ino) = @_;
      my @out;
      return @out unless -d "/proc";
      for my $fd (glob "/proc/[0-9]*/fd/[0-9]*") {
        my @fs = stat($fd) or next;
        next unless $fs[0] == $dev && $fs[1] == $ino;
        my ($pid, $fdn) = $fd =~ m{/proc/(\d+)/fd/(\d+)$} or next;
        next if $pid == $$;
        open my $info, "<", "/proc/$pid/fdinfo/$fdn" or next;
        local $/;
        my $text = <$info> // "";
        close $info;
        my ($raw) = $text =~ /flags:\s*(\S+)/ or next;
        my $flags = parse_flags($raw);
        next if ($flags & 3) == 0;  # O_RDONLY
        push @out, { append => (($flags & 0x400) ? 1 : 0) };
      }
      return @out;
    }

    open(my $in, "<:raw", $src) or exit 1;
    my $data = do { local $/; <$in> };
    close $in or exit 1;
    open(my $out, "+<:raw", $dst) or exit 1;
    my @s = stat($out) or exit 1;
    exit 43 if "$s[0]:$s[1]:$s[7]:$s[9]" ne $want;
    exit 44 if !$force_busy && $busy > 0 && time() - $s[9] < $busy;
    my ($dev, $ino, $old) = @s[0, 1, 7];
    my $len = length $data;
    my @writers = writers_of($dst, $dev, $ino);
    my $non_append = grep { !$_->{append} } @writers;
    my $any_writer = @writers > 0;

    # Growing past a live writer risk overwriting concurrent appends.
    if ($len > $old && $any_writer) {
      exit 44;
    }

    my $out_data = $data;
    if ($len < $old) {
      my $pad = " " x ($old - $len);
      $out_data =~ s/(\n?)\z/$pad$1/;
    }
    sysseek($out, 0, SEEK_SET) or exit 1;
    my $off = 0;
    while ($off < length $out_data) {
      my $n = syswrite($out, $out_data, length($out_data) - $off, $off);
      exit 1 unless defined $n;
      $off += $n;
    }

    if ($len < $old) {
      # Exact scrubbed text at the start; padding still covers the old secret.
      sysseek($out, 0, SEEK_SET) or exit 1;
      my $w = 0;
      while ($w < $len) {
        my $n = syswrite($out, $data, $len - $w, $w);
        exit 1 unless defined $n;
        $w += $n;
      }

      @writers = writers_of($dst, $dev, $ino);
      $non_append = grep { !$_->{append} } @writers;
      if ($non_append) {
        # Leave padding so a fixed-offset writer cannot create a NUL hole.
        close $out or exit 1;
        exit 0;
      }

      my $end = $len;
      my $from = $old;
      for (1 .. 1000) {
        my $size = (stat($out))[7];
        if ($size <= $from) {
          @writers = writers_of($dst, $dev, $ino);
          $non_append = grep { !$_->{append} } @writers;
          if ($non_append) {
            close $out or exit 1;
            exit 0;
          }
          truncate($out, $end) or exit 1;
          $size = (stat($out))[7];
          if ($size > $end) {
            # Append landed after truncate; bytes are already at the new end.
            $end = $size;
            $from = $size;
          }
          last;
        }
        my $tail = "";
        sysseek($out, $from, SEEK_SET) or exit 1;
        my $got = sysread($out, $tail, $size - $from);
        exit 1 unless defined $got;
        sysseek($out, $end, SEEK_SET) or exit 1;
        my $o = 0;
        while ($o < $got) {
          my $n = syswrite($out, $tail, $got - $o, $o);
          exit 1 unless defined $n;
          $o += $n;
        }
        $end += $got;
        $from += $got;
      }
    }
    close $out or exit 1;
  ' "$tmp" "$target" "$before" "${SCRUB_BUSY_SECONDS:-0}" "$force_busy" || write_rc=$?
  cleanup_tmp

  # The file changed while it was read, or a sweep found it still in use. It
  # stays ahead of the stamp, so a later sweep scans it again.
  if [ "$write_rc" -eq 44 ]; then
    note_scrub_deferred "$target"
    return 0
  fi
  [ "$write_rc" -ne 43 ] || return 0
  [ "$write_rc" -eq 0 ] || return 1
  clear_scrub_deferred "$target"
  chmod 600 "$target" || return 1
}

scrub_batch_with_rg() {
  local -a batch=("$@")
  [ "${#batch[@]}" -gt 0 ] || return 0
  local rg_pid=0 rg_rc=0 sub_rc=0 f=""
  # Batch candidate files into one rg invocation to avoid spawning thousands of
  # processes under CPUQuota on hosts with large session directories.
  exec 3< <(
    rg_secret_filter --files-with-matches -0 -- "${batch[@]}"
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
  local -a rg_args=(-l -0 -g '*.jsonl')
  if [ -n "$max_depth" ]; then
    rg_args+=(--max-depth "$max_depth")
  fi
  local rg_rc=0
  rg_secret_filter "${rg_args[@]}" -- "$dir" || rg_rc=$?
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

# Sets NEWER_ARGS to match files written after a stamp and, given a second path,
# files that arrived after it with an older mtime.
set_newer_args() {
  NEWER_ARGS=(-newer "$1")
  [ -z "${2:-}" ] || NEWER_ARGS=("(" -newer "$1" -o -cnewer "$2" ")")
}

scrub_codex_snapshots() {
  local max_age_minutes="${1:-}"
  local ref_stamp="${2:-}"
  local arrived_since="${3:-}"
  local snap_dir="${CODEX_SNAPSHOTS_DIR:-${HOME}/.codex/shell_snapshots}"
  [ -d "$snap_dir" ] || return 0
  local -a find_args=("$snap_dir" -maxdepth 1 -type f -name '*.sh')
  if [ -n "$ref_stamp" ]; then
    set_newer_args "$ref_stamp" "$arrived_since"
    find_args+=("${NEWER_ARGS[@]}")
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
  local arrived_since="${3:-}"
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
      set_newer_args "$ref_stamp" "$arrived_since"
      scrub_find_matches "${find_args[@]}" -type f -name '*.jsonl' "${NEWER_ARGS[@]}" -print0 || rc=1
    elif [ -n "$max_age_minutes" ]; then
      scrub_find_matches "${find_args[@]}" -type f -name '*.jsonl' -mmin "-${max_age_minutes}" -print0 || rc=1
    elif [ "$HAS_RG" -eq 1 ]; then
      scrub_rg_matches "$dir" "$max_depth" || rc=1
    else
      scrub_find_matches "${find_args[@]}" -type f -name '*.jsonl' -print0 || rc=1
    fi
  done
  scrub_codex_snapshots "$max_age_minutes" "$ref_stamp" "$arrived_since" || rc=1
  return "$rc"
}

# Moves a stamp file up to, but not including, the second a finished batch ended
# on, because files the sweep has not reached can share that second.
advance_stamp_file() {
  local stamp_path="$1"
  local -n stamp_at_ref="$2"
  local reached="$(($3 - 1))"
  local limit="$4"
  local tmp
  [ "$reached" -le "$limit" ] || reached="$limit"
  [ "$reached" -gt "$stamp_at_ref" ] || return 0
  tmp="$(mktemp "${stamp_dir}/.${stamp_base}.tmp-XXXXXX")" || return 1
  if perl -e 'utime($ARGV[0], $ARGV[0], $ARGV[1]) or exit 1' "$reached" "$tmp" && chmod 600 "$tmp" && mv -f "$tmp" "$stamp_path"; then
    stamp_at_ref="$reached"
    return 0
  fi
  rm -f "$tmp"
  return 1
}

advance_stamp() {
  advance_stamp_file "$STAMP_FILE" STAMP_AT "$1" "$2"
}

advance_backfill_stamp() {
  [ -n "$BACKFILL_FILE" ] || return 0
  advance_stamp_file "$BACKFILL_FILE" BACKFILL_AT "$1" "$2"
}

# The saved history listing is one header line and then "mtime path" entries, each
# ended by NUL. The header holds the rules, the backfill target, the entry count
# and a digest, so a cut-off, altered or outdated listing is never resumed.
history_listing_usable() {
  perl -MDigest::MD5=md5_hex -e '
    my ($path, $rules, $target) = @ARGV;
    open my $fh, "<:raw", $path or exit 1;
    my $head = <$fh> // "";
    local $/;
    my $body = <$fh> // "";
    my $count = ($body =~ tr/\0//);
    exit($head eq "trace-history 1 $rules $target $count " . md5_hex($body) . "\n" ? 0 : 1);
  ' "$HISTORY_FILE" "$RULES_ID" "$BACKFILL_TARGET"
}

# Recent files first (newest priority, then oldest catch-up with main stamp),
# then a separate historical backfill cursor when redaction rules changed. A
# sweep that hits its time limit resumes later. Listing or file failures leave
# stamps put.
#
# The time budget starts once the files are listed, because a busy disk can take
# longer than the budget to list them. It only stops a clean sweep whose main
# stamp has moved, or that made backfill progress: stopping earlier would repeat
# the same recent files. A sweep with an incomplete listing cannot move a stamp,
# so it stops at the budget and leaves the rest to the next sweep.
#
# History is listed once and the listing saved, so later sweeps list only recent
# files. It gets a quarter of the time budget on top, because recent files alone
# can use all of it on every sweep. A file that changes after the listing was
# saved has a newer mtime and is scanned as a recent file.
sweep_since_stamp() {
  local rc=0 limit entry rest mtime=0 size f left=0 pass_left=0 history_left=0
  local batch_bytes=0 advance_mode="" stamp_blocked=0 listing_failed=0 budget_from=0
  local pass_budget="$((10#${TIME_BUDGET_SECONDS:-0}))" pass_stopped=0
  local history_in="" history_out="" listing_from
  local -a batch=()
  local hold="$((10#$STAMP_OVERLAP_SECONDS))"
  [ "$hold" -ge "$((10#$SWEEP_BUSY_SECONDS))" ] || hold="$((10#$SWEEP_BUSY_SECONDS))"
  limit="$(($(date +%s) - hold))"
  local list_stamp="$EFFECTIVE_STAMP"
  BACKFILL_AT=-1
  BACKFILL_TARGET=-1
  if [ -f "$BACKFILL_FILE" ]; then
    BACKFILL_AT="$(perl -e 'print((stat($ARGV[0]))[9])' "$BACKFILL_FILE")"
    list_stamp="$BACKFILL_FILE"
    if [ -f "$BACKFILL_TARGET_FILE" ]; then
      BACKFILL_TARGET="$(tr -d '[:space:]' <"$BACKFILL_TARGET_FILE" 2>/dev/null || true)"
      [[ $BACKFILL_TARGET =~ ^[0-9]+$ ]] || BACKFILL_TARGET=-1
    fi
  fi
  if [ -f "$STAMP_FILE" ] && [ -f "$BACKFILL_FILE" ] && [ "$BACKFILL_TARGET" -ge 0 ]; then
    if [ -f "$HISTORY_FILE" ] && [ ! -L "$HISTORY_FILE" ] && history_listing_usable; then
      history_in="$HISTORY_FILE"
      list_stamp="$STAMP_FILE"
    else
      if [ -e "$HISTORY_FILE" ] || [ -L "$HISTORY_FILE" ]; then
        printf 'scrub-trace-secrets: the saved history listing is unusable, listing history again\n' >&2
        rm -f "$HISTORY_FILE" || return 1
      fi
      history_out="$HISTORY_FILE"
    fi
  fi
  listing_from="$(date +%s)"
  SWEEP_LIST="$(mktemp "${stamp_dir}/.${stamp_base}.list-XXXXXX")" || return 1
  if ! scrub_all_traces "$MAX_AGE_MINUTES" "$list_stamp" "$history_in"; then
    rc=1
    # Listing failures must not let later successful batches move a stamp, nor
    # an incomplete history listing be saved.
    listing_failed=1
    history_out=""
    printf 'scrub-trace-secrets: listing the files failed, so this sweep cannot move its stamp\n' >&2
  fi
  budget_from="$SECONDS"
  [ -s "$SWEEP_LIST" ] || [ -n "$history_in" ] || {
    if [ -f "$BACKFILL_FILE" ] && [ "$BACKFILL_TARGET" -ge 0 ] && [ "$BACKFILL_AT" -ge "$BACKFILL_TARGET" ]; then
      rm -f "$HISTORY_FILE" "$BACKFILL_FILE" "$BACKFILL_TARGET_FILE" 2>/dev/null || true
    fi
    return "$rc"
  }
  command -v perl >/dev/null 2>&1 || return 1
  if [ -f "$STAMP_FILE" ]; then
    STAMP_AT="$(perl -e 'print((stat($ARGV[0]))[9])' "$STAMP_FILE")"
  fi
  local started_at="$STAMP_AT"
  local backfill_started_at="$BACKFILL_AT"

  sweep_batch() {
    [ "${#batch[@]}" -gt 0 ] || return 0
    local batch_rc=0
    if [ "$HAS_RG" -eq 1 ]; then
      scrub_batch_with_rg "${batch[@]}" || batch_rc=1
    else
      for f in "${batch[@]}"; do
        scrub_file "$f" || batch_rc=1
      done
    fi
    # Priority-pass failures still fail the sweep, but must not freeze catch-up
    # stamp advances: that pass is newest-first and may hit a bad file early.
    if [ "$batch_rc" -eq 0 ] && [ "$stamp_blocked" -eq 0 ]; then
      case "$advance_mode" in
      main) advance_stamp "$mtime" "$limit" || batch_rc=1 ;;
      backfill)
        local backfill_limit="$limit"
        local batch_mtime="$mtime"
        if [ "$BACKFILL_TARGET" -ge 0 ] && [ "$BACKFILL_TARGET" -lt "$backfill_limit" ]; then
          backfill_limit="$BACKFILL_TARGET"
        fi
        if [ "$BACKFILL_TARGET" -ge 0 ] && [ "$batch_mtime" -gt "$BACKFILL_TARGET" ]; then
          batch_mtime=$((BACKFILL_TARGET + 1))
        fi
        advance_backfill_stamp "$batch_mtime" "$backfill_limit" || batch_rc=1
        ;;
      esac
    fi
    if [ "$batch_rc" -ne 0 ]; then
      rc=1
      case "$advance_mode" in
      main | backfill) stamp_blocked=1 ;;
      esac
    fi
    batch=()
    batch_bytes=0
  }

  budget_stop_ok() {
    [ -n "$TIME_BUDGET_SECONDS" ] || return 1
    [ "$((SECONDS - budget_from))" -ge "$pass_budget" ] || return 1
    [ "$listing_failed" -eq 0 ] || return 0
    # Only stop once the pass moved its stamp; stopping earlier would repeat the
    # same files. Priority is count-bounded instead. A history file that cannot
    # be scanned must not hold up the next sweep of recent files.
    if [ "$advance_mode" = backfill ]; then
      [ "$stamp_blocked" -eq 1 ] || [ "$BACKFILL_AT" -gt "$backfill_started_at" ]
    else
      [ "$rc" -eq 0 ] && [ "$STAMP_AT" -gt "$started_at" ]
    fi
  }

  process_stream() {
    advance_mode="$1"
    local max_files="${2:-0}"
    local seen=0
    stamp_blocked="$listing_failed"
    pass_stopped=0
    pass_left=0
    batch=()
    batch_bytes=0
    while IFS= read -r -d '' entry; do
      if [ "$pass_stopped" -eq 1 ]; then
        pass_left=$((pass_left + 1))
        continue
      fi
      if [ "$max_files" -gt 0 ] && [ "$seen" -ge "$max_files" ]; then
        continue
      fi
      mtime="${entry%% *}"
      rest="${entry#* }"
      size="${rest%% *}"
      batch+=("${rest#* }")
      batch_bytes=$((batch_bytes + size))
      seen=$((seen + 1))
      if [ "${#batch[@]}" -ge 100 ] || [ "$batch_bytes" -ge "$SWEEP_BATCH_BYTES" ] || { [ "$max_files" -gt 0 ] && [ "$seen" -ge "$max_files" ]; }; then
        sweep_batch
        if [ "$advance_mode" != none ] && budget_stop_ok; then
          pass_stopped=1
        fi
      fi
    done
    sweep_batch
  }

  # priority: recent newest-first (no stamp advance)
  # catchup: recent oldest-first (main stamp)
  # backfill: historical oldest-first (backfill stamp)
  SWEEP_ORDERED="$(mktemp "${stamp_dir}/.${stamp_base}.list-XXXXXX")" || return 1
  local backfill_on=0
  [ -f "$BACKFILL_FILE" ] && backfill_on=1
  if [ -n "$history_out" ]; then
    HISTORY_TMP="$(mktemp "${stamp_dir}/.${stamp_base}.list-XXXXXX")" || return 1
  fi
  perl -MDigest::MD5=md5_hex -e '
    my ($list, $out, $stamp_at, $backfill_at, $target, $backfill_on,
      $saved, $save, $rules, $from) = @ARGV;
    local $/ = "\0";
    my (@recent, @backfill, %listed);
    my $entry = sub {
      my @s = lstat($_[0]) or return;
      return unless -f _ && $s[7] > 0;
      return [$s[9], $s[7], $_[0]];
    };
    if ($saved ne "") {
      open my $fh, "<:raw", $saved or exit 1;
      { local $/ = "\n"; <$fh>; }
      while (<$fh>) {
        chomp;
        my ($mtime, $path) = split / /, $_, 2;
        next if $mtime <= $backfill_at;
        my $e = $entry->($path) or next;
        # Newer than the main stamp: this or a later recent listing has it.
        next if $e->[0] > $stamp_at;
        # The saved mtime keeps the entry ahead of the cursor until it is scanned.
        $e->[0] = $mtime;
        push @backfill, $e;
        $listed{$path} = 1;
      }
      close $fh or exit 1;
    }
    open my $fh, "<:raw", $list or exit 1;
    while (<$fh>) {
      chomp;
      my $e = $entry->($_) or next;
      if ($e->[0] > $stamp_at) {
        push @recent, $e;
      } elsif ($backfill_on && !$listed{$_} && $e->[0] > $backfill_at && ($target < 0 || $e->[0] <= $target)) {
        push @backfill, $e;
      }
    }
    close $fh or exit 1;
    @backfill = sort { $a->[0] <=> $b->[0] } @backfill;

    if ($save ne "") {
      my $body = join "", map { "$_->[0] $_->[2]\0" } @backfill;
      open my $sh, ">:raw", $save or exit 1;
      print $sh "trace-history 1 $rules $target ", scalar(@backfill), " ", md5_hex($body), "\n", $body or exit 1;
      close $sh or exit 1;
      # Files that arrive from here on count as newer than the listing.
      utime($from - 1, $from - 1, $save) or exit 1;
    }

    open my $oh, ">:raw", $out or exit 1;
    for my $e (sort { $b->[0] <=> $a->[0] } @recent) {
      printf $oh "priority %d %d %s\0", @$e;
    }
    for my $e (sort { $a->[0] <=> $b->[0] } @recent) {
      printf $oh "catchup %d %d %s\0", @$e;
    }
    printf $oh "backfill %d %d %s\0", @$_ for @backfill;
    close $oh or exit 1;
  ' "$SWEEP_LIST" "$SWEEP_ORDERED" "$STAMP_AT" "$BACKFILL_AT" "$BACKFILL_TARGET" "$backfill_on" \
    "$history_in" "$HISTORY_TMP" "$RULES_ID" "$listing_from" || {
      rc=1
      listing_failed=1
    }
  if [ -n "$HISTORY_TMP" ]; then
    if [ "$listing_failed" -eq 0 ]; then
      mv -f "$HISTORY_TMP" "$history_out" || return 1
    else
      rm -f "$HISTORY_TMP"
    fi
    HISTORY_TMP=""
  fi

  for advance_mode in none main backfill; do
    local want_pass priority_limit=0
    case "$advance_mode" in
    none)
      want_pass=priority
      # Cap newest-first work so catch-up keeps the time budget and stamp moving.
      priority_limit="$((10#${PRIORITY_MAX_FILES:-25}))"
      ;;
    main) want_pass=catchup ;;
    backfill) want_pass=backfill ;;
    esac
    SWEEP_PASS="$(mktemp "${stamp_dir}/.${stamp_base}.list-XXXXXX")" || return 1
    perl -0 -e '
      my ($src, $dst, $want) = @ARGV;
      open my $in, "<:raw", $src or exit 1;
      open my $out, ">:raw", $dst or exit 1;
      local $/ = "\0";
      while (<$in>) {
        chomp;
        my ($pass, $rest) = split / /, $_, 2;
        print $out "$rest\0" if $pass eq $want;
      }
      close $in or exit 1;
      close $out or exit 1;
    ' "$SWEEP_ORDERED" "$SWEEP_PASS" "$want_pass" || {
      rc=1
      listing_failed=1
    }
    if [ "$advance_mode" = backfill ]; then
      local share="$(((pass_budget + 3) / 4))"
      pass_budget="$((pass_budget - (SECONDS - budget_from)))"
      [ "$pass_budget" -ge "$share" ] || pass_budget="$share"
      budget_from="$SECONDS"
    fi
    process_stream "$advance_mode" "$priority_limit" <"$SWEEP_PASS"
    case "$advance_mode" in
    main)
      left="$pass_left"
      [ "$left" -eq 0 ] || SWEEP_STOPPED=1
      ;;
    backfill) history_left="$pass_left" ;;
    esac
    rm -f "$SWEEP_PASS" 2>/dev/null || true
    SWEEP_PASS=""
  done
  rm -f "$SWEEP_ORDERED" 2>/dev/null || true
  SWEEP_ORDERED=""

  if [ "$backfill_on" -eq 1 ] && [ "$stamp_blocked" -eq 1 ] && [ "$listing_failed" -eq 0 ]; then
    printf 'scrub-trace-secrets: a history file could not be scrubbed, so history cannot move past it\n' >&2
  fi
  # No historical candidates left and the pass finished: cursor has covered the
  # pre-change stamp window even if the last file was older than the target.
  if [ "$backfill_on" -eq 1 ] && [ "$BACKFILL_TARGET" -ge 0 ] && [ "$history_left" -eq 0 ] && [ "$stamp_blocked" -eq 0 ]; then
    if [ "$BACKFILL_AT" -lt "$BACKFILL_TARGET" ]; then
      advance_backfill_stamp "$((BACKFILL_TARGET + 1))" "$BACKFILL_TARGET" || rc=1
    fi
    if [ "$BACKFILL_AT" -ge "$BACKFILL_TARGET" ]; then
      rm -f "$HISTORY_FILE" "$BACKFILL_FILE" "$BACKFILL_TARGET_FILE" 2>/dev/null || true
    fi
  fi

  if [ "$DEFERRED_COUNT" -gt 0 ] || [ "$FORCED_COUNT" -gt 0 ]; then
    if [ "$FORCED_COUNT" -gt 0 ]; then
      printf 'scrub-trace-secrets: deferred %s busy file(s), forced %s past max wait\n' "$DEFERRED_COUNT" "$FORCED_COUNT"
    else
      printf 'scrub-trace-secrets: deferred %s busy file(s)\n' "$DEFERRED_COUNT"
    fi
  fi

  if [ "$history_left" -gt 0 ]; then
    printf 'scrub-trace-secrets: time budget of %ss reached, %s files left for the next sweep, %s of them history\n' "$TIME_BUDGET_SECONDS" "$((left + history_left))" "$history_left"
  elif [ "$left" -gt 0 ]; then
    printf 'scrub-trace-secrets: time budget of %ss reached, %s files left for the next sweep\n' "$TIME_BUDGET_SECONDS" "$left"
  fi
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

# Sweeps leave files written in the last this-many seconds for a later sweep,
# because a live session may still be appending to them. 0 scrubs them now.
SWEEP_BUSY_SECONDS="${TRACES_SCRUB_BUSY_SECONDS:-0}"
if ! validate_non_negative_int "$SWEEP_BUSY_SECONDS"; then
  printf 'scrub-trace-secrets: invalid TRACES_SCRUB_BUSY_SECONDS: %s\n' "$SWEEP_BUSY_SECONDS" >&2
  exit 1
fi
SCRUB_BUSY_SECONDS=0

# After deferring a busy file this long, scrub it anyway (units set 900).
# 0 never forces; the file can stay raw for the life of a continuously active session.
BUSY_MAX_SECONDS="${TRACES_SCRUB_BUSY_MAX_SECONDS:-0}"
if ! validate_non_negative_int "$BUSY_MAX_SECONDS"; then
  printf 'scrub-trace-secrets: invalid TRACES_SCRUB_BUSY_MAX_SECONDS: %s\n' "$BUSY_MAX_SECONDS" >&2
  exit 1
fi

INITIAL_WINDOW_HOURS="${TRACES_SCRUB_INITIAL_WINDOW_HOURS:-24}"
if ! validate_positive_int "$INITIAL_WINDOW_HOURS"; then
  printf 'scrub-trace-secrets: invalid TRACES_SCRUB_INITIAL_WINDOW_HOURS: %s\n' "$INITIAL_WINDOW_HOURS" >&2
  exit 1
fi

SWEEP_BATCH_BYTES="${TRACES_SCRUB_BATCH_BYTES:-4194304}"
if ! validate_positive_int "$SWEEP_BATCH_BYTES"; then
  printf 'scrub-trace-secrets: invalid TRACES_SCRUB_BATCH_BYTES: %s\n' "$SWEEP_BATCH_BYTES" >&2
  exit 1
fi

TIME_BUDGET_SECONDS="${TRACES_SCRUB_TIME_BUDGET_SECONDS:-}"
if [ -n "$TIME_BUDGET_SECONDS" ] && ! validate_positive_int "$TIME_BUDGET_SECONDS"; then
  printf 'scrub-trace-secrets: invalid TRACES_SCRUB_TIME_BUDGET_SECONDS: %s\n' "$TIME_BUDGET_SECONDS" >&2
  exit 1
fi

STAMP_FILE=""
STAMP_AT=0
BACKFILL_FILE=""
BACKFILL_TARGET_FILE=""
HISTORY_FILE=""
RULES_ID=""
BACKFILL_AT=-1
BACKFILL_TARGET=-1
BUSY_STATE_DIR=""
DEFERRED_COUNT=0
FORCED_COUNT=0
SWEEP_STOPPED=0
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
  BACKFILL_FILE="${stamp_dir}/.${stamp_base}.backfill"
  BACKFILL_TARGET_FILE="${stamp_dir}/.${stamp_base}.backfill-target"
  HISTORY_FILE="${stamp_dir}/.${stamp_base}.history"
  BUSY_STATE_DIR="${stamp_dir}/.${stamp_base}.busy"
  umask 077
  mkdir -p "$stamp_dir"
  # A killed sweep cannot remove its own temporary files.
  find "$stamp_dir" -maxdepth 1 -type f \( -name ".${stamp_base}.tmp-*" -o -name ".${stamp_base}.list-*" \) -mmin +1440 -exec rm -f {} + 2>/dev/null || true
  STAMP_TMP="$(mktemp "${stamp_dir}/.${stamp_base}.tmp-XXXXXX")"
  # A sweep leaves busy files alone, so its stamp must stay behind them too.
  stamp_hold="$((10#$STAMP_OVERLAP_SECONDS))"
  [ "$stamp_hold" -ge "$((10#$SWEEP_BUSY_SECONDS))" ] || stamp_hold="$((10#$SWEEP_BUSY_SECONDS))"
  set_file_mtime_offset "$STAMP_TMP" "$stamp_hold"
  # When redaction rules change, files the main stamp already passed may hold a
  # newly covered secret. Keep the main stamp on recent catch-up and start a
  # separate backfill cursor from epoch 0 up to the stamp's current time so new
  # secrets are never stuck behind a multi-GB historical rescan.
  # The timer units turn this on with TRACES_SCRUB_RESCAN_ON_RULES_CHANGE=1.
  if [ "${TRACES_SCRUB_RESCAN_ON_RULES_CHANGE:-0}" = 1 ] && command -v perl >/dev/null 2>&1; then
    RULES_ID="$(printf '%s\n' "$SCRUB_PROGRAM" | cksum | cut -d ' ' -f 1)"
    rules_file="${stamp_dir}/.${stamp_base}.rules"
    if [ -f "$STAMP_FILE" ] && [ "$(cat "$rules_file" 2>/dev/null || true)" != "$RULES_ID" ]; then
      stamp_epoch="$(perl -e 'print((stat($ARGV[0]))[9])' "$STAMP_FILE")"
      # Two rule changes can share a target, so the old listing goes first.
      rm -f "$HISTORY_FILE"
      : >"$BACKFILL_FILE"
      perl -e 'utime(0, 0, $ARGV[0]) or exit 1' "$BACKFILL_FILE"
      printf '%s\n' "$stamp_epoch" >"$BACKFILL_TARGET_FILE"
      chmod 600 "$BACKFILL_FILE" "$BACKFILL_TARGET_FILE" 2>/dev/null || true
      printf 'scrub-trace-secrets: redaction rules changed, backfilling history after recent files\n'
    fi
    printf '%s\n' "$RULES_ID" >"$rules_file"
  fi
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
    SCRUB_BUSY_SECONDS="$SWEEP_BUSY_SECONDS"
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

if [ -n "$STAMP_FILE" ] && [ "$STAMP_SWEEP_RAN" -eq 1 ] && [ "$SWEEP_STOPPED" -eq 0 ] && [ "$rc" -eq 0 ]; then
  if ! chmod 600 "$STAMP_TMP" || ! mv -f "$STAMP_TMP" "$STAMP_FILE"; then
    rc=1
  else
    STAMP_TMP=""
  fi
fi

exit "$rc"
