#shellcheck shell=bash

Describe 'home-manager/services/opencode-history-archive/archive.sh'
SCRIPT="$PWD/home-manager/services/opencode-history-archive/archive.sh"

setup() {
  TEST_ROOT="$(mktemp -d)"
  MOCK_BIN="${TEST_ROOT}/bin"
  MOCK_R2="${TEST_ROOT}/r2"
  OPENCODE_DATA_DIR="${TEST_ROOT}/opencode"
  STATE_DIR="${TEST_ROOT}/state"
  ENV_FILE="${TEST_ROOT}/dotenv"
  TMP_STAGE_ROOT="${TEST_ROOT}/tmp"
  mkdir -p "$MOCK_BIN" "$MOCK_R2" "$OPENCODE_DATA_DIR" "$STATE_DIR" "$TMP_STAGE_ROOT"

  cat >"$MOCK_BIN/aws" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
store="${MOCK_R2_STORE:?}"
endpoint=""
args=()
while [ $# -gt 0 ]; do
  case "$1" in
    --endpoint-url)
      endpoint="$2"
      shift 2
      ;;
    --endpoint-url=*)
      endpoint="${1#--endpoint-url=}"
      shift
      ;;
    *)
      args+=("$1")
      shift
      ;;
  esac
done
printf '%s %s\n' "$endpoint" "${args[*]}" >>"${store}/aws.log"

if [ "${args[0]:-}" = "s3" ] && [ "${args[1]:-}" = "cp" ]; then
  local_file=""
  s3_uri=""
  recursive=0
  for item in "${args[@]:2}"; do
    case "$item" in
      --recursive) recursive=1 ;;
      --*) ;;
      s3://*) s3_uri="$item" ;;
      *) local_file="$item" ;;
    esac
  done
  if [ "${MOCK_FAIL_UPLOAD:-0}" = "1" ]; then
    exit 1
  fi
  rel="${s3_uri#s3://}"
  if [ "$recursive" = "1" ]; then
    mkdir -p "${store}/objects/${rel}"
    cp -R "${local_file}/." "${store}/objects/${rel}/"
    exit 0
  fi
  mkdir -p "$(dirname "${store}/objects/${rel}")"
  cp -f "$local_file" "${store}/objects/${rel}"
  exit 0
fi

if [ "${args[0]:-}" = "s3api" ] && [ "${args[1]:-}" = "list-objects-v2" ]; then
  bucket=""
  prefix=""
  i=2
  while [ $i -lt ${#args[@]} ]; do
    case "${args[$i]}" in
      --bucket) bucket="${args[$((i + 1))]}"; i=$((i + 2)) ;;
      --prefix) prefix="${args[$((i + 1))]}"; i=$((i + 2)) ;;
      *) i=$((i + 1)) ;;
    esac
  done
  cd "${store}/objects/${bucket}"
  while IFS= read -r obj; do
    [ -f "$obj" ] || continue
    size="$(stat -c '%s' "$obj" 2>/dev/null || stat -f '%z' "$obj")"
    [ "$(basename "$obj")" != "${MOCK_TRUNCATED_OBJECT:-}" ] || size=1
    printf '%s\t%s\n' "$size" "$obj"
  done < <(find "$(dirname "${prefix}x")" -type f 2>/dev/null)
  exit 0
fi

if [ "${args[0]:-}" = "s3api" ] && [ "${args[1]:-}" = "head-object" ]; then
  bucket=""
  key=""
  i=2
  while [ $i -lt ${#args[@]} ]; do
    case "${args[$i]}" in
      --bucket) bucket="${args[$((i + 1))]}"; i=$((i + 2)) ;;
      --key) key="${args[$((i + 1))]}"; i=$((i + 2)) ;;
      *) i=$((i + 1)) ;;
    esac
  done
  obj="${store}/objects/${bucket}/${key}"
  [ -f "$obj" ] || exit 1
  if stat -c '%s' "$obj" 2>/dev/null; then
    exit 0
  fi
  stat -f '%z' "$obj"
  exit 0
fi

exit 1
EOF
  chmod +x "$MOCK_BIN/aws"

  export MOCK_R2_STORE="$MOCK_R2"
  export PATH="${MOCK_BIN}:${PATH}"
  unset DOPPLER_TOKEN TRACES_R2_ACCESS_KEY_ID TRACES_R2_SECRET_ACCESS_KEY TRACES_R2_ENDPOINT TRACES_R2_BUCKET CLOUDFLARE_ACCOUNT_ID R2_ACCOUNT_ID OBJECTSTORE_ENDPOINT
  export OPENCODE_DATA_DIR
  export OPENCODE_ARCHIVE_STATE_DIR="$STATE_DIR"
  export OPENCODE_ARCHIVE_ENV_FILE="$ENV_FILE"
  export AGENTS_PRD_ENV_FILE="${TEST_ROOT}/agents-prd.env"
  export HARNESS_HISTORY_SPECS="none:/nonexistent"
  export CODEX_THREAD_HISTORY_SPECS="none:/nonexistent"
  export OPENCODE_ARCHIVE_HOST="testhost"
  export TMPDIR="$TMP_STAGE_ROOT"
}

cleanup() {
  if [ -n "${HOLDER_PID:-}" ]; then
    kill "$HOLDER_PID" 2>/dev/null || true
    wait "$HOLDER_PID" 2>/dev/null || true
    HOLDER_PID=""
  fi
  rm -rf "$TEST_ROOT"
}

BeforeEach 'setup'
AfterEach 'cleanup'

make_sqlite_db() {
  local path="$1"
  sqlite3 "$path" "PRAGMA journal_mode=WAL; CREATE TABLE session(id TEXT, body TEXT); INSERT INTO session VALUES ('s1', 'hello world');" >/dev/null
}

It 'analyzes and checkpoints shared main DBs so a concurrent session drain keeps its lock window'
cat >"$ENV_FILE" <<'EOF'
TRACES_R2_ACCESS_KEY_ID="test-key"
TRACES_R2_SECRET_ACCESS_KEY="test-secret"
EOF

make_sqlite_db "${OPENCODE_DATA_DIR}/opencode-v2.db"
sqlite3 "${OPENCODE_DATA_DIR}/opencode-v2.db" \
  "WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i+1 FROM n WHERE i < 2000)
   INSERT INTO session SELECT 's' || i, 'body' FROM n;" >/dev/null

