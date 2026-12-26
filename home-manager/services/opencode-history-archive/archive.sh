#!/usr/bin/env bash
# Archive all coding-agent harness histories (OpenCode, Pi, Codex, Claude, fx) to
# Cloudflare R2 (default bucket: `traces`) using Doppler `agents/prd`
# credentials (`~/.config/agenix/agents-prd.env`), and safely prune verified
# expired artifacts locally.
#
# Safety invariants:
# - Main OpenCode channel DBs (`opencode.db`, `opencode-v2.db`,
#   `opencode-stable.db`) are snapshotted daily via online `sqlite3 .backup`
#   and NEVER pruned locally.
# - Per-pass OpenCode DBs (`opencode-pass-*.db`) ignore SQLite's ephemeral
#   `.db-shm` mtime, skip live-held DBs, and prune locally ONLY after `s3 cp`,
#   byte-length parity in a bucket listing, and a post-upload holder re-check.
# - JSONL session histories (`pi`, `codex`, `codex-t3`, `claude`, `claude-t3`,
#   `claude-cliproxy`, `fx`) are archived once idle >= 24h (with a local manifest so
#   unchanged files are not re-uploaded) and pruned locally ONLY once older
#   than `HARNESS_PRUNE_MIN_AGE_DAYS` (default 14d), verified in R2 via
#   `head-object`, and confirmed unheld.
# - Always cleans its temporary staging directory on exit or signal.
set -euo pipefail

STAGE_DIR=""
cleanup() {
  if [ -n "$STAGE_DIR" ] && [ -d "$STAGE_DIR" ]; then
    rm -rf "$STAGE_DIR"
  fi
}
trap cleanup EXIT
trap 'exit 143' TERM INT HUP

load_env_file() {
  local env_file="${OPENCODE_ARCHIVE_ENV_FILE:-${HOME}/dotfiles/.env}"
  if [ -f "$env_file" ]; then
    set -a
    # shellcheck source=/dev/null
    . "$env_file"
    set +a
  fi
}

strip_quotes() {
  local value="$1"
  value="${value%\"}"
  value="${value#\"}"
  printf '%s' "$value"
}

load_agents_prd_secrets() {
  # Skip Doppler when explicit R2 credentials are already supplied.
  if [ -n "${TRACES_R2_ACCESS_KEY_ID:-}" ] && [ -n "${TRACES_R2_SECRET_ACCESS_KEY:-}" ]; then
    return 0
  fi

  local agenix_env="${AGENTS_PRD_ENV_FILE:-${HOME}/.config/agenix/agents-prd.env}"
  local doppler_token="${DOPPLER_TOKEN:-}"
  if [ -z "$doppler_token" ] && [ -r "$agenix_env" ]; then
    doppler_token="$(
      sed -n 's/^DOPPLER_TOKEN=//p' "$agenix_env" | head -n 1
    )"
    doppler_token="$(strip_quotes "$doppler_token")"
  fi

  if [ -z "$doppler_token" ] || ! command -v doppler >/dev/null 2>&1 || ! command -v jq >/dev/null 2>&1; then
    return 0
  fi

  local project="${TRACES_DOPPLER_PROJECT:-agents}"
  local config="${TRACES_DOPPLER_CONFIG:-prd}"
  local payload
  payload="$(
    DOPPLER_TOKEN="$doppler_token" doppler secrets download \
      --no-file \
      --format json \
      --project "$project" \
      --config "$config" 2>/dev/null || true
  )"
  if [ -z "$payload" ]; then
    return 0
  fi

  local key val
  for key in TRACES_R2_ACCESS_KEY_ID TRACES_R2_SECRET_ACCESS_KEY TRACES_R2_ENDPOINT TRACES_R2_BUCKET CLOUDFLARE_ACCOUNT_ID R2_ACCOUNT_ID; do
    if [ -n "${!key:-}" ]; then
      continue
    fi
    val="$(printf '%s' "$payload" | jq -r --arg k "$key" '.[$k] // empty' 2>/dev/null || true)"
    if [ -n "$val" ]; then
      printf -v "$key" '%s' "$val"
    fi
  done
}

resolve_endpoint() {
  local ep="${TRACES_R2_ENDPOINT:-}"
  if [ -z "$ep" ] && [ -n "${CLOUDFLARE_ACCOUNT_ID:-}" ]; then
    ep="https://$(strip_quotes "$CLOUDFLARE_ACCOUNT_ID").r2.cloudflarestorage.com"
  fi
  if [ -z "$ep" ] && [ -n "${R2_ACCOUNT_ID:-}" ]; then
    ep="https://$(strip_quotes "$R2_ACCOUNT_ID").r2.cloudflarestorage.com"
  fi
  if [ -z "$ep" ] && [ -n "${OBJECTSTORE_ENDPOINT:-}" ]; then
    ep="$OBJECTSTORE_ENDPOINT"
  fi
  strip_quotes "$ep"
}

file_mtime_epoch() {
  local target="$1"
  if stat -c '%Y' "$target" 2>/dev/null; then
    return 0
  fi
  stat -f '%m' "$target"
}

file_size_bytes() {
  local target="$1"
  if stat -c '%s' "$target" 2>/dev/null; then
    return 0
  fi
  stat -f '%z' "$target"
}

epoch_to_date_path() {
  local epoch="$1"
  if date -u -d "@${epoch}" '+%Y/%m/%d' 2>/dev/null; then
    return 0
  fi
  date -u -r "$epoch" '+%Y/%m/%d'
}

build_open_paths_snapshot() {
  local root_dir="$1"
  local out_file="$2"
  : >"$out_file"
  HELD_SNAPSHOT=""
  [ -d "$root_dir" ] || return 0
  if [ -d /proc ]; then
    # Read /proc/*/fd symlinks directly to avoid expensive lsof directory walks.
    find /proc -maxdepth 3 -path '/proc/[0-9]*/fd/*' -type l -printf '%l\n' 2>/dev/null |
      grep -F "${root_dir}/" >>"$out_file" || true
  elif command -v lsof >/dev/null 2>&1; then
    lsof -Fn -- "$root_dir" 2>/dev/null |
      sed -n 's/^n//p' >>"$out_file" || true
  fi
}

