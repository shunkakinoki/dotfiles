#!/usr/bin/env bash
# shellcheck disable=SC2329

Describe 'npm-globals/install-npm-globals.sh'
SCRIPT="$PWD/home-manager/modules/npm-globals/install-npm-globals.sh"
# Run from a T3 session, the script would otherwise start the host's real install service.
export T3_BOOT_SERVICE_UNIT='' T3_PROC_CGROUP=/dev/null
unset SYSTEMCTL_BIN

Describe 'self-hosted upgrade delegation'
setup_delegation() {
  mock_bin_setup systemctl timeout bun jq curl
  NPM_TEST_HOME="$(mktemp -d)"
  export NPM_TEST_HOME
  export SYSTEMCTL_BIN="$MOCK_BIN/systemctl"
  export T3_BOOT_SERVICE_UNIT=t3code.service
  export T3_PROC_CGROUP="$NPM_TEST_HOME/cgroup"
  printf '0::/user.slice/independent.service\n' >"$T3_PROC_CGROUP"
  printf '#!/usr/bin/env bash\nexit 1\n' >"$MOCK_BIN/curl"
}
cleanup_delegation() {
  mock_bin_cleanup
  rm -rf "$NPM_TEST_HOME"
  unset NPM_TEST_HOME SYSTEMCTL_BIN T3_BOOT_SERVICE_UNIT T3_PROC_CGROUP
}
Before 'setup_delegation'
After 'cleanup_delegation'

It 'moves provider package installation to the independent managed service'
When run env HOME="$NPM_TEST_HOME" bash "$SCRIPT"
The status should be success
The output should include 'Managed package installation requested'
The contents of file "$MOCK_LOG" should include '--user start --no-block install-npm-globals.service'
End

It 'detects the service cgroup when the caller marker is absent'
unset T3_BOOT_SERVICE_UNIT
printf '0::/user.slice/t3code.service/provider-session\n' >"$T3_PROC_CGROUP"
When run env HOME="$NPM_TEST_HOME" bash "$SCRIPT"
The status should be success
The output should include 'Managed package installation requested'
The contents of file "$MOCK_LOG" should include '--user start --no-block install-npm-globals.service'
End

It 'propagates a dispatch failure without starting an inline installation'
printf '#!/usr/bin/env bash\nexit 23\n' >"$SYSTEMCTL_BIN"
When run env HOME="$NPM_TEST_HOME" bash "$SCRIPT"
The status should equal 23
The output should equal ''
The contents of file "$MOCK_LOG" should equal ''
End

It 'executes inline in the independent service after the marker is cleared'
export T3_BOOT_SERVICE_UNIT=
When run env HOME="$NPM_TEST_HOME" bash "$SCRIPT"
The status should be success
The output should include 'Network unavailable'
The contents of file "$MOCK_LOG" should not include '--user start --no-block install-npm-globals.service'
End
End

Describe 'unreachable global package cleanup'
setup() {
  TEMP_HOME=$(mktemp -d)
  MOCK_BIN=$(mktemp -d)
  REAL_BIN_DIR="$(dirname "$(command -v jq)")"
  REAL_SYSTEM_BIN_DIR="$(dirname "$(command -v mv)")"
  REAL_NODE_DIR="$(dirname "$(command -v node)")"
  GM="$TEMP_HOME/.bun/install/global/node_modules"
  mkdir -p "$TEMP_HOME/dotfiles" "$TEMP_HOME/.bun/install/global" "$TEMP_HOME/.bun/bin"
  cat >"$TEMP_HOME/dotfiles/package.json" <<'EOF'
{
  "dependencies": { "rootcli": "1.0.0" }
}
EOF
  printf '{"dependencies":{"rootcli":"1.0.0"}}\n' >"$TEMP_HOME/.bun/install/global/package.json"
  mkdir -p "$GM/rootcli/node_modules/keptdep" "$GM/orphan" "$GM/@t3code/t3-linux-x64"
  printf '{"name":"rootcli","version":"1.0.0","dependencies":{"keptdep":"1.0.0"}}\n' >"$GM/rootcli/package.json"
  printf '{"name":"keptdep","version":"1.0.0"}\n' >"$GM/rootcli/node_modules/keptdep/package.json"
  printf '{"name":"orphan","version":"1.0.0"}\n' >"$GM/orphan/package.json"
  printf '{"name":"@t3code/t3-linux-x64","version":"1.0.0"}\n' >"$GM/@t3code/t3-linux-x64/package.json"
  mkdir -p "$GM/.old-test"
  printf 'stale\n' >"$GM/.old-test/file"
  cat >"$MOCK_BIN/timeout" <<'EOF'
#!/usr/bin/env bash
shift
exec "$@"
EOF
  chmod +x "$MOCK_BIN/timeout"
  printf '#!/usr/bin/env bash\nexit 0\n' >"$MOCK_BIN/curl"
  chmod +x "$MOCK_BIN/curl"
  cat >"$MOCK_BIN/bun" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF
  chmod +x "$MOCK_BIN/bun"
}
cleanup() {
  rm -rf "$TEMP_HOME" "$MOCK_BIN"
}
Before 'setup'
After 'cleanup'

It 'removes unreachable packages and stale replacement trees but keeps reachable packages'
When run bash -c "env -u T3_BOOT_SERVICE_UNIT -u SYSTEMCTL_BIN T3_PROC_CGROUP=/dev/null HOME='$TEMP_HOME' PATH='$MOCK_BIN:$REAL_BIN_DIR:$REAL_SYSTEM_BIN_DIR:$REAL_NODE_DIR:/usr/bin:/bin' bash '$SCRIPT' >/dev/null 2>&1; test ! -e '$GM/orphan' && test ! -e '$GM/.old-test' && test -e '$GM/rootcli' && test -e '$GM/rootcli/node_modules/keptdep' && test -e '$GM/@t3code/t3-linux-x64'"
The status should be success
End
End

Describe 'systemd activation skip'
It 'checks systemctl is-system-running to detect boot'
When run bash -c "grep 'is-system-running' '$SCRIPT'"
The output should include 'is-system-running'
End

It 'skips install during system boot'
When run bash -c "grep -A 1 'is-system-running' '$SCRIPT'"
The output should include 'skipping npm globals install'
End
End

Describe 'script properties'
It 'uses bash shebang'
When run bash -c "head -1 '$SCRIPT'"
The output should include '#!/usr/bin/env bash'
End

