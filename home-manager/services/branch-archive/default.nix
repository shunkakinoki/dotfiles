{
  config,
  lib,
  pkgs,
  ...
}:
let
  servicePath = lib.makeBinPath [
    pkgs.bash
    pkgs.coreutils
    pkgs.gawk
    pkgs.git
  ];
  script = "${pkgs.bash}/bin/bash ${./archive.sh}";
in
{
  systemd.user.services.branch-archive = lib.mkIf pkgs.stdenv.hostPlatform.isLinux {
    Unit.Description = "Archive idle local Git branches so T3 branch listing stays under its output cap";
    Service = {
      Type = "oneshot";
      Environment = [ "PATH=${servicePath}" ];
      Nice = 10;
      IOSchedulingClass = "best-effort";
      IOSchedulingPriority = 6;
      ExecStart = script;
      NoNewPrivileges = true;
    };
  };

  systemd.user.timers.branch-archive = lib.mkIf pkgs.stdenv.hostPlatform.isLinux {
    Unit.Description = "Timer for idle local Git branch archival";
    Timer = {
      OnCalendar = "hourly";
      Persistent = true;
      RandomizedDelaySec = "5m";
    };
    Install.WantedBy = [ "timers.target" ];
  };

  launchd.agents.branch-archive = lib.mkIf pkgs.stdenv.hostPlatform.isDarwin {
    enable = true;
    config = {
      ProgramArguments = [
        "${pkgs.bash}/bin/bash"
        "${./archive.sh}"
      ];
      EnvironmentVariables.PATH = servicePath;
      RunAtLoad = true;
      StartInterval = 3600;
      LowPriorityIO = true;
      Nice = 19;
      StandardOutPath = "${config.home.homeDirectory}/Library/Logs/branch-archive.log";
      StandardErrorPath = "${config.home.homeDirectory}/Library/Logs/branch-archive.error.log";
    };
  };
}
