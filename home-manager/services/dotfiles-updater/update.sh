#!/usr/bin/env bash

set -euo pipefail

# Export HOST for Nix impure builds (used by lib/host.nix to detect kyber/galactica)
# This is needed because systemd doesn't inherit the shell environment
export HOST="${HOST:-$(/usr/bin/hostname 2>/dev/null || hostname 2>/dev/null || echo '')}"

# Set when this run restarts itself after the checkout moved. The restart needs
# the caller's NIX_CONFIG, not the limits this run adds to it below.
RESTARTED_FROM="${DOTFILES_UPDATER_STARTED_AT:-}"
STARTED_AT="${RESTARTED_FROM:-$(date +%s)}"
CALLER_NIX_CONFIG="${NIX_CONFIG:-}"

# This runs a file from the checkout. After a restart that file belongs to a
# revision whose signature is not verified yet, and the host was already checked.
if [ -z "$RESTARTED_FROM" ]; then
  bash "$HOME/dotfiles/home-manager/activation/check-host-identity.sh" "$HOST"
fi

cd ~/dotfiles

# An activation that fails partway leaves newly added timers enabled but never
# started, so their services stop running until a later switch succeeds. This
# runs on every exit, including no-change runs, so a failed start is retried.
start_enabled_timers() {
  local units unit
  command -v systemctl >/dev/null 2>&1 || return 0
  if ! units=$(systemctl --user list-unit-files --type=timer --state=enabled --no-legend 2>&1); then
    echo "WARNING: Could not list enabled timers: $units" >&2
    return 0
  fi
  while read -r unit _; do
    [ -n "$unit" ] || continue
    systemctl --user start -- "$unit" || echo "WARNING: Could not start $unit" >&2
  done <<<"$units"
}
trap start_enabled_timers EXIT

BRANCH=$(git rev-parse --abbrev-ref HEAD)
if [ "$BRANCH" = "HEAD" ]; then
  if git diff --quiet && git diff --cached --quiet; then
    git fetch origin main
    if git merge-base --is-ancestor HEAD origin/main; then
      echo "Recovering clean detached HEAD on origin/main back to branch main."
      git checkout main
      BRANCH="main"
    fi
  fi
fi

if [ "$BRANCH" != "main" ]; then
  echo "ERROR: Deployment checkout is not main; preserve its work before restoring automatic updates." >&2
  exit 1
fi

# The Moshi adapters are moshi-hook output that hosts never edit by hand. A
# regeneration on a host captures its own moshi-hook version and binary path;
# restore them directly when nothing else is dirty to avoid creating stash noise.
if [ -n "$(git ls-files generated/hooks/moshi)" ] &&
  ! git diff --quiet HEAD -- generated/hooks/moshi &&
  git diff --quiet HEAD -- . ':(exclude)generated/hooks/moshi'; then
  echo "Restoring host-regenerated Moshi adapters under generated/hooks/moshi."
  git restore --source=HEAD --staged --worktree -- generated/hooks/moshi
fi

# Uncommitted tracked edits on a deployment host must not block pulls forever
# and leave the host behind origin/main. Preserve them in git stash, then
# continue fast-forwarding and installing.
if ! git diff --quiet || ! git diff --cached --quiet; then
  STASH_MSG="dotfiles-updater auto-stash $(date -u +%Y%m%dT%H%M%SZ)"
  echo "Stashing uncommitted deployment checkout changes ($STASH_MSG) before pulling origin/main."
  GIT_AUTHOR_NAME="dotfiles-updater" GIT_AUTHOR_EMAIL="dotfiles-updater@localhost" \
    GIT_COMMITTER_NAME="dotfiles-updater" GIT_COMMITTER_EMAIL="dotfiles-updater@localhost" \
    git stash push -m "$STASH_MSG"
fi

# Upstream images move independently of this repository, so check them before
# the no-changes exit. Swapping the CLIProxyAPI container drops every fleet
# model request for its restart, so only the 18:00 UTC run swaps images. A
# systemd user session on a non-NixOS host can lack the docker group, which the
# service's own start wrapper also handles.
if [ -z "$RESTARTED_FROM" ] && { [ "$HOST" = "kyber" ] || [ "$HOST" = "beskar" ]; } && [ "$(date -u +%H)" = 18 ]; then
  if docker info >/dev/null 2>&1; then
    make cliproxy-update || echo "⚠️  cliproxy-update failed" >&2
  elif [ -x /usr/bin/sg ]; then
    /usr/bin/sg docker -c "make cliproxy-update" || echo "⚠️  cliproxy-update failed" >&2
  else
    echo "⚠️  Skipping cliproxy-update (docker not accessible)" >&2
  fi