It 'uses strict mode'
When run bash -c "head -5 '$SCRIPT'"
The output should include 'set -euo pipefail'
End
End

Describe 'configuration'
It 'reads from dotfiles/package.json'
When run bash -c "grep 'PACKAGE_JSON=' '$SCRIPT'"
The output should include 'dotfiles/package.json'
End
End

Describe 'tool checks'
It 'checks for bun command'
When run bash -c "grep 'command -v bun' '$SCRIPT'"
The output should include 'bun'
End

It 'checks for jq command'
When run bash -c "grep 'command -v jq' '$SCRIPT'"
The output should include 'jq'
End
End

Describe 'file handling'
It 'exits gracefully when package.json is missing'
When run bash -c "grep -A 2 'if \[ ! -f' '$SCRIPT'"
The output should include 'exit 0'
End
End

Describe 'offline skip'
It 'checks network connectivity before installing'
When run bash -c "grep 'curl' '$SCRIPT'"
The output should include 'registry.npmjs.org'
End

It 'exits gracefully when offline'
When run bash -c "grep -A 2 'Network unavailable' '$SCRIPT'"
The output should include 'exit 0'
End
End

Describe 'trusted dependencies'
It 'reads trustedDependencies from package.json'
When run bash -c "grep 'trustedDependencies' '$SCRIPT'"
The output should include 'trustedDependencies'
End

It 'trusts postinstall scripts before installing'
When run bash -c "grep 'bun pm -g trust' '$SCRIPT'"
The output should include 'bun pm -g trust'
End
End

Describe 'skip already installed'
It 'checks global node_modules for installed packages'
When run bash -c "grep 'GLOBAL_MODULES=' '$SCRIPT' | head -1"
The output should include '.bun/install/global/node_modules'
End

It 'reads installed version from package.json'
When run bash -c "grep 'installed_ver' '$SCRIPT'"
The output should include 'installed_ver'
End

It 'extracts wanted version from semver spec'
When run bash -c "grep 'wanted_ver' '$SCRIPT'"
The output should include 'wanted_ver'
End

It 'skips when installed version matches wanted'
When run bash -c "grep 'already installed, skipping' '$SCRIPT'"
The output should include 'already installed, skipping'
End

It 'uses sort -V for version comparison instead of exact match'
When run bash -c "grep 'sort -V' '$SCRIPT'"
The output should include 'sort -V'
End

It 'skips when installed version is newer than wanted'
# Simulate: installed=2.9.4, wanted=2.9.3 -> should skip (min is 2.9.3)
When run bash -c "printf '2.9.3\n2.9.4\n' | sort -V | head -n1"
The output should eq '2.9.3'
End

It 'skips when installed version equals wanted'
# Simulate: installed=2.1.92, wanted=2.1.92 -> should skip
When run bash -c "printf '2.1.92\n2.1.92\n' | sort -V | head -n1"
The output should eq '2.1.92'
End

It 'detects when installed version is older than wanted'
# Simulate: installed=0.65.0, wanted=0.65.2 -> min is 0.65.0, not 0.65.2
When run bash -c "printf '0.65.2\n0.65.0\n' | sort -V | head -n1"
The output should eq '0.65.0'
End

It 'detects when update is needed'
When run bash -c "grep 'updating' '$SCRIPT'"
The output should include 'updating'
End

It 'builds a MISSING array of packages to install'
When run bash -c "grep 'MISSING' '$SCRIPT'"
The output should include 'MISSING'
End
End

Describe 'per-package installation'
It 'uses bun add --global for each package'
When run bash -c "grep 'bun add --global' '$SCRIPT'"
The output should include 'bun add --global'
End

It 'keeps Grok on the latest upstream release during managed activation'
When run bash -c "grep -F 'bun add --global \"@xai-official/grok@latest\"' '$SCRIPT' >/dev/null"
The status should be success
End

It 'installs one package at a time'
When run bash -c "grep 'bun add --global \"\$dep\"' '$SCRIPT'"
The output should include 'bun add --global'
End

It 'has a timeout per package'
When run bash -c "grep 'timeout.*bun add --global' '$SCRIPT'"
The output should include 'timeout'
End

It 'reports per-package failures'
When run bash -c "grep 'Install failed' '$SCRIPT'"
The output should include 'Install failed'
End

It 'reports when all packages are already installed'
When run bash -c "grep 'All npm global packages already installed' '$SCRIPT'"
The output should include 'All npm global packages already installed'
End
End

Describe 'dependency overrides'
It 'reads overrides from package.json'
When run bash -c "grep 'overrides' '$SCRIPT'"
The output should include 'overrides'
End

It 'applies overrides to global bun install'
When run bash -c "grep 'GLOBAL_PKG' '$SCRIPT'"
The output should include '.bun/install/global/package.json'
End

It 'runs bun install in global dir after applying overrides'
When run bash -c "grep 'cd.*bun/install/global.*bun install' '$SCRIPT'"
The output should include 'bun install'
End

It 'deduplicates nested copies of overridden packages'
When run bash -c "grep 'Deduplicated nested' '$SCRIPT'"
The output should include 'Deduplicated'
End

It 'finds nested node_modules with find command'
When run bash -c "grep 'find.*GLOBAL_MODULES' '$SCRIPT'"
The output should include 'find'
End
End

Describe 'package patches'
It 'copies patch files into the global dir and records them there'
When run bash -c "grep -E 'cp -f .*dotfiles|patchedDependencies = \\\$patches' '$SCRIPT'"
The line 1 of output should include 'cp -f'
The line 2 of output should include 'patchedDependencies'
End

It 'pins patched packages in the global manifest so bun install patches them'
When run bash -c "grep -A1 'patchedDependencies = \\\$patches' '$SCRIPT'"
The line 2 of output should include '.dependencies += ('
End

It 'pins every patched package to the exact version its patch targets'
# shellcheck disable=SC2016
When run jq -r '. as $r | $r.patchedDependencies | keys[] | capture("^(?<n>.+)@(?<v>[^@]+)$") | select($r.dependencies[.n] != .v) | .n' package.json
The output should equal ''
End

It 'ships every referenced patch file'
When run bash -c "jq -r '.patchedDependencies[]' package.json | xargs ls"
The status should be success
The output should include '.patch'
End
End

