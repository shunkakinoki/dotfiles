#!/usr/bin/env bash
# shellcheck disable=SC2329,SC2016

Describe 'cliproxyapi backup scripts'
SCRIPTS_DIR="$PWD/home-manager/services/cliproxyapi/scripts"
NIX_MODULE="$PWD/home-manager/services/cliproxyapi/default.nix"

# Preprocess scripts once at describe-time
__PREPROCESSED_DIR=$(mktemp -d)
__COMMON_SCRIPT="$__PREPROCESSED_DIR/common.sh"
__HYDRATE_SCRIPT="$__PREPROCESSED_DIR/hydrate.sh"
__BACKUP_SCRIPT="$__PREPROCESSED_DIR/backup.sh"

# Preprocess common.sh
sed \
  -e 's|@aws@|aws|g' \
  -e 's|@sqlite3@|sqlite3|g' \
  -e 's|@tar@|tar|g' \
  -e 's|@pigz@|gzip|g' \
  -e 's|@objectstore_enabled@|true|g' \
  -e 's|@objectstore_prefix@||g' \
  "$SCRIPTS_DIR/common.sh" >"$__COMMON_SCRIPT"
chmod +x "$__COMMON_SCRIPT"

# Preprocess hydrate.sh
sed \
  -e 's|@common@|'"$__COMMON_SCRIPT"'|g' \
  "$SCRIPTS_DIR/hydrate.sh" >"$__HYDRATE_SCRIPT"
chmod +x "$__HYDRATE_SCRIPT"

# Preprocess backup.sh
sed \
  -e 's|@common@|'"$__COMMON_SCRIPT"'|g' \
  "$SCRIPTS_DIR/backup.sh" >"$__BACKUP_SCRIPT"
chmod +x "$__BACKUP_SCRIPT"

__BACKUP_CHECK_SCRIPT="$__PREPROCESSED_DIR/backup-check.sh"
sed \
  -e 's|@common@|'"$__COMMON_SCRIPT"'|g' \
  "$SCRIPTS_DIR/backup-check.sh" >"$__BACKUP_CHECK_SCRIPT"
chmod +x "$__BACKUP_CHECK_SCRIPT"

Describe 'hydrate.sh'

setup() {
  mock_bin_setup aws
  TEMP_HOME=$(mktemp -d)
  mkdir -p "$TEMP_HOME/.cli-proxy-api/objectstore/auths"
  mkdir -p "$TEMP_HOME/dotfiles"

  # Create .env with test credentials
  cat >"$TEMP_HOME/dotfiles/.env" <<'ENV'
OBJECTSTORE_ACCESS_KEY=test_key
OBJECTSTORE_SECRET_KEY=test_secret
OBJECTSTORE_ENDPOINT=https://test.endpoint.com
ENV

  unset OBJECTSTORE_ACCESS_KEY
  unset OBJECTSTORE_SECRET_KEY
  unset OBJECTSTORE_ENDPOINT
}

cleanup() {
  rm -rf "$TEMP_HOME"
  mock_bin_cleanup
}

Before 'setup'
After 'cleanup'

It 'pulls from the configured S3 auth path'
When run bash -c 'HOME="'"$TEMP_HOME"'" bash "'"$__HYDRATE_SCRIPT"'" 2>&1; status=$?; cat "$MOCK_LOG" 2>/dev/null || true; exit "$status"'
The status should be success
The output should include 's3://cliproxyapi/auths/'
End

It 'uses OBJECTSTORE_BUCKET for hydrate paths'
cat >"$TEMP_HOME/dotfiles/.env" <<'ENV'
OBJECTSTORE_ACCESS_KEY=test_key
OBJECTSTORE_SECRET_KEY=test_secret
OBJECTSTORE_ENDPOINT=https://test.endpoint.com
OBJECTSTORE_BUCKET=custom-bucket
ENV
When run bash -c 'HOME="'"$TEMP_HOME"'" bash "'"$__HYDRATE_SCRIPT"'" 2>&1; status=$?; cat "$MOCK_LOG" 2>/dev/null || true; exit "$status"'
The status should be success
The output should include 's3://custom-bucket/auths/'
End

It 'mirrors under the host key prefix'
sed -e 's|@aws@|aws|g' -e 's|@objectstore_enabled@|true|g' -e 's|@objectstore_prefix@|beskar/|g' \
  "$SCRIPTS_DIR/common.sh" >"$TEMP_HOME/common-prefixed.sh"
sed -e 's|'"$__COMMON_SCRIPT"'|'"$TEMP_HOME/common-prefixed.sh"'|g' "$__HYDRATE_SCRIPT" >"$TEMP_HOME/hydrate-prefixed.sh"
When run bash -c 'HOME="'"$TEMP_HOME"'" bash "'"$TEMP_HOME/hydrate-prefixed.sh"'" 2>&1; status=$?; cat "$MOCK_LOG" 2>/dev/null || true; exit "$status"'
The status should be success
The output should include 's3://cliproxyapi/beskar/auths/'
End

It 'leaves a populated auth cache untouched'
echo '{}' >"$TEMP_HOME/.cli-proxy-api/objectstore/auths/claude-test.json"
When run bash -c 'HOME="'"$TEMP_HOME"'" bash "'"$__HYDRATE_SCRIPT"'" 2>&1; status=$?; cat "$MOCK_LOG" 2>/dev/null || true; exit "$status"'
The status should be success
The output should not include 's3 sync'
End