fi

# The marker records the last commit whose install succeeded. HEAD cannot serve
# as that record, not even as a fallback: the fast-forward below moves HEAD before
# installation runs, so a failed install would be skipped as "no changes" forever.
INSTALLED_MARKER="${XDG_STATE_HOME:-$HOME/.local/state}/dotfiles-updater/installed-commit"
CURRENT_COMMIT=$(git rev-parse HEAD)
INSTALLED_COMMIT=$(cat "$INSTALLED_MARKER" 2>/dev/null || true)

# Fetch latest changes
git fetch origin main

# Get the latest remote commit
REMOTE_COMMIT=$(git rev-parse origin/main)

if ! git merge-base --is-ancestor HEAD origin/main; then
  echo "ERROR: Local main has unpublished or divergent commits; refusing to replace them." >&2
  exit 1
fi

# Verify the exact captured REMOTE_COMMIT carries a valid GPG signature from the
# immutable Nix-store trusted-signers keyring (personal key or GitHub web-flow
# merge key) before fast-forwarding or running `make install`. Fail closed when
# no keyring is configured unless explicitly opted out for unsigned unit tests.
if [ "${DOTFILES_SKIP_SIG_VERIFY_FOR_TESTS:-0}" != "1" ]; then
  SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
  TRUSTED_SIGNERS="${DOTFILES_TRUSTED_SIGNERS_KEYRING:-${SCRIPT_DIR}/trusted-signers.asc}"
  if [ -z "$TRUSTED_SIGNERS" ] || [ ! -r "$TRUSTED_SIGNERS" ]; then
    echo "ERROR: Trusted signers keyring is missing or unreadable: ${TRUSTED_SIGNERS:-<unset>}" >&2
    exit 1
  fi
  if ! command -v gpg >/dev/null 2>&1; then
    echo "ERROR: gpg is required to verify commit signature." >&2
    exit 1
  fi
  verify_gnupg="$(mktemp -d)"
  chmod 700 "$verify_gnupg"
  verify_status=0
  if ! GNUPGHOME="$verify_gnupg" gpg --batch --quiet --import "$TRUSTED_SIGNERS" >/dev/null 2>&1 ||
    ! GNUPGHOME="$verify_gnupg" git -c gpg.format=openpgp verify-commit "$REMOTE_COMMIT" >/dev/null 2>&1; then
    verify_status=1
  fi
  rm -rf "$verify_gnupg"
  if [ "$verify_status" -ne 0 ]; then
    echo "ERROR: Refusing to deploy ${REMOTE_COMMIT:0:8}: commit signature verification failed." >&2
    exit 1
  fi
fi

git merge --ff-only "$REMOTE_COMMIT"
if [ "$(git rev-parse HEAD)" != "$REMOTE_COMMIT" ]; then
  echo "ERROR: HEAD does not match verified commit ${REMOTE_COMMIT:0:8}; aborting." >&2
  exit 1
fi

# Check if there are any changes
if [ "$INSTALLED_COMMIT" = "$REMOTE_COMMIT" ]; then
  echo "No changes detected (current: ${CURRENT_COMMIT:0:8}). Skipping build and switch."
  exit 0
fi

echo "Changes detected: ${CURRENT_COMMIT:0:8} -> ${REMOTE_COMMIT:0:8} (installed: ${INSTALLED_COMMIT:0:8})"

available_kib() {
  df -Pk / 2>/dev/null | awk 'NR == 2 { print $4 }'
}

