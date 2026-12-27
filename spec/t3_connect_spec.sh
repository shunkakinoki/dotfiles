#!/usr/bin/env bash
# shellcheck disable=SC2329,SC2016

Describe 'T3 native runtime preparation'
SCRIPT="$PWD/home-manager/services/t3-connect/connect.sh"
PREPARE="$PWD/home-manager/services/t3-connect/prepare-runtime.sh"
WRAPPER="$PWD/home-manager/services/t3-connect/runtime-npm.sh"
LAUNCHER="$PWD/home-manager/services/t3-connect/launch-service.sh"

setup() {
  mock_bin_setup npm npx prepare node systemctl setup-browser service-cli
  T3_TEST_ROOT="$(mktemp -d)"
  export T3_TEST_ROOT
  cat >"$MOCK_BIN/systemctl" <<'MOCK'
#!/usr/bin/env bash
printf '%s\n' "systemctl $*" >>"$MOCK_LOG"
[ "${2:-}" != is-failed ]
MOCK
  export T3CODE_HOME="$T3_TEST_ROOT/t3"
  export npm_config_cache="$T3_TEST_ROOT/npm-cache"
  export T3_PREPARE_RUNTIME="$MOCK_BIN/prepare"
  export T3_SETUP_BROWSER="$MOCK_BIN/setup-browser"
  export T3_CHECK_SERVICE="$T3_TEST_ROOT/check-service.cjs"
  export T3_SERVICE_CLI="$MOCK_BIN/service-cli"
  export T3_REAL_NPM="$MOCK_BIN/npm"
  export T3_PTY_PROBE=pty-probe.cjs
  export T3_CONNECT_PROJECT="$T3_TEST_ROOT/dotfiles"
  export GHQ_ROOT="$T3_TEST_ROOT/ghq"
  export T3_CONNECT_WORKER_PROJECT="$GHQ_ROOT/github.com/owner/worker-repo"
  mkdir -p "$T3CODE_HOME/runtime/versions/.staging-test" "$npm_config_cache/_npx"
}

cleanup() {
  mock_bin_cleanup
  rm -rf "$T3_TEST_ROOT"
  unset T3_TEST_ROOT T3CODE_HOME npm_config_cache T3_PREPARE_RUNTIME T3_SETUP_BROWSER T3_REAL_NPM T3_PTY_PROBE T3_CONNECT_PROJECT GHQ_ROOT T3_CONNECT_WORKER_PROJECT T3_CHECK_SERVICE T3_SERVICE_CLI T3_ENSURE_SERVICE T3_ENSURE_SERVE T3_SERVE_HTTPS_PORT T3_SERVE_LOCAL_PORT
}

Before 'setup'
After 'cleanup'

mock_registry() {
  cat >"$MOCK_BIN/npm" <<'MOCK'
#!/usr/bin/env bash
printf '%s\n' "npm $*" >>"$MOCK_LOG"
if [ "${1:-}" = view ]; then echo 1.2.3; fi
MOCK
}

warm_cache() {
  mock_registry
  mkdir -p "$npm_config_cache/_npx/cache/node_modules/node-pty"
  mkdir -p "$T3CODE_HOME/runtime/versions/1.2.3/node_modules/node-pty"
  bash "$SCRIPT"
  cat "$MOCK_LOG"
}

It 'warms the exact version and prepares cache and service runtimes'
When call warm_cache
The status should be success
The output should include 'npm view t3@nightly version'
The output should include "npx --yes --prefix $T3CODE_HOME/runtime/npx t3@1.2.3 --version"
The output should include "prepare $npm_config_cache/_npx/cache/"
The output should include "prepare $T3CODE_HOME/runtime/versions/1.2.3/"
The output should include 'setup-browser'
End

# npx loads package.json from its prefix, which defaults to the caller's
# directory, and rejects the whole run when an override there is invalid.
mock_npx_overrides() {
  cat >"$MOCK_BIN/npx" <<'MOCK'
#!/usr/bin/env bash
printf '%s\n' "npx $*" >>"$MOCK_LOG"
prefix="$PWD"
while [ "$#" -gt 0 ]; do
  if [ "$1" = --prefix ]; then prefix="$2"; fi
  shift
done
[ -d "$prefix" ] || exit 1
if grep -qs '"overrides"' "$prefix/package.json"; then
  echo 'npm error Override without name: @org/pkg/child' >&2
  exit 1
fi
MOCK
}