It 'skips when credentials are missing'
rm -f "$TEMP_HOME/dotfiles/.env"
When run bash -c 'HOME="'"$TEMP_HOME"'" bash "'"$__HYDRATE_SCRIPT"'" 2>&1'
The status should be success
The output should include 'Missing S3 credentials'
End
End

# Object store double for the archive promotion. The hourly object answers with
# S3_SOURCE_SIZE, the latest object with S3_LATEST_SIZE.
mock_object_store() {
  cat >"$MOCK_BIN/aws" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
printf '%s\n' "aws $*" >>"$MOCK_LOG"
source_size="${S3_SOURCE_SIZE:-1024}"

fail() {
  echo "An error occurred ($1) when calling $OBJECTSTORE_ENDPOINT/$OBJECTSTORE_BUCKET" >&2
  exit 254
}

[ "$1" = "s3api" ] || exit 0
shift
case "$*" in
  head-object*/analytics-backup.tar.gz*)
    printf '%s\t"latest"\tapplication/x-tar\n' "${S3_LATEST_SIZE:-$source_size}"
    ;;
  head-object*)
    etag=original
    if [ -n "${S3_CHANGE_SOURCE:-}" ] && grep -q 'upload-part-copy' "$MOCK_LOG"; then
      etag=replaced
    fi
    printf '%s\t"%s"\tapplication/x-tar\n' "$source_size" "$etag"
    ;;
  create-multipart-upload*)
    [ -z "${S3_FAIL_CREATE:-}" ] || fail AccessDenied
    echo upload-1
    ;;
  upload-part-copy*)
    request="$*"
    part="${request#*--part-number=}"
    part="${part%% *}"
    [ "$part" != "${S3_FAIL_PART:-}" ] || fail InternalError
    if [ "$part" = "${S3_HANG_PART:-}" ]; then
      touch "$S3_HANGING"
      exec sleep 30
    fi
    printf '"part-%s"\n' "$part"
    ;;
  complete-multipart-upload*)
    [ -z "${S3_FAIL_COMPLETE:-}" ] || fail InternalError
    ;;
  abort-multipart-upload*)
    if [ -n "${S3_HANG_PART:-}" ]; then
      sleep 1
      echo 'aws s3api abort-multipart-upload finished' >>"$MOCK_LOG"
    fi
    ;;
esac
EOF
  chmod +x "$MOCK_BIN/aws"
}

Describe 'backup.sh'

setup() {
  mock_bin_setup aws
  mock_object_store
  # The analytics snapshot pauses the manager so the WAL can be truncated.
  # Default to "not running" so a spec host never touches a real unit.
  cat >"$MOCK_BIN/systemctl" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
: "${MOCK_LOG:?MOCK_LOG must be set}"
printf '%s\n' "$0 $*" >>"$MOCK_LOG"
case "$*" in
  *is-active*)
    [ "${MANAGER_ACTIVE:-0}" = "1" ]
    ;;
esac
exit 0
EOF
  chmod +x "$MOCK_BIN/systemctl"
  cat >"$MOCK_BIN/sqlite3" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
: "${MOCK_LOG:?MOCK_LOG must be set}"
printf '%s\n' "$0 $*" >>"$MOCK_LOG"

command="${*: -1}"
case "$command" in
  'PRAGMA wal_checkpoint(TRUNCATE);')
    printf '%s\n' "${SQLITE_CHECKPOINT_RESULT:-0|0|0}"
    ;;
esac
EOF
  chmod +x "$MOCK_BIN/sqlite3"
  TEMP_HOME=$(mktemp -d)
  mkdir -p "$TEMP_HOME/.cli-proxy-api/objectstore/auths"
  mkdir -p "$TEMP_HOME/dotfiles"

  # Create .env with test credentials
  cat >"$TEMP_HOME/dotfiles/.env" <<'ENV'
OBJECTSTORE_ACCESS_KEY=test_key
OBJECTSTORE_SECRET_KEY=test_secret
OBJECTSTORE_ENDPOINT=https://test.endpoint.com
ENV

  unset OBJECTSTORE_ACCESS_KEY
  unset OBJECTSTORE_SECRET_KEY
  unset OBJECTSTORE_ENDPOINT
}

seed_manager_data() {
  mkdir -p "$TEMP_HOME/.cpa-manager-plus"
  touch "$TEMP_HOME/.cpa-manager-plus/usage.sqlite"
  touch "$TEMP_HOME/.cpa-manager-plus/data.key"
}

cleanup() {
  rm -rf "$TEMP_HOME"
  mock_bin_cleanup
}

Before 'setup'
After 'cleanup'

It 'skips when auth directory is empty'
When run bash -c 'HOME="'"$TEMP_HOME"'" bash "'"$__BACKUP_SCRIPT"'" auth 2>&1'
The status should be success
The output should include 'No auth files to backup'
End

It 'pushes to S3 when auth files exist'
touch "$TEMP_HOME/.cli-proxy-api/objectstore/auths/test-auth.json"
When run bash -c 'HOME="'"$TEMP_HOME"'" bash "'"$__BACKUP_SCRIPT"'" auth 2>&1; status=$?; cat "$MOCK_LOG" 2>/dev/null || true; exit "$status"'
The status should be success
The output should include 's3://cliproxyapi/auths/'
End

