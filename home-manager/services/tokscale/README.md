# Tokscale scheduled uploads

Home Manager runs `submit.sh` every three hours on Linux and macOS. The
installation of Tokscale remains unchanged.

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
