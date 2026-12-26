#!/usr/bin/env bash
# shellcheck disable=SC2329
# This test ensures every shell script in the repository has a corresponding spec file

Describe 'shell script test coverage'

Describe 'all required scripts have spec files'
It 'has spec file for config/claude/hooks/worktree-create.sh'
The path "spec/claude_worktree_create_spec.sh" should be exist
End

It 'has spec file for config/claude/hooks/notify.sh'
The path "spec/notify_spec.sh" should be exist
End

It 'has spec file for config/claude/hooks/pushover.sh'
The path "spec/pushover_spec.sh" should be exist
End

It 'has spec file for config/shared/hooks/rtk-rewrite.sh'
The path "spec/rtk_rewrite_spec.sh" should be exist
End

It 'has spec file for config/shared/hooks/dcg-guard.sh'
The path "spec/dcg_guard_spec.sh" should be exist
End

It 'has spec file for config/factory/activate-settings.sh'
The path "spec/roborev_hooks_spec.sh" should be exist
End

It 'has spec file for config/shared/hooks/git-ai-checkpoint.sh'
The path "spec/git_ai_checkpoint_spec.sh" should be exist
End

It 'has spec file for config/shared/hooks/roborev-agent.sh'
The path "spec/roborev_hooks_spec.sh" should be exist
End

It 'has spec file for config/claude/hooks/atuin-history.sh'
The path "spec/atuin_history_spec.sh" should be exist
End

It 'has spec file for config/claude/hooks/auto-switch.sh'
The path "spec/auto_switch_spec.sh" should be exist
End

It 'has spec file for config/claude/hooks/caam-snapshot.sh'
The path "spec/caam_snapshot_spec.sh" should be exist
End

It 'has spec file for config/claude/hooks/security.sh'
The path "spec/security_spec.sh" should be exist
End

It 'has spec file for config/claude/hooks/statusline.sh'
The path "spec/statusline_spec.sh" should be exist
End

It 'has spec file for config/claude/hooks/auto-switch.sh'
The path "spec/auto_switch_spec.sh" should be exist
End

It 'has spec file for config/hyprland/scripts/record-screen.sh'
The path "spec/hyprland_record_screen_spec.sh" should be exist
End

It 'has spec file for config/hyprland/scripts/toggle-terminal.sh'
The path "spec/hyprland_toggle_terminal_spec.sh" should be exist
End

It 'has spec file for home-manager/programs/neovim/run_tests.sh'
The path "spec/neovim_tests_spec.sh" should be exist
End

It 'has spec file for home-manager/programs/cass/hydrate.sh'
The path "spec/cass_spec.sh" should be exist
End

It 'has spec file for home-manager/services/caam/setup.sh'
The path "spec/caam_sync_service_spec.sh" should be exist
End

It 'has spec file for home-manager/services/herdr/start.sh'
The path "spec/herdr_service_spec.sh" should be exist
End

It 'has spec file for home-manager/services/caam/sync.sh'
The path "spec/caam_sync_service_spec.sh" should be exist
End

It 'has spec file for home-manager/services/audio-priority/enforce.sh'
The path "spec/audio_priority_spec.sh" should be exist
End

It 'has spec file for home-manager/services/brew-upgrader/upgrade.sh'
The path "spec/brew_upgrader_spec.sh" should be exist
End

It 'has spec file for home-manager/services/cliproxyapi/scripts/start.sh'
The path "spec/cliproxyapi_spec.sh" should be exist
End

It 'has spec file for home-manager/services/cliproxyapi/scripts/ingress.sh'
The path "spec/cliproxyapi_spec.sh" should be exist
End

It 'has spec file for home-manager/services/cliproxyapi/scripts/backup-and-recover.sh'
The path "spec/cliproxyapi_backup_spec.sh" should be exist
End

It 'has spec file for home-manager/services/cliproxyapi/scripts/backup-auth.sh'
The path "spec/cliproxyapi_backup_spec.sh" should be exist
End

It 'has spec file for home-manager/services/cliproxyapi/scripts/backup-check.sh'
The path "spec/cliproxyapi_backup_spec.sh" should be exist
End

It 'has spec file for home-manager/services/cliproxyapi/scripts/common.sh'
The path "spec/cliproxyapi_backup_spec.sh" should be exist
End

It 'has spec file for home-manager/services/cliproxyapi/scripts/egress.sh'
The path "spec/cliproxyapi_egress_spec.sh" should be exist
End

It 'has spec file for home-manager/services/cliproxyapi/scripts/swap.sh'
The path "spec/cliproxyapi_swap_spec.sh" should be exist
End

It 'has spec file for home-manager/services/code-syncer/sync.sh'
The path "spec/code_syncer_spec.sh" should be exist
End

