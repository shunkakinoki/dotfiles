# Tokscale scheduled uploads

Home Manager runs `submit.sh` every three hours on Linux and macOS, and every six
hours on Kyber. The installation of Tokscale remains unchanged.

Every submit scans the full local history; Tokscale has no incremental submit.
Totals are as old as the last successful run. Keep the interval well under 24 hours:
`opencode-history-archive` prunes per-pass OpenCode databases after 24 idle
hours, and usage in a database pruned before a successful submit is not
counted.

On Linux the unit limits what a scan can take from the host:

- `RAYON_NUM_THREADS=4` caps Tokscale's parallel file readers, which otherwise
  match the CPU count.
- `CPUWeight=10` ranks the unit below sibling cgroups at the default weight of
  100 when cores are busy; idle cores stay available to it. It needs the `cpu`
  controller delegated to the user manager.
- `IOWeight=10` ranks the unit below other cgroups. It needs the `io`
  controller delegated to the user manager and a disk scheduler that honours
  cgroup weights, such as BFQ; otherwise it has no effect.
- `MemoryHigh=8G` and `MemoryMax=12G` bound memory, including page cache.
- `TimeoutStartSec=10500` (2 h 55 min) ends a stuck run before the next slot. It
  must stay above the sum of the scripts' step limits: 2 h 20 min, or 2 h 50 min
  on Beskar, which also submits VM Pool sessions,
  or on Kyber, which may first wait 30 minutes as described below.

A hard cap such as `IOWriteBandwidthMax` is not used to slow a running scan: a
capped task can hold the ext4 journal lock and stall every other writer.

On Kyber, `io-pressure-gate.sh` runs first as the unit's `ExecCondition`. While
`full avg60` in `/proc/pressure/io` is 15% or more, it waits up to 30 minutes,
checking every minute. If the disk is still stalled, it skips the run, which
does not fail the unit. It runs anyway when the last successful submit started
12 or more hours ago or none is recorded, so at most two slots in a row are
skipped. It also runs, and logs why, when the pressure file cannot be read. The
last submit is the modification time of
`~/.local/state/tokscale-submit/last-submit`.

Each run writes the full Cursor cache twice, once in `sync-cursor.py` and once
in `submit`, which always syncs Cursor itself. It also refreshes the pricing
catalogs and rewrites each session cache shard that changed. Tokscale has no
option that turns off these writes and keeps the same totals.

Tokscale caches parsed sessions only when they contain usage. Session files
without any recorded usage are read in full on every run.

Before uploading, `sync-cursor.py` checks each saved Cursor account's cache.
Missing or unverified caches are rebuilt from disjoint date ranges of at most
25,000 events. Each range is paginated to its advertised total, and the complete
account cache is published atomically only after all counts match. An existing
cache is preserved under `cursor-cache/archive/` before replacement.

Routine refreshes use Tokscale's native incremental sync. If a long gap exceeds
its download byte or page limit, the same chunked rebuild recovers the account.
Incomplete downloads never replace the cache. Uploads of available data still
run, but a failed Cursor refresh makes the scheduled job fail visibly.

The helper reads saved credentials directly and sends the cookie in HTTP
headers; it never passes the cookie through process arguments. It honors
`TOKSCALE_CONFIG_DIR` and `XDG_CONFIG_HOME` like Tokscale.

Each submit reads the live OpenCode and Devin databases in full, because
Tokscale caches a database only if nothing writes to it during the scan. A run
that is stopped early uploads nothing and saves no cache. The submit may take up
to two hours; with the other steps' limits it still fits the three-hour
schedule, and a run that reaches the limit fails the service with status 124.

On Beskar, `submit-vm-pool.sh` pulls VM Pool session transcripts from R2 and
submits them as a separate "VM Pool" device with the `TOKSCALE_VM_POOL_API_TOKEN`
secret from Doppler `agents/prd`. Tokscale runs with its own home under
`~/.local/state/tokscale-vm-pool`, so only the pulled sessions are counted and
the host's own submit never includes them. It counts Claude, Codex, Pi and
OpenCode sessions; OpenCode sessions arrive as one JSONL of message rows per
session and are expanded into Tokscale's per-message layout before each submit.
Without the token, the VM Pool submit is skipped.

Cursor authentication still needs a valid saved session. Run
`tokscale cursor status` to check it and `tokscale cursor login` to renew it.
The job does not prompt for credentials. On macOS, logs are in `/tmp/tokscale.log` and
`/tmp/tokscale.error.log`; on Linux, `journalctl --user -u tokscale`.