cat >"${TEST_ROOT}/maintain-check.sh" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
bash "$1"
sqlite3 "$2" "SELECT count(*) FROM sqlite_master WHERE name = 'sqlite_stat1';"
EOF

When run bash "${TEST_ROOT}/maintain-check.sh" "$SCRIPT" "${OPENCODE_DATA_DIR}/opencode-v2.db"
The status should be success
The output should equal 1
The stderr should include 'maintenance opencode-v2.db: analyzed=yes busy=0 pages_left=0'
End

It 'reports the busy flag and the pages left when an open reader blocks the checkpoint'
: >"$ENV_FILE"
db="${OPENCODE_DATA_DIR}/opencode-v2.db"
real_sqlite3="$(command -v sqlite3)"
make_sqlite_db "$db"

# The job waits 20s for a blocked checkpoint; the reader here never lets go.
cat >"$MOCK_BIN/sqlite3" <<EOF
#!/usr/bin/env bash
exec "$real_sqlite3" "\${@/#.timeout 20000/.timeout 100}"
EOF
chmod +x "$MOCK_BIN/sqlite3"

# Opened read-write so the reader never sees EOF and keeps its snapshot.
mkfifo "${TEST_ROOT}/reader"
"$real_sqlite3" "$db" <>"${TEST_ROOT}/reader" >/dev/null 2>&1 &
HOLDER_PID=$!
printf '%s\n' "BEGIN;" "SELECT count(*) FROM session;" \
  ".shell touch '${TEST_ROOT}/reading'" >"${TEST_ROOT}/reader"
for _ in $(seq 100); do
  [ ! -e "${TEST_ROOT}/reading" ] || break
  sleep 0.05
done
"$real_sqlite3" "$db" "INSERT INTO session VALUES ('s2', 'after the reader');"

When run bash "$SCRIPT"
The status should be success
The path "${TEST_ROOT}/reading" should be exist
The stderr should match pattern '*maintenance opencode-v2.db: analyzed=yes busy=1 pages_left=[1-9]*'
The stderr should not include 'checkpointed=yes'
End

Describe 'with a user sqliterc'
Parameters
'.mode markdown'
'.separator :'
End

It "reads the checkpoint result despite '$1'"
: >"$ENV_FILE"
make_sqlite_db "${OPENCODE_DATA_DIR}/opencode-v2.db"
# sqlite3 finds ~/.sqliterc through the passwd entry, so HOME cannot redirect it.
mkdir -p "${TEST_ROOT}/config/sqlite3"
printf '%s\n' ".headers on" "$1" >"${TEST_ROOT}/config/sqlite3/sqliterc"

When run env XDG_CONFIG_HOME="${TEST_ROOT}/config" bash "$SCRIPT"
The status should be success
The stderr should include ' busy=0 pages_left=0 seconds='
End
End

It 'still maintains the main DBs when TRACES_R2 credentials are absent'
: >"$ENV_FILE"
make_sqlite_db "${OPENCODE_DATA_DIR}/opencode-v2.db"

When run bash "$SCRIPT"
The status should be success
The stderr should include 'maintenance opencode-v2.db'
The stderr should include 'missing TRACES_R2_ACCESS_KEY_ID'
End

It 'skips cleanly without deleting anything when TRACES_R2 credentials are absent'
: >"$ENV_FILE"
make_sqlite_db "${OPENCODE_DATA_DIR}/opencode-pass-1111.db"
touch -t 202401010000 "${OPENCODE_DATA_DIR}/opencode-pass-1111.db"
When run bash "$SCRIPT"
The status should be success
The stderr should include 'missing TRACES_R2_ACCESS_KEY_ID'
The path "${OPENCODE_DATA_DIR}/opencode-pass-1111.db" should be file
End

It 'fails without deleting anything when agents/prd returns empty TRACES_R2 credentials'
: >"$ENV_FILE"
printf 'DOPPLER_TOKEN="dp.st.test-agents-prd"\n' >"$AGENTS_PRD_ENV_FILE"
cat >"$MOCK_BIN/doppler" <<'EOF'
#!/usr/bin/env bash
printf '{"TRACES_R2_ACCESS_KEY_ID":"","TRACES_R2_SECRET_ACCESS_KEY":"","CLOUDFLARE_ACCOUNT_ID":"cfacct999"}\n'
EOF
chmod +x "$MOCK_BIN/doppler"
make_sqlite_db "${OPENCODE_DATA_DIR}/opencode-pass-2222.db"
touch -t 202401010000 "${OPENCODE_DATA_DIR}/opencode-pass-2222.db"
When run bash "$SCRIPT"
The status should be failure
The stderr should include 'agents/prd has no TRACES_R2_ACCESS_KEY_ID'
The path "${OPENCODE_DATA_DIR}/opencode-pass-2222.db" should be file
End

It 'archives and prunes aged pass DBs even with fresh .db-shm, keeps recent and held DBs, and backs up main DB without deleting it'
cat >"$ENV_FILE" <<'EOF'
TRACES_R2_ACCESS_KEY_ID="test-key"
TRACES_R2_SECRET_ACCESS_KEY="test-secret"
R2_ACCOUNT_ID="acct123"
EOF

make_sqlite_db "${OPENCODE_DATA_DIR}/opencode.db"
make_sqlite_db "${OPENCODE_DATA_DIR}/opencode-pass-old.db"
: >"${OPENCODE_DATA_DIR}/opencode-pass-old.db-wal"
touch "${OPENCODE_DATA_DIR}/opencode-pass-old.db-shm"
touch -t 202402030405 "${OPENCODE_DATA_DIR}/opencode-pass-old.db"
# Simulate a read-only SQLite scan bumping `.db-shm` and 0-byte `.db-wal` mtime to now.
touch "${OPENCODE_DATA_DIR}/opencode-pass-old.db-shm" "${OPENCODE_DATA_DIR}/opencode-pass-old.db-wal"

make_sqlite_db "${OPENCODE_DATA_DIR}/opencode-pass-recent.db"