It 'hands container-owned auth files back to the backup user before syncing'
touch "$TEMP_HOME/.cli-proxy-api/objectstore/auths/test-auth.json"
cat >"$MOCK_BIN/docker" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "docker $*" >>"$MOCK_LOG"
EOF
chmod +x "$MOCK_BIN/docker"
When run bash -c 'HOME="'"$TEMP_HOME"'" bash "'"$__BACKUP_SCRIPT"'" auth 2>&1; status=$?; cat "$MOCK_LOG" 2>/dev/null || true; exit "$status"'
The status should be success
The output should include 'docker exec cliproxyapi find /root/.cli-proxy-api/objectstore/auths'
The output should include "! -uid $(id -u)"
The output should include "-exec chown $(id -u):$(id -g)"
End

It 'uses OBJECTSTORE_BUCKET for backup paths'
cat >"$TEMP_HOME/dotfiles/.env" <<'ENV'
OBJECTSTORE_ACCESS_KEY=test_key
OBJECTSTORE_SECRET_KEY=test_secret
OBJECTSTORE_ENDPOINT=https://test.endpoint.com
OBJECTSTORE_BUCKET=custom-bucket
ENV
touch "$TEMP_HOME/.cli-proxy-api/objectstore/auths/test-auth.json"
When run bash -c 'HOME="'"$TEMP_HOME"'" bash "'"$__BACKUP_SCRIPT"'" auth 2>&1; status=$?; cat "$MOCK_LOG" 2>/dev/null || true; exit "$status"'
The status should be success
The output should include 's3://custom-bucket/auths/'
End

It 'leaves the analytics database alone in auth mode'
touch "$TEMP_HOME/.cli-proxy-api/objectstore/auths/test-auth.json"
seed_manager_data
When run bash -c 'HOME="'"$TEMP_HOME"'" bash "'"$__BACKUP_SCRIPT"'" auth 2>&1; status=$?; cat "$MOCK_LOG" 2>/dev/null || true; exit "$status"'
The status should be success
The output should include 's3://cliproxyapi/auths/'
The output should not include 'CPA Manager Plus analytics'
The output should not include 'PRAGMA wal_checkpoint'
The output should not include 'cpa-manager-plus/'
End

It 'defaults to auth mode so a stray invocation cannot copy the analytics database'
touch "$TEMP_HOME/.cli-proxy-api/objectstore/auths/test-auth.json"
seed_manager_data
When run bash -c 'HOME="'"$TEMP_HOME"'" bash "'"$__BACKUP_SCRIPT"'" 2>&1; status=$?; cat "$MOCK_LOG" 2>/dev/null || true; exit "$status"'
The status should be success
The output should include 's3://cliproxyapi/auths/'
The output should not include 'cpa-manager-plus/'
End

It 'rejects an unknown mode'
When run bash -c 'HOME="'"$TEMP_HOME"'" bash "'"$__BACKUP_SCRIPT"'" hourly 2>&1'
The status should eq 2
The output should include 'usage: backup.sh [auth|full]'
End

It 'uploads a consistent CPA Manager Plus archive in full mode'
seed_manager_data
When run bash -c 'HOME="'"$TEMP_HOME"'" bash "'"$__BACKUP_SCRIPT"'" full 2>&1; status=$?; cat "$MOCK_LOG" 2>/dev/null || true; exit "$status"'
The status should be success
The output should include 'PRAGMA incremental_vacuum;'
The output should include 'PRAGMA wal_checkpoint(TRUNCATE);'
The output should match pattern '*aws s3 cp*--only-show-errors */cpa-manager-plus-backup.*/analytics-backup.tar.gz s3://cliproxyapi/cpa-manager-plus/analytics-backup-??.tar.gz*'
The output should include 'cpa-manager-plus/analytics-backup.tar.gz'
End

It 'pauses the manager so the WAL can be truncated, then brings it back'
seed_manager_data
When run bash -c 'HOME="'"$TEMP_HOME"'" MANAGER_ACTIVE=1 bash "'"$__BACKUP_SCRIPT"'" full 2>&1; status=$?; cat "$MOCK_LOG" 2>/dev/null || true; exit "$status"'
The status should be success
The output should include 'systemctl --user stop cpa-manager-plus.service'
The output should include 'systemctl --user start cpa-manager-plus.service'
The output should include 'PRAGMA wal_checkpoint(TRUNCATE);'
End

It 'brings the manager back when the paused archive runs too long'
seed_manager_data
cat >"$MOCK_BIN/tar" <<'EOF'
#!/usr/bin/env bash
exec sleep 30
EOF
chmod +x "$MOCK_BIN/tar"
When run bash -c 'HOME="'"$TEMP_HOME"'" MANAGER_ACTIVE=1 CLIPROXY_BACKUP_COPY_TIMEOUT=1 bash "'"$__BACKUP_SCRIPT"'" full 2>&1; status=$?; cat "$MOCK_LOG" 2>/dev/null || true; exit "$status"'
The status should be failure
The output should include 'database archive failed or exceeded 1'
The output should include 'systemctl --user start cpa-manager-plus.service'
The output should not include 's3://cliproxyapi/cpa-manager-plus/'
End

It 'stages the analytics snapshot on disk instead of the /tmp tmpfs'
When run bash -c "sed -n '/systemd.user.services.cliproxyapi-backup =/,/^  };/p' '$NIX_MODULE'"
The status should be success
The output should include 'CLIPROXY_BACKUP_STAGING_DIR=%h/.local/state/cliproxyapi-backup'
End

