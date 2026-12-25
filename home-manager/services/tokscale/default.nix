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
  submitStamp = "${config.home.homeDirectory}/.local/state/tokscale-submit/last-submit";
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
      ]
      ++ lib.optionals inputs.host.isKyber [ "TOKSCALE_SUBMIT_STAMP=${submitStamp}" ];
      # Kyber's disk stalls for long stretches, and a scan makes them longer.
      ExecCondition = lib.mkIf inputs.host.isKyber "${pkgs.bash}/bin/bash ${./io-pressure-gate.sh} ${submitStamp}";
      # Logs go to the journal: on hosts with several users a shared /tmp log
      # owned by another user cannot be opened (fs.protected_regular), and the
      # unit fails before it starts.
      ExecStart = "${pkgs.bash}/bin/bash ${./submit.sh} ${./sync-cursor.py}";
      NoNewPrivileges = true;
      UMask = "0077";
      # Agent work runs in sibling cgroups of app.slice, and Nice only ranks
      # processes inside this unit. A weight still lets a scan use idle cores.
      CPUWeight = 10;
      # Not IOSchedulingClass=idle: BFQ schedules every cgroup as best-effort,
      # so an I/O class only ranks processes inside this unit.
      IOWeight = 10;
      # Page cache from the scan counts here and is reclaimed at MemoryHigh.
      MemoryHigh = "8G";
      MemoryMax = "12G";
      # Longer than the gate's wait plus the per-step timeouts, so it only
      # ends a run that outlived them, and before the next three-hour slot.
      TimeoutStartSec = 10500;
    };
  };

  systemd.user.timers.tokscale = lib.mkIf linuxEnabled {
    Unit.Description = "Submit local usage data to Tokscale";
    Timer = {
      OnBootSec = "1min";
      # Every run rescans the full history, a heavy load on Kyber's disk. Six
      # hours still gives several attempts to count an OpenCode per-pass
      # database before opencode-history-archive prunes it after 24 idle hours.
      OnCalendar = if inputs.host.isKyber then "*-*-* 0/6:35:00" else "*-*-* 0/3:35:00";
      Persistent = true;
      Unit = "tokscale.service";
    };
    Install.WantedBy = [ "timers.target" ];
  };
}