# The size of a missing closure cannot be known before building it, so enforce
# the limits while it builds. Paths finished before a stop stay in the store,
# and the next run continues from them.
BOUNDED_BUILD_SECONDS=$((40 * 60))
build_activation_within_limits() {
  local build_pid deadline available
  NIX_CONFIG="${NIX_CONFIG:+$NIX_CONFIG$'\n'}max-jobs = 1"$'\n'"cores = 2" \
    nix --extra-experimental-features 'nix-command flakes' \
    build --no-link --impure --no-update-lock-file "$1" &
  build_pid=$!
  deadline=$((SECONDS + BOUNDED_BUILD_SECONDS))
  while kill -0 "$build_pid" 2>/dev/null; do
    available=$(available_kib)
    if [[ ! $available =~ ^[0-9]+$ ]] || [ "$available" -lt "$RESERVE_KIB" ] || [ "$SECONDS" -ge "$deadline" ]; then
      # A failed kill means the build already exited, so its own status decides.
      kill "$build_pid" 2>/dev/null || break
      echo "Stopping the bounded activation build: it reached the ${RESERVE_LABEL} or the time limit." >&2
      wait "$build_pid" || true
      AVAILABLE_KIB=${available:-0}
      return 1
    fi
    sleep 2
  done
  if ! wait "$build_pid"; then
    echo "ERROR: The activation build failed; installed marker is unchanged." >&2
    exit 1
  fi
  # The build can cross the reserve between the last sample and its exit.
  available=$(available_kib)
  if [[ ! $available =~ ^[0-9]+$ ]] || [ "$available" -lt "$RESERVE_KIB" ]; then
    echo "The activation build finished with free space below the ${RESERVE_LABEL}." >&2
    AVAILABLE_KIB=${available:-0}
    return 1
  fi
}

PROFILE_TMP=""
preflight_user_environment() {
  local profile=${NIX_PROFILE:-$HOME/.nix-profile} generation packages current log status
  # Only the legacy installer builds user-environment.drv after Home Manager's
  # write boundary. Its inputs include the other packages in the live profile.
  [ ! -e "$HOME/.nix-profile/manifest.json" ] || return 0
  generation=$(nix --offline --extra-experimental-features 'nix-command flakes' \
    path-info --impure --no-update-lock-file "$ACTIVATION")
  packages=$(readlink -ev "$generation/home-path")
  # Keep the temporary generation rooted until the real install takes over.
  PROFILE_TMP=$(mktemp -d)
  trap 'rm -rf "$PROFILE_TMP"; start_enabled_timers' EXIT
  if [ -e "$profile" ]; then
    current=$(readlink -e "$profile")
    ln -s "$current" "$PROFILE_TMP/profile"
  fi
  log=$(nix-env --profile "$PROFILE_TMP/profile" -i "$packages" 2>&1) && return 0
  status=$?
  case "$log" in
    *"error: Unable to start any build; either increase '--max-jobs' or enable remote builds."* | \
    *"error: Unable to start any build; remote machines may not have all required system features."*) ;;
    *)
      local newline=$'\n' disabled
      disabled="(^|$newline)error: Cannot build '/nix/store/[a-z0-9]+-user-environment[.]drv'[.]"
      disabled+="[[:space:]]+Reason: local builds are disabled [(]max-jobs = 0[)][.]?($|$newline)"
      printf '%s\n' "$log" >&2
      if [[ ! $log =~ $disabled || $log == *"error:"*"error:"* ]]; then
        exit "$status"
      fi
      ;;
  esac
  echo "Deferring automated install: cannot realize the user environment with local builds disabled. Free more disk or provide a compatible builder; installed marker is unchanged." >&2
  exit 0
}

