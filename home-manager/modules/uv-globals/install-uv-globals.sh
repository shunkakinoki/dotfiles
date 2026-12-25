#!/usr/bin/env bash

set -euo pipefail

# Skip during boot on Linux (SYSTEMCTL_BIN set by nix activation)
if [ -n "${SYSTEMCTL_BIN:-}" ] && [ "$("$SYSTEMCTL_BIN" is-system-running 2>/dev/null)" = "starting" ]; then
  echo "System is booting, skipping uv globals install"
  exit 0
fi

# Skip if offline
if ! timeout 3 bash -c 'exec 3<>/dev/tcp/1.1.1.1/53' 2>/dev/null; then
  echo "Network unavailable, skipping uv globals install"
  exit 0
fi

PYPROJECT="${HOME}/dotfiles/pyproject.toml"

if [ ! -f "$PYPROJECT" ]; then
  echo "No ${PYPROJECT} found, skipping uv globals install"
  exit 0
fi

if ! command -v uv &>/dev/null; then
  echo "uv not found, skipping uv globals install"
  exit 0
fi

if ! command -v tomlq &>/dev/null; then
  echo "tomlq not found, skipping uv globals install"
  exit 0
fi

# Install uv global tools from pyproject.toml
# Reads dependencies from ~/dotfiles/pyproject.toml and installs them as global tools
echo "Installing uv global tools from pyproject.toml..."

PYTHON_VERSION=$(tomlq -r '.project["requires-python"]' "$PYPROJECT" 2>/dev/null | sed 's/[^0-9.]//g')
PYTHON_VERSION=${PYTHON_VERSION:-3.13}

DEPS=$(tomlq -r '.["dependency-groups"].tools[]' "$PYPROJECT" 2>/dev/null)
PRERELEASE_PKGS=$(tomlq -r '.tool["uv-globals"].prerelease[]?' "$PYPROJECT" 2>/dev/null || true)
# name=url lines from [tool.uv-globals.git-tools] (git-only; not PyPI)
GIT_TOOLS=$(tomlq -r '.tool["uv-globals"]["git-tools"] | to_entries[]? | "\(.key)=\(.value)"' "$PYPROJECT" 2>/dev/null || true)

if [ -z "$DEPS" ] && [ -z "$GIT_TOOLS" ]; then
  echo "No dependencies found in pyproject.toml"
  exit 0
fi

EXCLUDED=""
if [ "${UV_GLOBALS_GPU:-0}" != "1" ]; then
  EXCLUDED=$(tomlq -r '.tool["uv-globals"].gpu[]?' "$PYPROJECT" 2>/dev/null || true)
fi
if [ "$(uname -s)" != "Darwin" ]; then
  EXCLUDED=$(printf '%s\n%s' "$EXCLUDED" "$(tomlq -r '.tool["uv-globals"].darwin[]?' "$PYPROJECT" 2>/dev/null || true)")
fi
if [ "$(uname -s)" != "Linux" ]; then
  EXCLUDED=$(printf '%s\n%s' "$EXCLUDED" "$(tomlq -r '.tool["uv-globals"].linux[]?' "$PYPROJECT" 2>/dev/null || true)")
fi
EXCLUDED=$(printf '%s\n%s' "$EXCLUDED" "$(tomlq -r '.tool["uv-globals"].retired[]?' "$PYPROJECT" 2>/dev/null || true)")

INSTALLED=$(uv tool list 2>/dev/null || true)

# Match against these lists with here-strings, not pipes. grep -q exits on the
# match, and under pipefail the broken writer then reads as "no match".

# Excluded tools are uninstalled, not just skipped, so hosts that installed
# them before the exclusion get the disk back.
echo "$EXCLUDED" | while read -r name; do
  if [ -z "$name" ]; then
    continue
  fi
  if grep -qE "^${name} " <<<"$INSTALLED"; then
    echo "Uninstalling $name (excluded on this host)..."
    uv tool uninstall "$name" || echo "Failed to uninstall $name"
    rm -f "${HOME}/.local/bin/${name}"
  fi
  rm -f "${HOME}/.local/bin/python3-${name}"
done

# Create a wrapper so `python3-<tool> -m <tool>` uses the tool's venv python.
# A symlink won't work because Python resolves the real binary path and loses
# the venv's pyvenv.cfg, so site-packages aren't found.
write_tool_python_wrapper() {
  local name="$1"
  local tool_python="${HOME}/.local/share/uv/tools/${name}/bin/python3"
  if [ -f "$tool_python" ]; then
    rm -f "${HOME}/.local/bin/python3-${name}"
    cat >"${HOME}/.local/bin/python3-${name}" <<WRAPPER
#!/usr/bin/env bash
exec "${HOME}/.local/share/uv/tools/${name}/bin/python3" "\$@"
WRAPPER
    chmod +x "${HOME}/.local/bin/python3-${name}"
  fi
}