It 'has spec file for home-manager/services/dotfiles-doppler-sync/sync.sh'
The path "spec/dotfiles_doppler_sync_spec.sh" should be exist
End

It 'has spec file for home-manager/modules/local-scripts/clipboard-copy-image.sh'
The path "spec/clipboard_copy_image_spec.sh" should be exist
End

It 'has spec file for home-manager/modules/local-scripts/clipboard-copy-file.sh'
The path "spec/clipboard_copy_file_spec.sh" should be exist
End

It 'has spec file for home-manager/services/photo-booth-export/export.sh'
The path "spec/photo_booth_export_spec.sh" should be exist
End

It 'has spec file for home-manager/services/screenshot-clipboard/watch.sh'
The path "spec/screenshot_clipboard_spec.sh" should be exist
End

It 'has spec file for home-manager/services/screenshot-clipboard/copy-latest.sh'
The path "spec/screenshot_clipboard_copy_latest_spec.sh" should be exist
End

It 'has spec file for home-manager/services/screenshot-clipboard/ensure-loaded.sh'
The path "spec/screenshot_clipboard_service_spec.sh" should be exist
End

It 'has spec file for home-manager/services/docker-postgres/start-postgres.sh'
The path "spec/docker_postgres_spec.sh" should be exist
End

It 'has spec file for home-manager/services/docker-postgres/start-postgres-wrapper.sh'
The path "spec/start_postgres_wrapper_spec.sh" should be exist
End

It 'has spec file for home-manager/services/branch-archive/archive.sh'
The path "spec/branch_archive_spec.sh" should be exist
End

It 'has spec file for home-manager/services/disk-cleanup/cleanup.sh'
The path "spec/disk_cleanup_spec.sh" should be exist
End

It 'has spec file for home-manager/services/disk-cleanup/start-enabled-user-timers.sh'
The path "spec/make_switch_spec.sh" should be exist
End

It 'has spec file for home-manager/services/dotfiles-updater/update.sh'
The path "spec/dotfiles_updater_spec.sh" should be exist
End

It 'has spec file for home-manager/services/make-updater/update.sh'
The path "spec/make_updater_spec.sh" should be exist
End

It 'has spec file for home-manager/services/neverssl-keepalive/keepalive.sh'
The path "spec/keepalive_spec.sh" should be exist
End

It 'has spec file for home-manager/services/tokscale/submit.sh'
The path "spec/tokscale_spec.sh" should be exist
End

It 'has spec file for home-manager/services/t3-connect/connect.sh'
The path "spec/t3_connect_spec.sh" should be exist
End

It 'has spec file for home-manager/services/t3-connect/ensure-service.sh'
The path "spec/t3_ensure_service_spec.sh" should be exist
End

It 'has spec file for home-manager/services/t3-connect/launch-service.sh'
The path "spec/t3_connect_spec.sh" should be exist
End

It 'has spec file for home-manager/services/t3-connect/prepare-runtime.sh'
The path "spec/t3_connect_spec.sh" should be exist
End

It 'has spec file for home-manager/services/t3-connect/runtime-npm.sh'
The path "spec/t3_connect_spec.sh" should be exist
End

It 'has spec file for home-manager/services/t3-connect/select-library-path.sh'
The path "spec/t3_connect_spec.sh" should be exist
End

It 'has spec file for home-manager/services/t3-connect/setup-browser.sh'
The path "spec/t3_browser_setup_spec.sh" should be exist
End

It 'has spec file for home-manager/services/t3-connect/sweep-tmp.sh'
The path "spec/t3_tmp_sweep_spec.sh" should be exist
End

It 'has spec file for home-manager/services/night-shift/apply-night-shift.sh'
The path "spec/night_shift_spec.sh" should be exist
End

It 'has spec file for install.sh'
The path "spec/install_spec.sh" should be exist
End

It 'has behavior tests for install.sh'
The path "spec/install_behavior_spec.sh" should be exist
End

It 'has spec file for named-hosts/kyber/rekey-galactica.sh'
The path "spec/kyber_rekey_spec.sh" should be exist
End

It 'has spec file for named-hosts/kyber/setup.sh'
The path "spec/kyber_setup_spec.sh" should be exist
End

It 'has spec file for scripts/update-gitalias.sh'
The path "spec/update_gitalias_spec.sh" should be exist
End

It 'has spec file for scripts/update-local-binaries.sh'
The path "spec/update_local_binaries_spec.sh" should be exist
End

It 'has spec file for scripts/update-moshi-hooks.sh'
The path "spec/update_moshi_hooks_spec.sh" should be exist
End

It 'has spec file for scripts/generate-hooks.sh'
The path "spec/generate_hooks_spec.sh" should be exist
End

It 'has spec file for scripts/upgrade-overlays.sh'
The path "spec/upgrade_overlays_spec.sh" should be exist
End