# Runs for every file on disk, so it must not start a process.
HELD_SNAPSHOT=""
HELD_PATHS=""
is_path_held() {
  local target="$1"
  local snapshot="$2"
  [ -s "$snapshot" ] || return 1
  if [ "$HELD_SNAPSHOT" != "$snapshot" ]; then
    IFS= read -r -d '' HELD_PATHS <"$snapshot" || true
    HELD_PATHS=$'\n'"$HELD_PATHS"
    HELD_SNAPSHOT="$snapshot"
  fi
  [[ $HELD_PATHS == *$'\n'"$target"$'\n'* ]]
}

is_db_held() {
  local db="$1"
  local snapshot="$2"
  is_path_held "$db" "$snapshot" ||
    is_path_held "${db}-wal" "$snapshot" ||
    is_path_held "${db}-shm" "$snapshot"
}

s3_head_size() {
  local s3_key="$1"
  aws --endpoint-url "$ENDPOINT" s3api head-object \
    --bucket "$BUCKET" \
    --key "$s3_key" \
    --query 'ContentLength' \
    --output text 2>/dev/null || true
}

s3_upload_and_verify() {
  local local_file="$1"
  local s3_key="$2"
  local expected_bytes remote_bytes
  expected_bytes="$(file_size_bytes "$local_file")"

  if ! aws --endpoint-url "$ENDPOINT" s3 cp --no-progress \
    "$local_file" "s3://${BUCKET}/${s3_key}" >/dev/null; then
    return 1
  fi

  remote_bytes="$(s3_head_size "$s3_key")"
  [ -n "$remote_bytes" ] && [ "$remote_bytes" = "$expected_bytes" ]
}

# `.backup` copies in small steps and starts over whenever another process
# commits in between, so a busy database is rewritten to disk without end. An
# open read transaction pins one snapshot, and the copy runs once. `--async`
# skips the journal and the four fsyncs of each copy: no later run reads the
# staged copy, and on a stalled disk those waits use up the whole run.
backup_sqlite() {
  local src_db="$1"
  local dst_db="$2"
  local timeout_ms="$3"
  sqlite3 "$src_db" ".timeout ${timeout_ms}" \
    "BEGIN; SELECT count(*) FROM sqlite_master;" \
    ".backup --async '${dst_db}'" >/dev/null 2>&1
}

snapshot_and_compress_sqlite() {
  local src_db="$1"
  local dst_zst="$2"
  local stage_db="${STAGE_DIR}/snapshot.db"
  rm -f "$stage_db" "$dst_zst"

  # Online SQLite backup merges any pending WAL frames cleanly into one file
  # without mutating the source database.
  if ! backup_sqlite "$src_db" "$stage_db" 5000; then
    rm -f "$stage_db"
    return 1
  fi

  if [ ! -s "$stage_db" ]; then
    rm -f "$stage_db"
    return 1
  fi

  if ! zstd -q -3 --rm -o "$dst_zst" "$stage_db" 2>/dev/null; then
    rm -f "$stage_db" "$dst_zst"
    return 1
  fi

  [ -s "$dst_zst" ]
}

maintain_main_databases() {
  [ -d "$OPENCODE_DATA_DIR" ] || return 0
  local name db have_stats analyzed started elapsed checkpoint busy wal_pages moved_pages
  for name in opencode.db opencode-v2.db opencode-stable.db; do
    db="${OPENCODE_DATA_DIR}/${name}"
    [ -s "$db" ] || continue
    have_stats="$(sqlite3 "$db" ".timeout 20000" \
      "SELECT count(*) FROM sqlite_master WHERE name = 'sqlite_stat1';" 2>/dev/null || echo 0)"
    analyzed="no"
    # OpenCode opens these DBs with a fixed 5s busy timeout and never runs
    # ANALYZE. Without planner statistics a session drain can scan the whole
    # message log, hold the write lock past that 5s window (crashing a
    # concurrent turn), and the WAL grows until the writer checkpoints it
    # inside the same window.
    if [ "$have_stats" = "0" ]; then
      if sqlite3 "$db" ".timeout 20000" "ANALYZE;" >/dev/null 2>&1; then
        analyzed="yes"
      fi
    fi
    started="$(date -u '+%s')"
    # sqlite3 exits 0 even when the checkpoint is blocked; only the
    # busy|wal_pages|checkpointed_pages row tells. The output flags override
    # the user's sqliterc, which could otherwise reformat that row.
    if checkpoint="$(sqlite3 -list -noheader -separator '|' "$db" ".timeout 20000" \
      "PRAGMA optimize;" "PRAGMA wal_checkpoint(TRUNCATE);" 2>/dev/null)"; then
      elapsed=$(($(date -u '+%s') - started))
      IFS='|' read -r busy wal_pages moved_pages <<<"${checkpoint##*$'\n'}"
      echo "maintenance ${name}: analyzed=${analyzed} busy=${busy} pages_left=$((wal_pages - moved_pages)) seconds=${elapsed}" >&2
    else
      echo "warn: database maintenance skipped for ${name}" >&2
    fi
  done
}

