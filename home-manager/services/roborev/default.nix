{
  config,
  lib,
  pkgs,
  inputs,
  ...
}:
let
  inherit (inputs.host)
    isGalactica
    isKamino
    ;
  isKamino7 = isKamino && inputs.host.nodeName == "kamino7";
  homeDir = config.home.homeDirectory;
  roborevBin = "${homeDir}/.local/bin/roborev";
  dataDir = "${homeDir}/.roborev";
  serverAddr = "127.0.0.1:7373";
  enabled = isGalactica || isKamino7;
in
lib.mkIf enabled {
  home.activation.roborevSetup = config.lib.dag.entryAfter [ "writeBoundary" ] ''
    $DRY_RUN_CMD ${pkgs.bash}/bin/bash "${./activate.sh}" "${dataDir}"
  '';

  launchd.agents.roborev = lib.mkIf pkgs.stdenv.hostPlatform.isDarwin {
    enable = true;
    config = {
      ProgramArguments = [
        "${pkgs.bash}/bin/bash"
        "${./start.sh}"
        roborevBin
        serverAddr
      ];
      KeepAlive = true;
      RunAtLoad = true;
      # Avoid launchd hot-looping a failed daemon and deprioritize review work
      # relative to interactive shells and editor processes.
      ThrottleInterval = 30;
      ProcessType = "Background";
      LowPriorityIO = true;
      Nice = 10;
      EnvironmentVariables = {
        HOME = homeDir;
        ROBOREV_DATA_DIR = dataDir;
        PATH = "${
          lib.makeBinPath [ pkgs.llm-agents.agentsview ]
        }:${homeDir}/.local/bin:${homeDir}/.bun/bin:/etc/profiles/per-user/${config.home.username}/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin";
      };
      StandardOutPath = "${config.home.homeDirectory}/Library/Logs/roborev.log";
      StandardErrorPath = "${config.home.homeDirectory}/Library/Logs/roborev.error.log";
    };
  };

  systemd.user.services.roborev = lib.mkIf (pkgs.stdenv.hostPlatform.isLinux && isKamino7) {
    Unit = {
      Description = "roborev code review daemon";
      Documentation = [ "https://github.com/roborev-dev/roborev" ];
      After = [ "network.target" ];
      ConditionFileIsExecutable = roborevBin;
      StartLimitIntervalSec = 300;
      StartLimitBurst = 3;
    };
    Service = {
      # roborev daemon run does not emit systemd readiness notifications.
      Type = "simple";
      # Isolate quota-throttled background workers from interactive app.slice PSI metrics.
      Slice = "background.slice";
      ExecStartPre = [
        # Reclaim daemon port and prevent split-brain from CLI-autostarted orphan daemons
        "-${pkgs.procps}/bin/pkill -KILL -f '[r]oborev daemon run'"
      ];
      ExecStart = "${pkgs.bash}/bin/bash ${./start.sh} ${roborevBin} ${serverAddr}";
      Restart = "always";
      RestartSec = 30;
      KillMode = "control-group";
      TimeoutStopSec = 60;
      TasksMax = 8192;
      MemoryHigh = "42G";
      MemoryMax = "45G";
      Environment = [
        "HOME=${homeDir}"
        "ROBOREV_DATA_DIR=${dataDir}"
        "PATH=${
          lib.makeBinPath [ pkgs.llm-agents.agentsview ]
        }:${homeDir}/.local/bin:${homeDir}/.bun/bin:/etc/profiles/per-user/${config.home.username}/bin:${homeDir}/.nix-profile/bin:${pkgs.procps}/bin:${pkgs.util-linux}/bin:/run/current-system/sw/bin:/usr/local/bin:/usr/bin:/bin"
      ];
      NoNewPrivileges = true;
      UMask = "0077";
    };
    Install = {
      WantedBy = [ "default.target" ];
    };
  };
}
