#!/usr/bin/env bash
# Pre-warm the npx cache for the T3 remote server and build its native modules.
#
# T3's desktop client launches `npx t3@<version>` over SSH and gives it a short
# deadline to listen on 127.0.0.1:3773. A cold install is slow enough to miss
# that deadline; npm then gets SIGTERM'd mid-reify and leaves a partial tree
# that poisons every later attempt. Warming the cache keeps startup ~2s.
#
# Native preparation uses a per-package allowlist in the runtime itself.
# The global npm script policy stays unchanged.

set -euo pipefail

TAG="${T3_CONNECT_TAG:-nightly}"

# A native addon must be built by a compiler whose libc matches the node that
# loads it; a mismatched pair can fail with `GLIBC_2.42 not found`. Home Manager
# supplies the same Nix toolchain to preparation and the service launcher.
#
# npx keys its cache dir on the literal spec string, not the resolved version,
# so `t3@nightly` and `t3@0.0.33-nightly.20260809.1041` land in different dirs.
# The client resolves the tag before invoking npx, so warm the exact version or
# we warm a directory the client never reads.
version="$(npm view "t3@${TAG}" version 2>/dev/null || true)"
spec="t3@${version:-$TAG}"

# A private prefix keeps npx from reading a package.json in the working
# directory, where one invalid override fails the run. The cache dir is the same.
npx_prefix="${T3CODE_HOME:-$HOME/.t3}/runtime/npx"
mkdir -p "$npx_prefix"
npx --yes --prefix "$npx_prefix" "$spec" --version >/dev/null

# npx never evicts its cache, and every nightly lands in a new 200-400MB dir, so
# a worker gathered 90 of them (33GB). Keep the warmed spec plus the newest
# few a lagging client may still request, and any dir a running process uses.
# Without /proc liveness is unknown, so nothing is removed. The pattern is read
# from a file so grep's own command line never matches it.
npx_cache="${npm_config_cache:-$HOME/.npm}/_npx"
if [ -d /proc/self ] && [ -d "$npx_cache" ]; then
  others=0
  while IFS= read -r dir; do
    grep -qs '"t3":' "${dir}package.json" || continue
    grep -qF "\"$spec\"" "${dir}package.json" && continue
    others=$((others + 1))
    [ "$others" -le 3 ] && continue
    grep -qsF -f <(printf '%s\n' "$dir") /proc/[0-9]*/cmdline && continue
    rm -rf "$dir"
  done < <(ls -dt "$npx_cache"/*/ 2>/dev/null)
fi

# Two independent trees need the native module: the npx cache used by the
# client's SSH launch, and the runtime `t3 service` installs for its systemd
# unit.
#
# The helper verifies a terminal spawn both before and after rebuilding.
for dir in "${npm_config_cache:-$HOME/.npm}"/_npx/*/ "${T3CODE_HOME:-$HOME/.t3}"/runtime/versions/*/; do
  # T3 unpacks a release here before publishing it. An interrupted download can
  # leave an incomplete tree that no server runs, so it must not fail this pass.
  [[ $dir == *.staging-*/ ]] && continue
  pty="${dir}node_modules/node-pty"
  [ -d "$pty" ] || continue
  "${T3_PREPARE_RUNTIME:?}" "$dir"
done

# `t3 service install` owns the unit and Home Manager only ships drop-ins, so a
# stray `t3 service uninstall` would otherwise leave a worker dark for good.
if [ "${T3_ENSURE_SERVICE:-0}" = 1 ] &&
  ! "${T3_SYSTEMCTL:-systemctl}" --user cat t3code.service >/dev/null 2>&1; then
  "${T3_SERVICE_CLI:?}" service install
fi

# The browser may be downloaded after activation; repeat the upstream
# idempotent setup so its sandbox and newly required libraries are ready.
"${T3_SETUP_BROWSER:?}"

# A crash loop (e.g. a full disk) trips systemd's start limit, and the unit
# then stays failed forever while clients sit on "reconnecting". Revive it
# once the runtime is warm so a transient cause heals on the next pass.
if "${T3_SYSTEMCTL:-systemctl}" --user is-failed --quiet t3code.service; then
  "${T3_SYSTEMCTL:-systemctl}" --user reset-failed t3code.service
  "${T3_SYSTEMCTL:-systemctl}" --user start t3code.service || true
fi

