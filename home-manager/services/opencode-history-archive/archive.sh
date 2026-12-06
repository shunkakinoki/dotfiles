#!/usr/bin/env bash
# Archive OpenCode SQLite history to Cloudflare R2 (default bucket: `traces`)
# and prune archived per-pass databases (`opencode-pass-*.db`) once verified.
#
# Safety invariants:
# - Never touches main channel databases (`opencode.db`, `opencode-v2.db`,
#   `opencode-stable.db`) locally — only uploads daily online `.backup` copies.
# - Never archives or deletes any pass DB currently held open by a live process.
# - Ignores SQLite's ephemeral `.db-shm` mtime when checking pass DB age.
# - Prunes a local pass DB ONLY after `s3 cp` AND `s3api head-object` confirm
#   exact byte-length parity in R2 and a post-upload holder check passes.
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

resolve_endpoint() {
  local ep="${TRACES_R2_ENDPOINT:-}"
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
  local out_file="$1"
  : >"$out_file"
  if [ -d /proc ]; then
    # Read /proc/*/fd symlinks directly to avoid expensive lsof directory walks.
    find /proc -maxdepth 3 -path '/proc/[0-9]*/fd/*' -type l -printf '%l\n' 2>/dev/null \
      | grep -F "$OPENCODE_DATA_DIR/" >>"$out_file" || true
  elif command -v lsof >/dev/null 2>&1; then
    lsof -Fn -- "$OPENCODE_DATA_DIR" 2>/dev/null \
      | sed -n 's/^n//p' >>"$out_file" || true
  fi
}

is_db_held() {
  local db="$1"
  local snapshot="$2"
  [ -s "$snapshot" ] || return 1
  grep -Fxq "$db" "$snapshot" \
    || grep -Fxq "${db}-wal" "$snapshot" \
    || grep -Fxq "${db}-shm" "$snapshot"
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

  remote_bytes="$(
    aws --endpoint-url "$ENDPOINT" s3api head-object \
      --bucket "$BUCKET" \
      --key "$s3_key" \
      --query 'ContentLength' \
      --output text 2>/dev/null || true
  )"

  [ -n "$remote_bytes" ] && [ "$remote_bytes" = "$expected_bytes" ]
}

