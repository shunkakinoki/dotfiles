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
      Environment = [
        "PATH=${servicePath}"
        # For recent files; history gets another quarter of this on top.
        "TRACES_SCRUB_TIME_BUDGET_SECONDS=480"
        # Leave files written in the last two minutes; a live session may still append.
        "TRACES_SCRUB_BUSY_SECONDS=120"
        # Force-scrub a file deferred as busy for this long so long sessions still scrub.
        "TRACES_SCRUB_BUSY_MAX_SECONDS=900"
        # On rule changes, backfill history behind a separate cursor after recent files.
        "TRACES_SCRUB_RESCAN_ON_RULES_CHANGE=1"
      ];
      Nice = 19;
      IOSchedulingClass = "idle";
      CPUQuota = "30%";
      MemoryHigh = "1G";
      MemoryMax = "2G";
      # Only stops a hung sweep. The time budget is checked between batches, and
      # one large file can outlast it under the CPU quota.
      TimeoutStartSec = "2h";
      ExecStart = "${pkgs.bash}/bin/bash ${scrubScript} --since-stamp ${lib.escapeShellArg stampFile}";
      NoNewPrivileges = true;
      UMask = "0077";
    };
  };

  systemd.user.timers.trace-secret-scrub = lib.mkIf pkgs.stdenv.hostPlatform.isLinux {
    Unit.Description = "Periodic sweep to scrub raw secrets from agent trace sessions";
    Timer = {
      OnStartupSec = "5m";
      # Leaves room for the two minutes of history in each sweep, so recent files
      # are still swept every half hour or so.
      OnUnitInactiveSec = "28m";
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
      EnvironmentVariables = {
        PATH = servicePath;
        TRACES_SCRUB_BUSY_SECONDS = "120";
        TRACES_SCRUB_BUSY_MAX_SECONDS = "900";
        TRACES_SCRUB_RESCAN_ON_RULES_CHANGE = "1";
      };
      RunAtLoad = true;
      StartInterval = 1800;
      LowPriorityIO = true;
      Nice = 19;
      StandardOutPath = "${config.home.homeDirectory}/Library/Logs/trace-secret-scrub.log";
      StandardErrorPath = "${config.home.homeDirectory}/Library/Logs/trace-secret-scrub.error.log";
    };
  };
}