It 'has spec file for scripts/wallpaper-power-check.sh'
The path "spec/wallpaper_power_check_spec.sh" should be exist
End

It 'has spec file for home-manager/modules/local-binaries/sync-local-binaries.sh'
The path "spec/local_binaries_spec.sh" should be exist
End

It 'has spec file for home-manager/modules/cargo-globals/install-cargo-globals.sh'
The path "spec/cargo_globals_spec.sh" should be exist
End

It 'has spec file for config/caam/hydrate.sh'
The path "spec/caam_config_spec.sh" should be exist
End

It 'has spec file for config/handy/hydrate.sh'
The path "spec/handy_hydrate_spec.sh" should be exist
End

It 'has spec file for config/hermes/hydrate.sh'
The path "spec/hermes_hydrate_spec.sh" should be exist
End

It 'has spec file for config/openclaw/hydrate.sh'
The path "spec/openclaw_hydrate_spec.sh" should be exist
End

It 'has spec file for config/pi/traces-index-session.sh'
The path "spec/pi_traces_hooks.test.ts" should be exist
End

It 'has spec file for home-manager/services/kamino7-test-postgres/start.sh'
The path "spec/kamino7_test_postgres_spec.sh" should be exist
End

It 'has spec file for home-manager/services/kamino7-test-postgres/reap.sh'
The path "spec/kamino7_test_postgres_spec.sh" should be exist
End

It 'has spec file for config/roborev/hydrate.sh'
The path "spec/roborev_hydrate_spec.sh" should be exist
End

It 'has spec file for config/opencode/service-env.sh'
The path "spec/opencode_service_env_spec.sh" should be exist
End

It 'has spec file for home-manager/modules/npm-globals/install-npm-globals.sh'
The path "spec/npm_globals_spec.sh" should be exist
End

It 'has spec file for home-manager/modules/dotenv/print-env-file.sh'
The path "spec/print_env_file_spec.sh" should be exist
End

It 'has spec file for home-manager/modules/dotenv/load-env-file.sh'
The path "spec/load_env_file_spec.sh" should be exist
End

It 'has spec file for home-manager/modules/dotenv/export-gui-env.sh'
The path "spec/export_gui_env_spec.sh" should be exist
End

It 'has spec file for home-manager/modules/secure-dotenv/secure-dotenv.sh'
The path "spec/secure_dotenv_spec.sh" should be exist
End

It 'has spec file for home-manager/modules/uv-globals/install-uv-globals.sh'
The path "spec/uv_globals_spec.sh" should be exist
End

It 'has spec file for named-hosts/matic/gnome-keyring-tpm-unlock.sh'
The path "spec/gnome_keyring_tpm_unlock_spec.sh" should be exist
End

It 'has spec file for named-hosts/matic/power-recorder.sh'
The path "spec/matic_power_recorder_spec.sh" should be exist
End

It 'has spec file for scripts/fishtape-wrapper.sh'
The path "spec/fishtape_wrapper_spec.sh" should be exist
End

It 'has spec file for scripts/check-nix-inline-scripts.sh'
The path "spec/check_nix_inline_scripts_spec.sh" should be exist
End

It 'has spec file for scripts/cliproxy-security-audit.sh'
The path "spec/cliproxyapi_security_spec.sh" should be exist
End

It 'has spec file for scripts/filter-host-env.sh'
The path "spec/security_hardening_spec.sh" should be exist
End

It 'has spec file for home-manager/services/opencode-history-archive/archive.sh'
The path "spec/opencode_history_archive_spec.sh" should be exist
End

It 'has spec file for scripts/find-built-iso.sh'
The path "spec/find_built_iso_spec.sh" should be exist
End

It 'has spec file for scripts/t3-export-prefs.sh'
The path "spec/t3_export_prefs_spec.sh" should be exist
End

It 'has spec file for home-manager/services/cliproxyapi/scripts/docker-start.sh'
The path "spec/cliproxyapi_docker_start_spec.sh" should be exist
End

It 'has spec file for home-manager/services/cliproxyapi/scripts/quota.sh'
The path "spec/cliproxyapi_quota_spec.sh" should be exist
End

It 'has spec file for home-manager/services/cliproxyapi/scripts/sync-surplus-models.sh'
The path "spec/cliproxyapi_sync_surplus_spec.sh" should be exist
End

It 'has spec file for home-manager/services/cliproxyapi/scripts/sync-proxy-secrets.sh'
The path "spec/cliproxyapi_proxy_secrets_sync_spec.sh" should be exist
End

It 'has spec file for home-manager/services/cpa-manager-plus/start.sh'
The path "spec/cpa_manager_plus_spec.sh" should be exist
End

It 'has spec file for home-manager/services/cpa-manager-plus/docker-start.sh'
The path "spec/cpa_manager_plus_spec.sh" should be exist
End

