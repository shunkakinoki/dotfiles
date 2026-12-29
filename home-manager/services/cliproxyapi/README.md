# CLIProxyAPI Service Configuration

This directory contains the Nix-based configuration for the cliproxyapi service with S3-backed auth file management.

## Architecture

### Services

1. **cliproxyapi** - Main proxy server on port 8317 (every host)
2. **cliproxyapi-backup-auth** - File watcher that syncs only the auth cache to S3 (kyber, beskar)
3. **cliproxyapi-backup** - Wall-clock hourly job that syncs auth files and CPA Manager Plus analytics to S3 (kyber, beskar)
4. **cliproxyapi-env-reload** - Path unit that re-renders and hot-reloads the config when `~/.cli-proxy-api/config.template.yaml`, `~/dotfiles/.env`, or `~/.config/cliproxyapi/removed-models` changes (every Linux host)
5. **cliproxyapi-ingress** - Opt-in legacy public HTTPS reverse proxy (Caddy) for `cliproxy.shunkakinoki.com` bound to the host's public IPv4 (disabled by default; beskar uses `cloudflared-cliproxy`)
6. **cliproxyapi-egress** - Timer that probes every Codex egress tunnel, moves a saturated host to another exit node from its pool, and rebinds the credentials that still have no green node (custody hosts)

### OAuth custody (kyber, beskar)

OAuth refresh tokens rotate on every refresh, so a copy refreshed on one host
invalidates the copies on every other host. kyber and beskar each hold a
disjoint set of OAuth auth files and mirrors them under its own key prefix in
the shared bucket, pinned by Nix: the bucket root on kyber, `beskar/` on beskar.
The Linux container gets no `OBJECTSTORE_*`, so these scripts do all S3 sync. `common.sh` ignores `OBJECTSTORE_*` on every other host, so their
CLIProxyAPI instances never hydrate, push, or refresh auths.

To move a credential to beskar, delete it on kyber through the management API
(so it also leaves `auths/` in the bucket), then drop the file into
`~/.cli-proxy-api/objectstore/auths/` on beskar. Clients reach beskar at
`http://beskar.tail950b36.ts.net:8317/v1`.

### Scripts

| Script | Purpose |
|--------|---------|
| `hydrate.sh` | Pull S3 → local (runs at activation) |
| `backup.sh auth` | Push auth cache local → S3 (triggered by WatchPaths) |
| `backup.sh full` | Auth cache plus the CPA Manager Plus analytics snapshot (hourly) |
| `start.sh` | Load .env, hydrate auth cache if needed, generate config, start service |
| `ingress.sh` | Render Caddyfile bound to beskar's public IPv4 and proxy `cliproxy.shunkakinoki.com` to `127.0.0.1:8317` |
| `wrapper.sh` | Load .env, sync auth cache, exec binary (for CLI usage) |
| `egress.sh` | Probe Codex egress tunnels, switch a saturated host's exit node, and rebind credentials off saturated regions (timer) |

### Directory Structure

```
~/.cli-proxy-api/
├── config.yaml                    # Generated config
├── config.template.yaml           # Template with placeholders
└── objectstore/
    └── auths/                     # Auth files (S3 is source of truth)

S3 Storage:
├── s3://cliproxyapi/auths/        # Auth storage
├── s3://cliproxyapi/cpa-manager-plus/analytics-backup-HH.tar.gz
│                                     # 24 hourly rollback slots (UTC)
└── s3://cliproxyapi/cpa-manager-plus/analytics-backup.tar.gz
                                      # Latest SQLite snapshot + matching data.key
```

## Data Flow

``` 
S3 auths/ <-> ~/.cli-proxy-api/objectstore/auths
```

### Pre-start guard (service)

`start.sh` hydrates the local auth cache from S3 when it is empty, then re-syncs
back to S3. This avoids the upstream race where a fresh start can delete remote
auth objects if the local cache is empty.

### CLI guard (manual usage)

