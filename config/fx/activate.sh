#!/usr/bin/env bash
# Install the managed fx hook file and enable/trust fx hooks when supported.
# fx reads user hooks from $FX_HOME/hooks.json (default ~/.fx) in Claude Code format
# and refuses hook files that are group- or world-writable. Stable fx builds (0.0.21+)
# do not expose experimental.hooks or the `fx hook` CLI and refuse to start if
# experimental.hooks remains in settings.json; builds that support them advertise
# experimental.hooks in `fx config schema` and `hook` in `fx --help`.
# Usage: activate.sh <hooks_json> <fx_bin> [jq_bin] [flock_bin] [cliproxy_base_url]
set -euo pipefail
umask 077
HOOKS_JSON="$1"
FX_BIN="$2"
JQ_BIN="${3:-jq}"
FLOCK_BIN="${4:-flock}"
CLIPROXY_BASE_URL="${5:-}"
FX_DIR="${FX_HOME:-$HOME/.fx}"

install -d -m 700 "$FX_DIR"
# Replace atomically so a running fx session never reads a partial file without the guards.
tmp=$(mktemp "$FX_DIR/hooks.json.XXXXXX")
trust_dir=""
trap 'rm -f "$tmp"; [ -z "$trust_dir" ] || rm -rf "$trust_dir"' EXIT
cp -f "$HOOKS_JSON" "$tmp"
chmod 600 "$tmp"
mv -f "$tmp" "$FX_DIR/hooks.json"

# Enable experimental.hooks only when this fx build exposes the setting; otherwise
# prune any stale experimental.hooks left by older builds under fx's settings.lock
# so concurrent fx settings writes are never lost and stable fx can start.
fx_schema=$(FX_HOME="$FX_DIR" "$FX_BIN" config schema 2>/dev/null || true)
if [ -n "$fx_schema" ] && "$JQ_BIN" -e '.properties.experimental.properties.hooks != null' <<<"$fx_schema" >/dev/null 2>&1; then
  # fx config set merges into settings.json under fx's own settings lock.
  FX_HOME="$FX_DIR" "$FX_BIN" config set experimental.hooks true >/dev/null
elif [ -f "$FX_DIR/settings.json" ] && "$JQ_BIN" -e '(.experimental | type) == "object" and (.experimental | has("hooks"))' "$FX_DIR/settings.json" >/dev/null 2>&1; then
  (
    "$FLOCK_BIN" -w 10 9
    if [ -f "$FX_DIR/settings.json" ] && "$JQ_BIN" -e '(.experimental | type) == "object" and (.experimental | has("hooks"))' "$FX_DIR/settings.json" >/dev/null 2>&1; then
      settings_tmp=$(mktemp "$FX_DIR/settings.json.XXXXXX")
      trap 'rm -f "$settings_tmp"' EXIT
      "$JQ_BIN" '
        .experimental |= del(.hooks)
        | if (.experimental | length) == 0 then del(.experimental) else . end
      ' "$FX_DIR/settings.json" >"$settings_tmp"
      chmod 600 "$settings_tmp"
      mv -f "$settings_tmp" "$FX_DIR/settings.json"
    fi
  ) 9>>"$FX_DIR/settings.lock"
fi

# Register the managed cliproxyapi custom provider and prompt-cache / Turn-1
# context defaults under fx's settings.lock while preserving user overrides.
if [ -n "$CLIPROXY_BASE_URL" ]; then
  cliproxy_v1="${CLIPROXY_BASE_URL%/}/v1"
  (
    "$FLOCK_BIN" -w 10 9
    input_file=/dev/null
    if [ -f "$FX_DIR/settings.json" ]; then
      input_file="$FX_DIR/settings.json"
    fi
    settings_tmp=$(mktemp "$FX_DIR/settings.json.XXXXXX")
    trap 'rm -f "$settings_tmp"' EXIT
    # shellcheck disable=SC2016
    "$JQ_BIN" --slurp --arg base_url "$cliproxy_v1" '
      (.[0] // {})
      | .providers = ((.providers // {}) + {
          cliproxyapi: {
            protocol: "openai-chat-completions",
            base_url: $base_url,
            auth: { type: "bearer", env: "CLIPROXY_API_KEY" }
          }
        })
      | .cache_warming = (if has("cache_warming") then .cache_warming else true end)
      | .context_limits = (
          {
            skill_catalog_bytes: 2048,
            skill_description_bytes: 120,
            mcp_server_instructions_bytes: 1024,
            mcp_description_bytes: 120
          } + (.context_limits // {})
        )
      | .permission = (
          (.permission // {})
          | .read = (
              ({ "*": "allow" } + (.read // {}))
              + {
                "*.env": "deny",
                "*.env.*": "deny",
                "/proc/*/environ": "deny",
                "~/.ssh/*": "deny",
                "~/.aws/*": "deny",
                "~/.gnupg/*": "deny",
                "~/.doppler/*": "deny",
                "~/.kube/*": "deny",
                "~/.docker/config.json": "deny",
                "~/.netrc": "deny",
                "~/.git-credentials": "deny",
                "~/.cli-proxy-api/*": "deny",
                "~/.config/agenix/*": "deny",
                "~/.config/opencode/service.json": "deny",
                "~/.config/gh/hosts.yml": "deny",
                "~/.codex/auth.json": "deny",
                "~/.codex-t3/*": "deny",
                "~/.hermes/.env": "deny",
                "~/.hermes/config.yaml": "deny",
                "~/.openclaw/openclaw.json": "deny",
                "~/.factory/settings.json": "deny",
                "~/.t3/userdata/secrets/*": "deny"
              }
            )
          | .edit = (
              ({ "*": "allow" } + (.edit // {}))
              + {
                "*.env": "deny",
                "*.env.*": "deny",
                "~/.ssh/*": "deny",
                "~/.aws/*": "deny",
                "~/.gnupg/*": "deny",
                "~/.doppler/*": "deny",
                "~/.kube/*": "deny",
                "~/.cli-proxy-api/*": "deny",
                "~/.config/agenix/*": "deny",
                "~/.config/opencode/service.json": "deny",
                "~/.codex/auth.json": "deny",
                "~/.codex-t3/*": "deny",
                "~/.t3/userdata/secrets/*": "deny"
              }
            )
          | .bash = (
              ({ "*": "allow" } + (.bash // {}))
              + {
                "env": "deny",
                "printenv*": "deny",
                "export -p*": "deny",
                "*proc/*/environ*": "deny",
                "doppler secrets*": "deny",
                "sudo *": "deny",
                "rm -rf /*": "deny",
                "rm -rf ~/*": "deny",
                "chmod -R 777*": "deny",
                "git push --force origin main*": "deny",
                "git push -f origin main*": "deny",
                "git push --force-with-lease origin main*": "deny"
              }
            )
        )
    ' "$input_file" >"$settings_tmp"
    chmod 600 "$settings_tmp"
    mv -f "$settings_tmp" "$FX_DIR/settings.json"
  ) 9>>"$FX_DIR/settings.lock"
fi

# `fx hook trust` also trusts the current folder's repo hooks; an empty non-repo
# folder limits the approval to the person's own hook files.
fx_help=$(FX_HOME="$FX_DIR" "$FX_BIN" --help 2>/dev/null || true)
if grep -Eq '^[[:space:]]+hook[[:space:]]' <<<"$fx_help"; then
  trust_dir=$(mktemp -d)
  (cd "$trust_dir" && FX_HOME="$FX_DIR" "$FX_BIN" hook trust </dev/null >/dev/null)
fi