Describe 'bun npm shim purge'
It 'defines a purge_bun_npm_shim function'
When run bash -c "grep 'purge_bun_npm_shim()' '$SCRIPT'"
The output should include 'purge_bun_npm_shim'
End

It 'removes the bun package from global node_modules'
When run bash -c "grep 'rm -rf.*gm.*bun' '$SCRIPT'"
The output should include 'bun'
End

It 'removes bun shims from .bin'
When run bash -c "grep 'rm -f.*\.bin/bun' '$SCRIPT'"
The output should include '.bin/bun'
End

It 'calls purge after each bun add --global'
When run bash -c "grep -A 1 'bun add --global.*dep.*2>/dev/null' '$SCRIPT' | grep 'purge_bun_npm_shim'"
The output should include 'purge_bun_npm_shim'
End
End

Describe 'postinstall recovery'
It 'defines a run_postinstall_if_needed function'
When run bash -c "grep 'run_postinstall_if_needed()' '$SCRIPT'"
The output should include 'run_postinstall_if_needed'
End

It 'checks for postinstall script in package.json'
When run bash -c "grep 'scripts.postinstall' '$SCRIPT'"
The output should include 'scripts.postinstall'
End

It 'skips packages that already have a native binary'
When run bash -c "grep 'has_native=true' '$SCRIPT'"
The output should include 'has_native'
End

It 'calls run_postinstall_if_needed after bun add'
When run bash -c "grep -A 2 'bun add --global.*dep.*2>/dev/null' '$SCRIPT' | grep 'run_postinstall_if_needed'"
The output should include 'run_postinstall_if_needed'
End
End

Describe 'native addon repair'
It 'has a sqlite3 native binding repair step'
When run bash -c "grep 'repair_sqlite3_native_binding' '$SCRIPT'"
The output should include 'repair_sqlite3_native_binding'
End

It 'runs the sqlite3 package install script with foreground output'
When run bash -c "grep 'npm run install --foreground-scripts' '$SCRIPT'"
The output should include 'npm run install --foreground-scripts'
End

It 'verifies sqlite3 can be loaded by node'
When run bash -c "grep 'const sqlite3 = require' '$SCRIPT'"
The output should include 'const sqlite3 = require'
End
End

Describe 't3 package'
It 'declares t3 as a global dependency'
When run bash -c "jq -r '.dependencies.t3 // empty' '$PWD/package.json'"
The output should not eq ''
End

# The bun-global CLI runs under fnm's node while every nix compiler targets the
# nix glibc, so a node-pty built here could never load. The CLI does not need a
# pty -- it talks HTTP to the running t3code service -- so it stays untrusted
# and unbuilt rather than rebuilt on every activation forever.
It 'does not trust node-pty for the bun global CLI'
When run bash -c "jq -r '[.trustedDependencies[]? | select(. == \"node-pty\")] | length' '$PWD/package.json'"
The output should eq '0'
End
End

Describe 'PostHog API CLI verification'
It 'defines a PostHog API verification step'
When run bash -c "grep 'verify_posthog_api_cli()' '$SCRIPT'"
The output should include 'verify_posthog_api_cli'
End

It 'verifies the api subcommand actually runs'
When run bash -c "grep 'api tools' '$SCRIPT'"
The output should include 'api tools'
End

It 'reports node on PATH as the real dependency'
When run bash -c "grep 'needs node on PATH' '$SCRIPT'"
The output should include 'node on PATH'
End

It 'runs the PostHog verification after global installs'
When run bash -c "grep 'verify_posthog_api_cli' '$SCRIPT' | tail -1"
The output should include 'verify_posthog_api_cli'
End
End

Describe 'native binary completeness'
It 'detects a missing platform-native optionalDependency'
When run bash -c "grep 'missing_native_optional_dep' '$SCRIPT'"
The output should include 'missing_native_optional_dep'
End

It 'derives current OS and CPU tokens for native deps'
When run bash -c "grep -E 'PLATFORM_OS=|PLATFORM_CPU=' '$SCRIPT'"
The output should include 'PLATFORM_OS'
End

It 'inspects optionalDependencies of installed packages'
When run bash -c "grep 'optionalDependencies' '$SCRIPT'"
The output should include 'optionalDependencies'
End

It 'detects a version-matched package whose native binary is missing'
When run bash -c "grep 'installed but native binary missing' '$SCRIPT'"
The output should include 'installed but native binary missing'
End

It 'repairs the dropped native binary in place before reinstalling the wrapper'
When run bash -c "grep 'repair_native_optional_dep' '$SCRIPT'"
The output should include 'repair_native_optional_dep'
End

It 'follows one level of wrapper indirection to find the native binary'
When run bash -c "grep 'native_candidate_pkgs' '$SCRIPT'"
The output should include 'native_candidate_pkgs'
End
End

Describe 'native-binary reinstall integration'
setup() {
  TEMP_HOME=$(mktemp -d)
  MOCK_BIN=$(mktemp -d)
  MOCK_LOG="$TEMP_HOME/mock.log"
  REAL_BIN_DIR="$(dirname "$(command -v jq)")"
  REAL_SYSTEM_BIN_DIR="$(dirname "$(command -v mv)")"
  : >"$MOCK_LOG"

  GM="$TEMP_HOME/.bun/install/global/node_modules"
  mkdir -p "$TEMP_HOME/dotfiles" "$TEMP_HOME/.bun/install/global" "$TEMP_HOME/.bun/bin"

  cat >"$TEMP_HOME/dotfiles/package.json" <<'EOF'
{
  "dependencies": {
    "nativecli": "^1.0.0"
  }
}
EOF

  # Installed at the wanted version, but its platform-native optionalDependency
  # directory is absent -> must be reinstalled, not skipped.
  os_tok=$(uname -s | tr '[:upper:]' '[:lower:]')
  [ "$os_tok" = "darwin" ] || os_tok="linux"
  cpu_tok=$(uname -m)
  case "$cpu_tok" in arm64 | aarch64) cpu_tok=arm64 ;; *) cpu_tok=x64 ;; esac
  mkdir -p "$GM/nativecli"
  cat >"$GM/nativecli/package.json" <<EOF
{
  "name": "nativecli",
  "version": "1.0.0",
  "optionalDependencies": { "nativecli-${os_tok}-${cpu_tok}": "1.0.0" }
}
EOF

  cat >"$MOCK_BIN/timeout" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