`wrapper.sh` mirrors the service guard by syncing the local auth cache before
invoking the CLI, so `cliproxyapi --claude-login` can bootstrap without a missing
key error when S3 already has auths.

### Hydrate (on activation/switch)

1. Pull from S3 `auths/` → local

### Backup (auth, on auth-file change)

1. Push local → S3 `auths/`

CLIProxyAPI rewrites auth token files on every refresh, so this path fires many
times per hour. It stays restricted to the kilobyte-scale auth cache.

### Backup (full, each wall-clock hour)

1. Push local → S3 `auths/`
2. Create and integrity-check an online CPA Manager Plus SQLite snapshot
3. Stream the snapshot and its matching `data.key` as a tarball into the UTC
   hour slot, then server-side copy that object to the `latest` archive

Archives above R2's single-copy limit (5 GiB minus 5 MiB) are copied as a
multipart upload in 1 GiB ranges. A failed part, a signal or a changed source
before completion aborts the upload and keeps the previous `latest`; a run
interrupted during completion can fail although `latest` is already new. The
run fails unless `latest` ends up the same size as the hourly object. The ETag
of a multipart `latest` is not an MD5 of the archive.

The SQLite online backup command is required because the live analytics database
uses WAL mode. Copying only `usage.sqlite` while CPA Manager Plus is running can
produce an incomplete backup. Each run updates the `latest` archive and its UTC
hour slot, retaining up to 24 hourly rollback points without unbounded growth.

The snapshot is as large as the live database. Set `CLIPROXY_BACKUP_STAGING_DIR`
to stage it on a filesystem other than `$TMPDIR`.
On kyber, the hourly unit limits reads from the root disk to 5 MB/s and 50
operations/s and gives the backup low I/O weight. The snapshot currently stages
in RAM-backed `/tmp`; the cap protects the live database's source disk without
imposing a fixed maximum database size on backups.

### WatchPaths (file watchers)

The `cliproxyapi-backup-auth` service watches this directory:
- `~/.cli-proxy-api/objectstore/auths` - main auth cache

**How it works (kyber systemd):**
- systemd path unit watches the directories
- On change, triggers the `cliproxyapi-backup-auth.service` oneshot
- Uses `PathChanged` directive for file monitoring

When the directory changes, `backup.sh auth` syncs the CLIProxyAPI auth cache to
S3. The analytics snapshot is deliberately excluded: watch-driven runs of the
full backup wrote roughly 9 GB/hour and exhausted the ext4 journal on kyber.

## Environment Variables

Required in `~/dotfiles/.env`:

