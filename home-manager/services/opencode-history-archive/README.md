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
  harness-history/<host>/<codex-label>/thread-history/<YYYY-MM-DD>/<epoch>.sqlite.zst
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
  locally.
- **OpenCode per-pass DBs** (`opencode-pass-*.db`): archived & pruned once idle
  `>= OPENCODE_PASS_MIN_AGE_HOURS` (default `24h`, ignoring `.db-shm` mtime),
  only after `s3 cp`, a size check against a bucket listing, and a post-upload
  live-holder check. Files are uploaded, verified and pruned in batches of
  `OPENCODE_ARCHIVE_PASS_BATCH` (default `100`), so a timed-out run keeps its
  progress.
- **Pi / Codex / Claude `.jsonl` sessions**: archived once idle
  `>= HARNESS_SESSION_MIN_AGE_HOURS` (default `24h`, deduplicated via local
  manifest) and pruned locally only once older than `HARNESS_PRUNE_MIN_AGE_DAYS`
  (default `14d`), verified by size against a bucket listing, and confirmed
  unheld. Each harness uploads up to `HARNESS_ARCHIVE_MAX_FILES` (default `250`)
  sessions per run as one batch.
- **Codex thread databases**: only expired threads are exported, with the full
  schema, at most once a day per database, and verified in R2 before pruning. A
  failed upload is retried on the next run. Active threads and projection
  offsets are retained. Retention defaults to 14 days, and vacuuming requires
  free-space and holder checks.