It 'has spec file for home-manager/services/docker/setup-docker.sh'
The path "spec/docker_setup_spec.sh" should be exist
End

It 'has spec file for home-manager/services/docker/docker-setup.sh'
The path "spec/docker_setup_wrapper_spec.sh" should be exist
End

It 'has spec file for home-manager/services/k3s/activate.sh'
The path "spec/k3s_service_activate_spec.sh" should be exist
End
It 'has spec file for nix-darwin/services/pmset-battery-policy/power-policy.sh'
The path "spec/pmset_battery_policy_spec.sh" should be exist
End

It 'has spec file for nix-darwin/config/keyboard/apply-hid-user-key-mappings.sh'
The path "spec/keyboard_hid_user_key_mappings_spec.sh" should be exist
End

It 'has spec file for home-manager/activation/ensure-directory.sh'
The path "spec/activation_shared_spec.sh" should be exist
End

It 'has spec file for home-manager/activation/authorize-ssh-keys.sh'
The path "spec/authorize_ssh_keys_spec.sh" should be exist
End

It 'has spec file for home-manager/activation/check-host-identity.sh'
The path "spec/check_host_identity_spec.sh" should be exist
End

It 'has spec file for home-manager/activation/restore-previous-generation.sh'
The path "spec/restore_previous_generation_spec.sh" should be exist
End

It 'has spec file for home-manager/activation/deploy-agenix-secret.sh'
The path "spec/activation_shared_spec.sh" should be exist
End

It 'has spec file for home-manager/activation/atuin-login.sh'
The path "spec/atuin_login_spec.sh" should be exist
End

It 'has spec file for home-manager/programs/atuin/prune-foreign.sh'
The path "spec/atuin_prune_foreign_spec.sh" should be exist
End

It 'has spec file for home-manager/activation/import-gpg-key.sh'
The path "spec/activation_shared_spec.sh" should be exist
End

It 'has spec file for home-manager/activation/mask-poweroff-targets.sh'
The path "spec/activation_shared_spec.sh" should be exist
End

It 'has spec file for config/rex/hosts.sh'
The path "spec/rex_hosts_spec.sh" should be exist
End

It 'has spec file for config/codex/activate.sh'
The path "spec/activate_config_spec.sh" should be exist
End

It 'has spec file for config/openfactor/install.sh'
The path "spec/openfactor_spec.sh" should be exist
End

It 'has spec file for config/herdr/install-integrations.sh'
The path "spec/activate_config_spec.sh" should be exist
End

It 'has spec file for config/codex/sync-desktop-settings.sh'
The path "spec/activate_config_spec.sh" should be exist
End

It 'has spec file for config/codex/ensure-desktop-settings-agent.sh'
The path "spec/activate_config_spec.sh" should be exist
End

It 'has spec file for config/dcg/activate.sh'
The path "spec/activate_config_spec.sh" should be exist
End

It 'has spec file for config/claude/activate.sh'
The path "spec/activate_config_spec.sh" should be exist
End

It 'has spec file for config/cursor/activate.sh'
The path "spec/activate_config_spec.sh" should be exist
End

It 'has spec file for config/omp/activate.sh'
The path "spec/activate_config_spec.sh" should be exist
End

It 'has spec file for config/gemini/activate.sh'
The path "spec/activate_config_spec.sh" should be exist
End

It 'has spec file for config/git-ai/activate.sh'
The path "spec/activate_config_spec.sh" should be exist
End

It 'has spec file for config/git-ai/maintain.sh'
The path "spec/git_ai_maintain_spec.sh" should be exist
End

It 'has spec file for config/fx/activate.sh'
The path "spec/activate_config_spec.sh" should be exist
End

It 'has spec file for config/grok/activate.sh'
The path "spec/activate_config_spec.sh" should be exist
End

It 'has spec file for config/obsidian/activate.sh'
The path "spec/activate_config_spec.sh" should be exist
End

It 'has spec file for config/serena/activate.sh'
The path "spec/activate_config_spec.sh" should be exist
End

It 'has spec file for config/karabiner/activate.sh'
The path "spec/karabiner_activate_spec.sh" should be exist
End

It 'has spec file for config/k3s/activate.sh'
The path "spec/activate_k3s_spec.sh" should be exist
End

It 'has spec file for config/k3s/activate-client.sh'
The path "spec/activate_k3s_client_spec.sh" should be exist
End

It 'has spec file for hosts/darwin/activate-remove-backups.sh'
The path "spec/activate_hosts_spec.sh" should be exist
End

It 'has spec file for hosts/linux/activate-backup-files.sh'
The path "spec/activate_hosts_spec.sh" should be exist
End

It 'has spec file for named-hosts/kyber/activate-backup-files.sh'
The path "spec/activate_kyber_spec.sh" should be exist
End

It 'has spec file for named-hosts/kyber/activate-dirty-flush.sh'
The path "spec/activate_kyber_spec.sh" should be exist
End