shift
exec "$@"
EOF
  chmod +x "$MOCK_BIN/timeout"
  printf '#!/usr/bin/env bash\nexit 0\n' >"$MOCK_BIN/curl"
  chmod +x "$MOCK_BIN/curl"

  cat >"$MOCK_BIN/bun" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
printf 'bun %s\n' "$*" >>"$MOCK_LOG"
EOF
  chmod +x "$MOCK_BIN/bun"
}

cleanup() {
  rm -rf "$TEMP_HOME" "$MOCK_BIN"
}

Before 'setup'
After 'cleanup'

It 'reinstalls a package missing its platform-native binary'
When run bash -c "HOME='$TEMP_HOME' MOCK_LOG='$MOCK_LOG' PATH='$MOCK_BIN:$REAL_BIN_DIR:$REAL_SYSTEM_BIN_DIR:/usr/bin:/bin' bash '$SCRIPT' >/dev/null 2>&1; cat '$MOCK_LOG'"
The output should include 'bun add --global nativecli'
End

It 'keeps an installed native variant when an optional fallback is absent'
jq --arg fallback "nativecli-${os_tok}-${cpu_tok}-baseline" '.optionalDependencies[$fallback] = "1.0.0"' "$GM/nativecli/package.json" >"$GM/nativecli/package.json.tmp"
mv -f "$GM/nativecli/package.json.tmp" "$GM/nativecli/package.json"
mkdir -p "$GM/nativecli-${os_tok}-${cpu_tok}"
When run bash -c "HOME='$TEMP_HOME' MOCK_LOG='$MOCK_LOG' PATH='$MOCK_BIN:$REAL_BIN_DIR:$REAL_SYSTEM_BIN_DIR:/usr/bin:/bin' bash '$SCRIPT'"
The status should be success
The output should include 'nativecli@1.0.0 already installed, skipping'
The output should not include 'Installing missing native binary'
End

It 'finds an installed fallback after an absent primary variant'
jq --arg fallback "nativecli-${os_tok}-${cpu_tok}-baseline" '.optionalDependencies[$fallback] = "1.0.0"' "$GM/nativecli/package.json" >"$GM/nativecli/package.json.tmp"
mv -f "$GM/nativecli/package.json.tmp" "$GM/nativecli/package.json"
mkdir -p "$GM/nativecli-${os_tok}-${cpu_tok}-baseline"
When run bash -c "HOME='$TEMP_HOME' MOCK_LOG='$MOCK_LOG' PATH='$MOCK_BIN:$REAL_BIN_DIR:$REAL_SYSTEM_BIN_DIR:/usr/bin:/bin' bash '$SCRIPT'"
The status should be success
The output should include 'nativecli@1.0.0 already installed, skipping'
The output should not include 'Installing missing native binary'
End
End

Describe 'unexecutable bin self-heal'
setup() {
  TEMP_HOME=$(mktemp -d)
  MOCK_BIN=$(mktemp -d)
  MOCK_LOG="$TEMP_HOME/mock.log"
  REAL_BIN_DIR="$(dirname "$(command -v jq)")"
  REAL_NODE_DIR="$(dirname "$(command -v node)")"
  REAL_SYSTEM_BIN_DIR="$(dirname "$(command -v mv)")"
  : >"$MOCK_LOG"

  GM="$TEMP_HOME/.bun/install/global/node_modules"
  mkdir -p "$TEMP_HOME/dotfiles" "$TEMP_HOME/.bun/bin" "$GM/stubcli/bin"
  printf '{"dependencies":{"stubcli":"^1.0.0"}}\n' >"$TEMP_HOME/dotfiles/package.json"
  cat >"$GM/stubcli/package.json" <<'EOF'
{
  "name": "stubcli",
  "version": "1.0.0",
  "bin": { "stubcli": "bin/stubcli.exe" },
  "scripts": { "postinstall": "printf '#!/bin/sh\\n' > bin/stubcli.exe" }
}
EOF
  printf 'echo "Error: postinstall was not run" >&2\nexit 1\n' >"$GM/stubcli/bin/stubcli.exe"

  printf '#!/usr/bin/env bash\nshift\nexec "$@"\n' >"$MOCK_BIN/timeout"
  printf '#!/usr/bin/env bash\nexit 0\n' >"$MOCK_BIN/curl"
  # shellcheck disable=SC2016
  printf '#!/usr/bin/env bash\nprintf "bun %%s\\n" "$*" >>"$MOCK_LOG"\n' >"$MOCK_BIN/bun"
  chmod +x "$MOCK_BIN/timeout" "$MOCK_BIN/curl" "$MOCK_BIN/bun"
}

cleanup() {
  rm -rf "$TEMP_HOME" "$MOCK_BIN"
}

Before 'setup'
After 'cleanup'

It 'runs the postinstall of an installed package whose bin is a placeholder'
When run bash -c "HOME='$TEMP_HOME' MOCK_LOG='$MOCK_LOG' PATH='$MOCK_BIN:$REAL_BIN_DIR:$REAL_NODE_DIR:$REAL_SYSTEM_BIN_DIR:/usr/bin:/bin' bash '$SCRIPT' >/dev/null 2>&1; head -c2 '$GM/stubcli/bin/stubcli.exe'"
The output should eq '#!'
End

It 'leaves a package with a script bin alone'
printf '#!/bin/sh\n' >"$GM/stubcli/bin/stubcli.exe"
When run bash -c "HOME='$TEMP_HOME' MOCK_LOG='$MOCK_LOG' PATH='$MOCK_BIN:$REAL_BIN_DIR:$REAL_NODE_DIR:$REAL_SYSTEM_BIN_DIR:/usr/bin:/bin' bash '$SCRIPT'"
The status should be success
The output should not include 'Running postinstall for stubcli'
End
End

