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
  stampFile = "${config.home.homeDirectory}/.local/state/trace-secret-scrub/last-sweep.stamp";
in
{
  systemd.user.services.trace-secret-scrub = lib.mkIf pkgs.stdenv.hostPlatform.isLinux {
    Unit = {
      Description = "Scrub raw secrets from agent trace sessions and shell snapshots";
      X-SwitchMethod = "keep-old";
    };
    Service = {
      Type = "oneshot";
      # Isolate quota-throttled background sweeps from interactive app.slice PSI metrics.
      Slice = "background.slice";
      Environment = [ "PATH=${servicePath}" ];
      Nice = 19;
      IOSchedulingClass = "idle";
      CPUQuota = "30%";
      MemoryHigh = "1G";
      MemoryMax = "2G";
      # The scrub needs up to 0.7 CPU-seconds per MB, so this quota clears about
      # 0.4 MB/s and a day of traces (several GB) takes hours. The limit must also
      # outlast the largest single file, or the resume stamp never moves past it.
      TimeoutStartSec = "6h";
      ExecStart = "${pkgs.bash}/bin/bash ${scrubScript} --since-stamp ${lib.escapeShellArg stampFile}";
      NoNewPrivileges = true;
      UMask = "0077";
    };
  };

  systemd.user.timers.trace-secret-scrub = lib.mkIf pkgs.stdenv.hostPlatform.isLinux {
    Unit.Description = "Periodic sweep to scrub raw secrets from agent trace sessions";
    Timer = {
      OnStartupSec = "5m";
      OnUnitInactiveSec = "30m";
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
        "--since-stamp"
        stampFile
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
