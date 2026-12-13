# FreeLLMAPI Service

Opt-in local Docker service running [tashfeenahmed/freellmapi](https://github.com/tashfeenahmed/freellmapi) bound strictly to `127.0.0.1:3001` as an additional `$0` free-tier failover pool behind CLIProxyAPI (`freellmapi` priority `98` -> `auto:smart`, `freellmapi-fallback` priority `97` -> `auto:balanced`).

## Enabling on a Host

1. Generate an at-rest encryption key and store it in `~/dotfiles/.env` or `~/.freellmapi/.env` (never commit secrets):

```bash
FREELLMAPI_ENCRYPTION_KEY="$(openssl rand -hex 32)"
```

2. Optionally place a declarative startup config at `~/.freellmapi/config.json` (`chmod 600`) with your free provider keys and admin credentials, then start the service:

```bash
systemctl --user restart freellmapi
```

3. Copy the unified `freellmapi-...` API key from the local dashboard (`http://127.0.0.1:3001`) into `~/dotfiles/.env`:

```bash
FREELLMAPI_API_KEY="freellmapi-..."
# Optional override (defaults to http://127.0.0.1:3001/v1)
# FREELLMAPI_BASE_URL="http://127.0.0.1:3001/v1"
```

4. Re-render CLIProxyAPI (`systemctl --user reload cliproxyapi` or restart) so the `freellmapi` and `freellmapi-fallback` pools activate. When `FREELLMAPI_ENCRYPTION_KEY` is unset, the service exits cleanly without running a container, and CLIProxyAPI renders `api-key-entries: []`.
