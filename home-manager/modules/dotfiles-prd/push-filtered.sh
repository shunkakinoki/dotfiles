#!/usr/bin/env bash
# Distribute host-filtered copies of ~/dotfiles/.env from kyber to fleet worker
# hosts over non-interactive SSH with atomic 0600 writes, SHA256 stream
# integrity verification, and conditional cliproxyapi.service reload.
# Personal workstations (matic, galactica) are strictly excluded.
set -euo pipefail

sha256_file() {
  local sum
  if command -v sha256sum >/dev/null 2>&1; then
    sum="$(sha256sum "$1")"
  else
    sum="$(shasum -a 256 "$1")"
  fi
  printf '%s' "${sum%% *}"
}

source_env="${DOTFILES_ENV_FILE:-${HOME}/dotfiles/.env}"
filter_script="${FILTER_HOST_ENV_SCRIPT:-@filter_host_env@}"
ssh_bin="${SSH_BIN:-@ssh@}"
connect_timeout="${DOTFILES_PUSH_CONNECT_TIMEOUT:-10}"
push_strict="${DOTFILES_PUSH_STRICT:-0}"

if [ "$#" -gt 0 ]; then
  targets=("$@")
elif [ -n "${DOTFILES_PUSH_HOSTS:-}" ]; then
  read -r -a targets <<<"$DOTFILES_PUSH_HOSTS"
else
  targets=(beskar kamino1 kamino2 kamino3 kamino4 kamino5 kamino6)
fi

if [ ! -r "$source_env" ] || [ ! -s "$source_env" ] || ! grep -qE '^[A-Za-z_][A-Za-z0-9_]*=' "$source_env"; then
  echo "dotfiles-doppler-push: missing or invalid source env file ${source_env}" >&2
  exit 1
fi

umask 077
tmp_dir="$(mktemp -d "${TMPDIR:-/tmp}/dotfiles-doppler-push.XXXXXX")"
trap 'rm -rf "$tmp_dir"' EXIT

# Runs under /bin/sh -c '...' _ <sha256> without nested single quotes or
# backslashes so it works identically whether the remote login shell is
# sh, bash, zsh, or fish.
# shellcheck disable=SC2016
remote_cmd_prefix='/bin/sh -c '\''set -eu; umask 077; expected_sha="$1"; target="$HOME/dotfiles/.env"; mkdir -p "$HOME/dotfiles"; tmp=$(mktemp "$HOME/dotfiles/.env.doppler-push.XXXXXX"); cleanup() { rm -f "$tmp"; }; trap cleanup EXIT; cat >"$tmp"; if [ ! -s "$tmp" ] || ! grep -qE "^[A-Za-z_][A-Za-z0-9_]*=" "$tmp"; then exit 1; fi; actual_sha=$(sha256sum "$tmp" 2>/dev/null || shasum -a 256 "$tmp"); actual_sha="${actual_sha%% *}"; [ -n "$actual_sha" ] && [ "$actual_sha" = "$expected_sha" ]; chmod 600 "$tmp"; if [ -f "$target" ] && cmp -s "$tmp" "$target"; then mode=$(stat -c %a "$target" 2>/dev/null || stat -f %Lp "$target" 2>/dev/null || true); [ "$mode" = "600" ] || chmod 600 "$target"; exit 0; fi; mv -f "$tmp" "$target"; if [ -z "${DOTFILES_SKIP_CLIPROXY_RELOAD:-}" ]; then XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"; export XDG_RUNTIME_DIR; if [ -S "$XDG_RUNTIME_DIR/bus" ]; then DBUS_SESSION_BUS_ADDRESS="${DBUS_SESSION_BUS_ADDRESS:-unix:path=$XDG_RUNTIME_DIR/bus}"; export DBUS_SESSION_BUS_ADDRESS; fi; if [ -x "${SYSTEMCTL_BIN:-}" ]; then "$SYSTEMCTL_BIN" --user try-reload-or-restart cliproxyapi.service >/dev/null 2>&1 || true; elif [ -x /usr/bin/systemctl ]; then /usr/bin/systemctl --user try-reload-or-restart cliproxyapi.service >/dev/null 2>&1 || true; elif command -v systemctl >/dev/null 2>&1; then systemctl --user try-reload-or-restart cliproxyapi.service >/dev/null 2>&1 || true; fi; fi'\'' _ '

failures=0
for target in "${targets[@]}"; do
  [ -n "$target" ] || continue

  if ! [[ $target =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]]; then
    echo "dotfiles-doppler-push: warning: skipping invalid target host ${target}" >&2
    failures=$((failures + 1))
    continue
  fi

  target_short="${target%%.*}"
  case "$target_short" in
  matic | galactica)
    echo "dotfiles-doppler-push: refusing to push to personal workstation ${target}" >&2
    continue
    ;;
  esac

  tmp_filtered="${tmp_dir}/${target_short}.env"
  if ! bash "$filter_script" "$target_short" <"$source_env" >"$tmp_filtered"; then
    echo "dotfiles-doppler-push: warning: failed to filter env for ${target}" >&2
    failures=$((failures + 1))
    continue
  fi

  if [ ! -s "$tmp_filtered" ] || ! grep -qE '^[A-Za-z_][A-Za-z0-9_]*=' "$tmp_filtered"; then
    echo "dotfiles-doppler-push: warning: refused empty or invalid filtered env for ${target}" >&2
    failures=$((failures + 1))
    continue
  fi

  expected_sha="$(sha256_file "$tmp_filtered")"
  remote_cmd="${remote_cmd_prefix}${expected_sha}"

  if ! "$ssh_bin" \
    -o BatchMode=yes \
    -o StrictHostKeyChecking=yes \
    -o ForwardAgent=no \
    -o ConnectTimeout="$connect_timeout" \
    -o ServerAliveInterval=15 \
    -o ServerAliveCountMax=2 \
    -- \
    "$target" \
    "$remote_cmd" <"$tmp_filtered"; then
    echo "dotfiles-doppler-push: warning: failed to push filtered env to ${target}" >&2
    failures=$((failures + 1))
  fi
done

if [ "$push_strict" = "1" ] && [ "$failures" -gt 0 ]; then
  exit 1
fi