Describe 'grok home binary self-heal'
setup() {
  TEMP_HOME=$(mktemp -d)
  MOCK_BIN=$(mktemp -d)
  MOCK_LOG="$TEMP_HOME/mock.log"
  REAL_BIN_DIR="$(dirname "$(command -v jq)")"
  REAL_NODE_DIR="$(dirname "$(command -v node)")"
  REAL_SYSTEM_BIN_DIR="$(dirname "$(command -v mv)")"
  : >"$MOCK_LOG"

  GM="$TEMP_HOME/.bun/install/global/node_modules"
  mkdir -p "$TEMP_HOME/dotfiles" "$TEMP_HOME/.bun/bin" "$GM/@xai-official/grok/bin" "$TEMP_HOME/.grok/bin"
  printf '{"dependencies":{"@xai-official/grok":"^1.0.0"}}\n' >"$TEMP_HOME/dotfiles/package.json"
  printf '{"name":"@xai-official/grok","version":"1.0.62","bin":{"grok":"bin/grok"}}\n' >"$GM/@xai-official/grok/package.json"
  printf '#!/usr/bin/env node\n' >"$GM/@xai-official/grok/bin/grok"
  printf "require('fs').writeFileSync(process.env.MOCK_LOG, 'grok postinstall\\\\n', {flag: 'a'});\n" >"$GM/@xai-official/grok/bin/postinstall.js"
  ln -s ../downloads/grok-1.0.52 "$TEMP_HOME/.grok/bin/grok"

  printf '#!/usr/bin/env bash\nshift\nexec "$@"\n' >"$MOCK_BIN/timeout"
  printf '#!/usr/bin/env bash\nexit 0\n' >"$MOCK_BIN/curl"
  # shellcheck disable=SC2016
  printf '#!/usr/bin/env bash\nprintf "bun %%s\\n" "$*" >>"$MOCK_LOG"\n' >"$MOCK_BIN/bun"
  chmod +x "$MOCK_BIN/timeout" "$MOCK_BIN/curl" "$MOCK_BIN/bun"
}

cleanup() {
  rm -rf "$TEMP_HOME" "$MOCK_BIN"
}

Before 'setup'
After 'cleanup'

It 'runs the grok postinstall when ~/.grok/bin/grok points at another version'
When run bash -c "HOME='$TEMP_HOME' MOCK_LOG='$MOCK_LOG' PATH='$MOCK_BIN:$REAL_BIN_DIR:$REAL_NODE_DIR:$REAL_SYSTEM_BIN_DIR:/usr/bin:/bin' bash '$SCRIPT' >/dev/null 2>&1; cat '$MOCK_LOG'"
The output should include 'grok postinstall'
End

It 'skips the grok postinstall when ~/.grok/bin/grok matches the installed version'
ln -sfn grok-1.0.62 "$TEMP_HOME/.grok/bin/grok"
When run bash -c "HOME='$TEMP_HOME' MOCK_LOG='$MOCK_LOG' PATH='$MOCK_BIN:$REAL_BIN_DIR:$REAL_NODE_DIR:$REAL_SYSTEM_BIN_DIR:/usr/bin:/bin' bash '$SCRIPT' >/dev/null 2>&1; cat '$MOCK_LOG'"
The output should not include 'grok postinstall'
End
End

Describe 'repeated runs'
setup() {
  TEMP_HOME=$(mktemp -d)
  MOCK_BIN=$(mktemp -d)
  MOCK_LOG="$TEMP_HOME/mock.log"
  REAL_BIN_DIR="$(dirname "$(command -v jq)")"
  REAL_NODE_DIR="$(dirname "$(command -v node)")"
  REAL_SYSTEM_BIN_DIR="$(dirname "$(command -v mv)")"

  GLOBAL="$TEMP_HOME/.bun/install/global"
  GM="$GLOBAL/node_modules"
  mkdir -p "$TEMP_HOME/dotfiles/patches" "$TEMP_HOME/.bun/bin" "$TEMP_HOME/.grok/bin" "$GM/tagged" "$GM/patched" "$GM/@xai-official/grok/bin"
  cat >"$TEMP_HOME/dotfiles/package.json" <<'EOF'
{
  "dependencies": { "tagged": "^0.0.170-gd81f0f", "patched": "1.0.0", "@xai-official/grok": "1.0.62" },
  "overrides": { "pino": "^9.14.0", "tar@<8.0.2": "^8.0.3" },
  "patchedDependencies": { "patched@1.0.0": "patches/patched@1.0.0.patch" },
  "trustedDependencies": ["tagged"]
}
EOF
  printf 'patch\n' >"$TEMP_HOME/dotfiles/patches/patched@1.0.0.patch"
  printf '{"dependencies":{"tagged":"0.0.180-g7ad30a","@xai-official/grok":"1.0.62"}}\n' >"$GLOBAL/package.json"
  printf 'lock\n' >"$GLOBAL/bun.lock"
  printf '{"name":"tagged","version":"0.0.180-g7ad30a"}\n' >"$GM/tagged/package.json"
  printf '{"name":"patched","version":"1.0.0"}\n' >"$GM/patched/package.json"
  printf '{"name":"@xai-official/grok","version":"1.0.62"}\n' >"$GM/@xai-official/grok/package.json"
  # Like the real one: a global install owns the link, any other unpacks in place.
  cat >"$GM/@xai-official/grok/bin/postinstall.js" <<'EOF'
const fs = require("fs");
if (process.env.npm_config_global === "true") {
  fs.symlinkSync("grok-1.0.62", process.env.HOME + "/.grok/bin/grok");
} else {
  fs.writeFileSync(__dirname + "/grok-native", "binary");
}
EOF

  printf '#!/usr/bin/env bash\nshift\nexec "$@"\n' >"$MOCK_BIN/timeout"
  # shellcheck disable=SC2016
  printf '#!/usr/bin/env bash\nprintf "{\\"version\\":\\"%%s\\"}\\n" "${GROK_LATEST:-1.0.62}"\n' >"$MOCK_BIN/curl"
  cat >"$MOCK_BIN/bun" <<'EOF'
#!/usr/bin/env bash
printf 'bun %s\n' "$*" >>"$MOCK_LOG"
case "$*" in
install) exit "${BUN_INSTALL_STATUS:-0}" ;;
*"package-patches.ts installed"*) [ ! -e "$HOME/patch-lost" ] ;;
esac
EOF
  chmod +x "$MOCK_BIN/timeout" "$MOCK_BIN/curl" "$MOCK_BIN/bun"

  run_install
  : >"$MOCK_LOG"
  touch -d '1 hour ago' "$TEMP_HOME/before"
  find "$TEMP_HOME/.bun" "$TEMP_HOME/.grok" -exec touch -h -d '2 hours ago' {} +
}

run_install() {
  env -u GROK_HOME HOME="$TEMP_HOME" MOCK_LOG="$MOCK_LOG" \
    PATH="$MOCK_BIN:$REAL_BIN_DIR:$REAL_NODE_DIR:$REAL_SYSTEM_BIN_DIR:/usr/bin:/bin" \
    bash "$SCRIPT" >/dev/null 2>&1
}