It 'has behavior tests for named-hosts/beskar/activate-disk-hygiene.sh'
The path "spec/activate_beskar_spec.sh" should be exist
End

It 'has behavior tests for named-hosts/beskar/activate-net-hardening.sh'
The path "spec/security_hardening_spec.sh" should be exist
End

It 'has security invariant tests for named-hosts/andor/activate-net-hardening.sh'
The path "spec/security_hardening_spec.sh" should be exist
End

It 'has security invariant tests for named-hosts/andor/activate-sshd.sh'
The path "spec/security_hardening_spec.sh" should be exist
End

It 'has behavior tests for named-hosts/beskar/activate-sshd.sh'
The path "spec/activate_beskar_spec.sh" should be exist
End

It 'has behavior tests for named-hosts/beskar/activate-t3-runtime-libs.sh'
The path "spec/activate_beskar_spec.sh" should be exist
End

It 'has behavior tests for named-hosts/beskar/activate-user-memory-ceiling.sh'
The path "spec/activate_beskar_spec.sh" should be exist
End

It 'has behavior tests for named-hosts/kamino/activate.sh'
The path "spec/kamino_activation_spec.sh" should be exist
End

It 'has spec file for named-hosts/kamino/fleet.sh'
The path "spec/kamino_fleet_spec.sh" should be exist
End

It 'tests named-hosts/kamino/trim-idle.sh through the activation spec'
The path "spec/kamino_activation_spec.sh" should be exist
End

It 'tests named-hosts/kamino/nix-gc.sh through the activation spec'
The path "spec/kamino_activation_spec.sh" should be exist
End

It 'has spec file for managed Codex config'
The path "spec/codex_config_spec.sh" should be exist
End

It 'has spec file for optional service restart targets'
The path "spec/make_optional_services_spec.sh" should be exist
End

It 'has spec file for named-hosts/kyber/activate-ip-forwarding.sh'
The path "spec/activate_kyber_spec.sh" should be exist
End

It 'has spec file for named-hosts/kyber/activate-net-hardening.sh'
The path "spec/security_hardening_spec.sh" should be exist
End

It 'has spec file for named-hosts/kyber/activate-tcp-bbr.sh'
The path "spec/activate_kyber_spec.sh" should be exist
End

It 'has spec file for named-hosts/kyber/find.sh'
The path "spec/kyber_find_spec.sh" should be exist
End

It 'has spec file for home-manager/activation/ensure-tailscale-serve.sh'
The path "spec/tailscale_serve_spec.sh" should be exist
End

It 'has spec file for home-manager/programs/cass/activate-cleanup-sources.sh'
The path "spec/activation_cleanup_spec.sh" should be exist
End

It 'has spec file for home-manager/services/hermes/activate-cleanup-units.sh'
The path "spec/activation_cleanup_spec.sh" should be exist
End

It 'has spec file for named-hosts/kyber/activate-sshd.sh'
The path "spec/activate_kyber_spec.sh" should be exist
End

It 'has spec file for named-hosts/kyber/activate-fish-ssh-compat.sh'
The path "spec/activate_kyber_spec.sh" should be exist
End

It 'has spec file for home-manager/modules/bin-shells/activate.sh'
The path "spec/activate_bin_shells_spec.sh" should be exist
End

It 'has spec file for home-manager/services/bwrap-apparmor/activate.sh'
The path "spec/activate_bwrap_apparmor_spec.sh" should be exist
End

It 'has spec file for home-manager/services/firewall/activate.sh'
The path "spec/activate_firewall_spec.sh" should be exist
End

It 'has spec file for home-manager/services/hermes/activate.sh'
The path "spec/activate_openclaw_hermes_spec.sh" should be exist
End

It 'has spec file for home-manager/modules/openclaw/activate.sh'
The path "spec/activate_openclaw_hermes_spec.sh" should be exist
End

It 'has spec file for home-manager/modules/tailscale/activate-create-dirs.sh'
The path "spec/activate_tailscale_spec.sh" should be exist
End

It 'has spec file for home-manager/modules/tailscale/activate-install-service.sh'
The path "spec/activate_tailscale_spec.sh" should be exist
End

It 'has spec file for home-manager/modules/tailscale/activate-up.sh'
The path "spec/activate_tailscale_spec.sh" should be exist
End

It 'has spec file for home-manager/programs/fnm/activate.sh'
The path "spec/activate_fnm_spec.sh" should be exist
End

It 'has spec file for home-manager/programs/starship/starship-prompt.sh'
The path "spec/starship_prompt_spec.sh" should be exist
End

It 'has spec file for home-manager/programs/neovim/activate-copy-pack-lock.sh'
The path "spec/activate_neovim_spec.sh" should be exist
End