# A local Home Manager activation can add substantial space to the Nix store
# while compiling large Rust packages. Kamino executor admission requires 40
# GiB free plus 2 GiB per new lane. Reserve 64 GiB before an automated local
# build, based on the 42 GiB one-lane floor and roughly 20 GB of K4 store growth
# observed during its updater run, plus margin. That growth is not a per-build
# maximum. An already installed activation closure can still be applied with
# local Nix builds disabled.
MIN_FREE_FOR_LOCAL_BUILD_KIB=$((64 * 1024 * 1024))
MIN_EXECUTOR_RESERVE_KIB=$((42 * 1024 * 1024))
KYBER_MIN_FREE_FOR_LOCAL_BUILD_KIB=$((100 * 1024 * 1024))
KYBER_MIN_KUBELET_RESERVE_KIB=$((55 * 1024 * 1024))
if [ "${AUTOMATED_UPDATE:-}" = true ] && { [[ $HOST =~ ^kamino[0-9]+$ ]] || [ "$HOST" = "kyber" ]; }; then
  if [ "$HOST" = "kyber" ]; then
    HOST_LABEL="Kyber"
    RESERVE_KIB="$KYBER_MIN_KUBELET_RESERVE_KIB"
    RESERVE_LABEL="55 GiB kubelet reserve"
    BUILD_MIN_KIB="$KYBER_MIN_FREE_FOR_LOCAL_BUILD_KIB"
  else
    HOST_LABEL="Kamino"
    RESERVE_KIB="$MIN_EXECUTOR_RESERVE_KIB"
    RESERVE_LABEL="42 GiB executor reserve"
    BUILD_MIN_KIB="$MIN_FREE_FOR_LOCAL_BUILD_KIB"
  fi
  AVAILABLE_KIB=$(available_kib)
  if [[ ! $AVAILABLE_KIB =~ ^[0-9]+$ ]]; then
    echo "Deferring automated ${HOST_LABEL} install: root free space could not be read; installed marker is unchanged." >&2
    exit 0
  fi

  if [ "$AVAILABLE_KIB" -lt "$RESERVE_KIB" ]; then
    AVAILABLE_GIB=$((AVAILABLE_KIB / 1024 / 1024))
    echo "Deferring automated ${HOST_LABEL} install: ${AVAILABLE_GIB} GiB free is below the ${RESERVE_LABEL}; installed marker is unchanged." >&2
    exit 0
  fi

  if [ "$AVAILABLE_KIB" -lt "$BUILD_MIN_KIB" ]; then
    ACTIVATION=".#homeConfigurations.${HOST}.activationPackage"
    if ! nix --offline --extra-experimental-features 'nix-command flakes' \
      path-info --recursive --impure --no-update-lock-file "$ACTIVATION" >/dev/null 2>&1 &&
      { [ "$HOST" = "kyber" ] || ! build_activation_within_limits "$ACTIVATION"; }; then
      AVAILABLE_GIB=$((AVAILABLE_KIB / 1024 / 1024))
      echo "Deferring automated ${HOST_LABEL} install: ${AVAILABLE_GIB} GiB free and the activation closure is not fully in the local Nix store. Free more disk or run an operator-managed build; installed marker is unchanged." >&2
      exit 0
    fi

    NIX_CONFIG="${NIX_CONFIG:-}"
    if [ -n "$NIX_CONFIG" ]; then
      NIX_CONFIG+=$'\n'
    fi
    NIX_CONFIG+="max-jobs = 0"
    export NIX_CONFIG
    preflight_user_environment
    echo "Applying the store-resident ${HOST_LABEL} activation with local Nix builds disabled (${AVAILABLE_KIB} KiB free)."
  fi
fi

# Kamino7 is the dedicated RoboRev review host. Cap nix-daemon local build
# parallelism during automated updates so cache-miss Rust builds cannot starve
# RoboRev's serialized git worktree operations across all host cores.
if [ "${AUTOMATED_UPDATE:-}" = true ] && [ "${HOST:-}" = "kamino7" ] && [[ ${NIX_CONFIG:-} != *"max-jobs = 0"* ]]; then
  NIX_CONFIG="${NIX_CONFIG:-}"
  if [ -n "$NIX_CONFIG" ]; then
    NIX_CONFIG+=$'\n'
  fi
  NIX_CONFIG+=$'max-jobs = 1\ncores = 2'
  export NIX_CONFIG
fi

# Bootstrap's install.sh fetches again; install the revision already checked above.
install_status=0
make install || install_status=$?
if [ -n "$PROFILE_TMP" ]; then
  rm -rf "$PROFILE_TMP"
  trap start_enabled_timers EXIT
fi

# `make install` never touches agent rules, skills, or MCP configs, so without
# this every host keeps the dotagents output it was provisioned with.
if [ "$install_status" -eq 0 ] && [ "$(git rev-parse HEAD)" = "$REMOTE_COMMIT" ]; then
  make dotagents-switch-sync || install_status=$?
fi

# Other tools, such as an editor's automatic pull, can move the checkout during
# the install. What was installed is then a mix of revisions, and a failure may
# come from that mix, so start over on the new one, which verifies its signature.
# Restarts stop after an hour because the service is killed after two.
if [ "$(git rev-parse HEAD)" != "$REMOTE_COMMIT" ]; then
  if [ "$(($(date +%s) - STARTED_AT))" -ge 3600 ]; then
    echo "Checkout changed during installation; installed marker is unchanged and the next run installs the new revision." >&2
    exit "$install_status"
  fi
  echo "Checkout changed during installation; starting over on the new revision." >&2
  export DOTFILES_UPDATER_STARTED_AT="$STARTED_AT" NIX_CONFIG="$CALLER_NIX_CONFIG"
  exec bash "${BASH_SOURCE[0]}"
fi

if [ "$install_status" -ne 0 ]; then
  exit "$install_status"
fi

mkdir -p "$(dirname "$INSTALLED_MARKER")"
printf '%s\n' "$REMOTE_COMMIT" >"$INSTALLED_MARKER"