```bash
# S3-compatible Object Storage
OBJECTSTORE_ENDPOINT="https://....r2.cloudflarestorage.com"
OBJECTSTORE_BUCKET="cliproxyapi"
OBJECTSTORE_ACCESS_KEY="..."
OBJECTSTORE_SECRET_KEY="..."

# Service Config
CLIPROXY_MANAGEMENT_PASSWORD="..."
OPENROUTER_API_KEY="sk-or-v1-..."
# Optional dedicated OpenRouter key for priority-200 preset routes
OPENROUTER_BYOK_API_KEY="sk-or-v1-..."
# Optional OpenRouter base URL override (defaults to https://openrouter.ai/api/v1;
# set to a Cloudflare AI Gateway endpoint for logging, rate limits, and kill-switch)
# OPENROUTER_BASE_URL="https://gateway.ai.cloudflare.com/v1/<account>/<gateway>/openrouter"
OPENAI_API_KEY="sk-..."
QWEN_API_KEY="sk-..."
ALIYUN_TOKEN_PLAN_API_KEY="sk-sp-..."
MORPH_API_KEY="..."
VERBOO_API_KEY="..."
SURPLUS_API_KEY="..."
# Optional additional Surplus keys (all SURPLUS_* key families are unioned and
# deduplicated across every Surplus route so every pool uses full account RPM)
# SURPLUS_BULK_API_KEYS="first-bulk-key,second-bulk-key"
# SURPLUS_BULK_API_KEY="..."
# Optional dedicated Surplus keys for /min98/v1, /min97/v1, and /min96/v1 step-down tiers
# (fall back to the primary bulk pool when unset so each discount tier can carry
# its own daily cap without exhausting /min99/v1)
# SURPLUS_BULK_MIN98_API_KEYS="first-key,second-key"
# SURPLUS_BULK_MIN98_API_KEY="..."
# SURPLUS_BULK_MIN97_API_KEYS="first-key,second-key"
# SURPLUS_BULK_MIN97_API_KEY="..."
# SURPLUS_BULK_MIN96_API_KEYS="first-key,second-key"
# SURPLUS_BULK_MIN96_API_KEY="..."
# Optional dedicated Surplus untrusted key(s) for surplus-bulk-untrusted* tiers
# (trusted_only: false; omitted cleanly when unset; never unioned into trusted pools)
# Supports CSV pools (SURPLUS_UNTRUSTED_API_KEYS) and suffixed accounts (SURPLUS_UNTRUSTED_API_KEY_*).
# SURPLUS_UNTRUSTED_API_KEYS="first-untrusted-key,second-untrusted-key"
# SURPLUS_UNTRUSTED_API_KEY="..."
# Optional dedicated key(s) for surplus-bulk-untrusted-min98,
# surplus-bulk-untrusted-min97, and surplus-bulk-untrusted-min96 (fall back to
# SURPLUS_UNTRUSTED_API_KEY* when unset; omitted when both are unset)
# SURPLUS_UNTRUSTED_MIN98_API_KEYS="first-untrusted-min98-key,second-untrusted-min98-key"
# SURPLUS_UNTRUSTED_MIN98_API_KEY="..."
# SURPLUS_UNTRUSTED_MIN97_API_KEYS="first-untrusted-min97-key,second-untrusted-min97-key"
# SURPLUS_UNTRUSTED_MIN97_API_KEY="..."
# SURPLUS_UNTRUSTED_MIN96_API_KEYS="first-untrusted-min96-key,second-untrusted-min96-key"
# SURPLUS_UNTRUSTED_MIN96_API_KEY="..."
# SURPLUS_DEEPSEEK_API_KEYS="first-deepseek-key,second-deepseek-key"
# SURPLUS_DEEPSEEK_API_KEY="..."
COMMANDCODE_API_KEY="..."
OLLAMA_API_KEY="..."
NVIDIA_API_KEY="..."
```

Surplus pools isolate dedicated bulk/DeepSeek keys from the general key when
dedicated pools are configured: `surplus-bulk*` uses `SURPLUS_BULK_API_KEY*`
(with optional per-tier overrides `SURPLUS_BULK_MIN98_API_KEY*` for
`surplus-bulk-min98`, `SURPLUS_BULK_MIN97_API_KEY*` for `surplus-bulk-min97`,
and `SURPLUS_BULK_MIN96_API_KEY*` for `surplus-bulk-min96`,
falling back to the primary bulk pool when unset),
`surplus-bulk-untrusted*` uses only dedicated `SURPLUS_UNTRUSTED_API_KEY*`
(with optional per-tier overrides `SURPLUS_UNTRUSTED_MIN98_API_KEY*` for
`surplus-bulk-untrusted-min98`, `SURPLUS_UNTRUSTED_MIN97_API_KEY*` for
`surplus-bulk-untrusted-min97`, and `SURPLUS_UNTRUSTED_MIN96_API_KEY*` for
`surplus-bulk-untrusted-min96`, falling back to `SURPLUS_UNTRUSTED_API_KEY*`
when unset; omitted cleanly when unset and never unioned into trusted pools),
`surplus-deepseek*` uses `SURPLUS_DEEPSEEK_API_KEY*` followed by
`SURPLUS_BULK_API_KEY*` (falling back to `SURPLUS_API_KEY*` only when neither
dedicated pool is set, so a daily-capped `SURPLUS_API_KEY` stays isolated to
`surplus` `/v1`), and the general `surplus` provider receives the union of all
configured Surplus key families (plural `*_API_KEYS` preferred over singular
`*_API_KEY` within each prefix, and suffixed `*_API_KEY_*` vars sorted
deterministically). That shards bulk and DeepSeek traffic past the 1,200 RPM
per-key ceiling without poisoning `surplus-deepseek*` with exhausted personal
keys. The same suffixed `*_API_KEY_*` expansion pattern applies to
`OPENCODE_API_KEY_*` and `NVIDIA_API_KEY_*`.

