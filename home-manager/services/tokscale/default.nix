{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:
let
  # CI-only boxes run no agents, so they have no usage and no Tokscale login.
  linuxEnabled = pkgs.stdenv.hostPlatform.isLinux && !(inputs.host.isCiBox or false);
  binPath = lib.makeBinPath [
    pkgs.bun
    pkgs.bash
    pkgs.coreutils
    pkgs.doppler
    pkgs.gnugrep
    pkgs.gnused
    pkgs.jq
    pkgs.python3
    pkgs.rclone
  ];
  # T3 Code runs each provider instance from its own home, outside the default
  # ~/.claude and ~/.codex that Tokscale scans.
  t3SessionDirs = {
    claudeAgent = home: "claude:${home}/projects";
    codex = home: "codex:${home}/sessions";
  };
  t3ExtraDirs = lib.concatStringsSep "," (
    lib.mapAttrsToList
      (
        _: instance:
        t3SessionDirs.${instance.driver} (
          lib.replaceStrings [ "~" ] [ config.home.homeDirectory ] instance.config.homePath
        )
      )
      (
        # Instances without their own session home (Grok only overrides its binary)
        # stay on the default dirs Tokscale already scans.
        lib.filterAttrs (
          _: instance: t3SessionDirs ? ${instance.driver}
        ) (lib.importJSON ../../../config/t3code/server-settings.json).providerInstances
      )
  );
  # Beskar alone pulls VM Pool sessions so each pool VM's usage is counted once.
  vmPoolSessionsRoot = "${config.home.homeDirectory}/.local/share/vm-pool-sessions";
  # Every 3 hours, staggered to :35 so Tokscale avoids the :00 contention spike
  # from dotfiles-updater (00/3:00), opencode-history-archive (hourly, 30m cap),
  # branch-archive, mempalace-exporter, disk-cleanup, and t3-connect.
  calendarMinute = 35;
  calendarHours = [
    0
    3
    6
    9
    12
    15
    18
    21
  ];
in
{
  # macOS (launchd)
  launchd.agents.tokscale = lib.mkIf pkgs.stdenv.hostPlatform.isDarwin {
    enable = true;
    config = {
      ProgramArguments = [
        "${pkgs.bash}/bin/bash"
        "${./submit.sh}"
        "${./sync-cursor.py}"
      ];
      EnvironmentVariables = {
        PATH = binPath + ":/usr/bin:/bin:/usr/sbin:/sbin";
        TOKSCALE_EXTRA_DIRS = t3ExtraDirs;
      };
      StartCalendarInterval = map (hour: {
        Hour = hour;
        Minute = calendarMinute;
      }) calendarHours;
      RunAtLoad = true;
      StandardOutPath = "${config.home.homeDirectory}/Library/Logs/tokscale.log";
      StandardErrorPath = "${config.home.homeDirectory}/Library/Logs/tokscale.error.log";
    };
  };

  # Linux (systemd)
  systemd.user.services.tokscale = lib.mkIf linuxEnabled {
    Unit = {
      Description = "Submit local usage data to Tokscale";
      Wants = [ "network-online.target" ];
      After = [ "network-online.target" ];
      X-SwitchMethod = "keep-old";
    };
    Service = {
      Type = "oneshot";
      Slice = "background.slice";
      Environment = [
        "HOME=${config.home.homeDirectory}"
        "PATH=${binPath}:/usr/bin:/bin:/usr/sbin:/sbin"
        "TOKSCALE_EXTRA_DIRS=${t3ExtraDirs}"
        # Tokscale scans with one blocking reader per CPU by default, which
        # queues enough reads to stall everything else on a slow disk.
        "RAYON_NUM_THREADS=4"
      ]
      ++ lib.optionals inputs.host.isBeskar [
        "VM_POOL_SESSIONS_ROOT=${vmPoolSessionsRoot}"
        "VM_POOL_SESSIONS_PULL=${./pull-vm-pool-sessions.sh}"
        "VM_POOL_SUBMIT=${./submit-vm-pool.sh}"
      ];
      # Logs go to the journal: on hosts with several users a shared /tmp log
      # owned by another user cannot be opened (fs.protected_regular), and the
      # unit fails before it starts.
      ExecStart = "${pkgs.bash}/bin/bash ${./submit.sh} ${./sync-cursor.py}";
      NoNewPrivileges = true;
      UMask = "0077";
      # Lower cgroup weights (across sibling slices/cgroups under BFQ) and
      # process CPU priority. Omit IOSchedulingClass=idle because BFQ starves
      # idle-class directory walks when sibling planner lanes are busy.
      # Kyber holds large multi-client SQLite histories on a QLC SSD where an
      # 8G MemoryHigh and IOWeight=10 throttle scans past the submit timeout.
      Nice = 19;
      CPUWeight = 10;
      IOWeight = if (inputs.host.isKyber or false) then 50 else 10;
      # Page cache from the scan counts here and is reclaimed at MemoryHigh.
      MemoryHigh = if (inputs.host.isKyber or false) then "16G" else "8G";
      MemoryMax = if (inputs.host.isKyber or false) then "20G" else "12G";
      # Longer than the sum of the per-step timeouts in the scripts, so it only
      # ends a run that outlived them, and before the next three-hour slot.
      TimeoutStartSec = "2h";
    };
  };

  systemd.user.timers.tokscale = lib.mkIf linuxEnabled {
    Unit.Description = "Submit local usage data to Tokscale every three hours";
    Timer = {
      OnBootSec = "1min";
      OnCalendar = "*-*-* 0/3:35:00";
      Persistent = true;
      Unit = "tokscale.service";
    };
    Install.WantedBy = [ "timers.target" ];
  };
}
