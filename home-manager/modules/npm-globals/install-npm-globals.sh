#!/usr/bin/env bash
# shellcheck disable=SC2016 # jq filters use $variables of their own

set -euo pipefail

# An upgrade invoked by a provider session must outlive that session and any
# later T3 restart. The existing user service also deduplicates managed installs.
if [ "${T3_BOOT_SERVICE_UNIT:-}" = t3code.service ] ||
  grep -qsE '/t3code\.service(/|$)' "${T3_PROC_CGROUP:-/proc/self/cgroup}"; then
  "${SYSTEMCTL_BIN:-systemctl}" --user start --no-block install-npm-globals.service
  printf 'Managed package installation requested through install-npm-globals.service.\n'
  exit 0
fi

# Skip during boot on Linux (SYSTEMCTL_BIN set by nix activation)
if [ -n "${SYSTEMCTL_BIN:-}" ] && [ "$("$SYSTEMCTL_BIN" is-system-running 2>/dev/null)" = "starting" ]; then
  echo "System is booting, skipping npm globals install"
  exit 0
fi

# Probe the registry itself: nix bash's /dev/tcp never connects on Darwin, which
# made every macOS run report offline and skip the install.
if ! curl -fsS -m 5 -o /dev/null https://registry.npmjs.org/ 2>/dev/null; then
  echo "Network unavailable, skipping npm globals install"
  exit 0
fi

# Install npm global packages from package.json using bun
# Reads dependencies from ~/dotfiles/package.json and installs them globally

PACKAGE_JSON="${HOME}/dotfiles/package.json"

# Exit if no package.json exists
if [ ! -f "$PACKAGE_JSON" ]; then
  echo "No ${PACKAGE_JSON} found, skipping npm globals install"
  exit 0
fi

# Check for required tools
if ! command -v bun &>/dev/null; then
  echo "bun not found, skipping npm globals install"
  exit 0
fi

if ! command -v jq &>/dev/null; then
  echo "jq not found, skipping npm globals install"
  exit 0
fi

# Reject stale patch keys before any global package installation can run.
bun "${HOME}/dotfiles/scripts/package-patches.ts" check

repair_sqlite3_native_binding() {
  local sqlite3_dir="${GLOBAL_MODULES}/sqlite3"
  local global_install_dir="${HOME}/.bun/install/global"
  local require_sqlite3='const sqlite3 = require("sqlite3"); if (!sqlite3.Database) process.exit(1);'

  if [ ! -d "$sqlite3_dir" ]; then
    return 0
  fi

  if command -v node &>/dev/null && (cd "$global_install_dir" && node -e "$require_sqlite3") >/dev/null 2>&1; then
    echo "sqlite3 native binding already loadable"
    return 0
  fi

  if ! command -v npm &>/dev/null; then
    echo "npm not found, cannot rebuild sqlite3 native binding" >&2
    return 1
  fi

  if ! command -v node &>/dev/null; then
    echo "node not found, cannot verify sqlite3 native binding" >&2
    return 1
  fi

  echo "Rebuilding sqlite3 native binding..."
  if ! (cd "$sqlite3_dir" && npm run install --foreground-scripts); then
    echo "sqlite3 native binding rebuild failed" >&2
    return 1
  fi

  if ! (cd "$global_install_dir" && node -e "$require_sqlite3") >/dev/null 2>&1; then
    echo "sqlite3 native binding is still not loadable after rebuild" >&2
    return 1
  fi

  echo "sqlite3 native binding rebuilt"
}

# The @posthog/cli npm package is a cargo-dist launcher: `posthog-cli` is a
# native binary that, for the `api` subcommand, self-extracts its bundled
# posthog-api-cli.mjs into ${HOME}/.posthog/api-cli/<version>/ and runs it with
# node. The binary re-seeds that bundle on demand, so the bundle is never the
# missing piece -- the real runtime dependency is `node` on PATH (the bundle has
# a `#!/usr/bin/env node` shebang). Verify the `api` surface actually runs after
# install and report the true cause when it does not.
verify_posthog_api_cli() {
  local posthog_cli_dir="${GLOBAL_MODULES}/@posthog/cli"
  local posthog_cli_bin="${HOME}/.bun/bin/posthog-cli"

  [ -d "$posthog_cli_dir" ] || return 0
  [ -x "$posthog_cli_bin" ] || return 0

  if ! command -v node &>/dev/null; then
    echo "PostHog api subcommand needs node on PATH; skipping verification" >&2
    return 0
  fi

  if "$posthog_cli_bin" api tools >/dev/null 2>&1; then
    echo "PostHog API CLI bundle is loadable"
    return 0
  fi

  echo "PostHog API CLI bundle is not loadable (is node on PATH?)" >&2
  return 1
}