warm_beside_invalid_override() {
  mock_npx_overrides
  mkdir -p "$T3_TEST_ROOT/caller"
  printf '{"overrides":{"@org/pkg/child":"1.0.0"}}\n' >"$T3_TEST_ROOT/caller/package.json"
  cd "$T3_TEST_ROOT/caller" && warm_cache
}

It 'warms the cache despite an invalid override in the working directory'
When run warm_beside_invalid_override
The status should be success
The output should include "npx --yes --prefix $T3CODE_HOME/runtime/npx t3@1.2.3 --version"
The output should include 'setup-browser'
End

It 'surfaces browser host setup failures'
printf '#!/usr/bin/env bash\nexit 29\n' >"$MOCK_BIN/setup-browser"
When run bash "$SCRIPT"
The status should equal 29
End

prune_cache() {
  mock_registry
  for n in 1 2 3 4 5 6; do
    mkdir -p "$npm_config_cache/_npx/old$n"
    printf '{"dependencies":{"t3":"0.0.%s"}}\n' "$n" >"$npm_config_cache/_npx/old$n/package.json"
    touch -d "2026-01-0$n" "$npm_config_cache/_npx/old$n"
  done
  mkdir -p "$npm_config_cache/_npx/current" "$npm_config_cache/_npx/other"
  printf '{"_npx":{"packages":["t3@1.2.3"]},"dependencies":{"t3":"1.2.3"}}\n' >"$npm_config_cache/_npx/current/package.json"
  touch -d 2025-01-01 "$npm_config_cache/_npx/current"
  printf '{"dependencies":{"cowsay":"1.0.0"}}\n' >"$npm_config_cache/_npx/other/package.json"
  touch -d 2025-01-01 "$npm_config_cache/_npx/other"
  bash -c 'sleep 30; :' live "$npm_config_cache/_npx/old1/" &
  live=$!
  bash "$SCRIPT"
  kill "$live"
  ls "$npm_config_cache/_npx"
}

It 'prunes stale t3 npx dirs but keeps the warmed spec, the newest, live dirs and other packages'
Skip if 'no /proc' test ! -d /proc/self
When call prune_cache
The status should be success
The output should equal "$(printf 'current\nold1\nold4\nold5\nold6\nother')"
End

It 'honors the release channel override'
export T3_CONNECT_TAG=latest
When call warm_cache
The status should be success
The output should include 'npm view t3@latest version'
End

missing_unit() {
  cat >"$MOCK_BIN/systemctl" <<'MOCK'
#!/usr/bin/env bash
case "${2:-}" in cat | is-failed) exit 1 ;; esac
MOCK
  warm_cache
}

It 'reinstalls a missing t3code unit on hosts that own one'
export T3_ENSURE_SERVICE=1
When call missing_unit
The status should be success
The output should include 'service-cli service install'
End

It 'leaves a missing t3code unit alone elsewhere'
When call missing_unit
The status should be success
The output should not include 'service install'
End

It 'does not reinstall an existing t3code unit'
export T3_ENSURE_SERVICE=1
When call warm_cache
The status should be success
The output should not include 'service install'
End

It 'starts an installed inactive service and checks its serving process'
When call warm_cache
The status should be success
The output should include 'node '
The output should include 'systemctl --user start t3code.service'
End

It 'propagates ownership verification failures'
printf '#!/usr/bin/env bash\nexit 37\n' >"$MOCK_BIN/node"
When run bash "$SCRIPT"
The status should equal 37
End

warm_beside_staged_download() {
  mkdir -p "$T3CODE_HOME/runtime/versions/1.2.4.staging-abc123/node_modules/node-pty"
  warm_cache
}

It 'leaves unpublished staging runtimes alone'
When call warm_beside_staged_download
The status should be success
The output should include "prepare $T3CODE_HOME/runtime/versions/1.2.3/"
The output should not include '.staging-'
End