run_and_show_calls() {
  run_install
  grep -v package-patches "$MOCK_LOG"
}

cleanup() {
  rm -rf "$TEMP_HOME" "$MOCK_BIN"
}

Before 'setup'
After 'cleanup'

It 'writes nothing when every wanted version is installed'
run_and_show_writes() {
  run_and_show_calls
  find "$TEMP_HOME/.bun" "$TEMP_HOME/.grok" -newer "$TEMP_HOME/before"
}
When call run_and_show_writes
The output should eq ''
End

It 'updates a package whose version tag is older than the wanted one'
printf '{"name":"tagged","version":"0.0.160-gffffff"}\n' >"$GM/tagged/package.json"
When call run_and_show_calls
The output should include 'bun add --global tagged'
End

It 'installs again after the overrides changed'
sed -i.bak 's/9\.14\.0/9.15.0/' "$TEMP_HOME/dotfiles/package.json"
When call run_and_show_calls
The output should include 'bun install'
The contents of file "$GLOBAL/package.json" should include '9.15.0'
End

It 'installs again after a patch file changed'
printf 'new patch\n' >"$TEMP_HOME/dotfiles/patches/patched@1.0.0.patch"
When call run_and_show_calls
The output should include 'bun install'
The contents of file "$GLOBAL/patches/patched@1.0.0.patch" should eq 'new patch'
End

It 'installs again after another tool changed the global lockfile'
printf 'other lock\n' >"$GLOBAL/bun.lock"
When call run_and_show_calls
The output should include 'bun install'
End

It 'installs again when an installed package lost its patch'
touch "$TEMP_HOME/patch-lost"
When call run_and_show_calls
The output should include 'bun install'
The status should be success
End

It 'retries an install that failed'
printf 'other lock\n' >"$GLOBAL/bun.lock"
retry_after_failure() {
  BUN_INSTALL_STATUS=1 run_install
  : >"$MOCK_LOG"
  run_and_show_calls
}
When call retry_after_failure
The output should include 'bun install'
End

It 'installs a newer Grok release'
export GROK_LATEST=1.0.63
When call run_and_show_calls
The output should include 'bun add --global @xai-official/grok@latest'
The output should not include 'bun install'
End

It 'repoints the grok home link instead of unpacking into the package'
When call readlink "$TEMP_HOME/.grok/bin/grok"
The output should eq 'grok-1.0.62'
The path "$GM/@xai-official/grok/bin/grok-native" should not be exist
End
End

Describe 'wrapper-indirection native binary self-heal (tokscale pattern)'
setup() {
  TEMP_HOME=$(mktemp -d)
  MOCK_BIN=$(mktemp -d)
  MOCK_LOG="$TEMP_HOME/mock.log"
  REAL_BIN_DIR="$(dirname "$(command -v jq)")"
  REAL_SYSTEM_BIN_DIR="$(dirname "$(command -v mv)")"
  : >"$MOCK_LOG"

  GM="$TEMP_HOME/.bun/install/global/node_modules"
  mkdir -p "$TEMP_HOME/dotfiles" "$TEMP_HOME/.bun/install/global" "$TEMP_HOME/.bun/bin"

  os_tok=$(uname -s | tr '[:upper:]' '[:lower:]')
  [ "$os_tok" = "darwin" ] || os_tok="linux"
  cpu_tok=$(uname -m)
  case "$cpu_tok" in arm64 | aarch64) cpu_tok=arm64 ;; *) cpu_tok=x64 ;; esac
  NATIVE_DEP="@wrap/cli-${os_tok}-${cpu_tok}"
  EXPECT_INSTALL="bun add --global ${NATIVE_DEP}@1.0.0"

  cat >"$TEMP_HOME/dotfiles/package.json" <<'EOF'
{
  "dependencies": { "wrapcli": "^1.0.0" }
}
EOF

  # Thin wrapper: no optionalDependencies of its own; the native binary is
  # declared one level down on @wrap/cli, which bun dropped.
  mkdir -p "$GM/wrapcli" "$GM/@wrap/cli"
  cat >"$GM/wrapcli/package.json" <<'EOF'
{ "name": "wrapcli", "version": "1.0.0", "dependencies": { "@wrap/cli": "1.0.0" } }
EOF
  cat >"$GM/@wrap/cli/package.json" <<EOF
{
  "name": "@wrap/cli",
  "version": "1.0.0",
  "optionalDependencies": { "@wrap/cli-${os_tok}-${cpu_tok}": "1.0.0" }
}
EOF

  cat >"$MOCK_BIN/timeout" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
shift
exec "$@"
EOF
  chmod +x "$MOCK_BIN/timeout"
  printf '#!/usr/bin/env bash\nexit 0\n' >"$MOCK_BIN/curl"
  chmod +x "$MOCK_BIN/curl"

  cat >"$MOCK_BIN/bun" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
printf 'bun %s\n' "$*" >>"$MOCK_LOG"
EOF
  chmod +x "$MOCK_BIN/bun"
}

cleanup() {
  rm -rf "$TEMP_HOME" "$MOCK_BIN"
}

Before 'setup'
After 'cleanup'

It 'installs the nested native binary directly instead of reinstalling the wrapper'
When run bash -c "HOME='$TEMP_HOME' MOCK_LOG='$MOCK_LOG' PATH='$MOCK_BIN:$REAL_BIN_DIR:$REAL_SYSTEM_BIN_DIR:/usr/bin:/bin' bash '$SCRIPT' >/dev/null 2>&1; cat '$MOCK_LOG'"
The output should include "$EXPECT_INSTALL"
End
End