NVIDIA is configured at priority 120 with the `nvidia/` prefix (currently
`models: []` after retiring EOL `google/gemma-4-31b-it`). Set `NVIDIA_API_KEY` in the
host's dotenv; for a pool, set comma-separated `NVIDIA_API_KEYS`, which takes
precedence over the singular value. Empty and duplicate entries are ignored,
and each key connects directly to `https://integrate.api.nvidia.com/v1`.

For more than one OpenCode Go account behind the same upstream endpoint, set a
comma-separated credential pool. The plural value takes precedence over the
legacy singular value, and empty or duplicate entries are ignored:

```bash
OPENCODE_API_KEYS="first-opencode-api-key,second-opencode-api-key"
```

For more than one Ollama Cloud account, set `OLLAMA_API_KEYS` to a
comma-separated list. `OLLAMA_API_KEY` and `OLLAMA_API_KEYS` are merged into one
pool, and empty or duplicate entries are ignored:

```bash
OLLAMA_API_KEYS="first-ollama-api-key,second-ollama-api-key"
```

CLIProxyAPI selects from these entries using the configured routing strategy.

Morph is reserved for `deepseek-v4.1-flash-uncensored`: its
`morph-dsv41flash-abliterated` upstream runs at priority 304, above the existing
Surplus fallback. Normal DeepSeek aliases do not use Morph. Set `MORPH_API_KEY`
to enable the uncensored route. When the Morph model is unavailable, CLIProxy
continues through the configured DeepSeek tiers.

Clients use `shunkakinoki/deepseek-v4.1-flash` as their provider-qualified
model name. The client provider removes the `shunkakinoki/` namespace before
CLIProxy receives the request, so CLIProxy applies the ordinary DeepSeek pool
and its configured fallback order. Use `surplus/deepseek-v4.1-flash` only when
you need an explicit Surplus route.

### Curated free-only models

Request the literal model ID `priority:free` for the curated OpenRouter pool.
The `openrouter-priority-free` provider has priority 303 and currently contains
`minimax/minimax-m3.1-flash:free`, also exposed individually as
`minimax-m3.1-flash-free`. OpenCode clients select
`shunkakinoki/priority:free` or `shunkakinoki/minimax-m3.1-flash-free`.

Only catalog-listed, zero-input-price, zero-output-price models with tool
support belong in this pool. Add their IDs to `models.free.json` and the
provider's models list, repeating `priority:free` to extend its alias pool.
Include each public and upstream ID in the shared payload matcher. Payload
rules force OpenRouter's prompt and completion price ceilings to zero and
remove caller-supplied fallback models and plugins. When no free endpoint is
available or the account's shared free quota is exhausted, the request fails;
no paid provider serves this alias. The existing `free` alias is separate.

OpenCode's native `opencode/minimax-m3.1-flash-free` promotion cannot back this
HTTP pool: the free HTTP endpoint rejects non-OpenCode clients. A successful
native CLI probe does not establish proxy access. Recheck catalog eligibility,
tool calls and generation before activating new pool members, and remove
expired promotions rather than mapping them to paid replacements.

### Outbound proxies

`CLIPROXY_PROXY_URL` sets the global `proxy-url`, which only the campaign
entries use: `openrouter-campaign` and the keyless `opencode-campaign`. Every
other API key entry sets `proxy-url: "direct"`, and on each start every
auth file not mapped to a tunnel gets `proxy_url: "direct"`. Auth files set to
`none` are left alone.