It 'does not mask preparation failures'
mkdir -p "$T3CODE_HOME/runtime/versions/1.2.3/node_modules/node-pty"
printf '#!/usr/bin/env bash\nexit 23\n' >"$MOCK_BIN/prepare"
When run bash "$SCRIPT"
The status should equal 23
End

Describe 'native build verification'
make_runtime() {
  mkdir -p "$T3CODE_HOME/runtime/versions/1.2.3/node_modules/node-pty"
  printf '{}\n' >"$T3CODE_HOME/runtime/versions/1.2.3/package.json"
}
Before 'make_runtime'

mock_build() {
  cat >"$MOCK_BIN/node" <<'MOCK'
#!/usr/bin/env bash
printf '%s\n' "probe $*" >>"$MOCK_LOG"
[ -f "$T3_TEST_ROOT/built" ] && [ "${T3_TEST_PROBE_FAIL:-0}" = 0 ]
MOCK
  cat >"$MOCK_BIN/npm" <<'MOCK'
#!/usr/bin/env bash
printf '%s\n' "npm $*" >>"$MOCK_LOG"
if [ "$1" = rebuild ]; then
  touch "$T3_TEST_ROOT/built"
  exit "${T3_TEST_BUILD_EXIT:-0}"
fi
MOCK
}

prepare_runtime() {
  bash "$PREPARE" "$T3CODE_HOME/runtime/versions/1.2.3"
}

run_build() {
  mock_build
  prepare_runtime
}

It 'approves only node-pty and validates the rebuilt terminal'
When call run_build
The status should be success
The stderr should include 'Preparing T3 native terminal'
The contents of file "$MOCK_LOG" should include 'npm pkg set allowScripts.node-pty=true --json'
The contents of file "$MOCK_LOG" should include 'npm rebuild --ignore-scripts=false --foreground-scripts node-pty'
The contents of file "$MOCK_LOG" should include 'probe pty-probe.cjs'
End

It 'fails when npm returns success but the terminal still fails'
export T3_TEST_PROBE_FAIL=1
When call run_build
The status should be failure
The stderr should include 'Preparing T3 native terminal'
End

It 'preserves the native build exit status'
export T3_TEST_BUILD_EXIT=17
When call run_build
The status should equal 17
The stderr should include 'Preparing T3 native terminal'
End

It 'skips rebuilding a working terminal'
When call prepare_runtime
The status should be success
The contents of file "$MOCK_LOG" should not include 'npm'
End

It 'rejects a runtime missing node-pty'
When run bash "$PREPARE" "$T3CODE_HOME/runtime/versions/.staging-test"
The status should be failure
The stderr should include 'T3 runtime has no node-pty'
End
End

Describe 'synchronous update preparation'
install_candidate() {
  bash "$WRAPPER" install --prefix "$T3CODE_HOME/runtime/versions/.staging-test" --no-fund --no-audit t3@1.2.3
}

It 'prepares a staged update before returning success'
When call install_candidate
The status should be success
The contents of file "$MOCK_LOG" should include 't3@1.2.3 --ignore-scripts=true'
The contents of file "$MOCK_LOG" should include "prepare $T3CODE_HOME/runtime/versions/.staging-test"
End

It 'fails the update when terminal preparation fails'
printf '#!/usr/bin/env bash\nexit 23\n' >"$MOCK_BIN/prepare"
When call install_candidate
The status should equal 23
End

It 'prepares updates with reordered flags and an equals-form prefix'
When run bash "$WRAPPER" install --no-audit t3@1.2.3 "--prefix=$T3CODE_HOME/runtime/versions/.staging-test" --no-fund
The status should be success
The contents of file "$MOCK_LOG" should include "prepare $T3CODE_HOME/runtime/versions/.staging-test"
End

It 'does not prepare a failed installation'
printf '#!/usr/bin/env bash\nexit 19\n' >"$MOCK_BIN/npm"
When call install_candidate
The status should equal 19
The contents of file "$MOCK_LOG" should not include 'prepare'
End

It 'forwards unrelated npm calls unchanged'
When run bash "$WRAPPER" view t3@nightly version
The status should be success
The contents of file "$MOCK_LOG" should include 'npm view t3@nightly version'
The contents of file "$MOCK_LOG" should not include 'prepare'
The contents of file "$MOCK_LOG" should not include 'ignore-scripts'
End