make_sqlite_db "${OPENCODE_DATA_DIR}/opencode-pass-held.db"
touch -t 202402030405 "${OPENCODE_DATA_DIR}/opencode-pass-held.db"
bash -c 'exec 9<"$1"; sleep 30' _ "${OPENCODE_DATA_DIR}/opencode-pass-held.db" >/dev/null 2>&1 </dev/null &
HOLDER_PID=$!
# Wait briefly until the subshell opens fd 9.
for _ in 1 2 3 4 5 6 7 8 9 10; do
  if [ -e "/proc/${HOLDER_PID}/fd/9" ]; then break; fi
  sleep 0.05
done

When run bash "$SCRIPT"
The status should be success
The stderr should include 'archived=1 pruned=1 skipped_recent=1 skipped_held=1 failed=0'
The path "${OPENCODE_DATA_DIR}/opencode-pass-old.db" should not be exist
The path "${OPENCODE_DATA_DIR}/opencode-pass-old.db-wal" should not be exist
The path "${OPENCODE_DATA_DIR}/opencode-pass-old.db-shm" should not be exist
The path "${OPENCODE_DATA_DIR}/opencode-pass-recent.db" should be file
The path "${OPENCODE_DATA_DIR}/opencode-pass-held.db" should be file
The path "${OPENCODE_DATA_DIR}/opencode.db" should be file
The path "${MOCK_R2}/objects/traces/opencode-history/testhost/pass/2024/02/03/opencode-pass-old.db.zst" should be file
End

It 'keeps the pruning already done when the run is killed part-way'
cat >"$ENV_FILE" <<'EOF'
TRACES_R2_ACCESS_KEY_ID="test-key"
TRACES_R2_SECRET_ACCESS_KEY="test-secret"
R2_ACCOUNT_ID="acct123"
EOF
export OPENCODE_ARCHIVE_PASS_BATCH=2
for name in a b c d; do
  make_sqlite_db "${OPENCODE_DATA_DIR}/opencode-pass-${name}.db"
  touch -t 202402030405 "${OPENCODE_DATA_DIR}/opencode-pass-${name}.db"
done
# Stand in for the service timeout, which kills the run during an upload.
mv "$MOCK_BIN/aws" "$MOCK_BIN/aws-real"
cat >"$MOCK_BIN/aws" <<'EOF'
#!/usr/bin/env bash
for arg in "$@"; do
  [ ! -d "$arg" ] || [ -z "$(find "$arg" -name 'opencode-pass-c.db.zst')" ] || { kill -TERM "$PPID"; exit 1; }
done
exec "$(dirname "$0")/aws-real" "$@"
EOF
chmod +x "$MOCK_BIN/aws"

When run bash "$SCRIPT"
The status should eq 143
The path "${OPENCODE_DATA_DIR}/opencode-pass-a.db" should not be exist
The path "${OPENCODE_DATA_DIR}/opencode-pass-b.db" should not be exist
The path "${OPENCODE_DATA_DIR}/opencode-pass-c.db" should be file
The path "${OPENCODE_DATA_DIR}/opencode-pass-d.db" should be file
End

It 'stops staging when its time budget is spent and still reaches every harness'
export TRACES_R2_ACCESS_KEY_ID='test-key'
export TRACES_R2_SECRET_ACCESS_KEY='test-secret'
export TRACES_R2_ENDPOINT='https://mock.r2.invalid'
export OPENCODE_ARCHIVE_PASS_MAX_SECONDS=0 HARNESS_ARCHIVE_MAX_SECONDS=0
export HARNESS_HISTORY_SPECS="pi:${TEST_ROOT}/pi;codex:${TEST_ROOT}/codex"
for name in a b c; do
  make_sqlite_db "${OPENCODE_DATA_DIR}/opencode-pass-${name}.db"
  for harness in pi codex; do
    mkdir -p "${TEST_ROOT}/${harness}/proj"
    printf '{}\n' >"${TEST_ROOT}/${harness}/proj/${name}.jsonl"
    touch -t 202402030405 "${TEST_ROOT}/${harness}/proj/${name}.jsonl"
  done
done
touch -t 202402030405 "${OPENCODE_DATA_DIR}"/opencode-pass-[ab].db
touch -t 202401030405 "${OPENCODE_DATA_DIR}/opencode-pass-c.db"

When run bash "$SCRIPT"
The status should be success
The stderr should include 'opencode-history-archive: host=testhost bucket=traces archived=1 pruned=1'
The stderr should include 'harness-history-archive: host=testhost bucket=traces archived=2 pruned=2'
The path "${OPENCODE_DATA_DIR}/opencode-pass-c.db" should not be exist
The path "${OPENCODE_DATA_DIR}/opencode-pass-a.db" should be file
End

It 'starts no process per skipped file'
export TRACES_R2_ACCESS_KEY_ID='test-key'
export TRACES_R2_SECRET_ACCESS_KEY='test-secret'
export TRACES_R2_ENDPOINT='https://mock.r2.invalid'
export HARNESS_HISTORY_SPECS="pi:${TEST_ROOT}/pi"
mkdir -p "${TEST_ROOT}/pi/proj"
for i in $(seq 20); do
  : >"${OPENCODE_DATA_DIR}/opencode-pass-${i}.db"
  : >"${TEST_ROOT}/pi/proj/${i}.jsonl"
done
# A held file makes the holder snapshot non-empty, so the holder check runs.
bash -c 'exec 8<"$1" 9<"$2"; sleep 30' _ "${OPENCODE_DATA_DIR}/opencode-pass-1.db" "${TEST_ROOT}/pi/proj/1.jsonl" >/dev/null 2>&1 </dev/null &
HOLDER_PID=$!
for _ in $(seq 100); do
  [ ! -e "/proc/${HOLDER_PID}/fd/9" ] || break
  sleep 0.05
done
for tool in stat grep; do
  printf '#!/bin/sh\necho %s >>"%s/spawned"\nexec "%s" "$@"\n' "$tool" "$TEST_ROOT" "$(command -v "$tool")" >"$MOCK_BIN/$tool"
  chmod +x "$MOCK_BIN/$tool"
done

When run bash "$SCRIPT"
The status should be success
The stderr should include 'opencode-history-archive: host=testhost bucket=traces archived=0 pruned=0 skipped_recent=19 skipped_held=1 failed=0'
The stderr should include 'cached=0 skipped_recent=19 skipped_held=1 failed=0'
Assert [ "$(wc -l <"${TEST_ROOT}/spawned")" -lt 10 ]
End