It 'leaves a stopped manager stopped'
seed_manager_data
When run bash -c 'HOME="'"$TEMP_HOME"'" MANAGER_ACTIVE=0 bash "'"$__BACKUP_SCRIPT"'" full 2>&1; status=$?; cat "$MOCK_LOG" 2>/dev/null || true; exit "$status"'
The status should be success
The output should not include 'systemctl --user start'
End

It 'promotes the archive with the low-level S3 copy API'
seed_manager_data
When run bash -c 'HOME="'"$TEMP_HOME"'" bash "'"$__BACKUP_SCRIPT"'" full 2>&1; status=$?; cat "$MOCK_LOG" 2>/dev/null || true; exit "$status"'
The status should be success
The output should match pattern '*aws s3 cp*--only-show-errors */analytics-backup.tar.gz s3://cliproxyapi/cpa-manager-plus/analytics-backup-??.tar.gz*'
The output should match pattern '*aws s3api copy-object*--bucket=cliproxyapi*--key=cpa-manager-plus/analytics-backup.tar.gz*--copy-source=cliproxyapi/cpa-manager-plus/analytics-backup-??.tar.gz*'
End

It 'stages the snapshot where the caller asks'
seed_manager_data
STAGING_DIR="$TEMP_HOME/staging"
When run bash -c 'HOME="'"$TEMP_HOME"'" CLIPROXY_BACKUP_STAGING_DIR="'"$STAGING_DIR"'" bash "'"$__BACKUP_SCRIPT"'" full 2>&1; status=$?; cat "$MOCK_LOG" 2>/dev/null || true; exit "$status"'
The status should be success
The output should include "$STAGING_DIR/cpa-manager-plus-backup."
End

It 'removes the staging directory when terminated mid-snapshot'
seed_manager_data
STAGING_DIR="$TEMP_HOME/staging"
mkdir -p "$STAGING_DIR"
cat >"$MOCK_BIN/sqlite3" <<'EOF'
#!/usr/bin/env bash
touch "$SQLITE_STARTED"
exec sleep 30
EOF
chmod +x "$MOCK_BIN/sqlite3"
# Mirror a systemd start timeout: SIGTERM the whole process group, then
# SIGKILL whatever is left once the main process has exited.
When run bash -c 'set -m; export HOME="'"$TEMP_HOME"'" CLIPROXY_BACKUP_STAGING_DIR="'"$STAGING_DIR"'" SQLITE_STARTED="'"$TEMP_HOME"'/started"; bash "'"$__BACKUP_SCRIPT"'" full >/dev/null 2>&1 & pid=$!; for _ in $(seq 100); do [ -f "$SQLITE_STARTED" ] && break; sleep 0.1; done; kill -TERM -- "-$pid"; { wait "$pid"; } 2>/dev/null; status=$?; kill -KILL -- "-$pid" 2>/dev/null; ls -A "'"$STAGING_DIR"'"; exit "$status"'
The status should eq 143
The output should eq ''
End

It 'aborts the multipart copy when terminated during a part'
seed_manager_data
# Same systemd stop sequence as above: the abort must finish before the main
# process exits, because whatever is left then gets SIGKILL.
When run bash -c 'set -m; export HOME="'"$TEMP_HOME"'" S3_SOURCE_SIZE=8000000000 S3_HANG_PART=2 S3_HANGING="'"$TEMP_HOME"'/hanging"; bash "'"$__BACKUP_SCRIPT"'" full >/dev/null 2>&1 & pid=$!; for _ in $(seq 100); do [ -f "$S3_HANGING" ] && break; sleep 0.1; done; kill -TERM -- "-$pid"; { wait "$pid"; } 2>/dev/null; status=$?; kill -KILL -- "-$pid" 2>/dev/null; cat "$MOCK_LOG"; exit "$status"'
The status should eq 143
The output should include 'aws s3api abort-multipart-upload finished'
The output should not include 'aws s3api complete-multipart-upload'
End

It 'fails closed and skips analytics uploads when the WAL checkpoint is busy'
seed_manager_data
When run bash -c 'HOME="'"$TEMP_HOME"'" MANAGER_ACTIVE=1 SQLITE_CHECKPOINT_RESULT="1|5|3" bash "'"$__BACKUP_SCRIPT"'" full 2>&1; status=$?; cat "$MOCK_LOG" 2>/dev/null || true; exit "$status"'
The status should be failure
The output should include 'WAL checkpoint did not complete (1|5|3)'
The output should include 'systemctl --user start cpa-manager-plus.service'
The output should not include 's3://cliproxyapi/cpa-manager-plus/'
End

It 'archives the database and data key together'
seed_manager_data
printf 'sqlite-bytes' >"$TEMP_HOME/.cpa-manager-plus/usage.sqlite"
printf 'key-bytes' >"$TEMP_HOME/.cpa-manager-plus/data.key"
cat >"$MOCK_BIN/aws" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "aws $*" >>"$MOCK_LOG"
if [ "$1 $2" = "s3 cp" ] && [ -f "${*: -2:1}" ]; then
  tar -tzf "${*: -2:1}" >>"$MOCK_LOG"
fi
if [ "$1 $2" = "s3api head-object" ]; then
  printf '1024\t"etag"\tapplication/x-tar\n'
fi
EOF
chmod +x "$MOCK_BIN/aws"
When run bash -c 'HOME="'"$TEMP_HOME"'" bash "'"$__BACKUP_SCRIPT"'" full 2>&1; status=$?; cat "$MOCK_LOG" 2>/dev/null || true; exit "$status"'
The status should be success
The output should include 'usage.sqlite'
The output should include 'data.key'
End

