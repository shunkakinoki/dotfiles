{
  config,
  pkgs,
  ...
}:
let
  inherit (pkgs) lib;
  timeoutBin = "${pkgs.coreutils}/bin/timeout";
  # Copied sessions are a cache that disk-cleanup deletes, so every run copies
  # all of them again.
  syncTimeout = "60m";
in
{
  # Do not run `cass index --watch` persistently. On large archives it can
  # wedge during startup, and launchd/systemd restart it indefinitely, which
  # blocks the TUI's otherwise usable lexical search path.

  # Daily remote sync (staggered past 04:00 top-of-hour bursts)
  launchd.agents.cass-daily = lib.mkIf pkgs.stdenv.hostPlatform.isDarwin {
    enable = true;
    config = {
      ProgramArguments = [
        "${pkgs.bash}/bin/bash"
        "${./daily.sh}"
      ];
      EnvironmentVariables = {
        CASS_DAILY_TIMEOUT_BIN = timeoutBin;
        CASS_DAILY_SYNC_TIMEOUT = syncTimeout;
        # cass indexes only after counting new files in GNU rsync's --stats
        # output, which the rsync that ships with macOS words differently.
        PATH = "${lib.makeBinPath [ pkgs.rsync ]}:/usr/bin:/bin:/usr/sbin:/sbin";
      };
      StartCalendarInterval = [
        {
          Hour = 4;
          Minute = 23;
        }
      ];
      LowPriorityIO = true;
      Nice = 19;
      StandardOutPath = "${config.home.homeDirectory}/Library/Logs/cass-daily.log";
      StandardErrorPath = "${config.home.homeDirectory}/Library/Logs/cass-daily.error.log";
    };
  };

  systemd.user.services.cass-daily = lib.mkIf pkgs.stdenv.hostPlatform.isLinux {
    Unit = {
      Description = "cass daily remote sync";
      X-SwitchMethod = "keep-old";
    };
    Service = {
      Type = "oneshot";
      # Isolate background maintenance cgroup accounting from interactive app.slice PSI metrics.
      Slice = "background.slice";
      ExecStart = "${pkgs.bash}/bin/bash ${./daily.sh}";
      # Remote-session indexing reads the full CASS database. Keep the daily
      # maintenance lane from saturating Kyber's root disk and starving K3s.
      Nice = 19;
      IOSchedulingClass = "idle";
      MemoryHigh = "2G";
      MemoryMax = "4G";
      IOAccounting = true;
      Environment = [
        "CASS_DAILY_TIMEOUT_BIN=${timeoutBin}"
        "CASS_DAILY_SYNC_TIMEOUT=${syncTimeout}"
      ];
      NoNewPrivileges = true;
      UMask = "0077";
    };
  };

  systemd.user.timers.cass-daily = lib.mkIf pkgs.stdenv.hostPlatform.isLinux {
    Unit = {
      Description = "cass daily sync timer";
    };
    Timer = {
      OnCalendar = "*-*-* 04:23:00";
      Persistent = true;
      RandomizedDelaySec = "10m";
    };
    Install = {
      WantedBy = [ "timers.target" ];
    };
  };
}