Describe 'stale global package pruning'
setup() {
  TEMP_HOME=$(mktemp -d)
  MOCK_BIN=$(mktemp -d)
  MOCK_LOG="$TEMP_HOME/mock.log"
  REAL_BIN_DIR="$(dirname "$(command -v jq)")"
  REAL_SYSTEM_BIN_DIR="$(dirname "$(command -v mv)")"
  : >"$MOCK_LOG"

  mkdir -p "$TEMP_HOME/dotfiles" "$TEMP_HOME/.bun/install/global" "$TEMP_HOME/.bun/bin"

  cat >"$TEMP_HOME/dotfiles/package.json" <<'EOF'
{
  "dependencies": {}
}
EOF

  cat >"$TEMP_HOME/.bun/install/global/package.json" <<'EOF'
{
  "dependencies": {
    "@example/stale-cli": "^1.0.0"
  }
}
EOF

  ln -sf ../install/global/node_modules/@example/stale-cli/bin/stale.js "$TEMP_HOME/.bun/bin/stale"

  cat >"$MOCK_BIN/timeout" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
shift
exec "$@"
EOF
  chmod +x "$MOCK_BIN/timeout"
  printf '#!/usr/bin/env bash\nexit 0\n' >"$MOCK_BIN/curl"
  chmod +x "$MOCK_BIN/curl"

  cat >"$MOCK_BIN/bun" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
printf 'bun %s\n' "$*" >>"$MOCK_LOG"
if [ "${1:-}" = "remove" ] && [ "${2:-}" = "--global" ] && [ "${3:-}" = "@example/stale-cli" ]; then
  jq 'del(.dependencies["@example/stale-cli"])' "$HOME/.bun/install/global/package.json" >"$HOME/.bun/install/global/package.json.tmp"
  mv "$HOME/.bun/install/global/package.json.tmp" "$HOME/.bun/install/global/package.json"
  rm -f "$HOME/.bun/bin/stale"
fi
EOF
  chmod +x "$MOCK_BIN/bun"
}

cleanup() {
  rm -rf "$TEMP_HOME" "$MOCK_BIN"
}

Before 'setup'
After 'cleanup'

It 'removes packages no longer declared in dotfiles package.json'
When run bash -c "HOME='$TEMP_HOME' MOCK_LOG='$MOCK_LOG' PATH='$MOCK_BIN:$REAL_BIN_DIR:$REAL_SYSTEM_BIN_DIR:/usr/bin:/bin' bash '$SCRIPT' >/dev/null 2>&1; cat '$MOCK_LOG'"
The output should include 'bun remove --global @example/stale-cli'
End

It 'removes stale package entries from bun global package.json'
When run bash -c "HOME='$TEMP_HOME' MOCK_LOG='$MOCK_LOG' PATH='$MOCK_BIN:$REAL_BIN_DIR:$REAL_SYSTEM_BIN_DIR:/usr/bin:/bin' bash '$SCRIPT' >/dev/null 2>&1; jq -r '.dependencies[\"@example/stale-cli\"] // \"missing\"' '$TEMP_HOME/.bun/install/global/package.json'"
The output should eq 'missing'
End

It 'removes dangling bun shims for stale packages'
When run bash -c "HOME='$TEMP_HOME' MOCK_LOG='$MOCK_LOG' PATH='$MOCK_BIN:$REAL_BIN_DIR:$REAL_SYSTEM_BIN_DIR:/usr/bin:/bin' bash '$SCRIPT' >/dev/null 2>&1; test -e '$TEMP_HOME/.bun/bin/stale' && echo present || echo missing"
The output should eq 'missing'
End
End

Describe 'aliased native binary (codex pattern)'
It 'reconstructs the platform suffix for aliased native deps'
When run bash -c "grep 'want_ver=\"\${base_ver}-\${suffix}\"' '$SCRIPT'"
The output should include 'want_ver'
End

It 'derives the native binary version from the installed parent'
When run bash -c "grep 'installed_base' '$SCRIPT'"
The output should include 'installed_base'
End

It 'reinstalls a phantom native dir instead of trusting -d'
When run bash -c "grep 'phantom dir' '$SCRIPT'"
The output should include 'phantom dir'
End

It 'warns when the payload did not materialize after install'
When run bash -c "grep 'still missing after install' '$SCRIPT'"
The output should include 'still missing after install'
End
End

Describe 'aliased native binary self-heal integration'
setup() {
  TEMP_HOME=$(mktemp -d)
  MOCK_BIN=$(mktemp -d)
  MOCK_LOG="$TEMP_HOME/mock.log"
  REAL_BIN_DIR="$(dirname "$(command -v jq)")"
  REAL_SYSTEM_BIN_DIR="$(dirname "$(command -v mv)")"
  : >"$MOCK_LOG"

  GM="$TEMP_HOME/.bun/install/global/node_modules"
  mkdir -p "$TEMP_HOME/dotfiles" "$TEMP_HOME/.bun/install/global" "$TEMP_HOME/.bun/bin"

  os_tok=$(uname -s | tr '[:upper:]' '[:lower:]')
  [ "$os_tok" = "darwin" ] || os_tok="linux"
  cpu_tok=$(uname -m)
  case "$cpu_tok" in arm64 | aarch64) cpu_tok=arm64 ;; *) cpu_tok=x64 ;; esac
  NATIVE_DEP="codexcli-${os_tok}-${cpu_tok}"
  # Wrapper is installed at 1.0.2 but the dotfiles optional pin is a stale,
  # SUFFIX-LESS 1.0.0 alias (the bug). The script must ignore both and install
  # the suffixed binary at the parent's actual version.
  WANT_SPEC="${NATIVE_DEP}@npm:codexcli@1.0.2-${os_tok}-${cpu_tok}"
  EXPECT_INSTALL="bun add --global ${WANT_SPEC}"

  cat >"$TEMP_HOME/dotfiles/package.json" <<EOF
{
  "dependencies": { "codexcli": "^1.0.0" },
  "optionalDependencies": { "${NATIVE_DEP}": "npm:codexcli@1.0.0" }
}
EOF

  # Parent installed ahead of the pin, no optionalDependencies of its own so the
  # parent-reinstall guard leaves it in place for the optional loop to read.
  mkdir -p "$GM/codexcli"
  cat >"$GM/codexcli/package.json" <<'EOF'
{ "name": "codexcli", "version": "1.0.2" }
EOF

  cat >"$MOCK_BIN/timeout" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
shift
exec "$@"
EOF
  chmod +x "$MOCK_BIN/timeout"
  printf '#!/usr/bin/env bash\nexit 0\n' >"$MOCK_BIN/curl"
  chmod +x "$MOCK_BIN/curl"

  cat >"$MOCK_BIN/bun" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
printf 'bun %s\n' "$*" >>"$MOCK_LOG"
EOF
  chmod +x "$MOCK_BIN/bun"
}

cleanup() {
  rm -rf "$TEMP_HOME" "$MOCK_BIN"
}

Before 'setup'
After 'cleanup'