It 'skips when credentials are missing'
rm -f "$TEMP_HOME/dotfiles/.env"
touch "$TEMP_HOME/.cli-proxy-api/objectstore/auths/test-auth.json"
When run bash -c 'HOME="'"$TEMP_HOME"'" bash "'"$__BACKUP_SCRIPT"'" full 2>&1'
The status should be success
The output should include 'Missing S3 credentials'
End
End

Describe 'cliproxy_promote_manager_backup'
setup() {
  mock_bin_setup aws
  mock_object_store
  export OBJECTSTORE_ACCESS_KEY=test_key
  export OBJECTSTORE_SECRET_KEY=test_secret
  export OBJECTSTORE_ENDPOINT=https://test.endpoint.com
  export OBJECTSTORE_BUCKET=cliproxyapi
  export OBJECTSTORE_PREFIX=''
}

cleanup() {
  mock_bin_cleanup
  unset S3_SOURCE_SIZE S3_LATEST_SIZE S3_CHANGE_SOURCE S3_FAIL_CREATE S3_FAIL_PART S3_FAIL_COMPLETE
}

run_promote() {
  bash -c '. "'"$__COMMON_SCRIPT"'" && cliproxy_promote_manager_backup analytics-backup-04.tar.gz' 2>&1
}

requests() { grep -c "aws s3api $1 " "$MOCK_LOG" || true; }
single_copies() { requests copy-object; }
uploads_created() { requests create-multipart-upload; }
parts_copied() { requests upload-part-copy; }
uploads_completed() { requests complete-multipart-upload; }
uploads_aborted() { requests abort-multipart-upload; }

part_ranges() {
  sed -n 's/.*--part-number=\([0-9]*\).*--copy-source-range=\([^ ]*\).*/\1 \2/p' "$MOCK_LOG"
}

Before 'setup'
After 'cleanup'

It 'copies an object at the single-request limit in one request'
export S3_SOURCE_SIZE=5363466240
When call run_promote
The status should be success
The output should eq ''
The result of function single_copies should eq 1
The result of function uploads_created should eq 0
End

It 'copies a larger object in equal ranged parts with a shorter last part'
export S3_SOURCE_SIZE=5363466241
When call run_promote
The status should be success
The output should eq ''
The result of function single_copies should eq 0
The result of function part_ranges should eq '1 bytes=0-1073741823
2 bytes=1073741824-2147483647
3 bytes=2147483648-3221225471
4 bytes=3221225472-4294967295
5 bytes=4294967296-5363466240'
The contents of file "$MOCK_LOG" should include '--content-type=application/x-tar'
The contents of file "$MOCK_LOG" should include '{"PartNumber":1,"ETag":"\"part-1\""},{"PartNumber":2,"ETag":"\"part-2\""}'
The contents of file "$MOCK_LOG" should include '{"PartNumber":5,"ETag":"\"part-5\""}]}'
The result of function uploads_completed should eq 1
The result of function uploads_aborted should eq 0
End

It 'emits no empty trailing part when the size is a multiple of the part size'
export S3_SOURCE_SIZE=6442450944
When call run_promote
The status should be success
The result of function parts_copied should eq 6
The contents of file "$MOCK_LOG" should include 'bytes=5368709120-6442450943'
End

It 'aborts without completing when a part fails and prints only the error code'
export S3_SOURCE_SIZE=8000000000 S3_FAIL_PART=3
When call run_promote
The status should be failure
The output should include 'upload-part-copy failed (InternalError)'
The output should not include 'test.endpoint.com'
The output should not include 'cliproxyapi'
The result of function parts_copied should eq 3
The result of function uploads_completed should eq 0
The result of function uploads_aborted should eq 1
The contents of file "$MOCK_LOG" should include '--upload-id=upload-1'
End

It 'aborts without completing when the source changes during the copy'
export S3_SOURCE_SIZE=8000000000 S3_CHANGE_SOURCE=1
When call run_promote
The status should be failure
The output should include 'changed during the copy'
The result of function uploads_completed should eq 0
The result of function uploads_aborted should eq 1
End

It 'aborts when completing fails'
export S3_SOURCE_SIZE=8000000000 S3_FAIL_COMPLETE=1
When call run_promote
The status should be failure
The output should include 'complete-multipart-upload failed (InternalError)'
The result of function uploads_aborted should eq 1
End

It 'copies nothing when the upload cannot be created'
export S3_SOURCE_SIZE=8000000000 S3_FAIL_CREATE=1
When call run_promote
The status should be failure
The output should include 'create-multipart-upload failed (AccessDenied)'
The result of function parts_copied should eq 0
The result of function uploads_aborted should eq 0
End

It 'fails when the latest archive differs in size after a multipart copy'
export S3_SOURCE_SIZE=8000000000 S3_LATEST_SIZE=7999999999
When call run_promote
The status should be failure
The output should include 'size mismatch'
The result of function uploads_completed should eq 1
End

It 'fails when the latest archive differs in size after a single copy'
export S3_SOURCE_SIZE=1024 S3_LATEST_SIZE=1023
When call run_promote
The status should be failure
The output should include 'size mismatch'
The result of function single_copies should eq 1
End
End