# Warming a CLI cache is not service readiness. Start an installed service even
# when it is inactive (not failed), then verify the actual server is managed.
# Never stop a conflicting owner or remove the ownership database here.
service_status=0
if "${T3_SYSTEMCTL:-systemctl}" --user cat t3code.service >/dev/null 2>&1; then
  start_status=0
  ready_timeout="${T3_SERVICE_READY_TIMEOUT_MS:-300000}"
  "${T3_SYSTEMCTL:-systemctl}" --user start t3code.service || start_status=$?
  # The unit's own ownership check fails the start, so a failed start still needs
  # the check to tell an unmanaged owner apart. Nothing is left to wait for then.
  [ "$start_status" -eq 0 ] || ready_timeout=0
  T3_SERVICE_READY_TIMEOUT_MS="$ready_timeout" node "${T3_CHECK_SERVICE:?}" || service_status=$?
  # Only 0 and 42 (unmanaged owner) prove that a live T3 server owns this home.
  case "$service_status" in
  0) service_status=$start_status ;;
  42) ;;
  *) exit "$service_status" ;;
  esac
fi

server_answers() {
  # shellcheck disable=SC2016
  timeout 10 bash -c '
    exec 3<>"/dev/tcp/127.0.0.1/$1" || exit 1
    printf "GET / HTTP/1.0\r\nHost: 127.0.0.1\r\n\r\n" >&3
    IFS= read -r line <&3
    [[ $line == HTTP/* ]]
  ' _ "$1" 2>/dev/null
}

# T3 owns its Serve route, but during an update handoff the outgoing server
# removes it and the incoming one leaves it off when `tailscale serve status`
# times out under load. Nothing retries, so the host stays unreachable. A server
# that failed the checks above still needs its route, provided it answers.
if [ -n "${T3_ENSURE_SERVE:-}" ]; then
  if [ "$service_status" -eq 0 ] || server_answers "${T3_SERVE_LOCAL_PORT:?}"; then
    bash "${T3_ENSURE_SERVE}" "${T3_SERVE_HTTPS_PORT:?}" "${T3_SERVE_LOCAL_PORT:?}" || true
  fi
fi
[ "$service_status" -eq 0 ] || exit "$service_status"

# Register projects only after the managed server is ready; CLI discovery must
# not race the background launcher during provisioning.
# The desktop's per-project "Run on" list only offers environments that hold
# the project in their own T3 store. A machine with the checkout on disk but no
# project row stays invisible, so register each orchestration checkout on every
# pass and treat the CLI's duplicate error as the steady state.
#
# This checkout plus the ghq checkouts that carry an `orchestration/` tree --
# the workspaces orchestration lanes run from. Matching on that marker keeps
# repository scope out of this public file; `ghq` is not on the service PATH,
# so its default root is assumed rather than resolved through the binary.
#
# Registration goes through the service CLI, which runs the release that is
# serving. The warmed npx spec can be a newer nightly whose schema migration
# the live server's database ownership refuses (ServerOwnsDatabaseError).
projects=("${T3_CONNECT_PROJECT:-${HOME}/dotfiles}")
for repo in "${GHQ_ROOT:-${HOME}/ghq}"/github.com/*/*; do
  [ -d "$repo/.git" ] && [ -d "$repo/orchestration" ] || continue
  projects+=("$repo")
done
register_project() {
  output="$("${T3_SERVICE_CLI:?}" project add "$1" --title "$(basename "$1")" 2>&1)" && return
  [[ $output == 'ProjectAlreadyExistsError: An active project already exists.' ]] && return 0
  # The CLI can prefix ERROR with a blank line. Keep the checkout literal.
  local duplicate="An active project already exists for"
  [[ $output =~ ^[[:space:]]*(ERROR|ProjectAlreadyExistsError:)[[:space:]]+("$duplicate '$1'."|"$duplicate \"$1\".")[[:space:]]*$ ]]
}
for project in "${projects[@]}"; do
  [ -e "$project/.git" ] || continue
  register_project "$project" && continue
  printf '%s\n' "$output" >&2
  case "$output" in
  *BootServiceUpdatingError*) ;;
  *) exit 1 ;;
  esac
  # T3 can start updating itself after the readiness check above, and refuses
  # the CLI until the new server is up.
  T3_SERVICE_READY_TIMEOUT_MS="${T3_SERVICE_READY_TIMEOUT_MS:-300000}" \
    node "${T3_CHECK_SERVICE:?}"
  if ! register_project "$project"; then
    printf '%s\n' "$output" >&2
    exit 1
  fi
done
