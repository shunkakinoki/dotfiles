{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:
let
  binPath = lib.makeBinPath [
    pkgs.bun
    pkgs.bash
    pkgs.coreutils
    pkgs.curl
    pkgs.doppler
    pkgs.findutils
    pkgs.gnugrep
    pkgs.gnused
    pkgs.gnutar
    pkgs.gzip
    pkgs.jq
    pkgs.python3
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
  # Kyber alone pulls VM Pool sessions so each pool VM's usage is counted once.
  vmPoolSessionsRoot = "${config.home.homeDirectory}/.local/share/vm-pool-sessions";
  vmPoolExtraDirs = lib.concatStringsSep "," [
    "claude:${vmPoolSessionsRoot}/claude/projects"
    "claude:${vmPoolSessionsRoot}/claude-cliproxy/projects"
    "codex:${vmPoolSessionsRoot}/codex-cliproxy/sessions"
  ];
  # Every 3 hours, aligned to the wall clock.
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
        Minute = 0;
      }) calendarHours;
      RunAtLoad = true;
      StandardOutPath = "${config.home.homeDirectory}/Library/Logs/tokscale.log";
      StandardErrorPath = "${config.home.homeDirectory}/Library/Logs/tokscale.error.log";
    };
  };

  # Linux (systemd)
  systemd.user.services.tokscale = lib.mkIf pkgs.stdenv.hostPlatform.isLinux {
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
      ]
      ++ (
        if inputs.host.isKyber then
          [
            "TOKSCALE_EXTRA_DIRS=${t3ExtraDirs},${vmPoolExtraDirs}"
            "VM_POOL_SESSIONS_ROOT=${vmPoolSessionsRoot}"
            "VM_POOL_SESSIONS_PULL=${./pull-vm-pool-sessions.sh}"
          ]
        else
          [ "TOKSCALE_EXTRA_DIRS=${t3ExtraDirs}" ]
      );
      # Logs go to the journal: on hosts with several users a shared /tmp log
      # owned by another user cannot be opened (fs.protected_regular), and the
      # unit fails before it starts.
      ExecStart = "${pkgs.bash}/bin/bash ${./submit.sh} ${./sync-cursor.py}";
      NoNewPrivileges = true;
      UMask = "0077";
    };
  };

  systemd.user.timers.tokscale = lib.mkIf pkgs.stdenv.hostPlatform.isLinux {
    Unit.Description = "Submit local usage data to Tokscale every three hours";
    Timer = {
      OnBootSec = "1min";
      OnCalendar = "*-*-* 0/3:00:00";
      Persistent = true;
      Unit = "tokscale.service";
    };
    Install.WantedBy = [ "timers.target" ];
  };
}