Describe 'cliproxy_sync_manager_archives'
setup() {
  mock_bin_setup aws
  TEMP_HOME=$(mktemp -d)
  DATA_DIR="$TEMP_HOME/.cpa-manager-plus"
  mkdir -p "$DATA_DIR/usage-archives"
  export OBJECTSTORE_ACCESS_KEY=test_key
  export OBJECTSTORE_SECRET_KEY=test_secret
  export OBJECTSTORE_ENDPOINT=https://test.endpoint.com
  export OBJECTSTORE_BUCKET=cliproxyapi
  export OBJECTSTORE_PREFIX=''
}

cleanup() {
  rm -rf "$TEMP_HOME"
  mock_bin_cleanup
}

no_sqlite() { ! command -v sqlite3 >/dev/null; }

seed_archive_db() {
  sqlite3 "$DATA_DIR/usage.sqlite" <<'SQL'
CREATE TABLE usage_archive_runs (
  id text primary key,
  status text not null,
  manifest_file text
);
SQL
}

run_sync() {
  bash -c '. "'"$__COMMON_SCRIPT"'" && cliproxy_sync_manager_archives "'"$DATA_DIR"'"' 2>&1
  status=$?
  cat "$MOCK_LOG" 2>/dev/null || true
  return "$status"
}

Before 'setup'
After 'cleanup'

It 'keeps in-progress, failed, and manifest-less runs untouched even when segments are old'
Skip if 'sqlite3 is not installed' no_sqlite
seed_archive_db
sqlite3 "$DATA_DIR/usage.sqlite" <<'SQL'
INSERT INTO usage_archive_runs (id, status, manifest_file) VALUES
  ('run-archiving', 'archiving', NULL),
  ('run-failed', 'failed', 'manifest.json'),
  ('run-no-manifest', 'completed', 'manifest.json');
SQL
mkdir -p \
  "$DATA_DIR/usage-archives/run-archiving" \
  "$DATA_DIR/usage-archives/run-failed" \
  "$DATA_DIR/usage-archives/run-no-manifest" \
  "$DATA_DIR/usage-archives/run-unknown"
touch -t 202001010000 \
  "$DATA_DIR/usage-archives/run-archiving/segment-000001.jsonl.gz" \
  "$DATA_DIR/usage-archives/run-failed/segment-000001.jsonl.gz" \
  "$DATA_DIR/usage-archives/run-failed/manifest.json" \
  "$DATA_DIR/usage-archives/run-no-manifest/segment-000001.jsonl.gz" \
  "$DATA_DIR/usage-archives/run-unknown/segment-000001.jsonl.gz" \
  "$DATA_DIR/usage-archives/run-unknown/manifest.json"
When call run_sync
The status should be success
The output should eq ''
The path "$DATA_DIR/usage-archives/run-archiving/segment-000001.jsonl.gz" should be file
The path "$DATA_DIR/usage-archives/run-failed/segment-000001.jsonl.gz" should be file
The path "$DATA_DIR/usage-archives/run-no-manifest/segment-000001.jsonl.gz" should be file
The path "$DATA_DIR/usage-archives/run-unknown/segment-000001.jsonl.gz" should be file
End

It 'uploads and removes segments then manifest only for completed runs with a finalized manifest'
Skip if 'sqlite3 is not installed' no_sqlite
seed_archive_db
sqlite3 "$DATA_DIR/usage.sqlite" <<'SQL'
INSERT INTO usage_archive_runs (id, status, manifest_file) VALUES
  ('run-done', 'completed', '/data/usage-archives/run-done/manifest.json'),
  ('run-live', 'archiving', NULL);
SQL
mkdir -p "$DATA_DIR/usage-archives/run-done" "$DATA_DIR/usage-archives/run-live"
printf 'seg' >"$DATA_DIR/usage-archives/run-done/segment-000001.jsonl.gz"
printf '{}' >"$DATA_DIR/usage-archives/run-done/manifest.json"
printf 'live' >"$DATA_DIR/usage-archives/run-live/segment-000001.jsonl.gz"
When call run_sync
The status should be success
The output should include 's3://cliproxyapi/cpa-manager-plus/usage-archives/run-done/segment-000001.jsonl.gz'
The output should include 's3://cliproxyapi/cpa-manager-plus/usage-archives/run-done/manifest.json'
The output should not include 'run-live'
The path "$DATA_DIR/usage-archives/run-done" should not be exist
The path "$DATA_DIR/usage-archives/run-live/segment-000001.jsonl.gz" should be file
End

It 'fails safely without deleting when sqlite3 cannot read usage_archive_runs'
cat >"$MOCK_BIN/sqlite3" <<'EOF'
#!/usr/bin/env bash
exit 1
EOF
chmod +x "$MOCK_BIN/sqlite3"
touch "$DATA_DIR/usage.sqlite"
mkdir -p "$DATA_DIR/usage-archives/run-done"
printf 'seg' >"$DATA_DIR/usage-archives/run-done/segment-000001.jsonl.gz"
printf '{}' >"$DATA_DIR/usage-archives/run-done/manifest.json"
When call run_sync
The status should be success
The output should eq ''
The path "$DATA_DIR/usage-archives/run-done/segment-000001.jsonl.gz" should be file
The path "$DATA_DIR/usage-archives/run-done/manifest.json" should be file
End
End