# Current-platform tokens used to recognise the native optionalDependency that
# actually carries a package's binary (e.g. *-darwin-arm64, @esbuild/linux-x64).
case "$(uname -s)" in
Darwin) PLATFORM_OS="darwin" ;;
Linux) PLATFORM_OS="linux" ;;
*) PLATFORM_OS="" ;;
esac
case "$(uname -m)" in
arm64 | aarch64) PLATFORM_CPU="arm64" ;;
x86_64 | amd64) PLATFORM_CPU="x64" ;;
*) PLATFORM_CPU="" ;;
esac

# Packages that only work on macOS (e.g. Xcode tooling) are skipped and pruned
# on non-Darwin hosts so Linux hosts do not install or keep them.
DARWIN_ONLY_DEPS=(xcodebuildmcp)

is_darwin_only_excluded() {
  local dep="$1"
  [ "$PLATFORM_OS" != "darwin" ] || return 1
  local excluded
  for excluded in "${DARWIN_ONLY_DEPS[@]}"; do
    [ "$dep" = "$excluded" ] && return 0
  done
  return 1
}

# Prints the name of a platform-native optionalDependency declared in the given
# package.json when none of its current-platform variants are installed.
# Emits "<native-dep-name> <declaring-version>" so callers can install the exact
# binary that bun dropped, at the version that matches its declaring wrapper.
missing_native_from_pkg() {
  local pj="$1"
  [ -f "$pj" ] || return 0
  local opt_deps name decl_ver missing=""
  opt_deps=$(jq -r '.optionalDependencies // {} | keys[]' "$pj" 2>/dev/null || true)
  [ -n "$opt_deps" ] || return 0
  decl_ver=$(jq -r '.version // empty' "$pj" 2>/dev/null || true)
  while IFS= read -r name; do
    [ -z "$name" ] && continue
    # Only weigh native deps targeting this platform.
    case "$name" in
    *"$PLATFORM_OS"*"$PLATFORM_CPU"* | *"$PLATFORM_CPU"*"$PLATFORM_OS"*) ;;
    *) continue ;;
    esac
    # Baseline/optimized and libc builds are alternatives, not prerequisites
    # that must all be installed alongside a working platform binary.
    [ -d "${GLOBAL_MODULES}/${name}" ] && return 0
    [ -n "$missing" ] || missing="$name"
  done <<<"$opt_deps"
  [ -z "$missing" ] || printf '%s %s\n' "$missing" "$decl_ver"
}

# Candidate package.json paths that may declare a package's real native binary:
# the package itself, plus its direct dependencies (thin wrappers hide the binary
# one level down, e.g. tokscale -> @tokscale/cli -> @tokscale/cli-darwin-arm64).
native_candidate_pkgs() {
  local dep="$1"
  local pj="${GLOBAL_MODULES}/${dep}/package.json"
  printf '%s\n' "$pj"
  local child
  while IFS= read -r child; do
    [ -z "$child" ] && continue
    printf '%s\n' "${GLOBAL_MODULES}/${child}/package.json"
  done < <(jq -r '.dependencies // {} | keys[]' "$pj" 2>/dev/null || true)
}

# Returns 0 when a package (or its immediate wrapper dependency) declares a
# platform-native optionalDependencies for the current OS/CPU with no installed
# variant. Many CLIs ship their real binary this way; a version-only skip would
# otherwise leave such a package "installed" yet non-functional (bun silently
# drops these transitive optional deps during global installs).
missing_native_optional_dep() {
  local dep="$1"
  [ -f "${GLOBAL_MODULES}/${dep}/package.json" ] || return 1
  [ -n "$PLATFORM_OS" ] && [ -n "$PLATFORM_CPU" ] || return 1

  local pj
  while IFS= read -r pj; do
    [ -n "$(missing_native_from_pkg "$pj")" ] && return 0
  done < <(native_candidate_pkgs "$dep")
  return 1
}

# Directly install the platform-native binary package that bun dropped for a
# wrapper dep, at the version its declaring package pins, so wrapper and binary
# always match. Returns 0 when the binary is present afterwards. Preferred over
# reinstalling the wrapper, which just re-triggers the same bun drop.
repair_native_optional_dep() {
  local dep="$1"
  local pj found native decl_ver spec
  while IFS= read -r pj; do
    found=$(missing_native_from_pkg "$pj")
    [ -n "$found" ] && break
  done < <(native_candidate_pkgs "$dep")
  [ -n "$found" ] || return 1

  native="${found%% *}"
  decl_ver="${found##* }"
  spec="$native"
  [ -n "$decl_ver" ] && spec="${native}@${decl_ver}"
  echo "Installing missing native binary: $spec"
  timeout 600 bun add --global "$spec" --minimum-release-age 0 2>/dev/null ||
    echo "Install failed: $spec" >&2
  purge_bun_npm_shim
  [ -d "${GLOBAL_MODULES}/${native}" ]
}

