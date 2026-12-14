#!/usr/bin/env bash
# Prune stale t3-rollout gcroots, orphaned Nix build dirs, and run bounded Nix garbage collection on Kamino.
set -euo pipefail

state_home="${XDG_STATE_HOME:-$HOME/.local/state}"
rollout_dirs=(
  "${state_home}/t3-rollout"
  "${state_home}/t3-browser-rollout"
)
rollout_age_days="${KAMINO_NIX_GC_ROLLOUT_AGE_DAYS:-3}"
if [[ ! $rollout_age_days =~ ^[1-9][0-9]*$ ]]; then
  echo "Invalid KAMINO_NIX_GC_ROLLOUT_AGE_DAYS: $rollout_age_days" >&2
  exit 1
fi
gc_age="${KAMINO_NIX_GC_DELETE_OLDER_THAN:-2d}"
rollout_minutes=$((rollout_age_days * 1440))
nix_builds_dir="${KAMINO_NIX_GC_BUILDS_DIR:-/nix/var/nix/builds}"
nix_builds_age_minutes="${KAMINO_NIX_GC_BUILDS_AGE_MINUTES:-1440}"
if [[ ! $nix_builds_age_minutes =~ ^[1-9][0-9]*$ ]]; then
  echo "Invalid KAMINO_NIX_GC_BUILDS_AGE_MINUTES: $nix_builds_age_minutes" >&2
  exit 1
fi

for rollout_dir in "${rollout_dirs[@]}"; do
  [ -d "$rollout_dir" ] || continue
  while IFS= read -r -d '' entry; do
    if [ -d "$entry" ] && [ ! -L "$entry" ]; then
      recent=$(find "$entry" -mmin "-$rollout_minutes" -print -quit 2>/dev/null) || continue
      [ -n "$recent" ] && continue
    fi
    rm -rf -- "$entry"
  done < <(find "$rollout_dir" -mindepth 1 -maxdepth 1 -mmin +"$rollout_minutes" -print0)
done

has_mount_under() {
  local target="$1"
  local mountinfo="${KAMINO_NIX_GC_MOUNTINFO:-/proc/self/mountinfo}"
  [ -r "$mountinfo" ] || return 1
  local _1 _2 _3 _4 mount_point _rest
  while read -r _1 _2 _3 _4 mount_point _rest; do
    if [ "$mount_point" = "$target" ] || [[ $mount_point == "$target/"* ]]; then
      return 0
    fi
  done <"$mountinfo"
  return 1
}

if [ -d "$nix_builds_dir" ] && [ -w "$nix_builds_dir" ]; then
  rm_flags=(-rf)
  if [ "$(uname -s)" = Linux ]; then
    rm_flags+=(--one-file-system)
  fi
  while IFS= read -r -d '' build_dir; do
    has_mount_under "$build_dir" && continue
    recent=$(find "$build_dir" -xdev -mmin "-$nix_builds_age_minutes" -print -quit 2>/dev/null) || continue
    [ -n "$recent" ] && continue
    chmod -R u+rwX -- "$build_dir" 2>/dev/null || true
    rm "${rm_flags[@]}" -- "$build_dir"
  done < <(find "$nix_builds_dir" -mindepth 1 -maxdepth 1 -type d -name 'nix-*' -mmin +"$nix_builds_age_minutes" -print0)
fi

if ! command -v nix-collect-garbage >/dev/null 2>&1; then
  echo "nix-collect-garbage not found on PATH; skipping Nix GC." >&2
  exit 0
fi

nix-collect-garbage --delete-older-than "$gc_age"

if command -v nix-store >/dev/null 2>&1; then
  nix-store --optimise
fi