On kyber and beskar, `kamino-tunnel-<N>` opens a SOCKS tunnel to `kamino<N>` on
`127.0.0.1:<1080+N>`. `kamino-tunnels.json` at the repository root maps
credentials to them and is installed to `~/.config/cliproxyapi/` on both. Each host stamps `proxy_url` only
into the mapped files it holds.
One tunnel unit exists per distinct `kamino<N>` host in the mapping, so adding
an entry for a new host adds its tunnel. Evaluation fails if an entry's `port`
is not `1080+N`.
`{credential, host, port}` entries give that auth file
`socks5://127.0.0.1:<port>` instead of the global proxy.
`{provider: "ollama-cloud", key_index: <N>, host, port}` entries do the same for
the Nth Ollama Cloud key, counted from 1 in the deduplicated `OLLAMA_API_KEYS`
then `OLLAMA_API_KEY` pool. A switch that changes the mapping restarts the
tunnels and `cliproxyapi`. A tunnel with nothing mapped to it exits without
connecting. The `kamino<N>` SSH host aliases and their host keys must already be
in `~/.ssh/config` and `~/.ssh/known_hosts`.

Each mapped OAuth credential names a different kamino host. That host's public
address is the account's egress. Credentials not mapped in `kamino-tunnels.json`
leave from kyber. The four `ollama-cloud` keys share kamino7.
| Account | Host |
| --- | --- |
| dosages Codex | kamino1 |
| inkiest Codex | kamino2 |
| shunkakinoki Codex | kamino3 |
| 69-scrappy Codex | kamino4 |
| jangly-bears6h Claude | kamino5 |
| 3_hive_tangy Claude | kamino6 |
| ollama-cloud keys 1-4 | kamino7 |
| cop.93.mistier Claude | kamino8 |

`claude-7e57bdb7-shunkakinoki@shunkakinoki.com.json` has no row, so it leaves
from kyber. Filenames in `kamino-tunnels.json` are the match keys.

#### Capacity errors never bench an account

`transient-error-cooldown-seconds: -1` leaves 408, 500, 502, 503, 504, and
520-526 without a cooldown. The setting is otherwise ignored: a Codex 502
`server_is_overloaded` carries `Retry-After: ~310`, and the hinted delay wins
over any configured number. One overloaded burst then benched all four accounts
for five minutes, and every turn in that window got `auth_unavailable` from the
router while the model still answered about one attempt in four. Without the
cooldown the router spends its retry rounds instead, and a burst costs latency
rather than availability. Quota cool-downs are a separate mechanism and are
unaffected, so a spent plan is still parked.

#### Codex egress rotation

A Codex region can answer `server_is_overloaded` while every other region
accepts work. `stream-bootstrap-buffering` hides that from the client, but the
retry has nowhere to go when every Codex credential sits on its own fixed
region, so the region has to change. `cliproxy-egress` (timer
`cliproxyapi-egress`, every two minutes on the custody hosts) does the moving.
Each probe is a 16-output-token request against the account's own quota, so the
cadence is a deliberate trade: a region that saturates is caught inside one
cooldown, for roughly 2k small requests per account per day.

