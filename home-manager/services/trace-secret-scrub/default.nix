{
  config,
  lib,
  pkgs,
  ...
}:
let
  servicePath =
    lib.makeBinPath [
      pkgs.coreutils
      pkgs.findutils
      pkgs.gnugrep
      pkgs.perl
      pkgs.ripgrep
    ]
    + ":/usr/bin:/bin";
  scrubScript = ../../../config/shared/hooks/scrub-trace-secrets.sh;
in
{
  systemd.user.services.trace-secret-scrub = lib.mkIf pkgs.stdenv.hostPlatform.isLinux {
    Unit = {
      Description = "Scrub raw secrets from agent trace sessions and shell snapshots";
      X-SwitchMethod = "keep-old";
    };
    Service = {
      Type = "oneshot";
      Environment = [ "PATH=${servicePath}" ];
      Nice = 19;
      IOSchedulingClass = "idle";
      CPUQuota = "30%";
      ExecStart = "${pkgs.bash}/bin/bash ${scrubScript} --recent-minutes 45";
      NoNewPrivileges = true;
      UMask = "0077";
    };
  };

  systemd.user.timers.trace-secret-scrub = lib.mkIf pkgs.stdenv.hostPlatform.isLinux {
    Unit.Description = "Periodic sweep to scrub raw secrets from agent trace sessions";
    Timer = {
      OnCalendar = "*:0/30";
      Persistent = true;
      RandomizedDelaySec = "60s";
    };
    Install.WantedBy = [ "timers.target" ];
  };

  launchd.agents.trace-secret-scrub = lib.mkIf pkgs.stdenv.hostPlatform.isDarwin {
    enable = true;
    config = {
      ProgramArguments = [
        "${pkgs.bash}/bin/bash"
        "${scrubScript}"
        "--recent-minutes"
        "45"
      ];
      EnvironmentVariables.PATH = servicePath;
      RunAtLoad = true;
      StartInterval = 1800;
      LowPriorityIO = true;
      Nice = 19;
      StandardOutPath = "${config.home.homeDirectory}/Library/Logs/trace-secret-scrub.log";
      StandardErrorPath = "${config.home.homeDirectory}/Library/Logs/trace-secret-scrub.error.log";
    };
  };
}
