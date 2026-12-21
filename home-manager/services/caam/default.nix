{
  config,
  lib,
  pkgs,
  ...
}:
let
  homeDir = config.home.homeDirectory;
  caamBin = "${homeDir}/.local/bin/caam";
  pathEnv = "${homeDir}/.local/bin:${homeDir}/.nix-profile/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin";
  # Every 15 minutes keeps vaults aligned without hammering SSH.
  syncIntervalSeconds = 900;
in
{
  # On every home-manager activation: discover SSH peers into the sync pool
  # and enable auto-sync after backup/refresh.
  home.activation.caamSyncSetup = config.lib.dag.entryAfter [ "writeBoundary" ] ''
    export PATH="${pkgs.jq}/bin:$PATH"
    $DRY_RUN_CMD ${pkgs.bash}/bin/bash "${./setup.sh}"
  '';

  # Persistent token-refresh daemon (foreground under launchd/systemd supervision).
  launchd.agents.caam-daemon = lib.mkIf pkgs.stdenv.hostPlatform.isDarwin {
    enable = true;
    config = {
      ProgramArguments = [
        caamBin
        "daemon"
        "start"
        "--fg"
      ];
      KeepAlive = true;
      RunAtLoad = true;
      EnvironmentVariables = {
        HOME = homeDir;
        PATH = pathEnv;
      };
      StandardOutPath = "${config.home.homeDirectory}/Library/Logs/caam-daemon.log";
      StandardErrorPath = "${config.home.homeDirectory}/Library/Logs/caam-daemon.error.log";
    };
  };

  # Periodic peer sync (freshness-based push/pull).
  launchd.agents.caam-sync = lib.mkIf pkgs.stdenv.hostPlatform.isDarwin {
    enable = true;
    config = {
      ProgramArguments = [
        "${pkgs.bash}/bin/bash"
        "${./sync.sh}"
      ];
      StartInterval = syncIntervalSeconds;
      RunAtLoad = true;
      EnvironmentVariables = {
        HOME = homeDir;
        PATH = pathEnv;
      };
      StandardOutPath = "${config.home.homeDirectory}/Library/Logs/caam-sync.log";
      StandardErrorPath = "${config.home.homeDirectory}/Library/Logs/caam-sync.error.log";
    };
  };

  systemd.user.services.caam-daemon = lib.mkIf pkgs.stdenv.hostPlatform.isLinux {
    Unit = {
      Description = "CAAM token refresh daemon";
      After = [ "network-online.target" ];
      Wants = [ "network-online.target" ];
      # caam is installed outside Nix; without this gate, hosts lacking the
      # binary crash-loop on 203/EXEC under Restart=always.
      ConditionFileIsExecutable = caamBin;
    };
    Service = {
      Type = "simple";
      ExecStart = "${caamBin} daemon start --fg";
      Restart = "always";
      RestartSec = 10;
      # Auto-restarts do not re-check Condition*, so a binary removed after the
      # unit started loops on 203/EXEC forever. Stop restarting on that status.
      RestartPreventExitStatus = 203;
      Environment = [
        "HOME=${homeDir}"
        "PATH=${pathEnv}"
      ];
      NoNewPrivileges = true;
      UMask = "0077";
    };
    Install = {
      WantedBy = [ "default.target" ];
    };
  };

  systemd.user.services.caam-sync = lib.mkIf pkgs.stdenv.hostPlatform.isLinux {
    Unit = {
      Description = "CAAM multi-machine vault sync";
      After = [ "network-online.target" ];
      Wants = [ "network-online.target" ];
      X-SwitchMethod = "keep-old";
    };
    Service = {
      Type = "oneshot";
      ExecStart = "${pkgs.bash}/bin/bash ${./sync.sh}";
      Environment = [
        "HOME=${homeDir}"
        "PATH=${pathEnv}"
      ];
      NoNewPrivileges = true;
      UMask = "0077";
    };
  };

  systemd.user.timers.caam-sync = lib.mkIf pkgs.stdenv.hostPlatform.isLinux {
    Unit = {
      Description = "Periodic CAAM vault sync";
    };
    # OnUnitActiveSec never re-arms once systemd forgets the service's last run,
    # which leaves the timer `elapsed` for good. A wall-clock schedule does.
    Timer = {
      OnBootSec = "2min";
      OnCalendar = "*:0/${toString (syncIntervalSeconds / 60)}";
      RandomizedDelaySec = "2min";
      Persistent = true;
      Unit = "caam-sync.service";
    };
    Install = {
      WantedBy = [ "timers.target" ];
    };
  };
}