It 'stages database copies without waiting for the disk'
export TRACES_R2_ACCESS_KEY_ID='test-key'
export TRACES_R2_SECRET_ACCESS_KEY='test-secret'
export TRACES_R2_ENDPOINT='https://mock.r2.invalid'
make_sqlite_db "${OPENCODE_DATA_DIR}/opencode-pass-old.db"
touch -t 202402030405 "${OPENCODE_DATA_DIR}/opencode-pass-old.db"
real_sqlite3="$(command -v sqlite3)"
cat >"$MOCK_BIN/sqlite3" <<EOF
#!/usr/bin/env bash
printf '%s\n' "\$*" >>"${TEST_ROOT}/sqlite3.log"
exec "$real_sqlite3" "\$@"
EOF
chmod +x "$MOCK_BIN/sqlite3"

When run bash "$SCRIPT"
The status should be success
The stderr should include 'archived=1 pruned=1'
The contents of file "${TEST_ROOT}/sqlite3.log" should include '.backup --async '
End

It 'backs up a main DB once while another process keeps writing to it'
cat >"$ENV_FILE" <<'EOF'
TRACES_R2_ACCESS_KEY_ID="test-key"
TRACES_R2_SECRET_ACCESS_KEY="test-secret"
R2_ACCOUNT_ID="acct123"
EOF
db="${OPENCODE_DATA_DIR}/opencode-v2.db"
make_sqlite_db "$db"
sqlite3 "$db" "WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i+1 FROM n WHERE i < 40000)
  INSERT INTO session SELECT 's' || i, hex(randomblob(500)) FROM n;"
# Bash runs the trap only after the current sqlite3 has exited, so once cleanup
# has waited for this loop, nothing can still create files next to the database.
bash -c 'trap "exit 0" TERM; while :; do sqlite3 "$1" ".timeout 5000" "INSERT INTO session VALUES (1, 1);"; done' _ "$db" >/dev/null 2>&1 &
HOLDER_PID=$!

When run timeout 20 bash "$SCRIPT"
The status should be success
The stderr should include 'archived main db opencode-v2.db'
The path "${MOCK_R2}/objects/traces/opencode-history/testhost/main/$(date -u '+%Y-%m-%d')/opencode-v2.db.zst" should be file
End

It 'removes staging copies a power cut left behind'
cat >"$ENV_FILE" <<'EOF'
TRACES_R2_ACCESS_KEY_ID="test-key"
TRACES_R2_SECRET_ACCESS_KEY="test-secret"
R2_ACCOUNT_ID="acct123"
EOF
mkdir -p "$TMP_STAGE_ROOT/opencode-archive.stale" "$TMP_STAGE_ROOT/opencode-archive.fresh"
touch -t 202402030405 "$TMP_STAGE_ROOT/opencode-archive.stale"

When run bash "$SCRIPT"
The status should be success
The stderr should include 'archived=0'
The path "$TMP_STAGE_ROOT/opencode-archive.stale" should not be exist
The path "$TMP_STAGE_ROOT/opencode-archive.fresh" should be directory
End

It 'uploads a batch with one aws call and prunes only the DBs whose uploaded size matches'
cat >"$ENV_FILE" <<'EOF'
TRACES_R2_ACCESS_KEY_ID="test-key"
TRACES_R2_SECRET_ACCESS_KEY="test-secret"
TRACES_R2_ENDPOINT="https://example.r2.cloudflarestorage.com"
EOF
for name in good cut other-day; do
  make_sqlite_db "${OPENCODE_DATA_DIR}/opencode-pass-${name}.db"
  touch -t 202402030405 "${OPENCODE_DATA_DIR}/opencode-pass-${name}.db"
done
touch -t 202402100405 "${OPENCODE_DATA_DIR}/opencode-pass-other-day.db"
export MOCK_TRUNCATED_OBJECT="opencode-pass-cut.db.zst"

When run bash "$SCRIPT"
The status should be success
The stderr should include 'upload/verify failed for opencode-pass-cut.db'
The stderr should include 'archived=2 pruned=2 skipped_recent=0 skipped_held=0 failed=1'
The path "${OPENCODE_DATA_DIR}/opencode-pass-good.db" should not be exist
The path "${OPENCODE_DATA_DIR}/opencode-pass-other-day.db" should not be exist
The path "${OPENCODE_DATA_DIR}/opencode-pass-cut.db" should be file
The path "${MOCK_R2}/objects/traces/opencode-history/testhost/pass/2024/02/10/opencode-pass-other-day.db.zst" should be file
The value "$(grep -c ' s3 cp ' "${MOCK_R2}/aws.log")" should equal 1
End

It 'never prunes a pass DB when the upload fails'
cat >"$ENV_FILE" <<'EOF'
TRACES_R2_ACCESS_KEY_ID="test-key"
TRACES_R2_SECRET_ACCESS_KEY="test-secret"
TRACES_R2_ENDPOINT="https://example.r2.cloudflarestorage.com"
EOF

make_sqlite_db "${OPENCODE_DATA_DIR}/opencode-pass-unverified.db"
touch -t 202402030405 "${OPENCODE_DATA_DIR}/opencode-pass-unverified.db"
export MOCK_FAIL_UPLOAD=1

When run bash "$SCRIPT"
The status should be success
The stderr should include 'upload/verify failed for opencode-pass-unverified.db'
The stderr should include 'archived=0 pruned=0'
The path "${OPENCODE_DATA_DIR}/opencode-pass-unverified.db" should be file
End

It 'bounds pass DB archives per run with OPENCODE_ARCHIVE_MAX_FILES and leaves no staging residue'
cat >"$ENV_FILE" <<'EOF'
TRACES_R2_ACCESS_KEY_ID="test-key"
TRACES_R2_SECRET_ACCESS_KEY="test-secret"
TRACES_R2_ENDPOINT="https://example.r2.cloudflarestorage.com"
EOF

make_sqlite_db "${OPENCODE_DATA_DIR}/opencode-pass-a.db"
make_sqlite_db "${OPENCODE_DATA_DIR}/opencode-pass-b.db"
touch -t 202402030405 "${OPENCODE_DATA_DIR}/opencode-pass-a.db" "${OPENCODE_DATA_DIR}/opencode-pass-b.db"
export OPENCODE_ARCHIVE_MAX_FILES=1