It 'installs the suffixed binary at the installed parent version despite a stale bare pin'
When run bash -c "HOME='$TEMP_HOME' MOCK_LOG='$MOCK_LOG' PATH='$MOCK_BIN:$REAL_BIN_DIR:$REAL_SYSTEM_BIN_DIR:/usr/bin:/bin' bash '$SCRIPT' >/dev/null 2>&1; cat '$MOCK_LOG'"
The output should include "$EXPECT_INSTALL"
End

It 'reinstalls a phantom empty native dir'
When run bash -c "mkdir -p '$GM/$NATIVE_DEP'; HOME='$TEMP_HOME' MOCK_LOG='$MOCK_LOG' PATH='$MOCK_BIN:$REAL_BIN_DIR:$REAL_SYSTEM_BIN_DIR:/usr/bin:/bin' bash '$SCRIPT' >/dev/null 2>&1; cat '$MOCK_LOG'"
The output should include "$EXPECT_INSTALL"
End

It 'skips a native dir already at the correct version'
When run bash -c "mkdir -p '$GM/$NATIVE_DEP'; printf '{\"version\":\"1.0.2-${os_tok}-${cpu_tok}\"}' >'$GM/$NATIVE_DEP/package.json'; HOME='$TEMP_HOME' MOCK_LOG='$MOCK_LOG' PATH='$MOCK_BIN:$REAL_BIN_DIR:$REAL_SYSTEM_BIN_DIR:/usr/bin:/bin' bash '$SCRIPT' >/dev/null 2>&1; cat '$MOCK_LOG'"
The output should not include "bun add --global $NATIVE_DEP"
End
End

Describe 'Darwin-only package exclusion'
setup_darwin_only() {
  TEMP_HOME=$(mktemp -d)
  MOCK_BIN=$(mktemp -d)
  MOCK_LOG="$TEMP_HOME/mock.log"
  REAL_BIN_DIR="$(dirname "$(command -v jq)")"
  REAL_SYSTEM_BIN_DIR="$(dirname "$(command -v mv)")"
  : >"$MOCK_LOG"

  GM="$TEMP_HOME/.bun/install/global/node_modules"
  mkdir -p "$TEMP_HOME/dotfiles" "$TEMP_HOME/.bun/install/global" "$TEMP_HOME/.bun/bin"

  cat >"$TEMP_HOME/dotfiles/package.json" <<'EOF'
{
  "dependencies": {
    "normalcli": "^1.0.0",
    "xcodebuildmcp": "^2.7.0"
  }
}
EOF

  cat >"$MOCK_BIN/uname" <<'EOF'
#!/usr/bin/env bash
case "${1:-}" in
-s) echo "${MOCK_UNAME_S:-Linux}" ;;
-m) echo "x86_64" ;;
*) echo "${MOCK_UNAME_S:-Linux}" ;;
esac
EOF
  cat >"$MOCK_BIN/timeout" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
shift
exec "$@"
EOF
  printf '#!/usr/bin/env bash\nexit 0\n' >"$MOCK_BIN/curl"
  cat >"$MOCK_BIN/bun" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
printf 'bun %s\n' "$*" >>"$MOCK_LOG"
EOF
  chmod +x "$MOCK_BIN/uname" "$MOCK_BIN/timeout" "$MOCK_BIN/curl" "$MOCK_BIN/bun"
}

cleanup_darwin_only() {
  rm -rf "$TEMP_HOME" "$MOCK_BIN"
}

Before 'setup_darwin_only'
After 'cleanup_darwin_only'

It 'skips xcodebuildmcp on Linux while installing cross-platform packages'
When run bash -c "env -u T3_BOOT_SERVICE_UNIT -u SYSTEMCTL_BIN T3_PROC_CGROUP=/dev/null HOME='$TEMP_HOME' MOCK_LOG='$MOCK_LOG' MOCK_UNAME_S=Linux PATH='$MOCK_BIN:$REAL_BIN_DIR:$REAL_SYSTEM_BIN_DIR:/usr/bin:/bin' bash '$SCRIPT' && printf -- '---LOG---\n' && cat '$MOCK_LOG'"
The status should be success
The output should include 'xcodebuildmcp is Darwin-only, skipping'
The output should include 'bun add --global normalcli'
The output should not include 'bun add --global xcodebuildmcp'
End

It 'removes already-installed xcodebuildmcp on Linux'
cat >"$TEMP_HOME/.bun/install/global/package.json" <<'EOF'
{
  "dependencies": {
    "xcodebuildmcp": "^2.7.0"
  }
}
EOF
mkdir -p "$GM/xcodebuildmcp"
When run bash -c "env -u T3_BOOT_SERVICE_UNIT -u SYSTEMCTL_BIN T3_PROC_CGROUP=/dev/null HOME='$TEMP_HOME' MOCK_LOG='$MOCK_LOG' MOCK_UNAME_S=Linux PATH='$MOCK_BIN:$REAL_BIN_DIR:$REAL_SYSTEM_BIN_DIR:/usr/bin:/bin' bash '$SCRIPT' >/dev/null 2>&1; cat '$MOCK_LOG'"
The status should be success
The output should include 'bun remove --global xcodebuildmcp'
The output should not include 'bun add --global xcodebuildmcp'
The path "$GM/xcodebuildmcp" should not be exist
End

It 'installs xcodebuildmcp on Darwin'
When run bash -c "env -u T3_BOOT_SERVICE_UNIT -u SYSTEMCTL_BIN T3_PROC_CGROUP=/dev/null HOME='$TEMP_HOME' MOCK_LOG='$MOCK_LOG' MOCK_UNAME_S=Darwin PATH='$MOCK_BIN:$REAL_BIN_DIR:$REAL_SYSTEM_BIN_DIR:/usr/bin:/bin' bash '$SCRIPT' && printf -- '---LOG---\n' && cat '$MOCK_LOG'"
The status should be success
The output should include 'bun add --global xcodebuildmcp'
The output should not include 'xcodebuildmcp is Darwin-only, skipping'
The output should not include 'bun remove --global xcodebuildmcp'
End
End

Describe 'systemd unit ordering'
MODULE="$PWD/home-manager/modules/npm-globals/default.nix"

It 'does not order install-npm-globals after default.target (avoids openclaw-gateway ordering cycle)'
When run bash -c "grep -E 'After = \[.*(default|network-online)\.target' '$MODULE' || true"
The output should equal ''
End
End
End