# Remove the npm "bun" wrapper package from global node_modules.
# Some transitive deps pull in the "bun" npm package whose postinstall
# downloads a bun binary. When that postinstall is skipped/fails, it leaves
# a stub .bin/bun shim that shadows the real system bun, breaking every
# subsequent postinstall that shells out to bun (e.g. @railway/cli).
purge_bun_npm_shim() {
  local gm="${HOME}/.bun/install/global/node_modules"
  if [ -d "${gm}/bun" ]; then
    rm -rf "${gm}/bun"
    rm -f "${gm}/.bin/bun" "${gm}/.bin/bunx"
    echo "Removed broken bun npm shim from global node_modules"
  fi
}

# Bun's global installer can leave replaced package trees and top-level
# transitive packages behind after upgrades. Rebuild the reachable package
# graph from the managed global roots and remove only unreachable top-level
# packages. Native/platform payloads are deliberately preserved because some
# wrappers load them dynamically without declaring a normal dependency edge.
prune_unreachable_global_packages() {
  [ -d "${GLOBAL_MODULES}" ] || return 0
  [ -f "${GLOBAL_PKG}" ] || return 0
  if ! command -v node &>/dev/null; then
    echo "node not found, skipping unreachable global package cleanup" >&2
    return 0
  fi

  if ! node - "${GLOBAL_MODULES}" "${GLOBAL_PKG}" <<'NODE'
const fs = require("node:fs");
const path = require("node:path");

const [modules, manifestPath] = process.argv.slice(2);
const globalRoot = path.dirname(modules);
const manifest = JSON.parse(fs.readFileSync(manifestPath, "utf8"));
const preserve = /linux|darwin|win32|musl|gnu|baseline|binding|native|node-addon|hashline|t3code|@oven/i;
const readJson = (file) => {
  try {
    return JSON.parse(fs.readFileSync(file, "utf8"));
  } catch {
    return null;
  }
};
const real = (directory) => {
  try {
    return fs.realpathSync.native(directory);
  } catch {
    return directory;
  }
};
const packageDirectory = (base, name) => {
  for (const candidate of [
    path.join(base, "node_modules", name),
    path.join(modules, name),
  ]) {
    if (fs.existsSync(path.join(candidate, "package.json"))) return candidate;
  }
  return null;
};

const reachable = new Set();
const roots = {
  ...(manifest.dependencies || {}),
  ...(manifest.optionalDependencies || {}),
};
const queue = Object.keys(roots)
  .map((name) => packageDirectory(globalRoot, name))
  .filter(Boolean);
while (queue.length > 0) {
  const directory = queue.pop();
  const identity = real(directory);
  if (reachable.has(identity)) continue;
  reachable.add(identity);
  const packageJson = readJson(path.join(directory, "package.json"));
  if (!packageJson) continue;
  const dependencies = {
    ...(packageJson.dependencies || {}),
    ...(packageJson.optionalDependencies || {}),
    ...(packageJson.peerDependencies || {}),
  };
  for (const name of Object.keys(dependencies)) {
    const dependency = packageDirectory(directory, name);
    if (dependency) queue.push(dependency);
  }
}

const topLevel = [];
for (const entry of fs.readdirSync(modules, { withFileTypes: true })) {
  if (entry.name.startsWith(".")) continue;
  const directory = path.join(modules, entry.name);
  if (entry.name.startsWith("@") && entry.isDirectory()) {
    for (const child of fs.readdirSync(directory, { withFileTypes: true })) {
      const childDirectory = path.join(directory, child.name);
      if (child.isDirectory() && fs.existsSync(path.join(childDirectory, "package.json"))) {
        topLevel.push([`${entry.name}/${child.name}`, childDirectory]);
      }
    }
  } else if (entry.isDirectory() && fs.existsSync(path.join(directory, "package.json"))) {
    topLevel.push([entry.name, directory]);
  }
}

let removed = 0;
for (const [name, directory] of topLevel) {
  if (reachable.has(real(directory)) || preserve.test(name)) continue;
  fs.rmSync(directory, { recursive: true, force: true });
  removed += 1;
}

let replaced = 0;
for (const name of fs.readdirSync(modules)) {
  if (!name.startsWith(".old-")) continue;
  fs.rmSync(path.join(modules, name), { recursive: true, force: true });
  replaced += 1;
}

console.log(`Pruned ${removed} unreachable global packages and ${replaced} stale Bun replacement trees`);
NODE
  then
    echo "global package manifest could not be read, skipping unreachable package cleanup" >&2
  fi
}

