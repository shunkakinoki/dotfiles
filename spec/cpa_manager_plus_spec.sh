#!/usr/bin/env bash
# shellcheck disable=SC2016

Describe 'CPA Manager Plus service'
NIX_MODULE="$PWD/home-manager/services/cpa-manager-plus/default.nix"
START_SCRIPT="$PWD/home-manager/services/cpa-manager-plus/start.sh"
DOCKER_START_SCRIPT="$PWD/home-manager/services/cpa-manager-plus/docker-start.sh"
CLIPROXY_BACKUP_SCRIPT="$PWD/home-manager/services/cliproxyapi/scripts/backup.sh"
CLIPROXY_NIX_MODULE="$PWD/home-manager/services/cliproxyapi/default.nix"

It 'is enabled only on Beskar Linux'
When run grep 'pkgs.stdenv.hostPlatform.isLinux && host.isBeskar' "$NIX_MODULE"
The output should include 'pkgs.stdenv.hostPlatform.isLinux && host.isBeskar'
End

It 'starts after Docker and CLIProxyAPI'
When run grep -A 8 'After = ' "$NIX_MODULE"
The output should include 'docker.service'
The output should include 'cliproxyapi.service'
End

It 'uses the Docker group wrapper and allows a clean shutdown window'
When run grep -E 'dockerStartScript|TimeoutStopSec = 45' "$NIX_MODULE"
The output should include 'dockerStartScript'
The output should include 'TimeoutStopSec = 45'
End

It 'restarts when Home Manager changes the unit'
When run bash -c "sed -n '/systemd.user.services.cpa-manager-plus =/,/Install.WantedBy/p' '$NIX_MODULE'"
The output should include 'X-SwitchMethod = "restart";'
End

It 'falls back to the host Docker group wrappers'
When run grep -E '/run/wrappers/bin/sg|/usr/bin/sg' "$DOCKER_START_SCRIPT"
The output should include '/run/wrappers/bin/sg'
The output should include '/usr/bin/sg'
End

It 'runs the published manager image pinned by digest on the host network'
When run grep -E 'seakee/cpa-manager-plus:latest@sha256:[0-9a-f]{64}|--network host' "$START_SCRIPT"
The output should include 'seakee/cpa-manager-plus:latest@sha256:'
The output should include '--network host'
End

It 'migrates persistent data ownership and runs as the service user'
When run grep -E -- '--entrypoint chown|--user "\$\{host_uid\}:\$\{host_gid\}"' "$START_SCRIPT"
The output should include '--entrypoint chown'
The output should include '--user "${host_uid}:${host_gid}"'
End

It 'persists SQLite and the encryption key under the data mount'
When run grep -E 'USAGE_DB_PATH=/data/usage.sqlite|CPA_MANAGER_DATA_KEY_PATH=/data/data.key' "$START_SCRIPT"
The output should include 'USAGE_DB_PATH=/data/usage.sqlite'
The output should include 'CPA_MANAGER_DATA_KEY_PATH=/data/data.key'
End

It 'restricts the persistent data directory to the service user'
When run grep -E 'umask 077|chmod 700' "$START_SCRIPT"
The output should include 'umask 077'
The output should include 'chmod 700'
End

It 'snapshots its SQLite database only behind the full backup mode gate'
When run bash -c "sed -n '/MODE\" != \"full\"/,\$p' '$CLIPROXY_BACKUP_SCRIPT'"
The output should include 'CPA_MANAGER_PLUS_DATA_DIR'
The output should include 'cliproxy_backup_manager_data'
End

It 'is never snapshotted by the auth-file watcher'
When run bash -c "sed -n '/systemd.user.services.cliproxyapi-backup-auth =/,/^    };/p' '$CLIPROXY_NIX_MODULE'"
The output should include 'auth'
The output should not include 'full'
The output should not include 'pkgs.sqlite'
End

It 'connects to the canonical CPA upstream without exposing the management key'
When run grep -E 'CPA_UPSTREAM_URL=\$\{CPA_UPSTREAM_URL:-@cpa_upstream_url@\}|-e CPA_MANAGEMENT_KEY' "$START_SCRIPT"
The output should include 'CPA_UPSTREAM_URL=${CPA_UPSTREAM_URL:-@cpa_upstream_url@}'
The output should include '-e CPA_MANAGEMENT_KEY'
The output should not include 'CPA_MANAGEMENT_KEY=${management_key}'
End

It 'wires CPA_UPSTREAM_URL from the canonical CLIProxy base URL helper'
When run grep -E 'cliproxy-base-url\.nix|cpa_upstream_url = cpaUpstreamUrl;|CPA_UPSTREAM_URL=\$\{cpaUpstreamUrl\}' "$NIX_MODULE"
The output should include 'cliproxy-base-url.nix'
The output should include 'cpa_upstream_url = cpaUpstreamUrl;'
The output should include 'CPA_UPSTREAM_URL=${cpaUpstreamUrl}'
End

It 'enables usage archive retention by default with a 14-day window'
When run grep -E 'USAGE_ARCHIVE_RETENTION_ENABLED|USAGE_ARCHIVE_RETENTION_DAYS' "$START_SCRIPT"
The output should include 'USAGE_ARCHIVE_RETENTION_ENABLED=${CPA_MANAGER_USAGE_ARCHIVE_RETENTION_ENABLED:-true}'
The output should include 'USAGE_ARCHIVE_RETENTION_DAYS=${CPA_MANAGER_USAGE_ARCHIVE_RETENTION_DAYS:-14}'
End

It 'offloads completed usage archive segments to S3 before snapshotting SQLite'
When run grep -E 'cliproxy_sync_manager_archives|cpa-manager-plus/usage-archives' "$PWD/home-manager/services/cliproxyapi/scripts/common.sh"
The output should include 'cliproxy_sync_manager_archives'
The output should include 'cpa-manager-plus/usage-archives'
End
End