archive_main_databases() {
  [ -d "$OPENCODE_DATA_DIR" ] || return 0
  local today marker
  today="$(date -u '+%Y-%m-%d')"
  marker="${STATE_DIR}/main-last-${today}"
  if [ -f "$marker" ]; then
    return 0
  fi

  local any_present=0 all_ok=1
  local name db dst_zst s3_key
  for name in opencode.db opencode-v2.db opencode-stable.db; do
    db="${OPENCODE_DATA_DIR}/${name}"
    [ -s "$db" ] || continue
    any_present=1
    dst_zst="${STAGE_DIR}/${name}.zst"
    s3_key="${OPENCODE_PREFIX}/${HOST_NAME}/main/${today}/${name}.zst"
    if snapshot_and_compress_sqlite "$db" "$dst_zst" && s3_upload_and_verify "$dst_zst" "$s3_key"; then
      echo "archived main db ${name} -> s3://${BUCKET}/${s3_key}" >&2
    else
      echo "warn: failed to archive main db ${name}; will retry next run" >&2
      all_ok=0
    fi
    rm -f "$dst_zst"
  done

  if [ "$any_present" -eq 1 ] && [ "$all_ok" -eq 1 ]; then
    mkdir -p "$STATE_DIR"
    find "$STATE_DIR" -maxdepth 1 -name 'main-last-*' -delete 2>/dev/null || true
    : >"$marker"
  fi
}

# Uploads the staged batch with one aws process, verifies it with one listing per
# day directory, and prunes what the bucket holds at the right size. Starting aws
# costs seconds of CPU, so doing it for every file cannot keep up with a busy
# host. Works on pass_batch and the counters of archive_pass_databases.
flush_pass_batch() {
  [ "${#pass_batch[@]}" -gt 0 ] || return 0
  local listing="${STAGE_DIR}/pass-listing.tsv"
  local pass_prefix="${OPENCODE_PREFIX}/${HOST_NAME}/pass"
  local db rel day size
  local -a verified=()

  # A partial failure still leaves the files that did arrive to be verified.
  aws --endpoint-url "$ENDPOINT" s3 cp --recursive --no-progress \
    "$pass_stage" "s3://${BUCKET}/${pass_prefix}" >/dev/null || true

  : >"$listing"
  while IFS= read -r day; do
    aws --endpoint-url "$ENDPOINT" s3api list-objects-v2 \
      --bucket "$BUCKET" \
      --prefix "${pass_prefix}/${day}/" \
      --query 'Contents[].[Size, Key]' \
      --output text >>"$listing" 2>/dev/null || true
  done < <(for rel in "${pass_batch_rel[@]}"; do dirname "$rel"; done | sort -u)

  local i
  for i in "${!pass_batch[@]}"; do
    db="${pass_batch[$i]}"
    rel="${pass_batch_rel[$i]}"
    size="$(file_size_bytes "${pass_stage}/${rel}")"
    if grep -Fxq "${size}"$'\t'"${pass_prefix}/${rel}" "$listing"; then
      archived=$((archived + 1))
      verified+=("$db")
    else
      echo "warn: upload/verify failed for $(basename "$db"); keeping local copy" >&2
      failed=$((failed + 1))
    fi
  done

  if [ "$OPENCODE_PRUNE_LOCAL" = "1" ] && [ "${#verified[@]}" -gt 0 ]; then
    build_open_paths_snapshot "$OPENCODE_DATA_DIR" "$open_after"
    for db in "${verified[@]}"; do
      if is_db_held "$db" "$open_after"; then
        skipped_held=$((skipped_held + 1))
      else
        rm -f "${db}-wal" "${db}-shm" "$db"
        pruned=$((pruned + 1))
      fi
    done
  fi

  rm -rf "$pass_stage"
  pass_batch=()
  pass_batch_rel=()
}

archive_pass_databases() {
  [ -d "$OPENCODE_DATA_DIR" ] || return 0
  local now_epoch cutoff_epoch
  now_epoch="$(date -u '+%s')"
  cutoff_epoch=$((now_epoch - PASS_MIN_AGE_HOURS * 3600))

  local open_before="${STAGE_DIR}/opencode-open-before.txt"
  local open_after="${STAGE_DIR}/opencode-open-after.txt"
  build_open_paths_snapshot "$OPENCODE_DATA_DIR" "$open_before"

  local archived=0 pruned=0 skipped_recent=0 skipped_held=0 failed=0
  local pass_stage="${STAGE_DIR}/pass"
  local -a pass_batch=() pass_batch_rel=()
  local db base mtime wal_mtime effective_mtime rel dst_zst

  # One find reads every mtime; a stat process per file costs minutes of CPU.
  while IFS=$'\t' read -r -d '' mtime db; do
    if [ "$((archived + ${#pass_batch[@]}))" -ge "$OPENCODE_MAX_FILES" ]; then
      break
    fi
    # The first file always runs, so a run that starts late still makes progress.
    if [ "$SECONDS" -ge "$OPENCODE_PASS_MAX_SECONDS" ] && [ "$((archived + failed + ${#pass_batch[@]}))" -gt 0 ]; then
      echo "opencode-history-archive: time budget reached; continuing next run" >&2
      break
    fi

    if [ ! -f "$db" ]; then
      continue
    fi

    if is_db_held "$db" "$open_before"; then
      skipped_held=$((skipped_held + 1))
      continue
    fi

    # Check age against `.db` and non-empty `.db-wal` only — never `.db-shm`
    # or 0-byte `.db-wal` stubs, which SQLite creates/touches on read-only scans.
    effective_mtime="${mtime%%.*}"
    if [ -s "${db}-wal" ]; then
      wal_mtime="$(file_mtime_epoch "${db}-wal" 2>/dev/null || echo "$now_epoch")"
      if [ "$wal_mtime" -gt "$effective_mtime" ]; then
        effective_mtime="$wal_mtime"
      fi
    fi

    if [ "$effective_mtime" -gt "$cutoff_epoch" ]; then
      skipped_recent=$((skipped_recent + 1))
      continue
    fi

    base="$(basename "$db")"
    rel="$(epoch_to_date_path "$effective_mtime")/${base}.zst"
    dst_zst="${pass_stage}/${rel}"
    mkdir -p "$(dirname "$dst_zst")"

    if ! snapshot_and_compress_sqlite "$db" "$dst_zst"; then
      failed=$((failed + 1))
      rm -f "$dst_zst"
      continue
    fi

    pass_batch+=("$db")
    pass_batch_rel+=("$rel")
    # Each finished batch is pruned at once, so a run that hits the service
    # timeout keeps its progress.
    if [ "${#pass_batch[@]}" -ge "$OPENCODE_PASS_BATCH" ]; then
      flush_pass_batch
    fi
  done < <(find "$OPENCODE_DATA_DIR" -maxdepth 1 -type f -name 'opencode-pass-*.db' -printf '%T@\t%p\0' 2>/dev/null | sort -z -n)
  flush_pass_batch

  echo "opencode-history-archive: host=${HOST_NAME} bucket=${BUCKET} archived=${archived} pruned=${pruned} skipped_recent=${skipped_recent} skipped_held=${skipped_held} failed=${failed}" >&2
}