if [ -n "$DEPS" ]; then
  echo "$DEPS" | while read -r pkg; do
    if [ -z "$pkg" ]; then
      continue
    fi
    name=${pkg%%[><=!]*}
    if grep -qx "${name%%\[*}" <<<"$EXCLUDED"; then
      continue
    fi
    # Extract minimum version from spec (e.g. ">=0.86.2" -> "0.86.2")
    req_version=$(echo "$pkg" | sed -n 's/.*>=\([0-9][0-9.]*\).*/\1/p')
    installed_version=$(echo "$INSTALLED" | sed -n "s/^${name} v\([0-9][0-9.]*\).*/\1/p")

    # Enforce a 7-day release-age cooldown matching pyproject.toml's exclude-newer = "1 week".
    if ! exclude_newer="$(date -u -d '7 days ago' +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -v-7d +%Y-%m-%dT%H:%M:%SZ 2>/dev/null)" || [ -z "$exclude_newer" ]; then
      echo "Unable to determine uv release cutoff, skipping $pkg" >&2
      continue
    fi
    install_flags=(--python "$PYTHON_VERSION" --force --exclude-newer "$exclude_newer")
    if grep -qx "$name" <<<"$PRERELEASE_PKGS"; then
      install_flags+=(--prerelease=allow)
    fi

    if [ -n "$installed_version" ] && [ -n "$req_version" ]; then
      if printf '%s\n%s\n' "$req_version" "$installed_version" | sort -V | head -n1 | grep -qx "$req_version"; then
        echo "$name $installed_version already installed, skipping"
      else
        echo "Installing $pkg..."
        uv tool install "$pkg" "${install_flags[@]}" 2>/dev/null || echo "Failed to install $pkg, skipping..."
      fi
    else
      echo "Installing $pkg..."
      uv tool install "$pkg" "${install_flags[@]}" 2>/dev/null || echo "Failed to install $pkg, skipping..."
    fi

    write_tool_python_wrapper "$name"
  done
fi

# Git-sourced tools (e.g. Agent-Reach) — install from pinned git URL, reinstall if spec changed
if [ -n "$GIT_TOOLS" ]; then
  if ! git_exclude_newer="$(date -u -d '7 days ago' +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -v-7d +%Y-%m-%dT%H:%M:%SZ 2>/dev/null)" || [ -z "$git_exclude_newer" ]; then
    echo "Unable to determine uv release cutoff, skipping git tools" >&2
  else
    echo "$GIT_TOOLS" | while IFS= read -r entry; do
      if [ -z "$entry" ]; then
        continue
      fi
      name="${entry%%=*}"
      url="${entry#*=}"
      if [ -z "$name" ] || [ -z "$url" ] || [ "$name" = "$entry" ]; then
        echo "Skipping malformed git-tools entry: $entry"
        continue
      fi

      spec_marker="${HOME}/.local/share/uv/tools/${name}/.dotfiles-git-spec"
      recorded_url="$(cat "$spec_marker" 2>/dev/null || true)"
      if grep -qE "^${name}( |$)" <<<"$INSTALLED" && [ "$recorded_url" = "$url" ]; then
        echo "$name already installed from pinned git spec, skipping"
      else
        echo "Installing $name from $url..."
        if uv tool install "$url" --python "$PYTHON_VERSION" --force --exclude-newer "$git_exclude_newer" 2>/dev/null; then
          mkdir -p "$(dirname "$spec_marker")"
          printf '%s\n' "$url" >"$spec_marker"
        else
          echo "Failed to install $name from git, skipping..."
        fi
      fi

      write_tool_python_wrapper "$name"
    done
  fi
fi

# Write a dispatcher so `python3 -m <tool>` uses that tool's isolated Python
rm -f "${HOME}/.local/bin/python3"
cat >"${HOME}/.local/bin/python3" <<'DISPATCHER'
#!/usr/bin/env bash
prev=""
for arg in "$@"; do
  if [ "$prev" = "-m" ]; then
    per_tool="${HOME}/.local/bin/python3-${arg}"
    if [ -x "$per_tool" ]; then
      exec "$per_tool" "$@"
    fi
    break
  fi
  prev="$arg"
done
self="$(realpath "${BASH_SOURCE[0]}")"
IFS=: read -ra dirs <<< "$PATH"
for d in "${dirs[@]}"; do
  candidate="$d/python3"
  if [ -x "$candidate" ] && [ "$(realpath "$candidate")" != "$self" ]; then
    exec "$candidate" "$@"
  fi
done
echo "python3: no system python3 found in PATH" >&2
exit 127
DISPATCHER
chmod +x "${HOME}/.local/bin/python3"

echo "uv globals installation complete"