It 'has spec file for home-manager/programs/neovim/activate-build-plugins.sh'
The path "spec/activate_neovim_spec.sh" should be exist
End

End

Describe 'fish shortcut declarations'
FISH_SCRIPT="$PWD/home-manager/programs/fish/default.nix"

It 'defines ompc abbreviation'
When run grep -F 'ompc = "omp commit";' "$FISH_SCRIPT"
The status should be success
The output should include 'ompc = "omp commit";'
End

It 'defines ompcp abbreviation'
When run grep -F 'ompcp = "omp commit --push";' "$FISH_SCRIPT"
The status should be success
The output should include 'ompcp = "omp commit --push";'
End

It 'registers ompxe helper abbreviation'
When run grep -F 'ompxe = "_ompxe_function";' "$FISH_SCRIPT"
The status should be success
The output should include 'ompxe = "_ompxe_function";'
End

It 'registers ompxeh helper abbreviation'
When run grep -F 'ompxeh = "_ompxeh_function";' "$FISH_SCRIPT"
The status should be success
The output should include 'ompxeh = "_ompxeh_function";'
End
End

Describe 'Atuin shell behavior coverage'
# These scripts are exercised by Bun tests, run by tests/atuin-storage.nix.
It 'has behavior tests for the storage guard and bounded history hooks'
When run cat tests/atuin-storage.nix
The path "tests/atuin-startup.test.ts" should be exist
The output should include 'bun test tests/atuin-startup.test.ts'
End
End

Describe 'no shell scripts are missing from coverage list'
# This test will fail if a new .sh file is added without updating this spec
# When adding a new shell script, add it to this list AND create a corresponding spec file