MANIFEST_LOADED=0
if [ "${BASH_VERSINFO[0]:-0}" -ge 4 ]; then
  declare -A MANIFEST_MAP=()
fi

load_manifest() {
  local manifest="$1"
  [ "$MANIFEST_LOADED" -eq 1 ] && return 0
  MANIFEST_LOADED=1
  if [ "${BASH_VERSINFO[0]:-0}" -ge 4 ] && [ -f "$manifest" ]; then
    local line
    while IFS= read -r line; do
      [ -n "$line" ] && MANIFEST_MAP["$line"]=1
    done <"$manifest"
  fi
}

manifest_has_entry() {
  local manifest="$1"
  local record="$2"
  if [ "${BASH_VERSINFO[0]:-0}" -ge 4 ]; then
    load_manifest "$manifest"
    [ -n "${MANIFEST_MAP["$record"]+x}" ]
    return $?
  fi
  [ -f "$manifest" ] && grep -Fxq "$record" "$manifest"
}

record_manifest_entry() {
  local manifest="$1"
  local record="$2"
  mkdir -p "$(dirname "$manifest")"
  printf '%s\n' "$record" >>"$manifest"
  if [ "${BASH_VERSINFO[0]:-0}" -ge 4 ]; then
    MANIFEST_MAP["$record"]=1
  fi
}

remove_empty_parents() {
  local dir="$1"
  local stop_root="$2"
  while [ "$dir" != "$stop_root" ] && [ "$dir" != "/" ] && [ "$dir" != "." ]; do
    rmdir "$dir" 2>/dev/null || break
    dir="$(dirname "$dir")"
  done
}

harness_find_maxdepth() {
  case "$1" in
  pi) printf '2' ;;
  fx) printf '3' ;;
  codex | codex-* | claude | claude-*) printf '4' ;;
  esac
}

is_prunable_harness_file() {
  local harness="$1"
  local file="$2"
  if [ "$harness" = "fx" ] && [ "$(basename "$file")" = "index.jsonl" ]; then
    return 1
  fi
  return 0
}

# Uploads one harness's staged sessions with one aws process, checks them and the
# sessions already uploaded against one listing, and prunes the expired ones.
# Works on the variables of archive_jsonl_harnesses.
flush_harness_batch() {
  [ "${#batch_file[@]}" -gt 0 ] || return 0
  local prefix="${HARNESS_PREFIX}/${HOST_NAME}/${harness}"
  local listing="${STAGE_DIR}/harness-listing.tsv"
  local remote_sizes="${STAGE_DIR}/harness-remote-sizes.txt"
  local -a prune_queue=()
  local i file rel remote_size staged

  if [ -d "$harness_stage" ]; then
    # A partial failure still leaves the files that did arrive to be verified.
    aws --endpoint-url "$ENDPOINT" s3 cp --recursive --no-progress \
      "$harness_stage" "s3://${BUCKET}/${prefix}" >/dev/null || true
  fi
  aws --endpoint-url "$ENDPOINT" s3api list-objects-v2 \
    --bucket "$BUCKET" \
    --prefix "${prefix}/" \
    --query 'Contents[].[Size, Key]' \
    --output text >"$listing" 2>/dev/null || true

  # One size per batch entry, blank when the bucket does not hold it.
  printf '%s\n' "${batch_rel[@]}" |
    awk -F'\t' -v prefix="${prefix}/" '
      FILENAME != "-" { size[$2] = $1; next }
      { print size[prefix $0 ".zst"] }' "$listing" - >"$remote_sizes"

  i=0
  while IFS= read -r remote_size; do
    file="${batch_file[$i]}"
    rel="${batch_rel[$i]}"
    if [ -n "${batch_record[$i]}" ]; then
      staged="${harness_stage}/${rel}.zst"
      if [ "$remote_size" = "$(file_size_bytes "$staged")" ]; then
        record_manifest_entry "$manifest" "${batch_record[$i]}"
        archived=$((archived + 1))
      else
        echo "warn: upload/verify failed for ${harness}/${rel}; keeping local copy" >&2
        failed=$((failed + 1))
        remote_size=""
      fi
    fi
    if [ "$HARNESS_PRUNE_LOCAL" = "1" ] && [ "${remote_size:-0}" -gt 0 ] &&
      [ "${batch_mtime[$i]}" -le "$harness_prune_cutoff" ] && is_prunable_harness_file "$harness" "$file"; then
      prune_queue+=("$file")
    fi
    i=$((i + 1))
  done <"$remote_sizes"
  rm -rf "$harness_stage"
  batch_file=()
  batch_rel=()
  batch_record=()
  batch_mtime=()

  [ "${#prune_queue[@]}" -gt 0 ] || return 0
  build_open_paths_snapshot "$root_dir" "$open_after"
  for file in "${prune_queue[@]}"; do
    local session_dir=""
    session_dir="$(dirname "$file")"
    if is_path_held "$file" "$open_after"; then
      skipped_held=$((skipped_held + 1))
    elif [ "$harness" = "fx" ] && [ "$(basename "$file")" = "log.jsonl" ] &&
      [ "$(basename "$(dirname "$session_dir")")" = "v2" ]; then
      if is_path_held "${session_dir}/lock" "$open_after"; then
        skipped_held=$((skipped_held + 1))
      else
        rm -f "$file" "${session_dir}/lock"
        rm -rf "${session_dir}/blobs"
        remove_empty_parents "$session_dir" "$root_dir"
        pruned=$((pruned + 1))
      fi
    else
      rm -f "$file"
      remove_empty_parents "$session_dir" "$root_dir"
      pruned=$((pruned + 1))
    fi
  done
}

