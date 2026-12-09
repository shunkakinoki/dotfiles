{
  config,
  lib,
  pkgs,
  inputs,
  ...
}:
let
  homeDir = config.home.homeDirectory;
  desktopSettingsAgentLabel = "org.nix-community.home.codex-desktop-settings-sync";
  syncDesktopSettings = ./sync-desktop-settings.sh;
  ensureDesktopSettingsAgent = ./ensure-desktop-settings-agent.sh;
  mergeMoshiHooks = import ../shared/merge-moshi-hooks.nix { inherit pkgs; };
  cliproxy = import ../shared/cliproxy-base-url.nix;
  codexConfigToml = cliproxy.rewriteFile {
    inherit pkgs;
    inherit (inputs) host;
    name = "codex-config.toml";
    src = ./config.toml;
  };
  hooks =
    mergeMoshiHooks "codex-hooks.json" ./hooks.json
      ../../generated/hooks/moshi/codex/hooks.json;
in
{
  # Use activation script instead of home.file symlink
  # Codex CLI uses atomic writes that break symlinks, so we force-copy on each switch
  home.activation.codexConfig = config.lib.dag.entryAfter [ "writeBoundary" ] ''
    $DRY_RUN_CMD ${pkgs.bash}/bin/bash "${./activate.sh}" \
      "${codexConfigToml}" \
      "${hooks}" \
      "${./desktop-settings.json}" \
      "${pkgs.jq}/bin/jq" \
      "${syncDesktopSettings}" \
      "${./profiles}"
  '';

  # Codex caches Desktop preferences in its persisted atom state and replaces
  # the complete global-state file after activation. Restore managed atom-state
  # keys after each app-owned rewrite; the synchronizer exits without writing
  # once the values already match.
  launchd.agents.codex-desktop-settings-sync = lib.mkIf pkgs.stdenv.hostPlatform.isDarwin {
    enable = true;
    config = {
      ProgramArguments = [
        "${pkgs.bash}/bin/bash"
        "${syncDesktopSettings}"
        "${./desktop-settings.json}"
        "${pkgs.jq}/bin/jq"
      ];
      WatchPaths = [ "${homeDir}/.codex/.codex-global-state.json" ];
      ThrottleInterval = 2;
      RunAtLoad = true;
      KeepAlive = false;
      StandardOutPath = "${config.home.homeDirectory}/Library/Logs/codex-desktop-settings-sync.log";
      StandardErrorPath = "${config.home.homeDirectory}/Library/Logs/codex-desktop-settings-sync.error.log";
    };
  };

  # Home Manager normally installs and bootstraps launchd.agents during
  # setupLaunchAgents. Self-heal after that phase so a missed registration
  # cannot leave the app free to replace the managed settings permanently.
  home.activation.codexDesktopSettingsAgent = lib.mkIf pkgs.stdenv.hostPlatform.isDarwin (
    config.lib.dag.entryAfter [ "setupLaunchAgents" ] ''
      $DRY_RUN_CMD ${pkgs.bash}/bin/bash "${ensureDesktopSettingsAgent}" \
        "${desktopSettingsAgentLabel}" \
        "$newGenPath/LaunchAgents/${desktopSettingsAgentLabel}.plist" \
        "/bin/launchctl" \
        "${pkgs.coreutils}/bin/install" \
        "${pkgs.coreutils}/bin/id"
    ''
  );

  # Codex sessions read the same t3-pstack sheet from CODEX_HOME.
  home.file.".codex/t3-pstack-models.md".source = ../claude/t3-pstack-models.md;
  home.file.".codex-t3/cliproxy/t3-pstack-models.md".source = ../claude/t3-pstack-models.md;

  home.file.".codex/hooks/notify.sh" = {
    source = ./hooks/notify.sh;
    executable = true;
  };

  home.file.".codex/hooks/pushover.sh" = {
    source = ./hooks/pushover.sh;
    executable = true;
  };

  home.file.".codex/hooks/atuin-history.sh" = {
    source = ./hooks/atuin-history.sh;
    executable = true;
  };
}