1. It probes each tunnel that `kamino-tunnels.json` maps to a `codex-`
   credential with a 16-token streaming request through that tunnel's SOCKS
   port, using the credential the mapping row names and the management
   `api-call` endpoint, so the access token never leaves the host and the probe
   fails rather than leaking out of the host's IP. The backend rejects
   `stream: false`, and a saturated region reports itself inside the streamed
   body, which is why the probe is streaming and the body is inspected. The
   probe asks for the model the router is currently holding that account out of
   (its live cooldown), falling back to `gpt-6.2-sol`, because a region can serve
   one model and refuse another in the same minute. A cooldown that a passing
   probe has outlived is cleared through the management API, so routing retries
   the account at once instead of waiting out the deadline. A cooling account
   has to pass `CLIPROXY_EGRESS_COOL_PROBE_PASSES` probes in a row (default 3),
   and its first refusal is taken as final without the retries that forgive a
   one-off error. A region can serve one short probe and then refuse the turns
   it carries, which is how a host stayed green while clients kept
   reconnecting. A tunnel can hold more than one cooling account after a
   displacement, so every cooling account on it is probed with its own token and
   model, and a cooldown is cleared when that account answers, when another
   loaded account gets the same model through the same tunnel, or when another
   tunnel proves the model is served at all. A refusal from a cooling account is
   confirmed with another loaded account before the host is blamed: a throttled
   plan returns 503 wherever it is moved, so only a tunnel that refuses the model
   for every account is rotated off. Clearing the cooldown is what keeps one
   overload burst from benching every account at once until the deadline while
   the client sees a hard 503.
2. A 5xx, an unreachable tunnel, or an overload message inside an otherwise
   successful body marks that node red for 15 minutes. A 4xx stays green: a
   spent account or an expired token says nothing about the region. Saturation
   is reported per request, so for an account that is not cooling the probe has
   to fail every attempt (`CLIPROXY_EGRESS_PROBE_ATTEMPTS`) before the node is
   called red. A tunnel
   that answers nothing is usually rebuilding its netmap, so the account is left
   on it until `CLIPROXY_EGRESS_REBIND_DOWN_SECONDS` of silence have passed.
   The timer runs every two minutes, because a model cooldown only lasts
   minutes.
3. `cliproxy-egress sweep` (timer `cliproxyapi-egress-sweep`, every 20 seconds)
   probes each cooling account once and clears its cooldown if the model
   answers. The upstream's own `Retry-After` benches an account for about five
   minutes, longer than a full rotation pass, so without the sweep an account can
   stay benched after the model started serving again. Capacity refusals no
   longer reach this path (`transient-error-cooldown-seconds: -1`), so the sweep
   only recovers quota cool-downs, which a spent plan re-arms by itself.
4. A host that stays red is moved to another exit node from its `exit_node`
   pool before its account is touched, because a region's capacity depends on
   the hour and switching the host keeps the account on its own tunnel. The
   pool is ordered by what each region did at this UTC hour: a region measured
   green now is tried first, then one the fleet measured green, then an
   unmeasured one, then one measured red. Equal standings are ordered by the
   latency the region answered with, so a fast city wins over a slow one.
   Records live under `geo_records` in the state file, keyed by region and hour
   with each custody host's samples inside, so a host that has not tried a city
   can still rank it by what its peers measured. Reordering needs
   `CLIPROXY_EGRESS_MIN_GEO_SAMPLES` probes, so a single bad request does not
   demote a region. A silent tunnel is not a regional verdict and is left out of
   the record entirely. `status` prints that order's head as the HOUR column.
   The daemon changes the exit node with `tailscale set --exit-node` over SSH,
   waits for the new netmap, and probes the new region. Only the custody host
   that holds the row's credential makes that choice, so two custody hosts
   cannot overwrite each other. If the whole pool refuses work, the host returns
   to the node it was on. A switch rewrites the source address of every
   connection through that tunnel, which drops the streams that are open on it,
   so a moved host is then left alone for `CLIPROXY_EGRESS_MOVE_SETTLE_SECONDS`
   (default 1800): walking it again on the next pass would measure the netmap the
   previous switch was still tearing down, and would cut a long turn that was
   already streaming.
4. A credential bound to a host with no working region left is rebound to the
   least-loaded green node by rewriting `proxy_url` in its auth file under the
   same `proxy-url.lock` that `start.sh` and `kamino-tunnel.sh` take. CLIProxyAPI
   hot-reloads auth files and a request already in flight keeps the proxy it
   dialled, so no turn is cut. An outage can crowd one tunnel with two
   credentials, so a displaced credential is moved back to its own tunnel once
   that host answers again; four tunnels carrying one account each is what keeps
   Codex parallel.