When run bash "$SCRIPT"
The status should be success
The stderr should include 'archived=1 pruned=1'
The path "${OPENCODE_DATA_DIR}/opencode-pass-a.db" should not be exist
The path "${OPENCODE_DATA_DIR}/opencode-pass-b.db" should be file
Assert [ -z "$(ls -A "$TMP_STAGE_ROOT")" ]
End

It 'stages under OPENCODE_ARCHIVE_STAGE_DIR without touching TMPDIR'
cat >"$ENV_FILE" <<'EOF'
TRACES_R2_ACCESS_KEY_ID="test-key"
TRACES_R2_SECRET_ACCESS_KEY="test-secret"
R2_ACCOUNT_ID="acct123"
EOF

stage_override="${TEST_ROOT}/disk-stage"
export OPENCODE_ARCHIVE_STAGE_DIR="$stage_override"
make_sqlite_db "${OPENCODE_DATA_DIR}/opencode-pass-staged.db"
touch -t 202402030405 "${OPENCODE_DATA_DIR}/opencode-pass-staged.db"

When run bash "$SCRIPT"
The status should be success
The stderr should include 'archived=1 pruned=1'
Assert [ -d "$stage_override" ]
Assert [ -z "$(ls -A "$stage_override")" ]
Assert [ -z "$(ls -A "$TMP_STAGE_ROOT")" ]
End

It 'loads TRACES_R2 credentials from Doppler agents/prd and archives pi, codex, and claude JSONL sessions'
: >"$ENV_FILE"
printf 'DOPPLER_TOKEN="dp.st.test-agents-prd"\n' >"$AGENTS_PRD_ENV_FILE"
cat >"$MOCK_BIN/doppler" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
if [ "${DOPPLER_TOKEN:-}" != "dp.st.test-agents-prd" ]; then
  exit 1
fi
printf '{"TRACES_R2_ACCESS_KEY_ID":"agents-key","TRACES_R2_SECRET_ACCESS_KEY":"agents-secret","CLOUDFLARE_ACCOUNT_ID":"cfacct999"}\n'
EOF
chmod +x "$MOCK_BIN/doppler"

pi_root="${TEST_ROOT}/pi/sessions"
codex_root="${TEST_ROOT}/codex/sessions"
claude_root="${TEST_ROOT}/claude/projects"
mkdir -p "${pi_root}/proj-a" "${codex_root}/2024/01" "${claude_root}/proj-b"

# >14d old pi & codex sessions -> archived and pruned locally
printf '{"type":"turn","text":"pi old"}\n' >"${pi_root}/proj-a/old.jsonl"
touch -t 202401050000 "${pi_root}/proj-a/old.jsonl"
printf '{"type":"turn","text":"codex old"}\n' >"${codex_root}/2024/01/old.jsonl"
touch -t 202401050000 "${codex_root}/2024/01/old.jsonl"

# 3d old claude session -> archived, kept locally (<14d), and cached on rerun
printf '{"type":"turn","text":"claude mid"}\n' >"${claude_root}/proj-b/mid.jsonl"
mid_epoch=$(($(date -u '+%s') - 3 * 86400))
touch -d "@${mid_epoch}" "${claude_root}/proj-b/mid.jsonl" 2>/dev/null || touch -t 202612030000 "${claude_root}/proj-b/mid.jsonl"

# Fresh (<24h) claude session -> skipped
printf '{"type":"turn","text":"claude fresh"}\n' >"${claude_root}/proj-b/fresh.jsonl"

# Held old pi session -> skipped
printf '{"type":"turn","text":"pi held"}\n' >"${pi_root}/proj-a/held.jsonl"
touch -t 202401050000 "${pi_root}/proj-a/held.jsonl"
bash -c 'exec 9<"$1"; sleep 30' _ "${pi_root}/proj-a/held.jsonl" >/dev/null 2>&1 </dev/null &
HOLDER_PID=$!
for _ in 1 2 3 4 5 6 7 8 9 10; do
  if [ -e "/proc/${HOLDER_PID}/fd/9" ]; then break; fi
  sleep 0.05
done

export HARNESS_HISTORY_SPECS="pi:${pi_root};codex:${codex_root};claude:${claude_root}"

# shellcheck disable=SC2329
run_twice() {
  bash "$SCRIPT"
  bash "$SCRIPT"
}

When call run_twice
The status should be success
The stderr should include 'harness-history-archive: host=testhost bucket=traces archived=3 pruned=2 cached=0 skipped_recent=1 skipped_held=1 failed=0'
The stderr should include 'harness-history-archive: host=testhost bucket=traces archived=0 pruned=0 cached=1 skipped_recent=1 skipped_held=1 failed=0'
The path "${pi_root}/proj-a/old.jsonl" should not be exist
The path "${codex_root}/2024/01/old.jsonl" should not be exist
The path "${claude_root}/proj-b/mid.jsonl" should be file
The path "${claude_root}/proj-b/fresh.jsonl" should be file
The path "${pi_root}/proj-a/held.jsonl" should be file
The path "${MOCK_R2}/objects/traces/harness-history/testhost/pi/proj-a/old.jsonl.zst" should be file
The path "${MOCK_R2}/objects/traces/harness-history/testhost/codex/2024/01/old.jsonl.zst" should be file
The path "${MOCK_R2}/objects/traces/harness-history/testhost/claude/proj-b/mid.jsonl.zst" should be file
Assert grep -Fq 'https://cfacct999.r2.cloudflarestorage.com' "${MOCK_R2}/aws.log"
End

It 'falls back to uname -n when hostname is unavailable on PATH (NixOS)'
unset OPENCODE_ARCHIVE_HOST
cat >"$ENV_FILE" <<'EOF'
TRACES_R2_ACCESS_KEY_ID=test-ak
TRACES_R2_SECRET_ACCESS_KEY=test-sk
CLOUDFLARE_ACCOUNT_ID=cfacct999
EOF
restricted_bin="${TEST_ROOT}/no-hostname-bin"
mkdir -p "$restricted_bin"
for cmd in aws bash cat cp cut date find grep head jq mktemp mv rm sed sort sqlite3 stat tail touch tr uname zstd; do
  target="$(command -v "$cmd" 2>/dev/null || true)"
  [ -n "$target" ] && ln -sf "$target" "${restricted_bin}/${cmd}"
