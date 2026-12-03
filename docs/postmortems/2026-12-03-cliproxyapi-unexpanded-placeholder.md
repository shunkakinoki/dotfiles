# Postmortem: CLIProxyAPI 4.5-Hour Outage From Unexpanded Model Placeholder (2026-12-03)

## Summary

On 2026-12-03 from ~18:00 UTC to 22:33 UTC (~4.5 hours), `cliproxyapi.service` on `kyber` crash-looped 1,334 times, returning Cloudflare HTTP 502 on `https://cliproxy.shunkakinoki.com/v1/models` and dropping fleet completed-request token throughput to `779.7k` tokens/10min (vs `234.1M`/10min 24h mean).

## Root Cause

Three compounding defects caused `config/cliproxyapi/config.template.yaml` to be overwritten with an unexpanded template placeholder and later baked into `/nix/store`:

1. **`make-updater.service` lacked `pkgs.gnugrep` on `PATH`**: `home-manager/services/make-updater/default.nix` included `gawk`, `gnused`, `coreutils`, `jq`, and `gnumake`, but omitted `pkgs.gnugrep`.
2. **`scripts/llm-update.sh` silently skipped placeholder expansion when `grep` was missing**: line 207 guarded the `awk` expansion with `if grep -Fq '__GEMINI_NEON_ANTIGRAVITY_ALIASES__' "$tmp"; then`. Under `set -euo pipefail`, a missing command inside an `if` condition exits `127` without aborting the script. `make-updater.service` logged `grep: command not found`, evaluated the `if` as false, skipped expanding `__GEMINI_NEON_ANTIGRAVITY_ALIASES__`, and overwrote `config/cliproxyapi/config.template.yaml` with the literal placeholder while printing `OK: config/cliproxyapi/config.template.yaml`.
3. **Delayed failure on container restart**: a Home Manager activation on `kyber` at `2026-12-03T07:36Z` packaged the dirty `config.template.yaml` into `/nix/store` and symlinked `/home/ubuntu/.cli-proxy-api/config.template.yaml` to it. The already-running `cliproxyapi` container stayed healthy until the scheduled `18:00Z` `make cliproxy-update` pulled `CLIProxyAPI v8.1.14` and restarted the container. `start.sh` re-rendered `/home/ubuntu/.cli-proxy-api/config.yaml` from the broken symlink, causing `CLIProxyAPI` to fail startup with `yaml: unmarshal errors: line 959: cannot unmarshal !!str '__GEMIN...' into []config.OAuthModelAlias`.

## Timeline (UTC)

- `2026-12-03 07:30Z` (and every 3h): `make-updater.service` ran `scripts/llm-update.sh` without `grep` on `PATH`, overwriting `~/dotfiles/config/cliproxyapi/config.template.yaml` with literal `__GEMINI_NEON_ANTIGRAVITY_ALIASES__`.
- `2026-12-03 07:36Z`: Home Manager built and symlinked `/home/ubuntu/.cli-proxy-api/config.template.yaml` to the broken `/nix/store/.../config.template.yaml`.
- `2026-12-03 18:00Z`: `make cliproxy-update` pulled `CLIProxyAPI v8.1.14` and restarted `cliproxyapi.service`; container entered crash loop (1,334 restarts).
- `2026-12-03 22:33Z`: Restored `~/dotfiles/config/cliproxyapi/config.template.yaml` from git, replaced the broken symlink at `/home/ubuntu/.cli-proxy-api/config.template.yaml` with the expanded template, and restarted `cliproxyapi.service`. Local `:8317` and `https://cliproxy.shunkakinoki.com/v1/models` immediately returned HTTP 401 (`0.318s`).

## Fixes

1. Add `pkgs.gnugrep` to `systemd.user.services.make-updater` `PATH` in `home-manager/services/make-updater/default.nix` with a regression check in `spec/make_updater_spec.sh`.
2. Remove the `if grep -Fq` guard in `scripts/llm-update.sh`: run the `awk` expansion unconditionally, check its exit status, and fail closed via `awk` if `__GEMINI_NEON_ANTIGRAVITY_ALIASES__` remains in any rendered output before overwriting the target file.