It 'covers all non-spec shell scripts in the repository'
# List of all shell scripts that should have tests
# Update this list when adding new shell scripts
covered_scripts="config/antigravity/activate.sh
config/antigravity/agy-cliproxy.sh
config/antigravity/agy.sh
config/caam/hydrate.sh
config/factory/activate-settings.sh
config/claude/activate.sh
config/claude/hooks/notify.sh
config/claude/hooks/pushover.sh
config/claude/hooks/auto-switch.sh
config/claude/hooks/caam-snapshot.sh
config/claude/hooks/security.sh
config/claude/hooks/atuin-history.sh
config/claude/hooks/statusline.sh
config/claude/hooks/worktree-create.sh
config/codex/activate.sh
config/codex/ensure-desktop-settings-agent.sh
config/codex/sync-desktop-settings.sh
config/herdr/install-integrations.sh
config/copilot/activate.sh
config/codex/hooks/atuin-history.sh
config/dcg/activate.sh
config/devin/activate.sh
config/devin/hooks/atuin-history.sh
config/devin/hooks/notify.sh
config/devin/hooks/pushover.sh
config/dsh/hydrate.sh
config/reasonix/hydrate.sh
home-manager/programs/atuin/hook-client.sh
home-manager/programs/atuin/prune-foreign.sh
config/codex/hooks/notify.sh
config/codex/hooks/pushover.sh
config/openfactor/install.sh
config/opencode/service-env.sh
config/shared/hooks/block-gh-settings.sh
config/shared/hooks/block-git-push.sh
config/shared/hooks/block-git-identity.sh
config/shared/hooks/checkout-guard.sh
config/shared/hooks/dcg-guard.sh
config/shared/hooks/git-ai-checkpoint.sh
config/shared/hooks/traces-agent-hook.sh
config/shared/hooks/scrub-trace-secrets.sh
config/shared/hooks/secret-guard.sh
config/shared/hooks/security.sh
config/shared/hooks/rtk-rewrite.sh
config/shared/hooks/roborev-agent.sh
config/shared/merge-moshi-hooks.sh
config/cursor/activate.sh
config/cursor/hooks/notify.sh
config/cursor/hooks/pushover.sh
config/fx/activate.sh
config/gemini/activate.sh
config/git-ai/activate.sh
config/git-ai/maintain.sh
config/grok/activate.sh
config/handy/hydrate.sh
config/hermes/hydrate.sh
config/hyprland/scripts/record-screen.sh
config/hyprland/scripts/toggle-terminal.sh
config/k3s/activate-client.sh
config/k3s/activate.sh
config/k3s/kyber-host-alert.sh
config/k3s/kyber-host-health.sh
config/k3s/atuin-storage-guard.sh
config/karabiner/activate.sh
config/llm/hydrate.sh
config/noctalia/ac-idle-inhibit.sh
config/noctalia/lock-before-sleep.sh
config/noctalia/lock-screen.sh
config/noctalia/quit-active-app.sh
config/noctalia/quit-all-apps-launcher.sh
config/noctalia/quit-all-apps.sh
config/obsidian/activate.sh
config/omp/activate.sh
config/openclaw/hydrate.sh
config/pi/traces-index-session.sh
config/rex/hosts.sh
config/roborev/hydrate.sh
config/serena/activate.sh
config/t3code/activate-client-settings.sh
config/t3code/activate-settings.sh
config/t3code/grok.sh
home-manager/activation/authorize-ssh-keys.sh
home-manager/activation/check-host-identity.sh
home-manager/activation/deploy-agenix-secret.sh
home-manager/activation/ensure-directory.sh
home-manager/activation/ensure-tailscale-serve.sh
home-manager/activation/atuin-login.sh
home-manager/activation/import-gpg-key.sh
home-manager/activation/mask-poweroff-targets.sh
home-manager/activation/remove-stale-gh-credential-helpers.sh
home-manager/activation/restore-previous-generation.sh
home-manager/modules/bin-shells/activate.sh
home-manager/modules/cargo-globals/install-cargo-globals.sh
home-manager/modules/local-binaries/sync-local-binaries.sh
home-manager/modules/local-scripts/clipboard-copy.sh
home-manager/modules/local-scripts/clipboard-copy-image.sh
home-manager/modules/local-scripts/clipboard-copy-file.sh
home-manager/modules/local-scripts/clipboard-paste.sh
home-manager/modules/local-scripts/decafinate.sh
home-manager/modules/local-scripts/notify-local.sh
home-manager/modules/local-scripts/pushover-notify.sh
home-manager/modules/local-scripts/tmux-bridge.sh
home-manager/modules/dotenv/export-gui-env.sh
home-manager/modules/dotenv/load-env-file.sh
home-manager/modules/dotenv/print-env-file.sh
home-manager/modules/npm-globals/install-npm-globals.sh
home-manager/modules/secure-dotenv/secure-dotenv.sh
home-manager/services/bwrap-apparmor/activate.sh
home-manager/services/firewall/activate.sh
home-manager/services/hermes/activate-cleanup-units.sh
home-manager/services/hermes/activate.sh
home-manager/services/obsidian/obsidian-git-trigger.sh
home-manager/services/obsidian/obsidian-headless.sh
home-manager/services/openclaw/gateway-tmp-cleanup.sh
home-manager/services/openclaw/activate.sh
home-manager/services/openclaw/k3s-proxy.sh
home-manager/services/openclaw/state-maintenance.sh
home-manager/services/qmd/activate.sh
home-manager/services/roborev/activate.sh
home-manager/services/kamino7-test-postgres/reap.sh
home-manager/services/kamino7-test-postgres/start.sh
home-manager/services/roborev/start.sh
home-manager/services/herdr/start.sh
home-manager/modules/tailscale/activate-create-dirs.sh
home-manager/modules/tailscale/activate-install-service.sh
home-manager/modules/tailscale/activate-up.sh
home-manager/modules/uv-globals/install-uv-globals.sh
home-manager/programs/bash/bash_env.sh
home-manager/programs/cass/activate-cleanup-sources.sh
home-manager/programs/cass/hydrate.sh
home-manager/programs/fnm/activate.sh
home-manager/programs/neovim/activate-build-plugins.sh
home-manager/programs/neovim/activate-copy-pack-lock.sh
home-manager/programs/neovim/run_tests.sh
home-manager/programs/ssh/pin-known-hosts.sh
home-manager/programs/starship/starship-prompt.sh
home-manager/services/audio-priority/enforce.sh
home-manager/services/branch-archive/archive.sh
home-manager/services/brew-upgrader/upgrade.sh
home-manager/services/caam/setup.sh
home-manager/services/caam/sync.sh
home-manager/services/ci-box-warm/run.sh
home-manager/services/cpa-manager-plus/docker-start.sh
home-manager/services/cpa-manager-plus/start.sh
home-manager/services/crabbox/health-check.sh
home-manager/services/crabbox/init-postgres.sh
home-manager/services/crabbox/start.sh
home-manager/services/cliproxyapi/scripts/backup.sh
home-manager/services/cliproxyapi/scripts/backup-check.sh
home-manager/services/cliproxyapi/scripts/common.sh
home-manager/services/cliproxyapi/scripts/docker-start.sh
home-manager/services/cliproxyapi/scripts/egress.sh
home-manager/services/cliproxyapi/scripts/hydrate.sh
home-manager/services/cliproxyapi/scripts/ingress.sh
home-manager/services/cliproxyapi/scripts/start.sh
home-manager/services/cliproxyapi/scripts/swap.sh
home-manager/services/cliproxyapi/scripts/wrapper.sh
home-manager/services/cliproxyapi/scripts/kamino-tunnel.sh
home-manager/services/cliproxyapi/scripts/quota.sh
home-manager/services/cliproxyapi/scripts/sync-proxy-secrets.sh
home-manager/services/cliproxyapi/scripts/sync-surplus-models.sh
home-manager/services/code-syncer/sync.sh
home-manager/services/dotfiles-doppler-sync/sync.sh
home-manager/services/photo-booth-export/export.sh
home-manager/services/screenshot-clipboard/copy-latest.sh
home-manager/services/screenshot-clipboard/ensure-loaded.sh
home-manager/services/screenshot-clipboard/watch.sh
home-manager/services/disk-cleanup/cleanup.sh
home-manager/services/disk-cleanup/start-enabled-user-timers.sh
home-manager/services/docker-postgres/start-postgres-wrapper.sh
home-manager/services/docker-postgres/start-postgres.sh
home-manager/services/docker/docker-setup.sh
home-manager/services/docker/setup-docker.sh
home-manager/services/dotfiles-updater/update.sh
home-manager/services/k3s/activate.sh
home-manager/services/make-updater/update.sh
home-manager/services/mempalace-exporter/export.sh
home-manager/services/neverssl-keepalive/keepalive.sh
home-manager/services/night-shift/apply-night-shift.sh
home-manager/services/opencode-history-archive/archive.sh
home-manager/services/t3-connect/cli.sh
home-manager/services/t3-connect/connect.sh
home-manager/services/t3-connect/ensure-service.sh
home-manager/services/t3-connect/launch-service.sh
home-manager/services/t3-connect/prepare-runtime.sh
home-manager/services/t3-connect/runtime-npm.sh
home-manager/services/t3-connect/select-library-path.sh
home-manager/services/t3-connect/setup-browser.sh
home-manager/services/t3-connect/sweep-tmp.sh
home-manager/services/tokscale/pull-vm-pool-sessions.sh
home-manager/services/tokscale/submit-vm-pool.sh
home-manager/services/tokscale/submit.sh
hosts/darwin/activate-remove-backups.sh
hosts/linux/activate-backup-files.sh
install.sh
named-hosts/andor/activate-net-hardening.sh
named-hosts/andor/activate-sshd.sh
named-hosts/beskar/activate-disk-hygiene.sh
named-hosts/beskar/activate-net-hardening.sh
named-hosts/beskar/activate-sshd.sh
named-hosts/beskar/activate-t3-runtime-libs.sh
named-hosts/beskar/activate-user-memory-ceiling.sh
named-hosts/beskar/guard-root-permissions.sh
named-hosts/kamino/activate.sh
named-hosts/kamino/fleet.sh
named-hosts/kamino/kamino-tailnet-socks.sh
named-hosts/kamino/nix-gc.sh
named-hosts/kamino/trim-idle.sh
named-hosts/kyber/activate-backup-files.sh
named-hosts/kyber/activate-dirty-flush.sh
named-hosts/kyber/activate-fish-ssh-compat.sh
named-hosts/kyber/activate-ip-forwarding.sh
named-hosts/kyber/activate-net-hardening.sh
named-hosts/kyber/activate-sshd.sh
named-hosts/kyber/activate-tcp-bbr.sh
named-hosts/kyber/activate-user-service-priority.sh
named-hosts/kyber/find.sh
named-hosts/kyber/prepare-containerd-disk.sh
named-hosts/kyber/rekey-galactica.sh
named-hosts/kyber/setup.sh
named-hosts/matic/gnome-keyring-tpm-unlock.sh
named-hosts/matic/power-recorder.sh
nix-darwin/config/keyboard/apply-hid-user-key-mappings.sh
nix-darwin/services/pmset-battery-policy/power-policy.sh
scripts/build-neovim-plugins.sh
scripts/check-nix-inline-scripts.sh
scripts/cliproxy-security-audit.sh
scripts/filter-host-env.sh
scripts/find-built-iso.sh
scripts/fishtape-wrapper.sh
scripts/generate-hooks.sh
scripts/extract-moshi-hooks.sh
scripts/llm-update.sh
scripts/normalize-dcg-hooks.sh
scripts/sync-codex-security.sh
scripts/sync-rtk-rewrite.sh
scripts/t3-export-prefs.sh
scripts/update-gitalias.sh
scripts/update-local-binaries.sh
scripts/update-moshi-hooks.sh
scripts/upgrade-overlays.sh
scripts/wallpaper-power-check.sh"

# Include untracked additions so the local coverage check is useful before
# staging or committing a newly added script.
actual_scripts=$(
  {
    git ls-files '*.sh' 2>/dev/null
    git ls-files --others --exclude-standard '*.sh' 2>/dev/null
  } | grep -v '^spec/' | while IFS= read -r script; do
    [ -f "$script" ] && printf '%s\n' "$script"
  done | sort -u
)
expected_scripts=$(echo "$covered_scripts" | sort)

When run bash -c "diff <(echo '$actual_scripts') <(echo '$expected_scripts') || echo 'MISMATCH: Update coverage_spec.sh when adding new shell scripts'"
The output should eq ''
End
End

End