done
expected_host="$(uname -n)"
expected_host="${expected_host%%.*}"
When run env PATH="$restricted_bin" bash "$SCRIPT"
The status should be success
The stderr should include "opencode-history-archive: host=${expected_host} "
End

It 'skips hostname and uname lookups when OPENCODE_ARCHIVE_HOST is explicitly set'
export OPENCODE_ARCHIVE_HOST="custom-host"
cat >"$ENV_FILE" <<'EOF'
TRACES_R2_ACCESS_KEY_ID=test-ak
TRACES_R2_SECRET_ACCESS_KEY=test-sk
CLOUDFLARE_ACCOUNT_ID=cfacct999
EOF
restricted_bin="${TEST_ROOT}/no-host-tools-bin"
mkdir -p "$restricted_bin"
for cmd in aws bash cat cp cut date find grep head jq mktemp mv rm sed sort sqlite3 stat tail touch tr zstd; do
  target="$(command -v "$cmd" 2>/dev/null || true)"
  [ -n "$target" ] && ln -sf "$target" "${restricted_bin}/${cmd}"
done
When run env PATH="$restricted_bin" bash "$SCRIPT"
The status should be success
The stderr should include "opencode-history-archive: host=custom-host "
End

It 'prunes aged Pi files when HARNESS_ARCHIVE_MAX_FILES is hit, does not starve downstream harnesses, and bounds Pi find depth'
cat >"$ENV_FILE" <<'EOF'
TRACES_R2_ACCESS_KEY_ID="test-key"
TRACES_R2_SECRET_ACCESS_KEY="test-secret"
CLOUDFLARE_ACCOUNT_ID="cfacct999"
EOF

pi_root="${TEST_ROOT}/pi/sessions"
codex_root="${TEST_ROOT}/codex/sessions"
mkdir -p "${pi_root}/proj-a/nested" "${codex_root}/2024/01/02"

# Two expired Pi sessions at depth 2 and one deeper file at depth 3 (ignored by -maxdepth 2).
printf '{"type":"turn","text":"pi 1"}\n' >"${pi_root}/proj-a/old-1.jsonl"
printf '{"type":"turn","text":"pi 2"}\n' >"${pi_root}/proj-a/old-2.jsonl"
printf '{"type":"turn","text":"pi deep"}\n' >"${pi_root}/proj-a/nested/deep.jsonl"
touch -t 202401050000 "${pi_root}/proj-a/old-1.jsonl" "${pi_root}/proj-a/old-2.jsonl" "${pi_root}/proj-a/nested/deep.jsonl"

# One expired Codex session at depth 4 to verify downstream harnesses are not starved.
printf '{"type":"turn","text":"codex 1"}\n' >"${codex_root}/2024/01/02/old-codex.jsonl"
touch -t 202401050000 "${codex_root}/2024/01/02/old-codex.jsonl"

# Pre-seed both Pi sessions in the manifest and mock R2 to verify cached >14d files
# still prune when hitting HARNESS_ARCHIVE_MAX_FILES=1 on Pi.
for name in old-1.jsonl old-2.jsonl; do
  f="${pi_root}/proj-a/${name}"
  mt="$(stat -c '%Y' "$f" 2>/dev/null || stat -f '%m' "$f")"
  sz="$(stat -c '%s' "$f" 2>/dev/null || stat -f '%z' "$f")"
  printf 'pi/proj-a/%s\t%s\t%s\n' "$name" "$mt" "$sz" >>"${STATE_DIR}/jsonl-uploaded.tsv"
  mkdir -p "${MOCK_R2}/objects/traces/harness-history/testhost/pi/proj-a"
  printf 'compressed' >"${MOCK_R2}/objects/traces/harness-history/testhost/pi/proj-a/${name}.zst"
done

export HARNESS_ARCHIVE_MAX_FILES=1
export HARNESS_HISTORY_SPECS="pi:${pi_root};codex:${codex_root}"

When run bash "$SCRIPT"
The status should be success
The stderr should include 'harness-history-archive: host=testhost bucket=traces archived=1 pruned=2 cached=1 skipped_recent=0 skipped_held=0 failed=0'
The path "${codex_root}/2024/01/02/old-codex.jsonl" should not be exist
The path "${pi_root}/proj-a/nested/deep.jsonl" should be file
Assert sh -c "count=\$(find '${pi_root}/proj-a' -maxdepth 1 -type f -name 'old-*.jsonl' | wc -l); [ \"\$count\" -eq 1 ]"
End

It 'uploads a harness batch with one aws call and keeps sessions whose uploaded size differs'
export TRACES_R2_ACCESS_KEY_ID='test-key'
export TRACES_R2_SECRET_ACCESS_KEY='test-secret'
export TRACES_R2_ENDPOINT='https://mock.r2.invalid'
export MOCK_TRUNCATED_OBJECT='bad.jsonl.zst'
pi_root="${TEST_ROOT}/pi/sessions"
mkdir -p "${pi_root}/proj-a" "${pi_root}/proj-b"
for name in proj-a/one proj-a/bad proj-b/two; do
  printf '{"type":"turn","text":"%s"}\n' "$name" >"${pi_root}/${name}.jsonl"
  touch -t 202401050000 "${pi_root}/${name}.jsonl"
done
export HARNESS_HISTORY_SPECS="pi:${pi_root}"

When run bash "$SCRIPT"
The status should be success
The stderr should include 'archived=2 pruned=2 cached=0 skipped_recent=0 skipped_held=0 failed=1'
The stderr should include 'upload/verify failed for pi/proj-a/bad.jsonl'
The path "${pi_root}/proj-a/bad.jsonl" should be file
The path "${pi_root}/proj-b" should not be exist
The contents of file "${STATE_DIR}/jsonl-uploaded.tsv" should not include 'bad.jsonl'
Assert [ "$(grep -c ' s3 cp ' "${MOCK_R2}/aws.log")" -eq 1 ]
End

