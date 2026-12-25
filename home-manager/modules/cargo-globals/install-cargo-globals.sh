#!/usr/bin/env bash

set -euo pipefail

# Skip during boot on Linux (SYSTEMCTL_BIN set by nix activation)
if [ -n "${SYSTEMCTL_BIN:-}" ] && [ "$("$SYSTEMCTL_BIN" is-system-running 2>/dev/null)" = "starting" ]; then
  echo "System is booting, skipping cargo globals install"
  exit 0
fi

# Ensure stable toolchain is installed (RUSTUP_BIN set by nix activation)
if [ -n "${RUSTUP_BIN:-}" ]; then
  "$RUSTUP_BIN" toolchain install stable --no-self-update || true
  "$RUSTUP_BIN" default stable || true
fi

# Skip if offline
if ! timeout 3 bash -c 'exec 3<>/dev/tcp/1.1.1.1/53' 2>/dev/null; then
  echo "Network unavailable, skipping cargo globals install"
  exit 0
fi

# Set macOS SDK path for linker (required in Nix environments)
if [[ $OSTYPE == "darwin"* ]]; then
  if command -v xcrun &>/dev/null; then
    SDKROOT=$(xcrun --show-sdk-path 2>/dev/null || true)
    export SDKROOT
  fi
fi

# Install cargo global packages from Cargo.toml
# Reads dependencies from ~/dotfiles/Cargo.toml and installs them globally

CARGO_TOML="${HOME}/dotfiles/Cargo.toml"

# Exit if no Cargo.toml exists
if [ ! -f "$CARGO_TOML" ]; then
  echo "No ${CARGO_TOML} found, skipping cargo globals install"
  exit 0
fi

# Check for required tools
if ! command -v cargo &>/dev/null; then
  echo "cargo not found, skipping cargo globals install"
  exit 0
fi

if ! command -v dasel &>/dev/null; then
  echo "dasel not found, skipping cargo globals install"
  exit 0
fi

if ! command -v jq &>/dev/null; then
  echo "jq not found, skipping cargo globals install"
  exit 0
fi

# Parse dependencies from Cargo.toml (supports version strings and git tables)
DEPS=$(dasel query dependencies -i toml -o json <"$CARGO_TOML" 2>/dev/null | jq -c 'to_entries[]' 2>/dev/null || true)

if [ -z "$DEPS" ]; then
  echo "No dependencies found in Cargo.toml"
  exit 0
fi

# Get currently installed packages (cargo's native cache)
INSTALLED=$(cargo install --list 2>/dev/null || true)
declare -A INSTALLED_MAP=()
declare -A INSTALLED_GIT_REV=()

while read -r line; do
  case "$line" in
  "" | " "*) continue ;;
  *)
    if [[ $line =~ ^([^[:space:]]+)[[:space:]]v([^[:space:]:]+) ]]; then
      pkg="${BASH_REMATCH[1]}"
      INSTALLED_MAP["$pkg"]="${BASH_REMATCH[2]}"
      if [[ $line =~ \#([0-9a-fA-F]+)\):$ ]]; then
        INSTALLED_GIT_REV["$pkg"]="${BASH_REMATCH[1]}"
      fi
    fi
    ;;
  esac
done <<<"$INSTALLED"

while read -r dep; do
  [ -z "$dep" ] && continue
  NAME=$(echo "$dep" | jq -r '.key')
  KIND=$(echo "$dep" | jq -r 'if (.value|type)=="string" then "version" elif (.value.version) then "version" elif (.value.git) then "git" else "unknown" end')

  case "$KIND" in
  version)
    VERSION=$(echo "$dep" | jq -r 'if (.value|type)=="string" then .value else .value.version end')
    if [ -n "$NAME" ] && [ -n "$VERSION" ] && [ "$VERSION" != "null" ]; then
      # Check if already installed at this version (format: "crate_name v1.2.3:")
      if [ "${INSTALLED_MAP[$NAME]:-}" = "$VERSION" ]; then
        echo "$NAME@$VERSION already installed, skipping"
        continue
      fi
      echo "Installing $NAME@$VERSION..."
      if ! cargo install "$NAME" --version "$VERSION" --locked 2>&1; then
        echo "Failed to install $NAME@$VERSION with --locked, skipping..."
      fi
    fi
    ;;
  git)
    GIT_URL=$(echo "$dep" | jq -r '.value.git')
    BRANCH=$(echo "$dep" | jq -r '.value.branch // empty')
    TAG=$(echo "$dep" | jq -r '.value.tag // empty')
    REV=$(echo "$dep" | jq -r '.value.rev // empty')
    if [ -n "$NAME" ] && [ -n "$GIT_URL" ]; then
      INSTALLED_REV="${INSTALLED_GIT_REV[$NAME]:-}"
      if [ -n "${INSTALLED_MAP[$NAME]:-}" ]; then
        if [ -z "$REV" ]; then
          echo "$NAME already installed (git), skipping"
          continue
        elif [ "${#INSTALLED_REV}" -ge 7 ] && [ "${#REV}" -ge 7 ] && { [[ ${REV,,} == "${INSTALLED_REV,,}"* ]] || [[ ${INSTALLED_REV,,} == "${REV,,}"* ]]; }; then
          echo "$NAME@$INSTALLED_REV already installed (git), skipping"
          continue
        fi
        echo "$NAME installed at ${INSTALLED_REV:-unknown}, updating to ${REV:0:8}..."
      else
        echo "Installing $NAME from $GIT_URL..."
      fi
      INSTALL_ARGS=(--git "$GIT_URL")
      if [ -n "$REV" ]; then
        INSTALL_ARGS+=(--rev "$REV")
        if [ -n "${INSTALLED_MAP[$NAME]:-}" ]; then
          INSTALL_ARGS+=(--force)
        fi
      elif [ -n "$TAG" ]; then
        INSTALL_ARGS+=(--tag "$TAG")
      elif [ -n "$BRANCH" ]; then
        INSTALL_ARGS+=(--branch "$BRANCH")
      fi
      if ! cargo install "$NAME" "${INSTALL_ARGS[@]}" --locked 2>&1; then
        echo "Failed to install $NAME from git with --locked, skipping..."
      fi
    fi
    ;;
  *)
    if [ -n "$NAME" ]; then
      echo "Skipping $NAME (unsupported dependency format)"
    fi
    ;;
  esac
done <<<"$DEPS"

# Cargo links each binary to a glibc in the Nix store that nothing there refers
# to, so garbage collection deletes it and the binary no longer starts.
GCROOT_DIR="${XDG_STATE_HOME:-$HOME/.local/state}/cargo-globals/gcroots"
mkdir -p "$GCROOT_DIR"
for BIN in "${CARGO_HOME:-$HOME/.cargo}"/bin/*; do
  HEADERS=$(readelf --program-headers "$BIN" 2>/dev/null || true)
  [[ $HEADERS =~ (/nix/store/[^/]+) ]] || continue
  if ! nix-store --realise "${BASH_REMATCH[1]}" --add-root "$GCROOT_DIR/${BIN##*/}" >/dev/null; then
    echo "Failed to keep the glibc of ${BIN##*/}"
  fi
done

echo "cargo globals check complete"