It 'does not change npm policy for projects outside the T3 runtime'
When run bash "$WRAPPER" install --prefix "$T3_TEST_ROOT" --no-fund --no-audit t3@1.2.3
The status should be success
The contents of file "$MOCK_LOG" should not include 'prepare'
The contents of file "$MOCK_LOG" should not include 'ignore-scripts'
End

It 'does not follow a staging symlink outside the runtime'
ln -s "$T3_TEST_ROOT" "$T3CODE_HOME/runtime/versions/.staging-link"
When run bash "$WRAPPER" install --prefix "$T3CODE_HOME/runtime/versions/.staging-link" --no-fund --no-audit t3@1.2.3
The status should be success
The contents of file "$MOCK_LOG" should not include 'prepare'
The contents of file "$MOCK_LOG" should not include 'ignore-scripts'
End

It 'forwards installs into new unrelated directories unchanged'
When run bash "$WRAPPER" install --prefix "$T3_TEST_ROOT/new-project" --no-fund --no-audit t3@1.2.3
The status should be success
The contents of file "$MOCK_LOG" should not include 'prepare'
The contents of file "$MOCK_LOG" should not include 'ignore-scripts'
End
End

Describe 'service startup'
mock_active_version() {
  cat >"$MOCK_BIN/node" <<'MOCK'
#!/usr/bin/env bash
if [ "$1" = -e ]; then
  echo 1.2.3
else
  printf '%s\n' "launcher $*" >>"$MOCK_LOG"
fi
MOCK
}
Before 'mock_active_version'

It 'prepares the active runtime before starting the service launcher'
When run bash "$LAUNCHER"
The status should be success
The contents of file "$MOCK_LOG" should include "prepare $T3CODE_HOME/runtime/versions/1.2.3"
The contents of file "$MOCK_LOG" should include "launcher $T3CODE_HOME/runtime/service-launcher.mjs"
End

It 'starts the launcher bundled in a standalone runtime'
mkdir -p "$T3CODE_HOME/runtime/versions/1.2.3"
printf '#!/usr/bin/env bash\nprintf "%%s\\n" "t3 $*" >>"$MOCK_LOG"\n' >"$T3CODE_HOME/runtime/versions/1.2.3/t3"
chmod +x "$T3CODE_HOME/runtime/versions/1.2.3/t3"
When run bash "$LAUNCHER"
The status should be success
The contents of file "$MOCK_LOG" should include "prepare $T3CODE_HOME/runtime/versions/1.2.3"
The contents of file "$MOCK_LOG" should include 't3 __service-launcher'
The contents of file "$MOCK_LOG" should not include 'service-launcher.mjs'
End

It 'does not launch a broken active runtime'
printf '#!/usr/bin/env bash\nexit 23\n' >"$MOCK_BIN/prepare"
When run bash "$LAUNCHER"
The status should equal 23
The contents of file "$MOCK_LOG" should not include 'launcher'
End
End

Describe 'project registration'
Before 'mock_registry'
make_checkout() {
  mkdir -p "$T3_CONNECT_PROJECT/.git"
  # Only a ghq checkout carrying an `orchestration/` tree is registered.
  mkdir -p "$T3_CONNECT_WORKER_PROJECT/.git" "$T3_CONNECT_WORKER_PROJECT/orchestration"
  mkdir -p "$GHQ_ROOT/github.com/owner/plain-repo/.git"
}
Before 'make_checkout'

It 'does not register projects when managed ownership cannot be verified'
printf '#!/usr/bin/env bash\nexit 37\n' >"$MOCK_BIN/node"
When run bash "$SCRIPT"
The status should equal 37
The contents of file "$MOCK_LOG" should not include 'project add'
End

It 'verifies ownership before registering projects'
register_after_ready() {
  bash "$SCRIPT"
  awk '/node .*check-service/ {ready=1} /project add/ {if (!ready) exit 1; registered=1} END {if (!registered) exit 1}' "$MOCK_LOG"
}
When call register_after_ready
The status should be success
End

mock_service_cli_project() {
  cat >"$MOCK_BIN/service-cli" <<'MOCK'
#!/usr/bin/env bash
printf '%s\n' "$0 $*" >>"$MOCK_LOG"
case " $* " in
*" project add "*)
  printf '%s\n' "${MOCK_PROJECT_ERROR:-}" >&2
  exit 1
  ;;