It 'keeps every session when the harness upload fails'
export TRACES_R2_ACCESS_KEY_ID='test-key'
export TRACES_R2_SECRET_ACCESS_KEY='test-secret'
export TRACES_R2_ENDPOINT='https://mock.r2.invalid'
export MOCK_FAIL_UPLOAD=1
pi_root="${TEST_ROOT}/pi/sessions"
mkdir -p "${pi_root}/proj-a"
printf '{"type":"turn"}\n' >"${pi_root}/proj-a/one.jsonl"
touch -t 202401050000 "${pi_root}/proj-a/one.jsonl"
export HARNESS_HISTORY_SPECS="pi:${pi_root}"

When run bash "$SCRIPT"
The status should be success
The stderr should include 'archived=0 pruned=0 cached=0 skipped_recent=0 skipped_held=0 failed=1'
The path "${pi_root}/proj-a/one.jsonl" should be file
End

It 'archives fx v1/v2 session transcripts to R2, prunes expired session dirs, and retains v2/index.jsonl'
export TRACES_R2_ACCESS_KEY_ID='test-key'
export TRACES_R2_SECRET_ACCESS_KEY='test-secret'
export TRACES_R2_ENDPOINT='https://mock.r2.invalid'
fx_root="${TEST_ROOT}/fx/sessions"
mkdir -p "${fx_root}/legacy-1" "${fx_root}/v2/sess-a/blobs"
printf '{"type":"event","text":"fx v1"}\n' >"${fx_root}/legacy-1/events.jsonl"
printf '{"type":"event","text":"fx v2"}\n' >"${fx_root}/v2/sess-a/log.jsonl"
: >"${fx_root}/v2/sess-a/lock"
printf 'blob' >"${fx_root}/v2/sess-a/blobs/chunk1"
printf '{"id":"sess-a"}\n' >"${fx_root}/v2/index.jsonl"
touch -t 202401050000 "${fx_root}/legacy-1/events.jsonl" "${fx_root}/v2/sess-a/log.jsonl" "${fx_root}/v2/index.jsonl"

export HARNESS_HISTORY_SPECS="fx:${fx_root}"

When run bash "$SCRIPT"
The status should be success
The stderr should include 'harness-history-archive: host=testhost bucket=traces archived=3 pruned=2 cached=0 skipped_recent=0 skipped_held=0 failed=0'
The path "${MOCK_R2}/objects/traces/harness-history/testhost/fx/legacy-1/events.jsonl.zst" should be file
The path "${MOCK_R2}/objects/traces/harness-history/testhost/fx/v2/sess-a/log.jsonl.zst" should be file
The path "${MOCK_R2}/objects/traces/harness-history/testhost/fx/v2/index.jsonl.zst" should be file
The path "${fx_root}/legacy-1/events.jsonl" should not be exist
The path "${fx_root}/v2/sess-a" should not be exist
The path "${fx_root}/v2/index.jsonl" should be file
End

Describe 'Codex thread databases'
setup_threads() {
  printf 'TRACES_R2_ACCESS_KEY_ID=k\nTRACES_R2_SECRET_ACCESS_KEY=s\nTRACES_R2_ENDPOINT=https://r2.example.com\n' >"$ENV_FILE"
  THREAD_DB="${TEST_ROOT}/codex-home/thread_history_1.sqlite"
  THREAD_OBJECTS="${MOCK_R2}/objects/traces/harness-history/testhost/codex/thread-history"
  mkdir -p "$(dirname "$THREAD_DB")"
  export CODEX_THREAD_HISTORY_SPECS="codex:${THREAD_DB}"
  local now_ms="$(($(date -u '+%s') * 1000))"
  local old_ms="$((now_ms - 30 * 86400000))"
  sqlite3 "$THREAD_DB" >/dev/null <<SQL
PRAGMA auto_vacuum = 2;
PRAGMA journal_mode = WAL;
CREATE TABLE _sqlx_migrations(version BIGINT PRIMARY KEY, checksum BLOB NOT NULL);
CREATE TABLE thread_turns(thread_id TEXT NOT NULL, turn_id TEXT NOT NULL, PRIMARY KEY (thread_id, turn_id));
CREATE TABLE thread_items(thread_id TEXT NOT NULL, turn_id TEXT NOT NULL, item_id TEXT NOT NULL, rollout_ordinal INTEGER NOT NULL, created_at_ms INTEGER NOT NULL, item_json TEXT NOT NULL, PRIMARY KEY (thread_id, turn_id, item_id));
CREATE TABLE thread_history_projection_state(thread_id TEXT PRIMARY KEY, next_rollout_ordinal INTEGER NOT NULL);
CREATE TABLE thread_realtime_items(thread_id TEXT NOT NULL, item_id TEXT NOT NULL, PRIMARY KEY (thread_id, item_id));
CREATE UNIQUE INDEX idx_items ON thread_items(thread_id, rollout_ordinal);
CREATE TRIGGER cleanup AFTER DELETE ON thread_history_projection_state
BEGIN
  DELETE FROM thread_realtime_items WHERE thread_id = OLD.thread_id;
END;
INSERT INTO _sqlx_migrations VALUES (1, x'00ff');
INSERT INTO thread_turns VALUES ('old', 't1'), ('live', 't1');
INSERT INTO thread_items VALUES ('old', 't1', 'i1', 1, ${old_ms}, 'it''s old'), ('live', 't1', 'i1', 1, ${old_ms}, 'first');
INSERT INTO thread_items VALUES ('live', 't1', 'i2', 2, ${now_ms}, hex(randomblob(2000000)));
INSERT INTO thread_history_projection_state VALUES ('old', 1), ('live', 2);
INSERT INTO thread_realtime_items VALUES ('old', 'r1'), ('live', 'r1');
SQL
}
BeforeEach 'setup_threads'

dump_threads() {
  sqlite3 "$1" "SELECT 'item', thread_id, item_id FROM thread_items" "SELECT 'turn', thread_id FROM thread_turns" \
    "SELECT 'state', thread_id FROM thread_history_projection_state" "SELECT 'realtime', thread_id FROM thread_realtime_items"
}

