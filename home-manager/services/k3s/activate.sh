#!/usr/bin/env bash
# Install the generated host units, plus k3s and its kubeconfig when declared.
# Command placeholders are substituted by pkgs.replaceVars.
set -euo pipefail

SERVICE_FILE="$1"
KUBE_DIR="$2"
MOUNT_FILE="$3"
JOURNALD_FILE="$4"
HEALTH_SERVICE_FILE="$5"
HEALTH_TIMER_FILE="$6"
SMARTD_SERVICE_FILE="$7"
TMP_MOUNT_FILE="$8"
RUNTIME_IO_FILE="$9"
PODS_IO_FILE="${10}"
OPENCLAW_CACHE_MOUNT_FILE="${11}"
ATUIN_MOUNT_FILE="${12:-}"
SYSTEM_SERVICE="/etc/systemd/system/k3s.service"
SYSTEM_MOUNT="/etc/systemd/system/var-lib-rancher-k3s-agent-containerd.mount"
SYSTEM_JOURNALD="/etc/systemd/journald.conf.d/10-kyber-limits.conf"
SYSTEM_HEALTH_SERVICE="/etc/systemd/system/kyber-host-health.service"
SYSTEM_HEALTH_TIMER="/etc/systemd/system/kyber-host-health.timer"
SYSTEM_SMARTD_SERVICE="/etc/systemd/system/kyber-smartd.service"
SYSTEM_TMP_MOUNT="/etc/systemd/system/tmp.mount"
SYSTEM_OPENCLAW_CACHE_MOUNT="/etc/systemd/system/home-ubuntu-.cache-openclaw.mount"
SYSTEM_ATUIN_MOUNT="/etc/systemd/system/home-ubuntu-.local-share-atuin.mount"
SYSTEM_RUNTIME_IO="/etc/systemd/system/k3s.service.d/50-kyber-io.conf"
SYSTEM_PODS_IO="/etc/systemd/system/kubepods.slice.d/50-kyber-io.conf"
SMARTCTL_LINK="/usr/local/bin/smartctl"
GCROOT_DIR="/nix/var/nix/gcroots/kyber-system-units"
MOUNT_POINT="/var/lib/rancher/k3s/agent/containerd"
EXPECTED_CONTAINERD_UUID="90f29a7b-38ff-460b-b534-92a02f1412ec"
K3S_KUBECONFIG="/etc/rancher/k3s/k3s.yaml"

sudo_cmd=()
if command -v sudo >/dev/null 2>&1; then
  sudo_cmd=(sudo)
elif [ -x /run/wrappers/bin/sudo ]; then
  sudo_cmd=(/run/wrappers/bin/sudo)
elif [ -x /usr/bin/sudo ]; then
  sudo_cmd=(/usr/bin/sudo)
fi

run() {
  if [ -n "${DRY_RUN_CMD:-}" ]; then
    # shellcheck disable=SC2086
    $DRY_RUN_CMD "$@"
  else
    "$@"
  fi
}

run_sudo() {
  run "${sudo_cmd[@]}" "$@"
}

require_sudo() {
  if [ "${#sudo_cmd[@]}" -eq 0 ]; then
    echo "Warning: sudo not found, skipping k3s system setup" >&2
    return 1
  fi
  return 0
}

sync_root_file() {
  local source="$1"
  local target="$2"

  if [ ! -f "$source" ] || @diff@ -q "$source" "$target" >/dev/null 2>&1; then
    return 1
  fi

  require_sudo || return 1
  run_sudo mkdir -p "$(dirname "$target")"
  run_sudo cp -f "$source" "$target"
  return 0
}