archive_jsonl_harnesses() {
  local now_epoch archive_cutoff prune_cutoff fx_prune_cutoff harness_prune_cutoff
  now_epoch="$(date -u '+%s')"
  archive_cutoff=$((now_epoch - HARNESS_SESSION_MIN_AGE_HOURS * 3600))
  prune_cutoff=$((now_epoch - HARNESS_PRUNE_MIN_AGE_DAYS * 86400))
  fx_prune_cutoff=$((now_epoch - FX_PRUNE_MIN_AGE_DAYS * 86400))

  local manifest="${STATE_DIR}/jsonl-uploaded.tsv"
  local archived=0 pruned=0 skipped_cached=0 skipped_recent=0 skipped_held=0 failed=0

  local spec harness root_dir
  local -a specs=()
  IFS=';' read -r -a specs <<<"$HARNESS_HISTORY_SPECS"

  for spec in "${specs[@]}"; do
    [ -n "$spec" ] || continue
    harness="${spec%%:*}"
    root_dir="${spec#*:}"
    root_dir="${root_dir%/}"
    [ -n "$harness" ] && [ -d "$root_dir" ] || continue
    harness_prune_cutoff="$prune_cutoff"
    if [ "$harness" = "fx" ]; then
      harness_prune_cutoff="$fx_prune_cutoff"
    fi

    local open_before="${STAGE_DIR}/harness-${harness}-open-before.txt"
    local open_after="${STAGE_DIR}/harness-${harness}-open-after.txt"
    build_open_paths_snapshot "$root_dir" "$open_before"

    local max_depth=""
    max_depth="$(harness_find_maxdepth "$harness")"
    local -a find_args=("$root_dir")
    if [ -n "$max_depth" ]; then
      find_args+=(-maxdepth "$max_depth")
    fi
    # One find reads every mtime and size; a stat process per file costs minutes
    # of CPU.
    find_args+=(-type f -name '*.jsonl' -printf '%T@\t%s\t%p\0')

    local harness_stage="${STAGE_DIR}/harness"
    # Parallel arrays; an empty record marks a file uploaded by an earlier run.
    local -a batch_file=() batch_rel=() batch_record=() batch_mtime=()
    local harness_work=0
    local file rel mtime size record dst_zst
    while IFS=$'\t' read -r -d '' mtime size file; do
      if [ "$harness_work" -ge "$HARNESS_MAX_FILES" ]; then
        break
      fi
      # Each harness stages at least one file, so a slow one cannot starve the
      # harnesses after it.
      if [ "$SECONDS" -ge "$HARNESS_MAX_SECONDS" ] && [ "$harness_work" -gt 0 ]; then
        echo "harness-history-archive: time budget reached for ${harness}; continuing next run" >&2
        break
      fi

      if [ ! -f "$file" ]; then
        continue
      fi

      if is_path_held "$file" "$open_before"; then
        skipped_held=$((skipped_held + 1))
        continue
      fi

      mtime="${mtime%%.*}"
      if [ "$mtime" -gt "$archive_cutoff" ]; then
        skipped_recent=$((skipped_recent + 1))
        continue
      fi

      rel="${file#"${root_dir}/"}"
      # The batch is matched to the bucket line by line.
      case "$rel" in *$'\n'*) continue ;; esac
      record="${harness}/${rel}"$'\t'"${mtime}"$'\t'"${size}"

      if manifest_has_entry "$manifest" "$record"; then
        skipped_cached=$((skipped_cached + 1))
        if [ "$HARNESS_PRUNE_LOCAL" = "1" ] && [ "$mtime" -le "$harness_prune_cutoff" ]; then
          harness_work=$((harness_work + 1))
          batch_file+=("$file")
          batch_rel+=("$rel")
          batch_record+=("")
          batch_mtime+=("$mtime")
          if [ "${#batch_file[@]}" -ge "$HARNESS_BATCH_SIZE" ]; then
            flush_harness_batch
          fi
        fi
        continue
      fi

      dst_zst="${harness_stage}/${rel}.zst"
      mkdir -p "$(dirname "$dst_zst")"
      if ! zstd -q -3 -o "$dst_zst" "$file" 2>/dev/null; then
        failed=$((failed + 1))
        rm -f "$dst_zst"
        continue
      fi
      harness_work=$((harness_work + 1))
      batch_file+=("$file")
      batch_rel+=("$rel")
      batch_record+=("$record")
      batch_mtime+=("$mtime")
      if [ "${#batch_file[@]}" -ge "$HARNESS_BATCH_SIZE" ]; then
        flush_harness_batch
      fi
    done < <(find "${find_args[@]}" 2>/dev/null)

    flush_harness_batch
  done

  echo "harness-history-archive: host=${HOST_NAME} bucket=${BUCKET} archived=${archived} pruned=${pruned} cached=${skipped_cached} skipped_recent=${skipped_recent} skipped_held=${skipped_held} failed=${failed}" >&2
}

