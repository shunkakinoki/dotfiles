# Models

Default and fallback model assignments for every harness in this repo.

## Source of truth

[models.json](models.json) maps a stable alias to a concrete model ID. Templates
(`*.tpl.*`) reference the alias as an `__UPPER_SNAKE__` placeholder;
[scripts/llm-update.sh](scripts/llm-update.sh) sed-substitutes them into the
generated configs.

```bash
make llm-update
```

Never hand-edit a generated config. Edit the `.tpl.*` file, regenerate, and commit both.

### Aliases

| Placeholder | Model ID |
| --- | --- |
| `__CLAUDE_OPUS__` | `claude-opus-5-6` |
| `__CLAUDE_SONNET__` | `claude-sonnet-5-6` |
| `__CLAUDE_HAIKU__` | `claude-haiku-5-5` |
| `__GPT_ASTRA__` | `gpt-6.3-astra` |
| `__GPT_SOL__` | `gpt-6.2-sol` |
| `__GPT_LUNA__` | `gpt-6-luna` |
| `__GPT_IMAGE__` | `gpt-image-2` |
| `__GEMINI_FLASH__` | `gemini-3.8-flash` |
| `__GEMINI_NEON__` | `gemini-4-neon` |
| `__DEEPSEEK_FLASH__` | `deepseek-v4.1-flash-1017` |
| `__DEEPSEEK_FLASH_UNCENSORED__` | `deepseek-v4.1-flash-uncensored` |
| `__GEMMA_LOCAL__` | `gemma3:4b` |
| `__MINIMAX__` | `minimax-m3` |
| `__KIMI__` | `kimi-k3` |
| `__GROK__` | `grok-4.6` |
| `__QWEN__` | `qwen3.6-plus` |
| `__QWEN_LOCAL__` | `qwen3.5-0.8b-optiq` |

This table is the complete set of keys in [models.json](models.json). Every key
also gets two derived forms: `__<KEY>_PRETTY__` for the display name
("Deepseek V4.1 Flash") and `__<KEY>_NONDOT__` for the dot-stripped ID, used in
OpenRouter `@preset/` names.

Provider-specific slugs remain separate even when they represent the same model
family. `__GEMINI_FLASH__` is the Gemini ID verified through CLIProxy, while
Antigravity's native model ID stays directly in its provider-owned template.

Provider-specific overrides are declared in
[scripts/llm-update.sh](scripts/llm-update.sh) rather than in `models.json`,
because the upstream ID differs from the canonical one:

| Placeholder | Value | Used by |
| --- | --- | --- |
| `__GPT_IMAGE_OPENROUTER__` | `openai/gpt-5.4-image-2` | OpenRouter, aliased back to `gpt-image-2` |
| `__GPT_LUNA_OPENROUTER__` | `openai/gpt-6-luna` | OpenRouter, aliased back to `gpt-6-luna` |
| `__CLAUDE_HAIKU_OPENROUTER__` | `anthropic/claude-haiku-5.5` | OpenRouter, aliased back to `claude-haiku` / `claude-haiku-5-5` |
| `__DEEPSEEK_FLASH_OPENROUTER__` | `deepseek/deepseek-v4.1-flash` | OpenRouter, aliased back to `deepseek-v4.1-flash-1017` |
| `__DEEPSEEK_FLASH_UNVERSIONED__` | `deepseek-v4.1-flash` | Ollama and NVIDIA upstream IDs |
| `__DEEPSEEK_FLASH_0731__` | `deepseek-v4-flash-0731` | Aliyun, aliased back to `deepseek-v4.1-flash-1017` |
| `__DEEPSEEK_FLASH_ZEN__` | `deepseek-v4-flash` | OpenCode Zen, aliased back to `deepseek-v4.1-flash-1017` |

## Media generation

[models.image.json](models.image.json) and [models.video.json](models.video.json)
list the exact provider IDs approved for image and video generation. The first
ID in each list is the default. Use only IDs from the list for the requested
medium. If the list is missing, invalid or empty, stop before generating.

Model approval covers generation only. A person must review and approve each
image or video separately before use or publication.

These catalogs are independent of the CLI aliases and provider routing.
`make llm-update` leaves them unchanged. When the approved IDs or their order
change, update the corresponding catalog and [its tests](spec/media_models_spec.sh)
together. Run `shellspec spec/media_models_spec.sh` to verify both lists.

## Bulk models

[models.bulks.json](models.bulks.json) is the source of truth for Surplus bulk
marketplace models routed through CLIProxy
([config.tpl.yaml](config/cliproxyapi/config.tpl.yaml)). Keys in
`models.bulks.json` must be disjoint from [models.json](models.json);
`make llm-update` feeds both files through the same placeholder generator, so
every bulk key produces `__<KEY>__`, `__<KEY>_PRETTY__`, and `__<KEY>_NONDOT__`
substitutions.

### Bulk routing rules