# Units copied into /etc are invisible to the Nix collector, so the store paths
# they execute need a root that outlives the Home Manager generation.
pin_unit_closure() {
  local source="$1"
  local target="$2"
  local root store_path

  store_path="$(readlink -f "$source" 2>/dev/null || true)"
  case "$store_path" in
  /nix/store/*) ;;
  *) return 0 ;;
  esac

  root="$GCROOT_DIR/$(basename "$target")"
  if [ "$(readlink "$root" 2>/dev/null || true)" = "$store_path" ]; then
    return 0
  fi
  require_sudo || return 0
  run_sudo mkdir -p "$GCROOT_DIR"
  run_sudo ln -sfn "$store_path" "$root"
}

configure_root_ext4_reserve() {
  local root_source root_fs_type filesystem_info block_count reserved_blocks target_reserved_blocks
  local target_reserved_percent=1

  root_source="$(@findmnt@ --noheadings --output SOURCE --target /)"
  root_fs_type="$(@findmnt@ --noheadings --output FSTYPE --target /)"

  if [ "$root_fs_type" != "ext4" ]; then
    return 0
  fi
  if [ ! -b "$root_source" ]; then
    echo "Warning: ext4 root source is not a block device: $root_source" >&2
    return 0
  fi

  require_sudo || return 0
  if ! filesystem_info="$(run_sudo @tune2fs@ -l "$root_source")"; then
    echo "Warning: unable to inspect ext4 reserve on $root_source" >&2
    return 0
  fi
  # shellcheck disable=SC2016
  block_count="$(@awk@ -F: '/^Block count:/ { gsub(/[[:space:]]/, "", $2); print $2 }' <<<"$filesystem_info")"
  # shellcheck disable=SC2016
  reserved_blocks="$(@awk@ -F: '/^Reserved block count:/ { gsub(/[[:space:]]/, "", $2); print $2 }' <<<"$filesystem_info")"
  if [ -z "$block_count" ] || [ -z "$reserved_blocks" ]; then
    echo "Warning: unable to inspect ext4 reserve on $root_source" >&2
    return 0
  fi

  target_reserved_blocks=$((block_count * target_reserved_percent / 100))
  if [ "$reserved_blocks" -eq "$target_reserved_blocks" ]; then
    return 0
  fi

  if ! run_sudo @tune2fs@ -m "$target_reserved_percent" "$root_source"; then
    echo "Warning: unable to configure ext4 reserve on $root_source" >&2
    return 0
  fi
  echo "Configured $root_source ext4 reserved blocks to ${target_reserved_percent}%"
}

configure_root_ext4_reserve

if @findmnt@ --mountpoint "$MOUNT_POINT" >/dev/null 2>&1; then
  mounted_source="$(@findmnt@ --noheadings --output SOURCE --target "$MOUNT_POINT")"
  mounted_uuid="$(run_sudo @blkid@ --match-tag UUID --output value "$mounted_source")"
  if [ "$mounted_uuid" != "$EXPECTED_CONTAINERD_UUID" ]; then
    echo "Refusing to run k3s with unexpected containerd filesystem UUID: $mounted_uuid" >&2
    echo "Expected $EXPECTED_CONTAINERD_UUID at $MOUNT_POINT" >&2
    exit 1
  fi
fi

if [ -f "$MOUNT_FILE" ] && ! @findmnt@ --mountpoint "$MOUNT_POINT" >/dev/null 2>&1; then
  if @systemctl@ is-active --quiet k3s; then
    echo "Refusing to mount the containerd SSD while k3s is running" >&2
    echo "Run named-hosts/kyber/prepare-containerd-disk.sh before activating this configuration" >&2
    exit 1
  fi
  if [ -d "$MOUNT_POINT" ]; then
    require_sudo || exit 0
    if ! first_entry="$(run_sudo @find@ "$MOUNT_POINT" -mindepth 1 -maxdepth 1 -print -quit 2>/dev/null)"; then
      echo "Refusing to mount because $MOUNT_POINT could not be inspected" >&2
      exit 1
    fi
    if [ -n "$first_entry" ]; then
      echo "Refusing to hide a non-empty containerd directory at $MOUNT_POINT" >&2
      echo "Move or remove the old runtime only during an attended recovery" >&2
      exit 1
    fi
  fi
fi

systemd_changed=0
for systemd_file_pair in \
  "$MOUNT_FILE:$SYSTEM_MOUNT" \
  "$SERVICE_FILE:$SYSTEM_SERVICE" \
  "$HEALTH_SERVICE_FILE:$SYSTEM_HEALTH_SERVICE" \
  "$HEALTH_TIMER_FILE:$SYSTEM_HEALTH_TIMER" \
  "$SMARTD_SERVICE_FILE:$SYSTEM_SMARTD_SERVICE" \
  "$TMP_MOUNT_FILE:$SYSTEM_TMP_MOUNT" \
  "$OPENCLAW_CACHE_MOUNT_FILE:$SYSTEM_OPENCLAW_CACHE_MOUNT" \
  "$ATUIN_MOUNT_FILE:$SYSTEM_ATUIN_MOUNT" \
  "$RUNTIME_IO_FILE:$SYSTEM_RUNTIME_IO" \
  "$PODS_IO_FILE:$SYSTEM_PODS_IO"; do
  source_file="${systemd_file_pair%%:*}"
  target_file="${systemd_file_pair#*:}"
  if sync_root_file "$source_file" "$target_file"; then
    systemd_changed=1
  fi
  pin_unit_closure "$source_file" "$target_file"
done

# Only the attended migration may first mount over existing history. Normal
# activation maintains the declaration and its next-boot enablement.
if [ -f "$ATUIN_MOUNT_FILE" ] && [ -d "$MOUNT_POINT/host-state/atuin-ubuntu" ]; then
  if require_sudo; then
    run_sudo @systemctl@ enable home-ubuntu-.local-share-atuin.mount
  fi
fi

if [ "$systemd_changed" -eq 1 ]; then
  run_sudo @systemctl@ daemon-reload
fi

if sync_root_file "$JOURNALD_FILE" "$SYSTEM_JOURNALD"; then
  run_sudo @systemctl@ try-restart systemd-journald.service
fi

if [ -f "$MOUNT_FILE" ]; then
  require_sudo || exit 0
  run_sudo mkdir -p "$MOUNT_POINT"
  run_sudo @systemctl@ enable --now var-lib-rancher-k3s-agent-containerd.mount
fi

if [ -f "$SERVICE_FILE" ]; then
  run_sudo @systemctl@ enable --now k3s
fi

if [ -f "$SMARTD_SERVICE_FILE" ]; then
  run_sudo @systemctl@ enable --now kyber-smartd.service
  # The generated unit embeds the alert script's Nix store path. `enable --now`
  # leaves an already-active smartd process on the previous path, so restart it
  # after activation to apply alert delivery changes immediately.
  run_sudo @systemctl@ restart kyber-smartd.service
fi

# smartd runs from an absolute store path, so the CLI is otherwise unreachable
# for ad-hoc use; sudo's secure_path covers /usr/local/bin but never the store.
if [ "$(readlink "$SMARTCTL_LINK" 2>/dev/null || true)" != "@smartctl@" ]; then
  if require_sudo; then
    run_sudo mkdir -p "$(dirname "$SMARTCTL_LINK")"
    run_sudo ln -sfn "@smartctl@" "$SMARTCTL_LINK"
  fi
fi

# Never `--now`: mounting tmpfs over a populated /tmp hides files that running
# processes still hold open. The unit takes effect on the next boot instead.
if [ -f "$TMP_MOUNT_FILE" ]; then
  if require_sudo; then
    run_sudo @systemctl@ enable tmp.mount
    if ! @findmnt@ --types tmpfs --mountpoint /tmp >/dev/null 2>&1; then
      echo "tmp.mount is enabled; /tmp moves to tmpfs on the next reboot"
    fi
  fi
fi

# Never `--now` for the same reason: the gateway holds snapshot files open there.
if [ -f "$OPENCLAW_CACHE_MOUNT_FILE" ]; then
  if require_sudo; then
    run_sudo @systemctl@ enable home-ubuntu-.cache-openclaw.mount
    if ! @findmnt@ --types tmpfs --mountpoint /home/ubuntu/.cache/openclaw >/dev/null 2>&1; then
      echo "home-ubuntu-.cache-openclaw.mount is enabled; the OpenClaw cache moves to tmpfs on the next reboot"
    fi
  fi
fi

if [ -f "$HEALTH_TIMER_FILE" ]; then
  run_sudo @systemctl@ enable --now kyber-host-health.timer
  # `enable --now` does not rearm a timer that was already active but elapsed.
  # Restart it so OnActiveSec is recalculated from this activation.
  run_sudo @systemctl@ restart kyber-host-health.timer
fi

if [ -f "$SERVICE_FILE" ] && [ -f "$K3S_KUBECONFIG" ]; then
  run mkdir -p "$KUBE_DIR"
  require_sudo || exit 0
  run_sudo cp "$K3S_KUBECONFIG" "$KUBE_DIR/config"
  run_sudo chown "$(id -u):$(id -g)" "$KUBE_DIR/config"
  run chmod 600 "$KUBE_DIR/config"
fi