# Copies only the threads listed in ids_file into a new database with the
# schema of the source, so a run never rewrites the unexpired history. Tables
# without a thread_id are copied whole. Indexes and triggers come last, so no
# trigger fires during the copy.
export_threads() {
  local src_db="$1"
  local ids_file="$2"
  local dst_db="$3"
  local copy_sql="${dst_db}.sql"
  rm -f "$dst_db"
  sqlite3 -bail "$src_db" ".timeout 20000" \
    "SELECT 'PRAGMA main.auto_vacuum = ' || auto_vacuum || ';' FROM pragma_auto_vacuum;" \
    "SELECT 'PRAGMA main.user_version = ' || user_version || ';' FROM pragma_user_version;" \
    "SELECT 'BEGIN;';" \
    "SELECT sql || ';' FROM sqlite_master WHERE type = 'table' AND name NOT GLOB 'sqlite_*';" \
    "SELECT 'INSERT INTO main.\"' || name || '\" SELECT * FROM src.\"' || name || '\"' ||
       CASE WHEN EXISTS (SELECT 1 FROM pragma_table_info(m.name) WHERE name = 'thread_id')
         THEN ' WHERE thread_id IN (SELECT thread_id FROM temp.expired)' ELSE '' END || ';'
       FROM sqlite_master AS m WHERE type = 'table' AND name NOT GLOB 'sqlite_*';" \
    "SELECT sql || ';' FROM sqlite_master WHERE type <> 'table' AND sql IS NOT NULL;" \
    "SELECT 'COMMIT;';" >"$copy_sql" || return 1
  sqlite3 -bail "$dst_db" >/dev/null <<SQL
.timeout 20000
ATTACH '$src_db' AS src;
CREATE TEMP TABLE expired(thread_id TEXT PRIMARY KEY);
.mode list
.import '$ids_file' expired
.read '$copy_sql'
SQL
}

# Lists "thread_id<TAB>last ordinal" for every thread whose newest item is
# expired and that is not in the uploaded list with the same ordinal. Reads a few
# index entries per thread: grouping the whole table by thread takes longer than
# the service timeout on a slow disk. Codex thread ids sort by creation time, so
# the oldest threads come first.
list_pending_threads() {
  local db="$1" uploaded="$2" cutoff_ms="$3"
  sqlite3 -bail -separator $'\t' "$db" ".timeout 20000" "
    WITH RECURSIVE t(id) AS (
      SELECT min(thread_id) FROM thread_items
      UNION ALL
      SELECT (SELECT min(thread_id) FROM thread_items WHERE thread_id > t.id) FROM t WHERE t.id IS NOT NULL
    )
    SELECT id, (SELECT max(rollout_ordinal) FROM thread_items WHERE thread_id = t.id)
    FROM t
    WHERE id IS NOT NULL AND ${cutoff_ms} >
      (SELECT created_at_ms FROM thread_items WHERE thread_id = t.id ORDER BY rollout_ordinal DESC LIMIT 1);" |
    awk -v uploaded="$uploaded" '
      BEGIN { while ((getline line < uploaded) > 0) seen[line] = 1 }
      !($0 in seen)'
}

# Prints "position<TAB>thread_id<TAB>bytes" for the pending threads after
# position `offset`, up to the thread that reaches batch_bytes. Bytes are empty
# for a thread that has an unexpired item.
select_thread_batch() {
  local db="$1" pending="$2" offset="$3" cutoff_ms="$4" batch_bytes="$5"
  sqlite3 -bail "$db" <<SQL
.timeout 20000
CREATE TEMP TABLE pending(thread_id TEXT, last_ordinal INTEGER);
.mode tabs
.import '$pending' pending
WITH RECURSIVE walk(n, id, bytes, before) AS (
  SELECT $offset, NULL, 0, 0
  UNION ALL
  SELECT n + 1, p.thread_id,
    (SELECT CASE WHEN max(created_at_ms) < $cutoff_ms THEN sum(octet_length(item_json) + 512) END
     FROM thread_items WHERE thread_id = p.thread_id),
    before + coalesce(bytes, 0)
  FROM walk JOIN temp.pending AS p ON p.rowid = n + 1
  WHERE before + coalesce(bytes, 0) < $batch_bytes
)
SELECT n, id, bytes FROM walk WHERE id IS NOT NULL;
SQL
}