Only `codex-` auth files are ever rewritten, and only hosts whose mapping entry
is a Codex credential are candidates, so Claude and Ollama egress never moves.

Moves are otherwise sticky: a credential stays where it was moved, because a
cold binding and a fresh upstream session cost more than sitting on a green
node. The one exception is a displaced credential whose own tunnel is healthy
again: it returns home once the host it was moved to holds more than one
account, so an outage cannot leave one tunnel crowded while another idles.
`start.sh` therefore honours a recorded move when it stamps `proxy_url` on a
service start or config reload; the mapping is the baseline it falls back to.
Placements and chosen exit nodes live in
`~/.local/state/cliproxyapi/egress.json`. `reset` returns every host to its
baseline exit node as well as dropping the bindings. A Nix switch re-runs
activation, which applies the baseline, so a deploy starts the pool from the
mapping again.

```bash
cliproxy-egress status                 # each node's last probe and the credentials on it
cliproxy-egress rotate                 # what the timer runs
cliproxy-egress reset                  # drop every move, re-derive from the mapping
CLIPROXY_EGRESS_DRY_RUN=1 cliproxy-egress rotate   # probe and report, rewrite nothing
```

The fallback probe model is `gpt-6.2-sol`; override it with
`CLIPROXY_EGRESS_MODEL`. A live cooldown's model takes precedence over it.

A credential row may also set `model_family` to `haiku`, `sonnet`, `opus`, or
`fable`. The Kyber renderer writes the corresponding `excluded_models` rules to
that OAuth auth file before CLIProxy starts. For example, a `model_family: haiku`
credential excludes every Claude model containing `opus`, `sonnet`, or `fable`,
so the credential can only register and route to Haiku models. That family is
exclusive: every credential without `model_family: haiku` also excludes Haiku,
while another Haiku credential remains eligible. The generated `kamino-fleet.json`
inventory exposes the same field for inspection. Unknown model families fail the
render rather than silently widening the route.

The Claude OAuth catalog exposes `claude-haiku` as a forked alias of the
upstream `claude-haiku-5-5` model, so both names route to the native credential.
Because non-Haiku credentials exclude `*haiku*`, both are eligible only for a
credential marked `model_family: haiku`.

### Regenerating after `.env` changes

`config.yaml` is rendered from the template and `~/dotfiles/.env`. On Linux,
the `cliproxyapi-env-reload` path unit watches `.env` and the host-local
`removed-models` file. When either changes it runs
`systemctl --user try-reload-or-restart cliproxyapi.service`. That calls
`start.sh render`, which rewrites `config.yaml` in place, and the running server
hot-reloads it without a restart. A rotated, added or removed key therefore
takes effect within seconds. Before this unit existed, a stale key stayed in
place until the next home-manager switch.

Runbook, for macOS or if the path unit is not active:

```bash
systemctl --user reload cliproxyapi   # Linux: re-render and hot-reload
make services                         # macOS: restart the launchd agent
grep -c 'api-key: ""' ~/.cli-proxy-api/config.yaml   # empty keys left in the render
```

### Rotating the client key

`CLIPROXY_API_KEY` is the key every client sends. The proxy and its clients load
it at different times, so a rotation needs a window in which both keys work:

1. In Doppler `dotfiles/prd`, set `CLIPROXY_API_KEY_PREVIOUS` to the current key
   and `CLIPROXY_API_KEY` to the new one.
2. Run `make doppler-sync` on each proxy host. The proxy then accepts both keys.
   An edit to `config.yaml` alone is lost at the next render.
3. Update every client, including deployments that keep their own copy of the
   key. Restart processes that loaded the old key.
4. When no client uses the old key, delete `CLIPROXY_API_KEY_PREVIOUS` and run
   `make doppler-sync` on each proxy host again.

### Host-local model removals

Some upstreams cannot answer on a particular host, for example because the host
has no key for them or their billing is exhausted. To keep such an entry out of
every render on that host, list it in `~/.config/cliproxyapi/removed-models`:

```text
# <openai-compatibility provider> <model alias or name>   # reason
aliyun deepseek-v4.1-flash   # 401 "No API-key provided.": no token-plan key on this host
openrouter gpt-6-luna        # "You have no credits remaining": billing exhausted
```

The render drops each listed model from that provider. A provider left with no
models renders `models: []`. Because the file is host-local, other hosts are
unaffected. Saving the file triggers a re-render through
`cliproxyapi-env-reload`.

## Usage

```bash
# Build and activate
make build && make switch

# Check service status
launchctl list | grep cliproxyapi

# View logs
tail -f /tmp/cliproxyapi.log
tail -f /tmp/cliproxyapi-backup.log
tail -f /tmp/cliproxyapi-backup-auth.log

# Update CLIProxyAPI and CPA Manager Plus images on kyber; only changed
# containers restart, each after its new image is already pulled. CLIProxyAPI
# hands new IPv4 ingress connections to a standby on :8318 while it restarts;
# local clients and hosts without passwordless iptables see the restart. Also runs
# from `make refresh` and every 3-hour dotfiles-updater run.
make cliproxy-update

# OAuth login
cliproxyapi --claude-login

# Usage statistics backup/restore happens automatically on start/exit
```

## Quota, resets, and credits

`cliproxy-quota` is installed on every host (fish abbreviation `clq`, through
`_cliproxyapi_quota_function`) and reads the local management API on kyber and beskar, covering only that
host's auth files, and `http://kyber.tail950b36.ts.net:8317` over the tailnet
elsewhere, overridable with `CLIPROXY_QUOTA_URL`. The public hostname is not used because it routes
`/v0/management` through CPA Manager Plus, which takes its own admin key. It
needs `CLIPROXY_MANAGEMENT_PASSWORD` in `~/dotfiles/.env`.

```bash
clq                            # every account: 5h/weekly usage, resets, credits, cooldowns
clq status --json codex        # raw records, filtered by name
clq resets                     # upcoming window resets and reset-credit expiries, soonest first
clq reset <credential|all>     # clear CLIProxyAPI's local quota cooldown
clq redeem <credential> --yes  # spend one Codex rate-limit reset credit upstream
```

Codex rows come from `wham/usage` (usage windows, credit balance, and available
rate-limit reset credits) and Claude rows from `api/oauth/usage` (usage windows
and extra-usage credits). `resets` also lists each available Codex rate-limit
reset credit by its expiry from `wham/rate-limit-reset-credits`; Claude has no
reset credits, so its rows are window resets. OpenRouter credits are shown when
`OPENROUTER_API_KEY` is set.

Each live `ollama-cloud` API key entry gets an `ollama-cloud key <N>` row from
Ollama's undocumented `GET https://ollama.com/api/usage`. That endpoint reports
each window as a fraction of the plan's cap: `session` (5H) and `weekly` on
older plans, `monthly` (CREDITS) on the monthly credit-pool plans. It gives no
reset times, so Ollama keys have no rows in `resets`. Any window at 100% marks
the row `limit reached`.

Upstream calls go through the management `api-call` endpoint, so access tokens
never leave kyber. A credential mapped in `kamino-tunnels.json` always passes
its tunnel, `socks5://127.0.0.1:<1080+N>`, as the request's `proxy_url`, and an
Ollama Cloud key passes the `proxy-url` of its live config entry; when
that tunnel is down the row reports an error instead of falling back to
kyber's own IP. Management calls, local cooldown resets, the OpenRouter lookup,
and unmapped credentials connect directly.

## Dependencies

This configuration includes a local guard to mitigate the upstream race condition
in CLIProxyAPI until the fix in:
https://github.com/router-for-me/CLIProxyAPI/pull/859

## References

- [CLIProxyAPI Documentation](https://help.router-for.me/)
- [Object Storage Config](https://help.router-for.me/configuration/storage/s3)