run_and_restore() {
  bash "$SCRIPT" 2>/dev/null || return 1
  local schema='SELECT type, name, sql FROM sqlite_master ORDER BY type, name'
  zstd -q -d -o "${TEST_ROOT}/restored.sqlite" "$THREAD_OBJECTS"/*/*.sqlite.zst || return 1
  dump_threads "${TEST_ROOT}/restored.sqlite"
  sqlite3 "${TEST_ROOT}/restored.sqlite" 'SELECT version, hex(checksum) FROM _sqlx_migrations' 'PRAGMA auto_vacuum' 'PRAGMA integrity_check'
  [ "$(sqlite3 "${TEST_ROOT}/restored.sqlite" "$schema")" = "$(sqlite3 "$THREAD_DB" "$schema")" ] && echo same-schema
  [ "$(wc -c <"${TEST_ROOT}/restored.sqlite")" -lt 1000000 ] && echo small
  echo '-- source'
  dump_threads "$THREAD_DB" | grep live
}

It 'exports only the expired threads with the full schema and keeps the unexpired rows'
When call run_and_restore
The status should be success
The output should equal 'item|old|i1
turn|old
state|old
realtime|old
1|00FF
2
ok
same-schema
small
-- source
item|live|i1
item|live|i2
turn|live
state|live
realtime|live'
End

It 'uploads nothing on a second run in the same day'
# shellcheck disable=SC2329
run_twice() {
  bash "$SCRIPT" 2>/dev/null && bash "$SCRIPT" 2>/dev/null || return 1
  grep -c 's3 cp .*thread-history' "${MOCK_R2}/aws.log"
}
When call run_twice
The output should equal 1
End

It 'keeps every row when the upload fails and archives them on the next run'
fail_then_retry() {
  local before
  before="$(dump_threads "$THREAD_DB")"
  MOCK_FAIL_UPLOAD=1 bash "$SCRIPT" || return 1
  [ "$(dump_threads "$THREAD_DB")" = "$before" ] && echo kept
  [ -z "$(find "$STATE_DIR" -name 'threads-last-*')" ] && echo no-marker
  bash "$SCRIPT" 2>/dev/null || return 1
  find "$THREAD_OBJECTS" -name '*.sqlite.zst' | wc -l | tr -d ' '
}
When call fail_then_retry
The output should equal 'kept
no-marker
1'
The stderr should include 'failed to archive codex thread history; keeping local rows'
End

# Adds five expired threads of about 700 KB each, so a 1 MB batch holds two.
add_expired_threads() {
  sqlite3 "$THREAD_DB" "WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM n WHERE i < 5)
    INSERT INTO thread_items SELECT 'a' || i, 't1', 'i1', 1, 1000, hex(zeroblob(350000)) FROM n;"
}

archived_threads() {
  local object
  while IFS= read -r object; do
    zstd -q -d -f -o "${TEST_ROOT}/part.sqlite" "$object"
    sqlite3 "${TEST_ROOT}/part.sqlite" "SELECT group_concat(thread_id, ' ') FROM (SELECT thread_id FROM thread_items ORDER BY 1)"
  done < <(find "$THREAD_OBJECTS" -name '*.sqlite.zst' | sort)
}

It 'resumes after the last verified batch, oldest first, without exporting a thread twice'
resume_after_time_limit() {
  add_expired_threads
  export CODEX_THREAD_HISTORY_BATCH_MB=1
  CODEX_THREAD_HISTORY_MAX_SECONDS=0 bash "$SCRIPT" 2>/dev/null || return 1
  archived_threads
  [ -z "$(find "$STATE_DIR" -name 'threads-last-*')" ] && echo no-marker
  sleep 1
  bash "$SCRIPT" 2>/dev/null || return 1
  archived_threads
  [ -n "$(find "$STATE_DIR" -name 'threads-last-*')" ] && echo marker
  sqlite3 "$THREAD_DB" 'SELECT count(*) FROM thread_items'
}
When call resume_after_time_limit
The output should equal 'a1 a2
no-marker
a1 a2
a3 a4
a5 old
marker
8'
End

It 'exports an archived thread again only after it gained items'
grow_thread() {
  bash "$SCRIPT" 2>/dev/null || return 1
  find "$STATE_DIR" -name 'threads-last-*' -delete
  bash "$SCRIPT" 2>/dev/null || return 1
  archived_threads
  sqlite3 "$THREAD_DB" "INSERT INTO thread_items VALUES ('old', 't1', 'i2', 2, 2000, 'more')"
  find "$STATE_DIR" -name 'threads-last-*' -delete
  sleep 1
  bash "$SCRIPT" 2>/dev/null || return 1
  archived_threads
}
When call grow_thread
The output should equal 'old
old
old old'
End

It 'keeps a thread whose newest item by time is not the last one by ordinal'
sqlite3 "$THREAD_DB" "INSERT INTO thread_items VALUES ('live', 't1', 'i3', 3, 1000, 'late')"
When run bash "$SCRIPT"
The status should be success
The stderr should include 'label=codex pending=2 checked=2 batches=1 complete=1'
The contents of file "${STATE_DIR}/threads-uploaded-codex.tsv" should equal "old	1"
End

It 'skips the export when free disk is too low'
export CODEX_THREAD_HISTORY_MIN_FREE_MB=1000000000
When run bash "$SCRIPT"
The status should be success
The stderr should include 'too little free disk to export codex threads'
The path "$THREAD_OBJECTS" should not be exist
The path "${STATE_DIR}/threads-uploaded-codex.tsv" should not be exist
End

It 'removes its staging directory and records nothing when terminated during an upload'
terminate_during_upload() {
  mv "$MOCK_BIN/aws" "$MOCK_BIN/aws-real"
  cat >"$MOCK_BIN/aws" <<'EOF'
#!/usr/bin/env bash
touch "${MOCK_R2_STORE}/uploading"
exec sleep 30
EOF
  chmod +x "$MOCK_BIN/aws"
  # Job control gives the script its own process group, like a service manager.
  set -m
  bash "$SCRIPT" 2>/dev/null &
  local pid=$! tries=0
  set +m
  while [ ! -e "${MOCK_R2}/uploading" ] && [ "$tries" -lt 100 ]; do
    sleep 0.1
    tries=$((tries + 1))
  done
  find "$TMP_STAGE_ROOT" -name '*.sqlite.zst' | wc -l | tr -d ' '
  kill -TERM -- "-$pid"
  wait "$pid"
  echo "status=$?"
  find "$TMP_STAGE_ROOT" -mindepth 1 | wc -l | tr -d ' '
  find "$STATE_DIR" -name 'threads-*' | wc -l | tr -d ' '
}
When call terminate_during_upload
The output should equal '1
status=143
0
0'
End
End
End