snapshot_and_compress() {
  local src_db="$1"
  local dst_zst="$2"
  local stage_db="${STAGE_DIR}/snapshot.db"
  rm -f "$stage_db" "$dst_zst"

  # Online SQLite backup merges any pending WAL frames cleanly into one file
  # without mutating the source database.
  if ! sqlite3 "$src_db" ".timeout 5000" ".backup '${stage_db}'" 2>/dev/null; then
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

archive_main_databases() {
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
    s3_key="${PREFIX}/${HOST_NAME}/main/${today}/${name}.zst"
    if snapshot_and_compress "$db" "$dst_zst" && s3_upload_and_verify "$dst_zst" "$s3_key"; then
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

archive_pass_databases() {
  local now_epoch cutoff_epoch
  now_epoch="$(date -u '+%s')"
  cutoff_epoch=$((now_epoch - PASS_MIN_AGE_HOURS * 3600))

  local open_before="${STAGE_DIR}/open-before.txt"
  local open_after="${STAGE_DIR}/open-after.txt"
  build_open_paths_snapshot "$open_before"

  local archived=0 pruned=0 skipped_recent=0 skipped_held=0 failed=0
  local db base mtime wal_mtime effective_mtime date_path dst_zst s3_key

  shopt -s nullglob
  for db in "${OPENCODE_DATA_DIR}"/opencode-pass-*.db; do
    if [ "$archived" -ge "$MAX_FILES" ]; then
      break
    fi

    if [ ! -f "$db" ] || [ -L "$db" ]; then
      continue
    fi

    if is_db_held "$db" "$open_before"; then
      skipped_held=$((skipped_held + 1))
      continue
    fi

    # Check age against `.db` and `.db-wal` only — never `.db-shm`, which SQLite
    # touches on every read-only scan.
    mtime="$(file_mtime_epoch "$db" 2>/dev/null || echo "$now_epoch")"
    effective_mtime="$mtime"
    if [ -f "${db}-wal" ]; then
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
    date_path="$(epoch_to_date_path "$effective_mtime")"
    dst_zst="${STAGE_DIR}/${base}.zst"
    s3_key="${PREFIX}/${HOST_NAME}/pass/${date_path}/${base}.zst"

    if ! snapshot_and_compress "$db" "$dst_zst"; then
      failed=$((failed + 1))
      rm -f "$dst_zst"
      continue
    fi

    if ! s3_upload_and_verify "$dst_zst" "$s3_key"; then
      echo "warn: upload/verify failed for ${base}; keeping local copy" >&2
      failed=$((failed + 1))
      rm -f "$dst_zst"
      continue
    fi

    rm -f "$dst_zst"
    archived=$((archived + 1))

    if [ "$PRUNE_LOCAL" = "1" ]; then
      build_open_paths_snapshot "$open_after"
      if is_db_held "$db" "$open_after"; then
        skipped_held=$((skipped_held + 1))
      else
        rm -f "${db}-wal" "${db}-shm" "$db"
        pruned=$((pruned + 1))
      fi
    fi
  done
  shopt -u nullglob

  echo "opencode-history-archive: host=${HOST_NAME} bucket=${BUCKET} archived=${archived} pruned=${pruned} skipped_recent=${skipped_recent} skipped_held=${skipped_held} failed=${failed}" >&2
}

main() {
  load_env_file

  ACCESS_KEY="$(strip_quotes "${TRACES_R2_ACCESS_KEY_ID:-}")"
  SECRET_KEY="$(strip_quotes "${TRACES_R2_SECRET_ACCESS_KEY:-}")"
  ENDPOINT="$(resolve_endpoint)"
  BUCKET="$(strip_quotes "${TRACES_R2_BUCKET:-traces}")"
  PREFIX="$(strip_quotes "${OPENCODE_ARCHIVE_PREFIX:-opencode-history}")"
  PREFIX="${PREFIX#/}"
  PREFIX="${PREFIX%/}"
  OPENCODE_DATA_DIR="${OPENCODE_DATA_DIR:-${XDG_DATA_HOME:-${HOME}/.local/share}/opencode}"
  OPENCODE_DATA_DIR="${OPENCODE_DATA_DIR%/}"
  STATE_DIR="${OPENCODE_ARCHIVE_STATE_DIR:-${XDG_STATE_HOME:-${HOME}/.local/state}/opencode-history-archive}"
  PASS_MIN_AGE_HOURS="${OPENCODE_PASS_MIN_AGE_HOURS:-24}"
  MAX_FILES="${OPENCODE_ARCHIVE_MAX_FILES:-200}"
  PRUNE_LOCAL="${OPENCODE_ARCHIVE_PRUNE_LOCAL:-1}"
  HOST_NAME="${OPENCODE_ARCHIVE_HOST:-$(hostname -s 2>/dev/null || hostname)}"

  if [ -z "$ACCESS_KEY" ] || [ -z "$SECRET_KEY" ] || [ -z "$ENDPOINT" ]; then
    echo "opencode-history-archive: missing TRACES_R2_ACCESS_KEY_ID/TRACES_R2_SECRET_ACCESS_KEY/endpoint; skipping" >&2
    exit 0
  fi

  if [ ! -d "$OPENCODE_DATA_DIR" ]; then
    exit 0
  fi

  export AWS_ACCESS_KEY_ID="$ACCESS_KEY"
  export AWS_SECRET_ACCESS_KEY="$SECRET_KEY"
  export AWS_DEFAULT_REGION="${TRACES_R2_REGION:-auto}"
  export AWS_EC2_METADATA_DISABLED=true

  STAGE_DIR="$(mktemp -d "${TMPDIR:-/tmp}/opencode-archive.XXXXXX")"

  archive_main_databases
  archive_pass_databases
}

main "$@"
