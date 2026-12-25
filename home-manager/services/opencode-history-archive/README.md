# Agent Harness History R2 Archive

Hourly Home Manager service (`opencode-history-archive`) that archives coding
agent histories (**OpenCode**, **Pi**, **Codex**, and **Claude**) to Cloudflare
R2 (default bucket: `traces`) using Doppler `agents/prd` credentials, and safely
prunes verified expired files locally.

## Layout in R2

```text
s3://<TRACES_R2_BUCKET>/
  opencode-history/<host>/main/<YYYY-MM-DD>/opencode.db.zst
  opencode-history/<host>/main/<YYYY-MM-DD>/opencode-v2.db.zst
  opencode-history/<host>/pass/<YYYY>/<MM>/<DD>/opencode-pass-<uuid>.db.zst
  harness-history/<host>/pi/<relative-session-path>.jsonl.zst
  harness-history/<host>/codex/<relative-session-path>.jsonl.zst
  harness-history/<host>/codex-t3/<relative-session-path>.jsonl.zst
  harness-history/<host>/claude/<relative-project-path>.jsonl.zst
  harness-history/<host>/claude-t3/<relative-project-path>.jsonl.zst
  harness-history/<host>/claude-cliproxy/<relative-project-path>.jsonl.zst
  harness-history/<host>/<codex-label>/thread-history/<YYYY-MM-DD>/<epoch>-<batch>.sqlite.zst
```

## Credentials (`agents/prd` via agenix, with dotenv fallback)

Add a `traces`-scoped Cloudflare R2 API token (Object Read & Write) to Doppler
**`agents/prd`**:

- `TRACES_R2_ACCESS_KEY_ID`
- `TRACES_R2_SECRET_ACCESS_KEY`

The endpoint automatically resolves from `TRACES_R2_ENDPOINT`, then
`CLOUDFLARE_ACCOUNT_ID` (already in `agents/prd`), then `R2_ACCOUNT_ID`, then
`OBJECTSTORE_ENDPOINT`. Every fleet host reads `agents/prd` via its provisioned
`~/.config/agenix/agents-prd.env` `DOPPLER_TOKEN` (one API call per hourly run).
When credentials are absent, the service exits `0` without modifying any local
files, unless the host has an `agents-prd.env` identity: there empty credentials
fail the unit so a missing Doppler value shows as a failed service.

## Safety Guarantees

- **OpenCode main DBs** (`opencode.db`, `opencode-v2.db`, `opencode-stable.db`):
  daily online `sqlite3 .backup` of one pinned read snapshot, never pruned
  locally. Each run also checkpoints them and logs the result as
  `maintenance <db>: analyzed=<yes|no> busy=<0|1> pages_left=<n> seconds=<n>`.
  `busy=1` means another connection kept the checkpoint from finishing, and
  `pages_left` is the number of write-ahead log pages it reported as not yet
  copied into the database. A long-open read is one possible cause, as is an
  unfinished write; the flag does not say which.
- **OpenCode per-pass DBs** (`opencode-pass-*.db`): archived & pruned once idle
  `>= OPENCODE_PASS_MIN_AGE_HOURS` (default `24h`, ignoring `.db-shm` mtime),
  only after `s3 cp`, a size check against a bucket listing, and a post-upload
  live-holder check. Files are uploaded, verified and pruned in batches of
  `OPENCODE_ARCHIVE_PASS_BATCH` (default `100`), so a timed-out run keeps its
  progress. The oldest files go first. After `OPENCODE_ARCHIVE_PASS_MAX_SECONDS`
  (default `600`) of the run no further file is staged, and the next run
  continues from there.
- **Pi / Codex / Claude `.jsonl` sessions**: archived once idle
  `>= HARNESS_SESSION_MIN_AGE_HOURS` (default `24h`, deduplicated via local
  manifest) and pruned locally only once older than `HARNESS_PRUNE_MIN_AGE_DAYS`
  (default `14d`), verified by size against a bucket listing, and confirmed
  unheld. Each harness uploads up to `HARNESS_ARCHIVE_MAX_FILES` (default `250`)
  sessions per run as one batch. After `HARNESS_ARCHIVE_MAX_SECONDS` (default
  `1000`) of the run, each remaining harness handles one session.
- **Codex thread databases**: threads idle for 14 days are exported oldest first
  in batches of about `CODEX_THREAD_HISTORY_BATCH_MB` (default `256`). A single
  larger thread is exported whole. Each batch is recorded in
  `threads-uploaded-<codex-label>.tsv` in the state directory after its upload is
  verified, so an interrupted run resumes with the next batch and a thread is
  exported again only if it gained items. No new batch starts after
  `CODEX_THREAD_HISTORY_MAX_SECONDS` (default `1200`) of the run, or when the
  export would leave less than `CODEX_THREAD_HISTORY_MIN_FREE_MB` (default
  `10240`) of free disk. Once every expired thread is archived, the database is
  not checked again until the next UTC day. Projection offsets are retained, and
  vacuuming requires free-space and holder checks.

The staging directory is removed on exit and on `SIGTERM`.

## Restoring Codex threads

Each `thread-history` object is a complete SQLite database with the full schema
and one batch of threads. To read one, decompress it:

```bash
zstd -d <epoch>-<batch>.sqlite.zst -o restored.sqlite
```

To combine several, start from the oldest and merge each newer one into it. Merge
in order of epoch, then batch, because a resumed thread is exported again with all
its items:

```bash
sqlite3 restored.sqlite "ATTACH '<newer>.sqlite' AS n; BEGIN;
  INSERT OR REPLACE INTO thread_items SELECT * FROM n.thread_items;
  INSERT OR REPLACE INTO thread_turns SELECT * FROM n.thread_turns;
  INSERT OR REPLACE INTO thread_realtime_items SELECT * FROM n.thread_realtime_items;
  INSERT OR REPLACE INTO thread_history_projection_state SELECT * FROM n.thread_history_projection_state;
  COMMIT;"
```