archive_and_prune_codex_thread_history() {
  local now_epoch cutoff_ms today open_snap db label spec marker
  local pending uploaded batch ids offset total batch_no bytes free_bytes complete
  now_epoch="$(date -u '+%s')"
  cutoff_ms=$(((now_epoch - CODEX_THREAD_HISTORY_RETENTION_DAYS * 86400) * 1000))
  today="$(date -u '+%Y-%m-%d')"
  IFS=';' read -r -a specs <<<"$CODEX_THREAD_HISTORY_SPECS"
  for spec in "${specs[@]}"; do
    label="${spec%%:*}"
    db="${spec#*:}"
    [ -s "$db" ] && [ ! -L "$db" ] || continue
    sqlite3 "$db" "SELECT 1 FROM sqlite_master WHERE type='table' AND name='thread_items';" 2>/dev/null | grep -qx 1 || continue
    open_snap="${STAGE_DIR}/${label}-thread-open.txt"
    build_open_paths_snapshot "$(dirname "$db")" "$open_snap"
    marker="${STATE_DIR}/threads-last-${label}-${today}"
    uploaded="${STATE_DIR}/threads-uploaded-${label}.tsv"
    pending="${STAGE_DIR}/${label}-pending.tsv"
    batch="${STAGE_DIR}/${label}-batch.tsv"
    ids="${STAGE_DIR}/${label}-expired-ids.txt"
    local export_db="${STAGE_DIR}/${label}-thread-history-export.sqlite"
    local export_zst="${export_db}.zst"
    local has_realtime=0
    if sqlite3 "$db" "SELECT 1 FROM sqlite_master WHERE type='table' AND name='thread_realtime_items';" 2>/dev/null | grep -qx 1; then has_realtime=1; fi
    : >"$pending"
    complete=1
    if [ -f "$marker" ]; then
      complete=0
    elif ! list_pending_threads "$db" "$uploaded" "$cutoff_ms" >"$pending"; then
      echo "warn: failed to list expired ${label} threads; will retry next run" >&2
      complete=0
      : >"$pending"
    fi
    total="$(wc -l <"$pending" | tr -d ' ')"
    offset=0
    batch_no=0
    while [ "$offset" -lt "$total" ]; do
      # The first batch always runs, so a run whose earlier stages were slow still
      # makes progress.
      if [ "$batch_no" -gt 0 ] && [ "$SECONDS" -ge "$CODEX_THREAD_HISTORY_MAX_SECONDS" ]; then
        complete=0
        break
      fi
      if ! select_thread_batch "$db" "$pending" "$offset" "$cutoff_ms" "$((CODEX_THREAD_HISTORY_BATCH_MB * 1048576))" >"$batch" || [ ! -s "$batch" ]; then
        echo "warn: failed to select ${label} threads; will retry next run" >&2
        complete=0
        break
      fi
      offset="$(awk -F'\t' 'END { print $1 }' "$batch")"
      awk -F'\t' '$3 != "" { print $2 }' "$batch" >"$ids"
      [ -s "$ids" ] || continue
      bytes="$(awk -F'\t' '{ sum += $3 } END { printf "%.0f", sum }' "$batch")"
      free_bytes="$(df -PB1 "$STAGE_DIR" | awk 'NR==2 {print $4}')"
      # The export and its compressed copy exist at the same time.
      if [ "$free_bytes" -lt $((2 * bytes + CODEX_THREAD_HISTORY_MIN_FREE_MB * 1048576)) ]; then
        echo "warn: too little free disk to export ${label} threads; will retry next run" >&2
        complete=0
        break
      fi
      batch_no=$((batch_no + 1))
      local key
      key="$(printf '%s/%s/%s/thread-history/%s/%s-%04d.sqlite.zst' "$HARNESS_PREFIX" "$HOST_NAME" "$label" "$today" "$now_epoch" "$batch_no")"
      if export_threads "$db" "$ids" "$export_db" && zstd -q -3 --rm "$export_db" &&
        s3_upload_and_verify "$export_zst" "$key"; then
        mkdir -p "$STATE_DIR"
        awk -F'\t' -v ids="$ids" '
          BEGIN { while ((getline line < ids) > 0) want[line] = 1 }
          $1 in want' "$pending" >>"$uploaded"
        if [ "$CODEX_THREAD_HISTORY_PRUNE_LOCAL" = "1" ] && ! is_db_held "$db" "${open_snap}.after"; then
          build_open_paths_snapshot "$(dirname "$db")" "${open_snap}.after"
          local realtime_delete=""
          if [ "$has_realtime" -eq 1 ]; then realtime_delete="DELETE FROM thread_realtime_items WHERE thread_id IN (SELECT thread_id FROM expired) AND thread_id NOT IN (SELECT thread_id FROM thread_items);"; fi
          sqlite3 "$db" ".timeout 20000" <<SQL
BEGIN IMMEDIATE;
CREATE TEMP TABLE expired(thread_id TEXT PRIMARY KEY);
.mode list
.import '$ids' expired
DELETE FROM thread_items WHERE thread_id IN (SELECT thread_id FROM expired)
  AND thread_id IN (SELECT thread_id FROM thread_items GROUP BY thread_id HAVING MAX(created_at_ms) < ${cutoff_ms});
DELETE FROM thread_turns WHERE thread_id IN (SELECT thread_id FROM expired)
  AND thread_id NOT IN (SELECT thread_id FROM thread_items);
$realtime_delete
COMMIT;
PRAGMA wal_checkpoint(TRUNCATE);
SQL
        fi
      else
        echo "warn: failed to archive ${label} thread history; keeping local rows" >&2
        complete=0
        break
      fi
      rm -f "$export_zst"
    done
    rm -f "$export_db" "$export_zst"
    if [ "$total" -gt 0 ]; then
      echo "codex-thread-archive: label=${label} pending=${total} checked=${offset} batches=${batch_no} complete=${complete}" >&2
    fi
    if [ "$complete" -eq 1 ]; then
      mkdir -p "$STATE_DIR"
      find "$STATE_DIR" -maxdepth 1 -name "threads-last-${label}-[0-9]*" -delete 2>/dev/null || true
      : >"$marker"
    fi
    local free page db_bytes avail
    free="$(sqlite3 "$db" 'PRAGMA freelist_count;' 2>/dev/null || echo 0)"
    page="$(sqlite3 "$db" 'PRAGMA page_size;' 2>/dev/null || echo 0)"
    db_bytes="$(file_size_bytes "$db")"
    avail="$(df -PB1 "$(dirname "$db")" | awk 'NR==2 {print $4}')"
    if [ $((free * page)) -ge $((CODEX_THREAD_HISTORY_VACUUM_MIN_FREELIST_MB * 1048576)) ] && [ "$avail" -ge $((2 * db_bytes)) ] && ! is_db_held "$db" "$open_snap"; then
      SQLITE_TMPDIR="$(dirname "$db")" sqlite3 "$db" ".timeout 20000" 'PRAGMA temp_store = FILE; VACUUM; PRAGMA wal_checkpoint(TRUNCATE);' >/dev/null 2>&1 || true
    fi
  done
}