# Succeeds when a declared bin is neither a script (#!) nor an ELF/Mach-O
# binary, e.g. a placeholder that the package's postinstall replaces.
unexecutable_bin() {
  local dep_dir="${GLOBAL_MODULES}/$1"
  [ -f "${dep_dir}/package.json" ] || return 1
  local target magic
  while IFS= read -r target; do
    [ -n "$target" ] && [ -f "${dep_dir}/${target}" ] || continue
    magic=$(head -c4 "${dep_dir}/${target}" | od -An -tx1 | tr -d ' \n')
    case "$magic" in
    2321* | 7f454c46 | cffaedfe | cefaedfe | cafebabe) ;;
    *) return 0 ;;
    esac
  done < <(jq -r '.bin | if type == "string" then . elif type == "object" then .[] else empty end' "${dep_dir}/package.json" 2>/dev/null)
  return 1
}

run_postinstall_if_needed() {
  local dep="$1"
  local dep_dir="${GLOBAL_MODULES}/${dep}"
  local pj="${dep_dir}/package.json"
  [ -f "$pj" ] || return 0
  local postinstall
  postinstall=$(jq -r '.scripts.postinstall // empty' "$pj" 2>/dev/null || true)
  [ -n "$postinstall" ] || return 0
  local bin_dir="${dep_dir}/bin"
  if [ -d "$bin_dir" ] && ! unexecutable_bin "$dep"; then
    local has_native=false
    for f in "$bin_dir"/*; do
      [ -f "$f" ] || continue
      case "$f" in *.js | *.cjs | *.mjs | *.exe) continue ;; esac
      has_native=true
      break
    done
    if $has_native; then
      return 0
    fi
  fi
  echo "Running postinstall for $dep (native binary missing)..."
  if command -v node &>/dev/null; then
    (cd "$dep_dir" && node -e "
      const {execSync} = require('child_process');
      execSync($(printf '%s' "$postinstall" | jq -Rs .), {stdio: 'inherit', cwd: '.'});
    ") 2>&1 || echo "Postinstall failed for $dep" >&2
  fi
}

# Applies a jq filter to the global manifest, writing only when the result
# differs. Arguments are passed to jq.
update_global_pkg() {
  local updated
  updated=$(jq "$@" "$GLOBAL_PKG") || return 0
  [ "$updated" != "$(cat "$GLOBAL_PKG")" ] || return 0
  printf '%s\n' "$updated" >"${GLOBAL_PKG}.tmp" &&
    mv "${GLOBAL_PKG}.tmp" "$GLOBAL_PKG"
}

# Fingerprint of what the overrides and patches installs read and produce, so
# they rerun only after the dotfiles or the global install changed.
global_install_state() {
  {
    jq -c '[.overrides, .patchedDependencies]' "$PACKAGE_JSON"
    while IFS= read -r patch; do
      cat "${HOME}/dotfiles/${patch}"
    done < <(jq -r '(.patchedDependencies // {})[]' "$PACKAGE_JSON")
    cat "$GLOBAL_PKG" "${GLOBAL_DIR}/bun.lock"
  } 2>/dev/null | cksum || true
}

echo "Installing npm global packages from package.json using bun..."
cd "${HOME}/dotfiles"

# Trust postinstall scripts by writing trustedDependencies directly into the
# global package.json. Avoids `bun pm -g trust` which runs postinstall scripts
# for already-installed packages, causing long downloads and lock contention.
GLOBAL_DIR="${HOME}/.bun/install/global"
GLOBAL_PKG="${HOME}/.bun/install/global/package.json"
APPLIED_STATE="${GLOBAL_DIR}/.dotfiles-applied-state"
CHANGED=false
TRUSTED_DEPS=$(jq -c '[.trustedDependencies[]?]' "$PACKAGE_JSON" 2>/dev/null || echo '[]')
if [ "$TRUSTED_DEPS" != "[]" ] && [ -f "$GLOBAL_PKG" ]; then
  echo "Setting trustedDependencies in global package.json..."
  update_global_pkg --argjson trusted "$TRUSTED_DEPS" '.trustedDependencies = $trusted'
fi
STALE=()
if [ -f "$GLOBAL_PKG" ]; then
  GLOBAL_DEPS=$(jq -r '.dependencies | keys[]?' "$GLOBAL_PKG" 2>/dev/null || true)
  if [ -n "$GLOBAL_DEPS" ]; then
    while IFS= read -r dep; do
      [ -z "$dep" ] && continue
      if is_darwin_only_excluded "$dep" || ! jq -e --arg dep "$dep" '.dependencies | has($dep)' "$PACKAGE_JSON" >/dev/null 2>&1; then
        STALE+=("$dep")
      fi
    done <<<"$GLOBAL_DEPS"
  fi
fi

if [ "${#STALE[@]}" -gt 0 ]; then
  CHANGED=true
  echo "Removing ${#STALE[@]} stale packages..."
  for dep in "${STALE[@]}"; do
    timeout 600 bun remove --global "$dep" 2>/dev/null || echo "Remove failed: $dep"
    if [ -f "$GLOBAL_PKG" ] && jq -e --arg dep "$dep" '.dependencies | has($dep)' "$GLOBAL_PKG" >/dev/null 2>&1; then
      update_global_pkg --arg dep "$dep" 'del(.dependencies[$dep])'
    fi
    rm -rf "${HOME}/.bun/install/global/node_modules/$dep"
  done
fi

purge_bun_npm_shim

# Build list of packages that need installing or updating
GLOBAL_MODULES="${HOME}/.bun/install/global/node_modules"
DEPS=$(jq -r '.dependencies | to_entries[] | "\(.key)=\(.value)"' "$PACKAGE_JSON" 2>/dev/null || true)
MISSING=()
if [ -n "$DEPS" ]; then
  while IFS= read -r entry; do
    dep="${entry%%=*}"
    wanted="${entry#*=}"
    if is_darwin_only_excluded "$dep"; then
      echo "$dep is Darwin-only, skipping"
      continue
    fi
    # Only the patch-aware install below may change these packages.
    if jq -e --arg dep "$dep" '(.patchedDependencies // {}) | keys | any(capture("^(?<name>.+)@[^@]+$").name == $dep)' "$PACKAGE_JSON" >/dev/null; then
      continue
    fi
    # Extract minimum version from semver spec (e.g. "^2.1.92" -> "2.1.92").
    # Prerelease tags stay: digits inside one ("-gd81f0f") are not the version.
    wanted_ver="${wanted#"${wanted%%[0-9]*}"}"
    installed_ver=""
    pkg_json="${GLOBAL_MODULES}/${dep}/package.json"
    if [ -f "$pkg_json" ]; then
      installed_ver=$(jq -r '.version // empty' "$pkg_json" 2>/dev/null || true)
    fi
    if [ -n "$installed_ver" ] && [ -n "$wanted_ver" ]; then
      min_ver=$(printf '%s\n%s\n' "$wanted_ver" "$installed_ver" | sort -V | head -n1)
      if [ "$min_ver" = "$wanted_ver" ]; then
        # Version matches, but only skip if the native binary is actually
        # present. Drop a broken install so the reinstall below refetches it.
        if missing_native_optional_dep "$dep"; then
          echo "$dep@$installed_ver installed but native binary missing"
          # Install the dropped binary directly; reinstalling the wrapper just
          # re-triggers the same bun transitive-optional drop.
          CHANGED=true
          if repair_native_optional_dep "$dep"; then
            echo "$dep native binary repaired in place"
            run_postinstall_if_needed "$dep"
            continue
          fi
          echo "$dep native binary repair failed, reinstalling wrapper"
          rm -rf "${GLOBAL_MODULES:?}/${dep}"
          MISSING+=("$dep")
          continue
        fi
        echo "$dep@$installed_ver already installed, skipping"
        continue
      fi
    fi
    if [ -n "$installed_ver" ]; then
      echo "$dep@$installed_ver installed, want $wanted_ver, updating"
      MISSING+=("$dep")
    else
      MISSING+=("$dep")
    fi
  done <<<"$DEPS"
fi

# Install missing packages one by one
if [ "${#MISSING[@]}" -gt 0 ]; then
  CHANGED=true
  echo "Installing ${#MISSING[@]} missing packages..."
  for dep in "${MISSING[@]}"; do
    timeout 600 bun add --global "$dep" --minimum-release-age 0 2>/dev/null || echo "Install failed: $dep"
    purge_bun_npm_shim
    run_postinstall_if_needed "$dep"
    # Heal in the same run: bun drops transitive platform binaries on fresh
    # global installs, so repair immediately instead of waiting for next activation.
    if missing_native_optional_dep "$dep"; then
      if repair_native_optional_dep "$dep"; then
        run_postinstall_if_needed "$dep"
      else
        echo "Native binary repair failed: $dep" >&2
      fi
    fi
  done
else
  echo "All npm global packages already installed"
fi

# Remove stale shims left behind by prior Bun global installs
BUN_BIN="${HOME}/.bun/bin"
if [ -d "$BUN_BIN" ]; then
  find "$BUN_BIN" -mindepth 1 -maxdepth 1 -type l 2>/dev/null | while read -r shim; do
    if [ ! -e "$shim" ]; then
      rm -f "$shim"
      echo "Removed dangling bun shim: $(basename "$shim")"
    fi
  done
fi

OVERRIDES=$(jq -c '.overrides // empty' "$PACKAGE_JSON" 2>/dev/null || true)
PATCHES=$(jq -c '(.patchedDependencies // {}) | select(length > 0)' "$PACKAGE_JSON")
if [ -n "$PATCHES" ] && [ ! -f "$GLOBAL_PKG" ]; then
  echo "Error: global package manifest missing; cannot apply package patches" >&2
  exit 1
fi

if ! $CHANGED && [ "$(global_install_state)" != "$(cat "$APPLIED_STATE" 2>/dev/null)" ]; then
  CHANGED=true
fi
# A CLI that updates itself through npm replaces its package without a trace in
# Bun's manifest or lockfile.
if ! $CHANGED && [ -n "$PATCHES" ] &&
  ! bun "${HOME}/dotfiles/scripts/package-patches.ts" installed "$GLOBAL_DIR" 2>/dev/null; then
  CHANGED=true
fi

INSTALL_OK=true
if $CHANGED && [ -f "$GLOBAL_PKG" ]; then
  # Apply dependency overrides to the global install
  # Bun's flat hoisting can resolve incompatible versions (e.g. pino@10 vs pino-http@10.5)
  if [ -n "$OVERRIDES" ]; then
    update_global_pkg --argjson overrides "$OVERRIDES" '.overrides = $overrides'
    (cd "${HOME}/.bun/install/global" && timeout 600 bun install 2>/dev/null) || INSTALL_OK=false
    purge_bun_npm_shim
    echo "Applied dependency overrides to global install"
  fi

  # Apply package patches to the global install. Bun resolves patchedDependencies
  # paths against the global dir, so each patch file is copied there first. Each
  # patched package is also pinned in the global manifest: a copy left in
  # node_modules without a manifest entry passes the install check above, but
  # bun install never patches it.
  if [ -n "$PATCHES" ]; then
    while IFS= read -r patch; do
      [ -z "$patch" ] && continue
      mkdir -p "$(dirname "${GLOBAL_DIR}/${patch}")"
      cp -f "${HOME}/dotfiles/${patch}" "${GLOBAL_DIR}/${patch}"
    done < <(jq -r '.[]' <<<"$PATCHES")
    update_global_pkg --argjson patches "$PATCHES" '
      .patchedDependencies = $patches
      | .dependencies += ($patches | keys | map(capture("^(?<name>.+)@(?<version>[^@]+)$") | {(.name): .version}) | add)
    '
    if (cd "$GLOBAL_DIR" && timeout 600 bun install); then
      echo "Applied package patches to global install"
    else
      echo "Error: applying package patches to global install failed" >&2
      purge_bun_npm_shim
      exit 1
    fi
    bun "${HOME}/dotfiles/scripts/package-patches.ts" installed "$GLOBAL_DIR"
    purge_bun_npm_shim
  fi
fi

# Install platform-matching optionalDependencies (e.g. claude-code-darwin-arm64).
# Bun's transitive-optional resolution silently drops these when the parent's
# postinstall is blocked by ignoreScripts, so we install the matching variant
# directly. MUST run after the overrides `bun install` above, which prunes
# optional deps. Filter by os-arch[-libc] suffix in the package name.
OPTIONAL_DEPS=$(jq -r '.optionalDependencies // {} | to_entries[] | "\(.key)=\(.value)"' "$PACKAGE_JSON" 2>/dev/null || true)
if [ -n "$OPTIONAL_DEPS" ]; then
  PLATFORM_OS=""
  case "$(uname -s)" in
  Darwin) PLATFORM_OS="darwin" ;;
  Linux) PLATFORM_OS="linux" ;;
  *) PLATFORM_OS="$(uname -s | tr '[:upper:]' '[:lower:]')" ;;
  esac
  PLATFORM_ARCH=""
  case "$(uname -m)" in
  arm64 | aarch64) PLATFORM_ARCH="arm64" ;;
  x86_64) PLATFORM_ARCH="x64" ;;
  *) PLATFORM_ARCH="$(uname -m)" ;;
  esac
  PLATFORM_SUFFIX="${PLATFORM_OS}-${PLATFORM_ARCH}"
  PLATFORM_MUSL_SUFFIX="${PLATFORM_SUFFIX}-musl"

  while IFS= read -r entry; do
    dep="${entry%%=*}"
    [ -z "$dep" ] && continue
    # Match exact platform variant. Skip musl on darwin/win32.
    if [[ $dep == *"-${PLATFORM_SUFFIX}" ]]; then
      :
    elif [ "$PLATFORM_OS" = "linux" ] && [[ $dep == *"-${PLATFORM_MUSL_SUFFIX}" ]]; then
      # Only install musl variant on actual musl systems (NixOS uses glibc by default).
      if ! ldd --version 2>&1 | grep -qi musl; then
        continue
      fi
    else
      continue
    fi
    val="${entry#*=}"
    # Resolve the spec to install and the exact version we expect on disk.
    # For plain semver ranges (claude-code pattern) bun resolves latest, so we
    # can't predict the version; want_ver stays empty and presence alone is fine.
    spec="$dep"
    want_ver=""
    if [[ $val == npm:* ]]; then
      # Aliased native binary (codex pattern): npm:@openai/codex@<ver>.
      # These packages are PUBLISHED as <base>@<ver>-<platform-suffix> (e.g.
      # @openai/codex@0.142.5-darwin-arm64) and only that suffixed tarball
      # carries the vendor binary. A bare <base>@<ver> pin (no suffix) silently
      # reinstalls the generic JS wrapper under the platform dir name -- no
      # binary -- and the CLI dies with "Missing optional dependency". So we
      # reconstruct the suffixed spec here regardless of how package.json pins it.
      alias_spec="${val#npm:}"     # @openai/codex@0.142.2
      base_name="${alias_spec%@*}" # @openai/codex
      base_ver="${alias_spec##*@}" # 0.142.2 (fallback if parent not installed)
      # Prefer the ACTUALLY INSTALLED parent version so the binary always matches
      # the wrapper even when the package.json pins have drifted behind it.
      base_pj="${GLOBAL_MODULES}/${base_name}/package.json"
      if [ -f "$base_pj" ]; then
        installed_base=$(jq -r '.version // empty' "$base_pj" 2>/dev/null || true)
        [ -n "$installed_base" ] && base_ver="$installed_base"
      fi
      suffix="${dep#"${base_name}"-}" # darwin-arm64
      if [ -n "$suffix" ] && [ "$suffix" != "$dep" ]; then
        want_ver="${base_ver}-${suffix}"
      else
        want_ver="$base_ver"
      fi
      spec="${dep}@npm:${base_name}@${want_ver}"
    fi
    # Consider the dep installed only when its payload is REAL. Bun's transitive
    # optional resolution can leave a phantom empty dir (passes -d, holds no
    # binary), and a stale/wrong-suffix pin leaves the generic wrapper (wrong
    # version). Both must be torn down and reinstalled, not skipped on -d alone.
    dep_pj="${GLOBAL_MODULES}/${dep}/package.json"
    if [ -f "$dep_pj" ]; then
      have_ver=$(jq -r '.version // empty' "$dep_pj" 2>/dev/null || true)
      if [ -z "$want_ver" ] || [ "$have_ver" = "$want_ver" ]; then
        echo "$dep@${have_ver:-unknown} already installed, skipping"
        continue
      fi
      echo "$dep@${have_ver:-unknown} installed, want $want_ver, reinstalling"
    elif [ -d "${GLOBAL_MODULES}/${dep}" ]; then
      echo "$dep present but empty (phantom dir), reinstalling"
    fi
    CHANGED=true
    rm -rf "${GLOBAL_MODULES:?}/${dep}"
    # Bun's `bun add -g <pkg>` is a no-op if <pkg> is already in the global
    # package.json's optionalDependencies (it never materializes the dir).
    # Strip from optionalDependencies first so the add becomes a real install.
    if [ -f "$GLOBAL_PKG" ] && jq -e --arg dep "$dep" '.optionalDependencies | has($dep)' "$GLOBAL_PKG" >/dev/null 2>&1; then
      update_global_pkg --arg dep "$dep" 'del(.optionalDependencies[$dep])'
    fi
    echo "Installing platform-native: $spec"
    timeout 600 bun add --global "$spec" --minimum-release-age 0 2>/dev/null || echo "Install failed: $spec"
    purge_bun_npm_shim
    # Verify the payload actually materialized; bun can silently no-op.
    if [ ! -f "${GLOBAL_MODULES}/${dep}/package.json" ]; then
      echo "Warning: $dep still missing after install ($spec)" >&2
    fi
  done <<<"$OPTIONAL_DEPS"
fi

# Strip non-matching platform-variant entries from global optionalDependencies.
# Bun lists them but never materializes them (os/cpu mismatch), so they just
# accumulate and clutter the global package.json across runs.
if [ -f "$GLOBAL_PKG" ]; then
  STALE_OPTIONAL=$(jq -r '.optionalDependencies // {} | keys[]?' "$GLOBAL_PKG" 2>/dev/null || true)
  if [ -n "$STALE_OPTIONAL" ]; then
    while IFS= read -r dep; do
      [ -z "$dep" ] && continue
      if ! jq -e --arg dep "$dep" '.dependencies | has($dep)' "$GLOBAL_PKG" >/dev/null 2>&1; then
        update_global_pkg --arg dep "$dep" 'del(.optionalDependencies[$dep])'
      fi
    done <<<"$STALE_OPTIONAL"
  fi
  # Drop the optionalDependencies key entirely if now empty.
  if [ "$(jq -r '.optionalDependencies // {} | length' "$GLOBAL_PKG" 2>/dev/null)" = "0" ]; then
    update_global_pkg 'del(.optionalDependencies)'
  fi
fi

# Deduplicate overridden packages from nested node_modules
# Bun can install the same package at both top-level and nested locations.
# When packages use Symbols (like pino), two copies create incompatible
# instances. Remove nested copies of any overridden package so everything
# resolves to the single top-level version.
# Range keys ("tar@<8.0.2") name no directory, so only plain names are searched.
if $CHANGED; then
  while IFS= read -r pkg; do
    [ -n "$pkg" ] || continue
    find "$GLOBAL_MODULES" -mindepth 3 -maxdepth 4 -type d -name "$pkg" \
      -path "*/node_modules/$pkg" \
      ! -path "$GLOBAL_MODULES/$pkg" 2>/dev/null | while read -r nested; do
        rm -r "$nested"
        echo "Deduplicated nested $pkg: $nested"
      done
  done < <(jq -r '(.overrides // {}) | keys[] | select(test(".@") | not)' "$PACKAGE_JSON")
fi

# Bun global installs skip some trusted postinstalls, and the overrides and
# patches `bun install` above re-resolve caret ranges, so an upgraded package
# can be left with its placeholder bin (spawn ENOEXEC).
while IFS= read -r dep; do
  [ -z "$dep" ] && continue
  if is_darwin_only_excluded "$dep"; then
    continue
  fi
  if unexecutable_bin "$dep"; then
    run_postinstall_if_needed "$dep"
  fi
done < <(jq -r '.dependencies // {} | keys[]' "$PACKAGE_JSON" 2>/dev/null)

# grok's node bin launches $GROK_HOME/bin/grok, which only its postinstall
# repoints at the installed version, so a skipped postinstall keeps the old one.
GROK_PKG="${GLOBAL_MODULES}/@xai-official/grok/package.json"
# T3 Code advertises Grok as requiring a manual update when the managed global
# package is behind npm. Keep this provider on its upstream release channel at
# every managed activation.
grok_version=$(jq -r '.version // empty' "$GROK_PKG" 2>/dev/null || true)
grok_latest=$(curl -fsS -m 10 "https://registry.npmjs.org/@xai-official/grok/latest" 2>/dev/null | jq -r '.version // empty' 2>/dev/null || true)
if [ -n "$grok_version" ] && [ "$grok_version" = "$grok_latest" ]; then
  echo "@xai-official/grok@${grok_version} is the latest release"
elif timeout 600 bun add --global "@xai-official/grok@latest" --minimum-release-age 0 2>/dev/null; then
  CHANGED=true
  purge_bun_npm_shim
else
  echo "Grok update failed; retaining the installed version" >&2
fi
if [ -f "$GROK_PKG" ]; then
  grok_version=$(jq -r '.version' "$GROK_PKG")
  if [ "$(readlink "${GROK_HOME:-$HOME/.grok}/bin/grok" 2>/dev/null)" != "grok-${grok_version}" ]; then
    # Without npm's global marker the postinstall unpacks the binary into the
    # package instead and never repoints the link.
    (cd "$(dirname "$GROK_PKG")" && npm_config_global=true node bin/postinstall.js) || echo "Postinstall failed for @xai-official/grok" >&2
  fi
fi

if ! repair_sqlite3_native_binding; then
  echo "Warning: sqlite3 native binding repair failed" >&2
fi

# The PostHog check unpacks the bundle again each time, so it runs only after a
# change, as does the walk over every installed manifest.
if $CHANGED; then
  if ! verify_posthog_api_cli; then
    echo "Warning: PostHog API CLI bundle verification failed" >&2
  fi

  prune_unreachable_global_packages

  if $INSTALL_OK && [ -f "$GLOBAL_PKG" ]; then
    global_install_state >"$APPLIED_STATE"
  fi
fi

echo "npm globals installation complete"