esac
exit 0
MOCK
}

It 'registers dotfiles and the orchestration checkout, not plain ghq repos'
When run bash "$SCRIPT"
The status should be success
The contents of file "$MOCK_LOG" should include "service-cli project add $T3_CONNECT_PROJECT --title dotfiles"
The contents of file "$MOCK_LOG" should include "service-cli project add $T3_CONNECT_WORKER_PROJECT --title worker-repo"
The contents of file "$MOCK_LOG" should not include 'plain-repo'
The contents of file "$MOCK_LOG" should not include 't3@1.2.3 project add'
End

It 'registers the worker checkout even when dotfiles is absent'
rm -rf "$T3_CONNECT_PROJECT"
When run bash "$SCRIPT"
The status should be success
The contents of file "$MOCK_LOG" should include "service-cli project add $T3_CONNECT_WORKER_PROJECT --title worker-repo"
The contents of file "$MOCK_LOG" should not include "project add $T3_CONNECT_PROJECT"
End

It 'skips project registration when both checkouts are absent'
rm -rf "$T3_CONNECT_PROJECT" "$T3_CONNECT_WORKER_PROJECT"
When run bash "$SCRIPT"
The status should be success
The contents of file "$MOCK_LOG" should not include 'project add'
End

It 'treats an already-registered project as the steady state'
export MOCK_PROJECT_ERROR='ProjectAlreadyExistsError: An active project already exists.'
mock_service_cli_project
When run bash "$SCRIPT"
The status should be success
End

It 'accepts the indented CLI duplicate only for the literal requested path'
export T3_CONNECT_PROJECT="$T3_TEST_ROOT/project [1]"
mkdir -p "$T3_CONNECT_PROJECT/.git"
export MOCK_PROJECT_ERROR
MOCK_PROJECT_ERROR="$(printf "ERROR\n  An active project already exists for '%s'." "$T3_CONNECT_PROJECT")"
mock_service_cli_project
rm -rf "$T3_CONNECT_WORKER_PROJECT"
When run bash "$SCRIPT"
The status should be success
The stderr should equal ''
End

It 'accepts a blank line before a single-quoted CLI duplicate'
export MOCK_PROJECT_ERROR
MOCK_PROJECT_ERROR="$(printf "\nERROR\n  An active project already exists for '%s'." "$T3_CONNECT_PROJECT")"
mock_service_cli_project
rm -rf "$T3_CONNECT_WORKER_PROJECT"
When run bash "$SCRIPT"
The status should be success
The stderr should equal ''
End

It 'also accepts a double-quoted duplicate for the requested path'
export MOCK_PROJECT_ERROR
MOCK_PROJECT_ERROR="$(printf 'ERROR\nAn active project already exists for "%s".' "$T3_CONNECT_PROJECT")"
mock_service_cli_project
rm -rf "$T3_CONNECT_WORKER_PROJECT"
When run bash "$SCRIPT"
The status should be success
The stderr should equal ''
End

It 'surfaces a duplicate for a different checkout'
export MOCK_PROJECT_ERROR
MOCK_PROJECT_ERROR="$(printf "ERROR\n  An active project already exists for '%s'." "$T3_CONNECT_WORKER_PROJECT")"
mock_service_cli_project
When run bash "$SCRIPT"
The status should be failure
The stderr should equal "$MOCK_PROJECT_ERROR"
End

It 'surfaces additional failures after a duplicate'
export MOCK_PROJECT_ERROR
MOCK_PROJECT_ERROR="$(printf "ERROR\n  An active project already exists for '%s'.\nERROR access denied" "$T3_CONNECT_PROJECT")"
mock_service_cli_project
When run bash "$SCRIPT"
The status should be failure
The stderr should equal "$MOCK_PROJECT_ERROR"
End

It 'surfaces additional failures after a typed duplicate'
export MOCK_PROJECT_ERROR
MOCK_PROJECT_ERROR="$(printf 'ProjectAlreadyExistsError: An active project already exists.\nERROR access denied')"
mock_service_cli_project
When run bash "$SCRIPT"
The status should be failure
The stderr should equal "$MOCK_PROJECT_ERROR"
End