main() {
  load_env_file
  load_agents_prd_secrets

  ACCESS_KEY="$(strip_quotes "${TRACES_R2_ACCESS_KEY_ID:-}")"
  SECRET_KEY="$(strip_quotes "${TRACES_R2_SECRET_ACCESS_KEY:-}")"
  ENDPOINT="$(resolve_endpoint)"
  BUCKET="$(strip_quotes "${TRACES_R2_BUCKET:-traces}")"
  OPENCODE_PREFIX="$(strip_quotes "${OPENCODE_ARCHIVE_PREFIX:-opencode-history}")"
  OPENCODE_PREFIX="${OPENCODE_PREFIX#/}"
  OPENCODE_PREFIX="${OPENCODE_PREFIX%/}"
  HARNESS_PREFIX="$(strip_quotes "${HARNESS_ARCHIVE_PREFIX:-harness-history}")"
  HARNESS_PREFIX="${HARNESS_PREFIX#/}"
  HARNESS_PREFIX="${HARNESS_PREFIX%/}"

  OPENCODE_DATA_DIR="${OPENCODE_DATA_DIR:-${XDG_DATA_HOME:-${HOME}/.local/share}/opencode}"
  OPENCODE_DATA_DIR="${OPENCODE_DATA_DIR%/}"
  STATE_DIR="${OPENCODE_ARCHIVE_STATE_DIR:-${XDG_STATE_HOME:-${HOME}/.local/state}/opencode-history-archive}"

  PASS_MIN_AGE_HOURS="${OPENCODE_PASS_MIN_AGE_HOURS:-24}"
  OPENCODE_MAX_FILES="${OPENCODE_ARCHIVE_MAX_FILES:-2000}"
  OPENCODE_PRUNE_LOCAL="${OPENCODE_ARCHIVE_PRUNE_LOCAL:-1}"
  OPENCODE_PASS_BATCH="${OPENCODE_ARCHIVE_PASS_BATCH:-100}"
  OPENCODE_PASS_MAX_SECONDS="${OPENCODE_ARCHIVE_PASS_MAX_SECONDS:-600}"

  HARNESS_SESSION_MIN_AGE_HOURS="${HARNESS_SESSION_MIN_AGE_HOURS:-24}"
  HARNESS_PRUNE_MIN_AGE_DAYS="${HARNESS_PRUNE_MIN_AGE_DAYS:-14}"
  FX_PRUNE_MIN_AGE_DAYS="${FX_ARCHIVE_PRUNE_MIN_AGE_DAYS:-3}"
  HARNESS_MAX_FILES="${HARNESS_ARCHIVE_MAX_FILES:-2000}"
  HARNESS_BATCH_SIZE="${HARNESS_ARCHIVE_BATCH:-250}"
  HARNESS_MAX_SECONDS="${HARNESS_ARCHIVE_MAX_SECONDS:-1000}"
  HARNESS_PRUNE_LOCAL="${HARNESS_ARCHIVE_PRUNE_LOCAL:-1}"
  HARNESS_HISTORY_SPECS="${HARNESS_HISTORY_SPECS:-pi:${HOME}/.pi/agent/sessions;codex:${HOME}/.codex/sessions;codex-t3:${HOME}/.codex-t3/sessions;claude:${HOME}/.claude/projects;claude-t3:${HOME}/.claude-t3/projects;claude-cliproxy:${HOME}/.claude-cliproxy/projects;fx:${FX_HOME:-${HOME}/.fx}/sessions}"
  CODEX_THREAD_HISTORY_RETENTION_DAYS="${CODEX_THREAD_HISTORY_RETENTION_DAYS:-14}"
  CODEX_THREAD_HISTORY_PRUNE_LOCAL="${CODEX_THREAD_HISTORY_PRUNE_LOCAL:-1}"
  CODEX_THREAD_HISTORY_BATCH_MB="${CODEX_THREAD_HISTORY_BATCH_MB:-256}"
  CODEX_THREAD_HISTORY_MIN_FREE_MB="${CODEX_THREAD_HISTORY_MIN_FREE_MB:-10240}"
  CODEX_THREAD_HISTORY_MAX_SECONDS="${CODEX_THREAD_HISTORY_MAX_SECONDS:-1200}"
  CODEX_THREAD_HISTORY_VACUUM_MIN_FREELIST_MB="${CODEX_THREAD_HISTORY_VACUUM_MIN_FREELIST_MB:-256}"
  CODEX_THREAD_HISTORY_SPECS="${CODEX_THREAD_HISTORY_SPECS:-codex:${HOME}/.codex/thread_history_1.sqlite;codex-t3:${HOME}/.codex-t3/thread_history_1.sqlite;codex-t3-cliproxy:${HOME}/.codex-t3/cliproxy/thread_history_1.sqlite}"

  if [ -n "${OPENCODE_ARCHIVE_HOST:-}" ]; then
    HOST_NAME="$OPENCODE_ARCHIVE_HOST"
  else
    raw_host="$(hostname -s 2>/dev/null || hostname 2>/dev/null || uname -n)"
    HOST_NAME="${raw_host%%.*}"
  fi

  maintain_main_databases

  if [ -z "$ACCESS_KEY" ] || [ -z "$SECRET_KEY" ] || [ -z "$ENDPOINT" ]; then
    # A host with an agents/prd identity is expected to archive, so empty
    # credentials there fail the unit instead of skipping unnoticed.
    if [ -r "${AGENTS_PRD_ENV_FILE:-${HOME}/.config/agenix/agents-prd.env}" ]; then
      echo "opencode-history-archive: agents/prd has no TRACES_R2_ACCESS_KEY_ID/TRACES_R2_SECRET_ACCESS_KEY/endpoint values; failing" >&2
      exit 1
    fi
    echo "opencode-history-archive: missing TRACES_R2_ACCESS_KEY_ID/TRACES_R2_SECRET_ACCESS_KEY/endpoint; skipping" >&2
    exit 0
  fi

  export AWS_ACCESS_KEY_ID="$ACCESS_KEY"
  export AWS_SECRET_ACCESS_KEY="$SECRET_KEY"
  export AWS_DEFAULT_REGION="${TRACES_R2_REGION:-auto}"
  export AWS_EC2_METADATA_DISABLED=true

  STAGE_ROOT="${OPENCODE_ARCHIVE_STAGE_DIR:-${TMPDIR:-${XDG_CACHE_HOME:-${HOME}/.cache}/opencode-history-archive}}"
  [ -d "$STAGE_ROOT" ] || mkdir -p "$STAGE_ROOT"
  # A power cut skips the exit trap and leaves the copied databases behind.
  find "$STAGE_ROOT" -maxdepth 1 -type d -name 'opencode-archive.*' -mtime +0 -exec rm -rf {} +
  STAGE_DIR="$(mktemp -d "${STAGE_ROOT}/opencode-archive.XXXXXX")"

  archive_main_databases
  archive_pass_databases
  archive_jsonl_harnesses
  archive_and_prune_codex_thread_history
}

main "$@"