Describe 'backup-check.sh'
setup() {
  mock_bin_setup systemctl
  S3_DIR=$(mktemp -d)
  export S3_DIR
  cat >"$MOCK_BIN/aws" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "aws $*" >>"$MOCK_LOG"
for arg in "$@"; do
  case "$arg" in
    s3://*) object="${arg##*/}" ;;
  esac
done
[ -f "$S3_DIR/$object" ] || exit 1
cat "$S3_DIR/$object"
EOF
  chmod +x "$MOCK_BIN/aws"
  cat >"$MOCK_BIN/systemctl" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "systemctl $*" >>"$MOCK_LOG"
if [ -n "${SYSTEMCTL_ERROR:-}" ]; then
  echo "$SYSTEMCTL_ERROR" >&2
  exit 1
fi
if [ "${*: -1}" = "${FAILED_UNIT:-}" ]; then
  echo failed
else
  echo active
fi
EOF
  chmod +x "$MOCK_BIN/systemctl"
  cat >"$MOCK_BIN/notify" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "notify $1 | $2" >>"$MOCK_LOG"
EOF
  chmod +x "$MOCK_BIN/notify"
  TEMP_HOME=$(mktemp -d)
  AUTH="$TEMP_HOME/.cli-proxy-api/objectstore/auths"
  mkdir -p "$AUTH" "$TEMP_HOME/dotfiles"
  cat >"$TEMP_HOME/dotfiles/.env" <<'ENV'
OBJECTSTORE_ACCESS_KEY=test_key
OBJECTSTORE_SECRET_KEY=test_secret
OBJECTSTORE_ENDPOINT=https://test.endpoint.com
ENV
  unset OBJECTSTORE_ACCESS_KEY OBJECTSTORE_SECRET_KEY OBJECTSTORE_ENDPOINT
}

cleanup() {
  rm -rf "$TEMP_HOME" "$S3_DIR"
  mock_bin_cleanup
}

seed_auth() {
  printf '%s' "$2" >"$AUTH/$1"
  touch -t 202601010000 "$AUTH/$1"
}

run_check() {
  bash -c 'HOME="'"$TEMP_HOME"'" CLIPROXY_NOTIFY="'"$MOCK_BIN"'/notify" bash "'"$__BACKUP_CHECK_SCRIPT"'" 2>&1; status=$?; cat "$MOCK_LOG"; exit "$status"'
}

Before 'setup'
After 'cleanup'

It 'passes when every settled auth file matches S3'
seed_auth a.json live
printf '%s' live >"$S3_DIR/a.json"
When call run_check
The status should be success
The output should include 'S3 auth backup is current'
The output should not include 'notify'
End

It 'alerts when the S3 copy differs'
seed_auth a.json live
printf '%s' revoked >"$S3_DIR/a.json"
When call run_check
The status should be failure
The output should include 'notify cliproxy S3 backup stale | a.json: S3 copy differs'
End

It 'alerts when a file never reached S3'
seed_auth a.json live
When call run_check
The status should be failure
The output should include 'a.json: missing from S3'
End

It 'gives freshly written files time to upload'
printf '%s' live >"$AUTH/a.json"
When call run_check
The status should be success
The output should include 'S3 auth backup is current'
End

It 'alerts when a backup unit has failed'
FAILED_UNIT=cliproxyapi-backup-auth.path
export FAILED_UNIT
When call run_check
The status should be failure
The output should include 'cliproxyapi-backup-auth.path failed'
End

It 'alerts when systemd cannot be queried instead of assuming units are healthy'
SYSTEMCTL_ERROR='Failed to connect to user scope bus'
export SYSTEMCTL_ERROR
When call run_check
The status should be failure
The output should include 'cliproxyapi-backup.service: cannot query systemd: Failed to connect to user scope bus'
End

It 'never downloads into the auth directory'
seed_auth a.json live
printf '%s' revoked >"$S3_DIR/a.json"
When call run_check
The status should be failure
The output should not include 's3 sync'
The output should include 's3://cliproxyapi/auths/a.json -'
The contents of file "$AUTH/a.json" should equal 'live'
End
End

Describe 'backup scheduling'
It 'keeps the auth backup running through token refresh bursts'
When run bash -c "sed -n '/systemd.user.services.cliproxyapi-backup-auth =/,/^    };/p' '$NIX_MODULE'; sed -n '/systemd.user.timers.cliproxyapi-backup-auth =/,/^    };/p' '$NIX_MODULE'"
The status should be success
The output should include 'StartLimitIntervalSec = 0;'
The output should include 'OnUnitActiveSec = "15min"'
The output should include 'pkgs.docker'
End

It 'runs the drift check hourly on kyber only'
When run bash -c "sed -n '/systemd.user.timers.cliproxyapi-backup-check =/,/^    };/p' '$NIX_MODULE'; grep 'cliproxyapi-backup-check = lib.mkIf objectstoreEnabled' '$NIX_MODULE'"
The status should be success
The output should include 'OnCalendar = "*:30"'
The output should include 'Unit = "cliproxyapi-backup-check.service"'
The output should include 'systemd.user.services.cliproxyapi-backup-check = lib.mkIf objectstoreEnabled'
The output should include 'systemd.user.timers.cliproxyapi-backup-check = lib.mkIf objectstoreEnabled'
End

It 'gives the drift check the host systemctl'
When run bash -c "sed -n '/systemd.user.services.cliproxyapi-backup-check =/,/^    };/p' '$NIX_MODULE'"
The status should be success
The output should include '}:/usr/bin";'
The output should not include 'pkgs.systemd'
End

It 'gives the auth-file watchers the auth-only entrypoint'
When run bash -c "sed -n '/systemd.user.services.cliproxyapi-backup-auth =/,/^    };/p' '$NIX_MODULE'"
The status should be success
The output should include '${backupScript} auth'
The output should not include 'pkgs.sqlite'
The output should not include 'pkgs.gnutar'
End