It 'propagates other project registration failures'
export MOCK_PROJECT_ERROR='network unavailable'
mock_service_cli_project
When run bash "$SCRIPT"
The status should be failure
The stderr should include 'network unavailable'
The value "$(grep -c 'project add' "$MOCK_LOG")" should equal 1
End

# Fails the first MOCK_UPDATING_FAILURES registrations with an update in
# progress, then answers with MOCK_PROJECT_ERROR or succeeds.
mock_service_cli_updating() {
  cat >"$MOCK_BIN/service-cli" <<'MOCK'
#!/usr/bin/env bash
printf '%s\n' "$0 $*" >>"$MOCK_LOG"
[ "$1 $2" = 'project add' ] || exit 0
if [ "$(grep -c 'project add' "$MOCK_LOG")" -le "${MOCK_UPDATING_FAILURES:-1}" ]; then
  echo 'BootServiceUpdatingError: The background service is updating.' >&2
  exit 1
fi
[ -z "${MOCK_PROJECT_ERROR:-}" ] && exit 0
printf '%s\n' "$MOCK_PROJECT_ERROR" >&2
exit 1
MOCK
}

It 'waits for readiness and retries once when T3 is updating itself'
rm -rf "$T3_CONNECT_WORKER_PROJECT"
mock_service_cli_updating
retry_after_ready() {
  bash "$SCRIPT" || return
  grep -oE 'check-service|project add' "$MOCK_LOG"
}
When call retry_after_ready
The status should be success
The output should equal "$(printf 'check-service\nproject add\ncheck-service\nproject add')"
The stderr should include 'BootServiceUpdatingError'
End

It 'accepts an already-registered project after the update'
export MOCK_PROJECT_ERROR='ProjectAlreadyExistsError: An active project already exists.'
mock_service_cli_updating
When run bash "$SCRIPT"
The status should be success
The stderr should include 'BootServiceUpdatingError'
End

It 'fails when T3 is still updating after the retry'
export MOCK_UPDATING_FAILURES=99
mock_service_cli_updating
When run bash "$SCRIPT"
The status should be failure
The stderr should include 'BootServiceUpdatingError'
The value "$(grep -c 'project add' "$MOCK_LOG")" should equal 2
End

It 'does not retry when readiness fails after an update error'
mock_service_cli_updating
cat >"$MOCK_BIN/node" <<'MOCK'
#!/usr/bin/env bash
printf '%s\n' "$0 $*" >>"$MOCK_LOG"
[ "$(grep -c check-service "$MOCK_LOG")" -lt 2 ] || exit 37
MOCK
When run bash "$SCRIPT"
The status should equal 37
The stderr should include 'BootServiceUpdatingError'
The value "$(grep -c 'project add' "$MOCK_LOG")" should equal 1
End
End

Describe 'Tailscale Serve route restore'
Before 'mock_registry'

It 'runs a non-executable pkgs.replaceVars T3_ENSURE_SERVE script through bash'
ensure_serve="$T3_TEST_ROOT/ensure-tailscale-serve.sh"
printf '#!/usr/bin/env bash\nprintf "ensure-serve %%s\\n" "$*" >>"$MOCK_LOG"\n' >"$ensure_serve"
chmod 0444 "$ensure_serve"
export T3_ENSURE_SERVE="$ensure_serve"
export T3_SERVE_HTTPS_PORT=443
export T3_SERVE_LOCAL_PORT=3773
When run bash "$SCRIPT"
The status should be success
The contents of file "$MOCK_LOG" should include 'ensure-serve 443 3773'
The stderr should not include 'Permission denied'
End

Describe 'with an unmanaged owner'
# Runs the real ownership check against a live process outside the unit.
unmanaged_owner() {
  rm -f "$MOCK_BIN/node"
  cat >"$MOCK_BIN/systemctl" <<'MOCK'
#!/usr/bin/env bash
printf '%s\n' "systemctl $*" >>"$MOCK_LOG"
case "${2:-}" in is-failed | start) exit 1 ;; esac
MOCK
  cat >"$T3_TEST_ROOT/server.cjs" <<'MOCK'
