# FreeLLMAPI Service

Opt-in local Docker service running [tashfeenahmed/freellmapi](https://github.com/tashfeenahmed/freellmapi) bound strictly to `127.0.0.1:3001` as an additional `$0` free-tier failover pool behind CLIProxyAPI (`freellmapi` priority `98` -> `auto:smart`, `freellmapi-fallback` priority `97` -> `auto:balanced`).

## Enabling on a Host

1. Generate an at-rest encryption key and persist it into `~/.freellmapi/.env` (`chmod 600`, never commit secrets):

```bash
install -d -m 700 ~/.freellmapi
printf 'FREELLMAPI_ENCRYPTION_KEY=%s\n' "$(openssl rand -hex 32)" >> ~/.freellmapi/.env
chmod 600 ~/.freellmapi/.env
```

2. Optionally place a declarative startup config at `~/.freellmapi/config.json` (`chmod 600`) with your free provider keys and admin credentials, then start the service:

```bash
# Linux (systemd user unit)
systemctl --user restart freellmapi

# macOS (launchd agent)
launchctl kickstart -k "gui/$(id -u)/org.nix-community.home.freellmapi"
```

3. Copy the unified `freellmapi-...` API key from the local dashboard (`http://127.0.0.1:3001`) into `~/dotfiles/.env`:

```bash
FREELLMAPI_API_KEY="freellmapi-..."
# Optional override (defaults to http://127.0.0.1:3001/v1)
# FREELLMAPI_BASE_URL="http://127.0.0.1:3001/v1"
```

4. Re-render CLIProxyAPI so the `freellmapi` and `freellmapi-fallback` pools activate:

```bash
# Linux
systemctl --user reload cliproxyapi

# macOS
launchctl kickstart -k "gui/$(id -u)/org.nix-community.home.cliproxyapi"
```

When `FREELLMAPI_ENCRYPTION_KEY` is unset, the service exits cleanly without invoking Docker, and CLIProxyAPI renders `api-key-entries: []`.