It 'points the Linux path unit at the auth-only service'
When run bash -c "sed -n '/systemd.user.paths.cliproxyapi-backup-auth =/,/^    };/p' '$NIX_MODULE'"
The status should be success
The output should include 'PathChanged'
The output should include 'cliproxyapi-backup-auth.service'
End

It 'bounds the analytics backup so a stuck snapshot surfaces as a failure'
When run bash -c "sed -n '/systemd.user.services.cliproxyapi-backup =/,/^    };/p' '$NIX_MODULE'"
The status should be success
The output should include 'TimeoutStartSec = "2h";'
End

It 'keeps the analytics snapshot on wall-clock schedules only'
When run bash -c "sed -n '/systemd.user.services.cliproxyapi-backup =/,/^    };/p' '$NIX_MODULE'; sed -n '/systemd.user.timers.cliproxyapi-backup =/,/^    };/p' '$NIX_MODULE'"
The status should be success
The output should include 'OnCalendar = "*-*-* 04:00:00 UTC"'
The output should include '${backupScript} full'
The output should include 'Unit = "cliproxyapi-backup.service"'
The output should not include 'PathChanged'
End

It 'does not throttle the analytics snapshot below its own interval'
When run bash -c "sed -n '/systemd.user.services.cliproxyapi-backup =/,/^    };/p' '$NIX_MODULE'"
The status should be success
The output should not include 'IOReadBandwidthMax'
The output should not include 'IOReadIOPSMax'
The output should include ':/usr/bin:/usr/sbin'
End

It 'keeps OAuth auth sync and backups on kyber and beskar only'
When run bash -c "grep -E 'objectstoreEnabled =|lib.mkIf objectstoreEnabled|launchd.agents' '$NIX_MODULE'"
The status should be success
The output should include 'objectstoreEnabled = pkgs.stdenv.hostPlatform.isLinux && host.isBeskar;'
The output should include 'home.activation.hydrateCliproxyAuths = lib.mkIf objectstoreEnabled'
The output should include 'systemd.user.paths.cliproxyapi-backup-auth = lib.mkIf objectstoreEnabled'
The output should include 'systemd.user.services.cliproxyapi-backup-auth = lib.mkIf objectstoreEnabled'
The output should include 'systemd.user.services.cliproxyapi-backup = lib.mkIf objectstoreEnabled'
The output should include 'systemd.user.timers.cliproxyapi-backup = lib.mkIf objectstoreEnabled'
The output should include 'launchd.agents.cliproxyapi ='
The output should not include 'launchd.agents.cliproxyapi-backup'
End
End

Describe 'objectstore host gate'
setup() {
  mock_bin_setup aws
  TEMP_HOME=$(mktemp -d)
  mkdir -p "$TEMP_HOME/.cli-proxy-api/objectstore/auths" "$TEMP_HOME/dotfiles"
  cat >"$TEMP_HOME/dotfiles/.env" <<'ENV'
OBJECTSTORE_ACCESS_KEY=test_key
OBJECTSTORE_SECRET_KEY=test_secret
OBJECTSTORE_ENDPOINT=https://test.endpoint.com
ENV
  touch "$TEMP_HOME/.cli-proxy-api/objectstore/auths/test-auth.json"
  unset OBJECTSTORE_ACCESS_KEY OBJECTSTORE_SECRET_KEY OBJECTSTORE_ENDPOINT
  DISABLED_DIR=$(mktemp -d)
  sed \
    -e 's|@aws@|aws|g' \
    -e 's|@sqlite3@|sqlite3|g' \
    -e 's|@tar@|tar|g' \
    -e 's|@pigz@|gzip|g' \
    -e 's|@objectstore_enabled@|false|g' \
    -e 's|@objectstore_prefix@||g' \
    "$SCRIPTS_DIR/common.sh" >"$DISABLED_DIR/common.sh"
  sed -e 's|@common@|'"$DISABLED_DIR/common.sh"'|g' "$SCRIPTS_DIR/hydrate.sh" >"$DISABLED_DIR/hydrate.sh"
  sed -e 's|@common@|'"$DISABLED_DIR/common.sh"'|g' "$SCRIPTS_DIR/backup.sh" >"$DISABLED_DIR/backup.sh"
}

cleanup() {
  rm -rf "$TEMP_HOME" "$DISABLED_DIR"
  mock_bin_cleanup
}

Before 'setup'
After 'cleanup'

It 'ignores S3 credentials in hydrate on hosts without the objectstore'
When run bash -c 'HOME="'"$TEMP_HOME"'" bash "'"$DISABLED_DIR/hydrate.sh"'" 2>&1; cat "$MOCK_LOG" 2>/dev/null || true'
The status should be success
The output should include 'Missing S3 credentials'
The output should not include 's3://'
End

It 'ignores S3 credentials in backup on hosts without the objectstore'
When run bash -c 'HOME="'"$TEMP_HOME"'" bash "'"$DISABLED_DIR/backup.sh"'" full 2>&1; cat "$MOCK_LOG" 2>/dev/null || true'
The status should be success
The output should include 'Missing S3 credentials'
The output should not include 's3://'
End
End

# Cleanup preprocessed scripts at end
cleanup_preprocessed() {
  rm -rf "$__PREPROCESSED_DIR"
}
AfterAll 'cleanup_preprocessed'

End