const fs = require("node:fs");
const server = require("node:http").createServer((_, res) => res.end("ok"));
server.listen(0, "127.0.0.1", () => {
  fs.writeFileSync(`${process.argv[2]}.tmp`, String(server.address().port));
  fs.renameSync(`${process.argv[2]}.tmp`, process.argv[2]);
});
MOCK
  node "$T3_TEST_ROOT/server.cjs" "$T3_TEST_ROOT/port" >/dev/null 2>&1 &
  OWNER_PID=$!
  for _ in $(seq 100); do
    [ -s "$T3_TEST_ROOT/port" ] && break
    sleep 0.1
  done
  T3_SERVE_LOCAL_PORT="$(cat "$T3_TEST_ROOT/port")"
  export T3_SERVE_LOCAL_PORT T3_SERVE_HTTPS_PORT=443
  export T3_CHECK_SERVICE="$PWD/home-manager/services/t3-connect/check-service.cjs"
  export T3_PROC_ROOT="$T3_TEST_ROOT/proc"
  mkdir -p "$T3_PROC_ROOT/$OWNER_PID" "$T3CODE_HOME/userdata" "$T3_CONNECT_PROJECT/.git"
  printf '0::/user.slice/session.scope\n' >"$T3_PROC_ROOT/$OWNER_PID/cgroup"
  printf 'HOME=/tmp\0' >"$T3_PROC_ROOT/$OWNER_PID/environ"
  printf '{"pid":%s}\n' "$OWNER_PID" >"$T3CODE_HOME/userdata/server-runtime.json"
  export T3_ENSURE_SERVE="$T3_TEST_ROOT/ensure-serve.sh"
  printf 'printf "ensure-serve %%s\\n" "$*" >>"$MOCK_LOG"\n' >"$T3_ENSURE_SERVE"
}

stop_owner() {
  kill "$OWNER_PID" 2>/dev/null || true
  unset OWNER_PID T3_PROC_ROOT
}

Before 'unmanaged_owner'
After 'stop_owner'

It 'restores the declared route, reports the owner and still fails'
When run bash "$SCRIPT"
The status should equal 42
The stderr should include 'A server outside the managed launcher owns this T3 home'
The contents of file "$MOCK_LOG" should include "ensure-serve 443 $T3_SERVE_LOCAL_PORT"
The contents of file "$MOCK_LOG" should not include 'project add'
The contents of file "$MOCK_LOG" should not include 'systemctl --user stop'
Assert kill -0 "$OWNER_PID"
End

It 'leaves the route alone when nothing answers on the declared port'
export T3_SERVE_LOCAL_PORT=1
When run bash "$SCRIPT"
The status should equal 42
The stderr should include 'A server outside the managed launcher owns this T3 home'
The contents of file "$MOCK_LOG" should not include 'ensure-serve'
End

It 'leaves the route alone when no live T3 server is recorded'
rm -f "$T3CODE_HOME/userdata/server-runtime.json"
When run bash "$SCRIPT"
The status should equal 1
The stderr should include 'T3 service readiness failed'
The contents of file "$MOCK_LOG" should not include 'ensure-serve'
End
End
End
End

Describe 'service library path scoping'
MODULE="$PWD/home-manager/services/t3-connect/default.nix"
SELECT="$PWD/home-manager/services/t3-connect/select-library-path.sh"

It 'does not pin LD_LIBRARY_PATH in the t3code unit drop-in'
When run bash -c "grep -c 'Environment=LD_LIBRARY_PATH' '$MODULE' || true"
The output should eq '0'
End

It 'selects the library path at runtime from /etc/NIXOS'
When run bash -c "grep -F 'if [ -e /etc/NIXOS ]; then' '$SELECT'"
The output should include 'if [ -e /etc/NIXOS ]; then'
End

It 'exposes only the GCC runtime for non-NixOS hosts'
When run bash -c "grep -F 'lib.makeLibraryPath [ pkgs.stdenv.cc.cc.lib ]' '$MODULE'"
The output should include 'lib.makeLibraryPath [ pkgs.stdenv.cc.cc.lib ]'
End

It 'scopes the selection to the launcher, CLI, and connect oneshot'
When run bash -c "grep -c 'setLibraryPath' '$MODULE'"
The output should eq '4'
End
End