Every active Surplus bulk provider (`surplus-bulk*`, `surplus-deepseek*`)
follows one cost rule, except the named over-cap `/min99/v1` deep pools below,
which the cross-model fallback tiers and DeepSeek spillover route to: the **worst-case blended price** (90% input + 10% output
at the tier's discount floor) must be **`<= $1.00 / 1B`**. Surplus only accepts
whole-number floors, so `/min99/v1` is the tightest tier; `/min99/v1`,
`/min98/v1`, and `/min97/v1` are used for trusted bulk (`/min96/v1` is kept
only for opt-in `surplus-bulk-untrusted-min96`). `scripts/llm-update.sh` automatically
derives the `/min98/v1` and `/min97/v1` model lists from `surplus-bulk` +
`surplus-bulk-cooled` and `config/tokscale/custom-pricing.json` so every
step-down model satisfies agent-blended cost (`98%` input at `50%` cache read +
`2%` output) `<= $1.00 / 1B` and `0%`-cache (`98/2`) cost `<= $1.50 / 1B`.
`spec/cliproxyapi_spec.sh` verifies it:

```
worst_case_usd_per_1b(in, out, min_pct) = ((0.9 * in) + (0.1 * out)) * 1000 * (1 - min_pct / 100)
```

1. Try the exact model on `/min99/v1` (`surplus-bulk` / `surplus-bulk-cooled`,
   priority `305`), then automatically step down to `/min98/v1`
   (`surplus-bulk-min98`, priority `304`) and `/min97/v1`
   (`surplus-bulk-min97`, priority `303`) for models whose exact pricing proves
   `<= $1.00 / 1B` agent-blended and `<= $1.50 / 1B` `0%`-cache (`98/2`).
   Cross-model fallbacks run strictly below same-model step-down (`<= 295`).
2. Keep native Claude, Grok, and flagship GPT models out of the bulk catalog.
   Trusted Surplus bulk tiers (`surplus-bulk`, `surplus-bulk-min98`, `surplus-bulk-min97`) also carry plain `<model>` routes for every `surplus-bulk-untrusted*` model (except Boundless-owned `deepseek-v4.1-flash` and untrusted-only `deepseek-v4-flash`), including `gpt-6-luna` and `gpt-5.6-luna`, while `untrusted/<model>` stays exclusively on `surplus-bulk-untrusted*`.
3. Admit each model only on floors where the cost rule holds:
   - **`/min99/v1` within the cap**: `openai-gpt-oss-120b` (`$0.93`),
     `openai-gpt-oss-20b` (`$0.42`), `gemma-4-e2b` (`$0.44`),
     `mistral-5-nano` (`$0.498`), `mistral-5-flash` (`$0.996`),
     `hy4-flash` (`$0.65`), `nvidia-nemotron-3-5-lightning-30b-a3b` (`$0.61`),
     `gemma-3-12b-it` (`$0.75`),
     `gemma-3-4b-it` (`$0.50`), `nvidia-nemotron-nano-9b-v2` (`$0.77`),
     `nvidia-nemotron-3-nano-30b-a3b` (`$0.78`), `glm-4.7-flash` (`$0.94`).
   - **`/min99/v1` named exceptions above the cap** (required deep pools kept
     routable by operator decision; the spec warns on them and fails on any
     other over-cap route): `gemma-4-31b-it` (`$1.44` 0%-cache, `$0.88`
     blended), `gemma-4-31b` (`$1.42`), `gemma-4-26b-a4b-it`
     (`$1.16`), `nvidia-nemotron-3-super-120b` (`$1.08`),
     `voxtral-small-24b-2507` (`$1.20`), `openai-gpt-oss-safeguard-20b`
     (`$1.36`),
     `ministral-3-8b-instruct` (`$1.50`), `qwen3-235b-a22b-2507` (`$1.69`),
     `qwen3-coder-next` (`$1.88`), `qwen3-next-80b-a3b-instruct` (`$1.96`),
     plus Trusted `<= $1.20 / 1B` agent-blended `/min99/v1` LLMs:
     `deepseek-v3.2`, `qwen-3-8-27b`, `nvidia-nemotron-nano-12b-v2`,
     `openai-gpt-oss-safeguard-120b`, `palmyra-vision-7b`, `qwen3.6-27b`,
     `minimax-m2`, `minimax-m2.5`, `glm-4.7`.
   - **`/min98/v1`** (auto-derived by `scripts/llm-update.sh`, agent-blended
     `<= $1.00 / 1B` and `0%`-cache `98/2` `<= $1.50 / 1B`):
     `openai-gpt-oss-120b` (`$0.909` blended / `$1.492` 0%-cache),
     `gemma-4-e2b` (`$0.483` / `$0.816`),
     `mistral-5-nano` (`$0.509` / `$0.871`),
     `openai-gpt-oss-20b` (`$0.526` / `$0.648`),
     `hy4-flash` (`$0.599` / `$1.060`),
     `nvidia-nemotron-3-5-lightning-30b-a3b` (`$0.652` / `$1.044`),
     `gemma-3-4b-it` (`$0.673` / `$0.918`),
     `nvidia-nemotron-nano-9b-v2` (`$0.768` / `$1.268`),
     `nvidia-nemotron-3-nano-30b-a3b` (`$0.802` / `$1.272`), and
     `glm-4.7-flash` (`$0.842` / `$1.346`).
   - **`/min97/v1`** (auto-derived by `scripts/llm-update.sh`, agent-blended
     `<= $1.00 / 1B` and `0%`-cache `98/2` `<= $1.50 / 1B`):
     `gemma-4-e2b` (`$0.724` blended / `$1.224` 0%-cache),
     `mistral-5-nano` (`$0.763` blended / `$1.307` 0%-cache), and
     `openai-gpt-oss-20b` (`$0.788` blended / `$0.972` 0%-cache).
4. Never silently downgrade high/medium coding models (including
   `qwen3-235b-a22b-2507`, `qwen3-coder-next`,
   `qwen3-next-80b-a3b-instruct`, `nvidia-nemotron-3-super-120b`, and
   `qwen3-coder-30b-a3b-instruct`) onto `openai-gpt-oss-120b` or
   `openai-gpt-oss-20b`, and never downgrade `deepseek-v4.1-flash*` onto
   `openai-gpt-oss-20b`.
5. **Anti-amplification invariant**: every active Surplus bulk and DeepSeek
   spillover provider (`surplus-bulk*`, `surplus-deepseek-bulk*`) must bind
   the bounded primary bulk pool (`__SURPLUS_BULK_PRIMARY_API_KEY_ENTRIES__`,
   capped by `SURPLUS_BULK_PRIMARY_MAX_KEYS`, default `3`, with optional
   explicit `SURPLUS_BULK_PRIMARY_API_KEYS` override, and per-tier pools
   `__SURPLUS_BULK_MIN98_API_KEY_ENTRIES__` / `SURPLUS_BULK_MIN98_API_KEY*` on
   `surplus-bulk-min98` and `__SURPLUS_BULK_MIN97_API_KEY_ENTRIES__` /
   `SURPLUS_BULK_MIN97_API_KEY*` on `surplus-bulk-min97` falling back to the
   primary bulk pool when unset so each discount floor can carry its own daily
   cap without exhausting `/min99/v1`; opt-in `surplus-bulk-untrusted*` tiers
   instead bind the dedicated `__SURPLUS_UNTRUSTED_API_KEY_ENTRIES__` pool
   backed by `SURPLUS_UNTRUSTED_API_KEY` — supporting CSV pools
   `SURPLUS_UNTRUSTED_API_KEYS` and suffixed accounts
   `SURPLUS_UNTRUSTED_API_KEY_*`, with `surplus-bulk-untrusted-min98` binding
   `__SURPLUS_UNTRUSTED_MIN98_API_KEY_ENTRIES__` from
   `SURPLUS_UNTRUSTED_MIN98_API_KEY*`, `surplus-bulk-untrusted-min97`
   binding `__SURPLUS_UNTRUSTED_MIN97_API_KEY_ENTRIES__` from
   `SURPLUS_UNTRUSTED_MIN97_API_KEY*`, and `surplus-bulk-untrusted-min96`
   binding `__SURPLUS_UNTRUSTED_MIN96_API_KEY_ENTRIES__` from
   `SURPLUS_UNTRUSTED_MIN96_API_KEY*`, all falling back to
   `SURPLUS_UNTRUSTED_API_KEY*` when unset — and are omitted cleanly when unset so
   untrusted spend stays isolated from trusted bulk keys) with `request-retry: 0`, keep at most **1** cross-model `/min99/v1`
   fallback route per concrete model, keep per-model cooling enabled
   (`disable-cooling: false`) across every `surplus-bulk*` and
   `surplus-deepseek-bulk*` tier with marketplace-wide `503` supply/seller
   shortages (`minimum_discount_supply_cooldown`, `no_healthy_sellers`,
   `no_healthy_trusted_sellers`, `minimum_discount_not_met`) mapped to
   `action: "continue-and-cooldown"` (60s per-`(auth, model)` cooldown) ahead
   of generic `503` `continue`, while keeping transient `404` supply errors
   (`minimum_discount_not_met`, `no_healthy_sellers`,
   `no_healthy_trusted_sellers`) and catch-all `404` as `action: "continue"`
   (avoiding CLIProxyAPI's hardcoded 12h `case 404` lockout during brief
   discount dips; permanent `model_not_found`/`does not exist`/`unknown model`/
   `Invalid model` `404`s still cool down), `429` as `action: "continue"` on
   trusted `surplus-bulk*` tiers so rate-limit dips never lock out healthy
   models, and `429` as `action: "continue-and-cooldown"` on opt-in
   `surplus-bulk-untrusted*` tiers so a rate-limited key cools down instead of
   being re-selected under sticky session affinity and amplifying `429` bursts,
   and bound
   total active Surplus routes per concrete model to **`<= 3`** (with **`0`**
   uncooled active Surplus bulk routes). `spec/cliproxyapi_spec.sh` enforces
   these bounds.

`cliproxy-sync-surplus-models` applies the same rule to live `/api/markets`
list prices across `/min99/v1`, `/min98/v1`, and `/min97/v1`, and verifies live
healthy available trusted offer depth (`CLIPROXY_SURPLUS_MIN_FLOOR_OFFERS`,
default `3`; set to `0` to skip detail offer checks) at each tier's discount
floor before advertising new models. For `/min98/v1` and `/min97/v1`, models
already managed on a higher discount floor require at least
`CLIPROXY_SURPLUS_MIN_FLOOR_OFFERS` incremental healthy offers strictly below
the next floor up (`[98%, 99%)` for `/min98/v1`, `[97%, 98%)` for `/min97/v1`)
so identical offer pools are never duplicated onto lower tiers.
`surplus-bulk-untrusted-min97` and `surplus-bulk-untrusted-min96` price each
model at the tier's discount floor, as the trusted step-down tiers do, because
those routes buy any offer down to the floor, not only the best one.
It skips models already managed in `surplus-bulk-cooled`, prunes any
cooled-sibling duplicates from `surplus-bulk`, and never removes
other already-advertised models.

`surplus-bulk`, `surplus-bulk-cooled`, `surplus-bulk-min98`, and
`surplus-bulk-min97` are active with `disable-cooling: false` and
`request-retry: 0`, cooling only the dry `(auth, model)` for 60s on
marketplace-wide `503` supply/seller shortages
(`minimum_discount_supply_cooldown`, `no_healthy_sellers`,
`no_healthy_trusted_sellers`, `minimum_discount_not_met`) so `/min99 -> /min98
-> /min97` step-down stops hammering dry floors while leaving healthy models
unaffected, keeping transient `404` supply errors (`minimum_discount_not_met`,
`no_healthy_sellers`, `no_healthy_trusted_sellers`), `429`, and generic
`500`/`502`/`503`/`504` as `action: "continue"` (avoiding 12h `404` lockouts);
`surplus-bulk-fallback` (`qwen3-235b-a22b-2507`) remains disabled while its
`/min99/v1` sellers are dry. Opt-in `surplus-bulk-untrusted`,
`surplus-bulk-untrusted-min98`, and `surplus-bulk-untrusted-min97` keep the same
`503` supply cooldown rules while mapping `429` to
`action: "continue-and-cooldown"` so a saturated key cools down (honouring
`Retry-After` with a 10s floor, or 1s exponential backoff) and sheds load to
healthy sibling keys instead of amplifying `429` bursts. Active `free` providers
(`openrouter-free-3`, `openrouter-free-fallback`, `nvidia-free` through
`nvidia-free-5` except the disabled `nvidia-free-4`) likewise set
`disable-cooling: true` with `429`/`502`/`503`/`504` (plus `500`/`529` on
`nvidia-free` through `nvidia-free-5` and
`openrouter-free-fallback`, and degraded-function `400` plus `404` on
`openrouter-free-fallback`) mapped to `action: "continue"` (while preserving
`401`/`402`/`410` cooldown rules, plus `404` and degraded-function `400`
cooldown rules on the other pools) so transient rate-limit, routing, and
overload waves never blackhole `model: "free"` or `$0` fallback routes into
`auth_unavailable`.
A request with `X-Exact-Model: true` is answered by the named model or not at
all in the trusted `surplus-bulk` pools: the Surplus gate returns a plain `503`
instead of another pool model, and leaves the shared cooldowns alone.
DeepSeek spillover (`surplus-deepseek-bulk-fallback`) targets liquid `/min99/v1`
`openai-gpt-oss-120b` so dry `/min99` windows cool down immediately instead of
amplifying `404` requests into account-wide `429` cooldowns.

A fallback can have a shorter context window or output limit than the requested
model. On bulk and DeepSeek spillover routes, HTTP 400 responses matching
`context_length_exceeded`, `maximum context length` or `max_tokens is too large`
advance to the next route without cooling down the seller.

The following chat and coding models carry explicit catalog metadata.
Limits, tool support (`supported_features`), and USD list prices per million
tokens come from the [Surplus catalog](https://api.surplusintelligence.ai/v1/models).
OpenCode accepts all three GLM 5.4 input types (text, image and video).
The [Pi model schema](https://pi.dev/schemas/models.schema.json) permits
only text and image inputs.
Tokscale reports list prices for the requested alias. The seller discount
and the actual fallback model can change the billed cost.

| Model | Context | Max output | Tools advertised | Input | Output |
| --- | ---: | ---: | --- | ---: | ---: |
| `glm-5.4` | 1,000,000 | 131,072 | Yes | 1.40 | 4.40 |
| `gpt-6-luna` | 1,050,000 | 128,000 | Yes | 0.10 | 0.50 |
| `gpt-5.6-luna` | 1,050,000 | 128,000 | Yes | 0.20 | 1.20 |
| `gemini-3-5-flash-lite` | 1,000,000 | 65,536 | Yes | 0.30 | 2.50 |
| `qwen3-coder-next` | 256,000 | 16,000 | No | 0.12 | 0.80 |
| `glm-4.5-air` | 128,000 | 32,768 | Yes | 0.17 | 0.98 |
| `deepseek-v3.1` | 128,000 | 8,000 | No | 0.26 | 0.975 |
| `qwen3-coder` | 256,000 | 65,536 | Yes | 0.30 | 1.00 |
| `devstral-2-123b` | 256,000 | 32,000 | Yes | 0.40 | 2.00 |
| `qwen3-coder-30b-a3b-instruct` | 256,000 | 16,000 | No | 0.11 | 0.44 |
| `qwen3-next-80b-a3b-instruct` | 256,000 | 16,384 | Yes | 0.095 | 1.10 |
| `nvidia-nemotron-3-super-120b` | 256,000 | 32,000 | Yes | 0.075 | 0.40 |

When changing a bulk model, update the registry, CLIProxy routes and payload
filter, [Pi](config/pi/models.tpl.json), both [OpenCode](config/opencode/opencode.tpl.jsonc)
providers, and [Tokscale](config/tokscale/custom-pricing.json). Run `make llm-update`.

## Free campaign models

[models.free.json](models.free.json) holds time-limited free models served by
the CLIProxy campaign providers. Key `foo` fills `__FREE_FOO__`; there are no
`_PRETTY` or `_NONDOT` forms. `union` is the upstream ID behind the reserved
`free` alias on `openrouter-campaign`. The rest are exposed under their own IDs
on the keyless `opencode-campaign`. A `foo-<provider>` key holds the upstream ID
another provider serves under the `foo` alias: `minimax-flash` routes through
OpenRouter (`minimax-flash-openrouter`) and Ollama Cloud (`minimax-flash-ollama`).

When a campaign rotates its model, change the value and run `make llm-update`.
When a campaign ends, delete the key and its `models:` entry in
[config.tpl.yaml](config/cliproxyapi/config.tpl.yaml).

## CLIProxy allowlist

CLIProxy serves the Codex OAuth models (`__GPT_LUNA__`, `__GPT_SOL__`,
`__GPT_ASTRA__`, `gpt-5.6-terra`, `gpt-5.5`), the DeepSeek compatibility
aliases (`deepseek-v4.1-flash-1017` and `deepseek-v4.1-flash-uncensored`), `free`, and
the bulk and `models.free.json` models. Models that Codex OAuth
cannot serve are removed with `oauth-excluded-models`, which matches upstream
IDs and has no negation, so a new upstream Codex model is served until it is
added there.

## The shared fallback chain

Harnesses that support runtime fallback use one chain, in this order:

```
deepseek-v4.1-flash-1017  (primary)
  -> free           (CLIProxy multi-provider $0 pool: OpenRouter :free / openrouter/free and direct NVIDIA NIM routes)
```

Rules:

- `deepseek-v4.1-flash-1017` is the only DeepSeek model on any automatic path.
- Every hop resolves through CLIProxy, so provider-level rotation (Surplus ->
  Ollama -> Aliyun -> Verboo/CommandCode -> NVIDIA -> OpenRouter -> OpenCode) already happens inside a single hop. Do not add a hop
  that repeats the primary model.
- Keep the chain model-diverse. Each hop should be a different vendor family so
  a vendor-wide outage cannot exhaust the chain.

## Per-harness assignments

### Fallback-capable

| Harness | Default | Fallback chain | Config |
| --- | --- | --- | --- |
| OpenCode | `shunkakinoki/openai-gpt-oss-120b` | Surplus bulk chain (no `free`, `glm-4.7-flash`, or `nvidia-nemotron-3-nano-30b-a3b`), `shunkakinoki/` prefix | [opencode-fallback.tpl.jsonc](config/opencode/opencode-fallback.tpl.jsonc) |
| Pi | `cliproxyapi/free` (`defaultModel`) | Surplus bulk chain (no `free`, `glm-4.7-flash`, or `nvidia-nemotron-3-nano-30b-a3b`), `cliproxyapi/` prefix | [fallback.tpl.json](config/pi/fallback.tpl.json) |
| OpenClaw | `cliproxy/gpt-6-luna` | `deepseek-v4.1-flash-1017` -> `free` -> `claude-haiku-5-5` -> `gpt-6.2-sol` -> `claude-sonnet-5-6`, `cliproxy/` prefix | [openclaw.tpl.json](config/openclaw/openclaw.tpl.json) |
| Hermes | `cliproxy/deepseek-v4.1-flash-1017` | `free` -> `gpt-6-luna` -> `glm-5.3` -> `qwen3.6-27b` -> `claude-haiku-5-5` -> `gpt-6.2-sol` -> `gpt-5.6-luna` -> `claude-sonnet-5-6` via `fallback_providers` | [config.tpl.yaml](config/hermes/config.tpl.yaml) |
| OMP | `cliproxyapi/deepseek-v4.1-flash-1017` | shared chain, `cliproxyapi/` prefix | [config.tpl.yml](config/omp/config.tpl.yml) |

OpenCode fallback is driven by the `opencode-runtime-fallback@0.2.3` plugin:

| Setting | Value |
| --- | --- |
| `retry_on_errors` | `401, 404, 429, 500, 502, 503, 504, 524` |
| `retryable_error_patterns` | `unknown provider for model`, `Model is unavailable` |
| `max_fallback_attempts` | `9` |
| `cooldown_seconds` | `60` |
| `timeout_seconds` | `30` |

OpenClaw and Hermes have no equivalent error-pattern matcher, so they hard-fail
on the `unknown provider for model <prefixed-name>` 400 that OpenCode absorbs.
OMP uses native `retry.fallbackChains` instead of a plugin.

Hermes also runs a Mixture-of-Agents preset: reference models
`deepseek-v4.1-flash-1017` + `minimax-m3`, aggregator `deepseek-v4.1-flash-1017`.

### No fallback chain

| Harness | Role | Model | Config |
| --- | --- | --- | --- |
| OpenCode | `title` agent | `shunkakinoki/openai-gpt-oss-20b` | [opencode.tpl.jsonc](config/opencode/opencode.tpl.jsonc) |
| OpenCode | `code-reviewer` agent | `shunkakinoki/openai-gpt-oss-120b` | [opencode.tpl.jsonc](config/opencode/opencode.tpl.jsonc) |
| OMP | `smol`, `commit`, `task` | `cliproxyapi/free` | [config.tpl.yml](config/omp/config.tpl.yml) |
| OMP | `slow`, `vision`, `plan` | `cliproxyapi/deepseek-v4.1-flash-1017` | |
| Codex | default | `gpt-6.2-sol` | [config.tpl.toml](config/codex/config.tpl.toml) |
| Codex | subagents | `gpt-6-luna` | |
| Codex | `qwen-local` profile | `qwen3.5-0.8b-optiq` (LM Studio) | |
| Claude Code | subagents, `opus` alias | `claude-opus-5-6` | [settings.tpl.json](config/claude/settings.tpl.json) |
| Claude Code | `sonnet`, `haiku` aliases | `claude-sonnet-5-6` | |
| Antigravity | default | `gemini-3.8-flash` (native Antigravity provider) | [settings.tpl.json](config/antigravity/settings.tpl.json) |
| Factory (droid) | session default | `deepseek-v4-flash-0731` (Droid Core) | [settings.tpl.json](config/factory/settings.tpl.json) |
| Factory (droid) | custom models | `custom:deepseek-v4.1-flash-1017-0`, `custom:free-1` via `https://cliproxy.shunkakinoki.com/v1` | [settings.tpl.json](config/factory/settings.tpl.json) |
| aichat | default | `cliproxy:deepseek-v4.1-flash-1017` | [config.tpl.yaml](config/aichat/config.tpl.yaml) |
| DSH web | default | `deepseek-v4.1-flash-1017` via `https://cliproxy.shunkakinoki.com/v1` (native DeepSeek adapter) | [settings.tpl.yaml](config/dsh/settings.tpl.yaml) |
| Reasonix | `default_model` | `cliproxy-deepseek-flash` -> `deepseek-v4.1-flash-1017` via `https://cliproxy.shunkakinoki.com/v1` | [config.tpl.toml](config/reasonix/config.tpl.toml) |
| llm | default | `deepseek-v4.1-flash-1017` | [default_model.tpl.txt](config/llm/default_model.tpl.txt) |
| Handy | transcript post-process | `@preset/deepseek-v4.1-flash-1017` (OpenRouter) | [settings_store.tpl.json](config/handy/settings_store.tpl.json) |

OMP selects only `cliproxyapi/*`. Subagent overrides use
`deepseek-v4.1-flash-1017` for the hard-task roles and `free` for the lightweight
roles.
The registry in [models.tpl.yml](config/omp/models.tpl.yml) lists the
CLIProxy aliases and discovers the rest from remote `/v1/models`.
OMP fallback uses the shared chain (`deepseek-v4.1-flash-1017` -> `free`).

The optional `deepseek-v4.1-flash-uncensored` alias is exposed in the explicit
model catalogs for OpenCode, OpenClaw, OMP, Pi, Factory, aichat, and `llm`.
It remains selectable by name without becoming a default or automatic fallback.

### Fish shortcuts

The `l` suffix means local (LM Studio), `c` means CLIProxyAPI, `h` means
headless.

| Function | Model |
| --- | --- |
| `ocxe`, `ocxeh` | `cliproxyapi/deepseek-v4.1-flash-1017` |
| `ocxel`, `ocxelh` | `lmstudio/qwen3.5-0.8b-optiq` |
| `coxe`, `coxeh` | `gpt-6.2-sol` |
| `coxec`, `coxech` | `gpt-6-luna` (`--profile cliproxy`) |
| `coxel`, `coxelh` | `qwen3.5-0.8b-optiq` (`--oss --local-provider lmstudio`) |
| `pixe`, `pixeh` | `cliproxyapi/deepseek-v4.1-flash` |
| `pixel`, `pixelh` | `lmstudio/qwen3.5-0.8b-optiq` |

## CLIProxy routing

Three provider prefixes appear above. All three are CLIProxy. Each harness names
its own, so the prefix alone does not tell you remote vs local. `cliproxyapi/`
in particular means different endpoints in different harnesses.

| Prefix | Harness | Endpoint |
| --- | --- | --- |
| `shunkakinoki/` | OpenCode | `https://cliproxy.shunkakinoki.com/v1` (remote) |
| `cliproxy/` | OpenClaw, Hermes | `https://cliproxy.shunkakinoki.com/v1` (remote) |
| `cliproxyapi/` | OpenCode | `http://localhost:8317/v1` (local) |
| `cliproxyapi/` | OMP | `https://cliproxy.shunkakinoki.com/v1` (remote) |
| `cliproxyapi/` | Pi | `https://cliproxy.shunkakinoki.com/v1` (remote) |

Every one of them resolves through
[config.tpl.yaml](config/cliproxyapi/config.tpl.yaml).

`routing.strategy` is `round-robin`: within the highest ready priority tier,
credentials rotate one at a time. `priority` still decides which tier is
eligible at all, so a request only reaches a lower tier once every credential
above it is cooling down or unavailable.

| Provider | Priority | DeepSeek / Surplus models served |
| --- | --- | --- |
| `surplus-bulk`, `surplus-bulk-cooled` | 305 | `/min99/v1` exact bulk IDs and shared `surplus-bulk` alias (`<= $1.00 / 1B` worst case, plus the named over-cap deep pools) |
| `surplus-bulk-min98` | 304 | Auto-derived `/min98/v1` step-down (`<= $1.00/1B` blended, `<= $1.50/1B` 0%-cache): `openai-gpt-oss-120b`, `gemma-4-e2b`, `mistral-5-nano`, `openai-gpt-oss-20b`, `hy4-flash`, `nvidia-nemotron-3-5-lightning-30b-a3b`, `gemma-3-4b-it`, `nvidia-nemotron-nano-9b-v2`, `nvidia-nemotron-3-nano-30b-a3b`, `glm-4.7-flash`, plus approved exact step-downs (`gpt-6-luna`, `gpt-5.6-luna`, `deepseek-v4.1-flash-1017`, `deepseek-v4.1-flash-1214`, `glm-4.7`, `gemini-3.1-flash-lite`, `gemma-4-26b-a4b-it`, `gemma-4-31b-it`, `qwen3-235b-a22b-2507`, `gemma-3-27b-it`, `openai-gpt-oss-safeguard-20b`) |
| `surplus-bulk-min97` | 303 | Auto-derived `/min97/v1` step-down (`<= $1.00/1B` blended, `<= $1.50/1B` 0%-cache): `gemma-4-e2b`, `mistral-5-nano`, `openai-gpt-oss-20b`, plus approved exact step-downs (`gpt-6-luna`, `gpt-5.6-luna`, `deepseek-v4.1-flash-1214`, `glm-4.7-flash`, `gemma-4-26b-a4b-it`, `gemma-4-31b-it`, `qwen3-235b-a22b-2507`, `gemma-3-27b-it`, `openai-gpt-oss-safeguard-20b`) |
| `surplus-bulk-untrusted`, `surplus-bulk-untrusted-min98`, `surplus-bulk-untrusted-min97` | 305-303 | Opt-in `untrusted/<model>` -> `<model>` (`force-mapping: true`) tiers backed by dedicated `SURPLUS_UNTRUSTED_API_KEY` (supports CSV pools `SURPLUS_UNTRUSTED_API_KEYS` and suffixed accounts `SURPLUS_UNTRUSTED_API_KEY_*`, plus optional `SURPLUS_UNTRUSTED_MIN98_API_KEY*` override on `surplus-bulk-untrusted-min98` and `SURPLUS_UNTRUSTED_MIN97_API_KEY*` override on `surplus-bulk-untrusted-min97`, both falling back to `SURPLUS_UNTRUSTED_API_KEY*`; omitted cleanly when unset); `untrusted/deepseek-v4-flash` is on min99 and min98 only, with no trusted route |
| `morph-deepseek` | 304 | `morph-dsv41flash-abliterated` -> `deepseek-v4.1-flash-uncensored` only |
| `surplus-deepseek` | 301 | Disabled; `/min99/v1` `deepseek-v4.1-flash-1214` and `deepseek-v4-flash` aliased to `deepseek-v4.1-flash`, `deepseek-v4.1-flash-1017`, `deepseek-v4-flash` |
| `surplus-bulk-fallback` | 295 | Disabled; cross-model `/min99/v1` fallback (`qwen3-235b-a22b-2507`) for eligible bulk IDs |
| `surplus-deepseek-bulk-fallback` | 134 | DeepSeek spillover (`deepseek-v4.1-flash-1017`, `deepseek-v4.1-flash`, `deepseek-v4-flash`) through `/min99/v1` `openai-gpt-oss-120b` only |
| `boundless-deepseek-fallback` | 133 | Last Boundless attempt (`deepseek-v4.1-flash`, `deepseek-v4-flash`, `deepseek-v4.1-flash-uncensored`) through `deepseek/deepseek-v4.1-flash-1214` |
| `nvidia-free-3`, `nvidia-free-4`, `nvidia-free-2`, `nvidia-free-5` | 96-93 | Direct `$0` NVIDIA NIM primary `free` pool (`poolside/laguna-xs-2.1` 96, `thinkingmachines/inkling-2-small` 95 (`nvidia-free-4`, disabled: upstream leaves requests hanging), `nvidia/nemotron-3-nano-omni-30b-a3b-reasoning` 94, `thinkingmachines/inkling-2-mini` 93) aliased to `free` with independent per-model RPM buckets ahead of daily-capped `openrouter-free-fallback` |
| `openrouter-free-fallback` | 92 | Isolated `$0` `openrouter/free` router fallback for `free` only below the four primary direct NIM pools (ignores `google-ai-studio` and `nvidia` via `payload.override-raw`; no Surplus bulk spillover) |
| `nvidia-free` | 91 | Direct `$0` NVIDIA NIM tail fallback (`qwen/qwen4-35b-a3b`) aliased to `free` below `openrouter-free-fallback` |
| `ollama-cloud` | 300 | `deepseek-v4.1-flash` aliased to `deepseek-v4.1-flash-1017` |
| `aliyun` | 200 | `deepseek-v4-flash-0731` aliased to `deepseek-v4.1-flash-1017` |
| `verboo`, `commandcode` | 150 | `deepseek-v4-flash-0731` aliased to `deepseek-v4.1-flash-1017` |
| `openrouter` | 100 | `deepseek/deepseek-v4.1-flash` aliased to `deepseek-v4.1-flash-1017` |
| `opencode` | 90 | `deepseek-v4-flash` aliased to `deepseek-v4.1-flash-1017` |
| `surplus` | 150 | `openai-gpt-oss-120b`, `gpt-6-luna`, `deepseek-v4.1-flash-uncensored` (explicit uncensored alias only), and standard `deepseek-v4.1-flash`, `deepseek-v4.1-flash-1017`, `deepseek-v4-flash` spillover |

Standard `deepseek-v4.1-flash-1017` requests go to flat-rate tiers
(`ollama-cloud`, `opencode`, etc.) while `surplus-deepseek` stays disabled.
Standard DeepSeek aliases never spill into `deepseek-v4.1-flash-uncensored`.
`deepseek-v4.1-flash-uncensored` uses Morph's `morph-dsv41flash-abliterated` first,
then Surplus, then Morph again, and ends on Boundless's standard
`deepseek-v4.1-flash-1214`, which is not uncensored. The Surplus route goes
through the Surplus gate, which answers a supply or price refusal with `503`
instead of Surplus's `404`, so OpenCode keeps retrying if every provider is dry.

### Provider failure classification

CLIProxy retries a provider when it reports a rate limit or transient upstream
failure. Some OpenAI-compatible providers report temporary model capacity as
HTTP 400, so the DeepSeek providers carry a narrow `request-scoped-errors` rule
for the exact `Model is unavailable` response. The rule uses
`continue-and-cooldown`: the current provider is cooled down and the same model
is tried at the next eligible priority. Other HTTP 400 responses remain
terminal client errors.

| Provider | Known model-unavailable response | 429 behavior | Failover action |
| --- | --- | --- | --- |
| `morph-deepseek` | HTTP 400, `Model is unavailable` | provider rate limit | continue and cool down |
| `surplus-bulk` | HTTP 400, `Model is unavailable` | provider rate limit | continue (no cooldown) |
| `surplus-deepseek` | HTTP 400, `Model is unavailable` | provider rate limit | continue (no cooldown) |
| `nvidia` | HTTP 400, `Model is unavailable` | provider rate limit | continue and cool down |
| `nvidia-free`, `nvidia-free-2`, `nvidia-free-3`, `nvidia-free-4`, `nvidia-free-5` | HTTP 400, `Model is unavailable`, `DEGRADED function`, `DEGRADED function cannot be invoked` | provider rate limit (continue without cooldown) | HTTP 400: continue and cool down; HTTP 422 (`input rejected by content safety screening`) and HTTP 500/502/503/504/529: continue without cooldown |
| `openrouter-free-fallback` | HTTP 400, `Model is unavailable`, `DEGRADED function`, `DEGRADED function cannot be invoked`, `requires a non-empty 'tools' array` | provider rate limit (continue without cooldown) | HTTP 400 (degraded/unavailable/tool-only), HTTP 403 (non-content-filter), HTTP 404, and HTTP 500/502/503/504/529: continue without cooldown |
| `opencode` | HTTP 400, `Upstream request failed: Model is unavailable` | provider rate limit | continue and cool down |
| `ollama-cloud` | HTTP 400, `Model is unavailable` | provider rate limit | continue and cool down |
| `aliyun` | HTTP 400, `Model is unavailable` | provider rate limit | continue and cool down |
| `verboo` | HTTP 400, `Model is unavailable` | provider rate limit | continue and cool down |
| `commandcode` | HTTP 400, `Model is unavailable` | provider rate limit | continue and cool down |
| `openrouter` | HTTP 400, `Model is unavailable` | provider rate limit | continue and cool down |

The 400 entries are configuration contracts for observed or compatible
provider responses; refresh them when a provider trace shows a different
body. Do not add a blanket HTTP 400 retry rule.
## Changing a model

1. To swap a model version everywhere: edit [models.json](models.json) (or
   [models.bulks.json](models.bulks.json) for Surplus bulk models), run
   `make llm-update`, commit the template and generated files together.
2. To change a default or a fallback hop for one harness: edit that harness's
   `.tpl.*` file, run `make llm-update`.
3. Update the matching assertions in `spec/llm_update_spec.sh`,
   `spec/openclaw_hydrate_spec.sh`, `spec/hermes_hydrate_spec.sh`, and
   `spec/cliproxyapi_spec.sh`, then run `shellspec`.

## Codex CLIProxy profiles

Codex loads named profile files from `~/.codex/<name>.config.toml`.
Activation installs the files from `config/codex/profiles/`; `make llm-update`
hydrates their model IDs from `models.json`.

| Profile | Model key | Command |
| --- | --- | --- |
| `cliproxy` | `gpt-luna` | `coxec` or `codex --profile cliproxy` |
| `cliproxy-astra` | `gpt-astra` | `codex --profile cliproxy-astra` |
| `cliproxy-sol` | `gpt-sol` | `codex --profile cliproxy-sol` |
| `cliproxy-luna` | `gpt-luna` | `codex --profile cliproxy-luna` |

The default `cliproxy` profile remains Luna for fleet consumers. Every profile
uses the existing `cliproxyapi` provider and `CLIPROXY_API_KEY`; none consumes a
host's native Codex login. `qwen-local` also uses a named profile file.
