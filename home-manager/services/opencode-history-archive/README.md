# OpenCode History R2 Archive

Hourly Home Manager service that archives OpenCode SQLite session databases to
Cloudflare R2 (default bucket: `traces`) and prunes archived per-pass databases
(`opencode-pass-*.db`) locally once remote upload and byte-size parity are verified.

## Layout in R2

```text
s3://<TRACES_R2_BUCKET>/<OPENCODE_ARCHIVE_PREFIX>/<host>/
  main/<YYYY-MM-DD>/opencode.db.zst
  main/<YYYY-MM-DD>/opencode-v2.db.zst
  pass/<YYYY>/<MM>/<DD>/opencode-pass-<uuid>.db.zst
```

## Configuration (`~/dotfiles/.env`)

```bash
TRACES_R2_ACCESS_KEY_ID="..."
TRACES_R2_SECRET_ACCESS_KEY="..."
# Optional overrides:
# TRACES_R2_ENDPOINT="https://<account-id>.r2.cloudflarestorage.com"  # defaults to R2_ACCOUNT_ID / OBJECTSTORE_ENDPOINT
# TRACES_R2_BUCKET="traces"
# OPENCODE_ARCHIVE_PREFIX="opencode-history"
# OPENCODE_PASS_MIN_AGE_HOURS="24"
# OPENCODE_ARCHIVE_MAX_FILES="200"
# OPENCODE_ARCHIVE_PRUNE_LOCAL="1"
```

When `TRACES_R2_ACCESS_KEY_ID` or `TRACES_R2_SECRET_ACCESS_KEY` is unset, the
service exits `0` without modifying local files.

## Safety Guarantees

- Main channel databases (`opencode.db`, `opencode-v2.db`, `opencode-stable.db`)
  are snapshotted once per UTC day via `sqlite3 .backup` and are never deleted locally.
- Per-pass databases (`opencode-pass-*.db`) are skipped while held open by any
  process or newer than `OPENCODE_PASS_MIN_AGE_HOURS` (checking `.db` and `.db-wal`
  mtime only, never SQLite's ephemeral `.db-shm` index).
- Local `.db` / `.db-wal` / `.db-shm` files are removed only after `s3 cp`,
  `s3api head-object` `ContentLength` verification, and a post-upload holder re-check
  all succeed.
