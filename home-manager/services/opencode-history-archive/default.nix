{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:
let
  servicePath =
    lib.makeBinPath (
      [
        pkgs.awscli2
        pkgs.coreutils
        pkgs.doppler
        pkgs.findutils
        pkgs.gnugrep
        pkgs.gnused
        pkgs.jq
        pkgs.sqlite
        pkgs.zstd
      ]
      ++ lib.optionals pkgs.stdenv.hostPlatform.isLinux [ pkgs.procps ]
    )
    + ":/usr/bin:/bin:/usr/sbin:/sbin";
  vmPoolSessionsRoot = "${config.home.homeDirectory}/.local/share/vm-pool-sessions";
in
{
  systemd.user.services.opencode-history-archive = lib.mkIf pkgs.stdenv.hostPlatform.isLinux {
    Unit = {
      Description = "Archive agent harness histories (OpenCode, Pi, Codex, Claude) to R2 traces bucket";
      Wants = [ "network-online.target" ];
      After = [ "network-online.target" ];
      X-SwitchMethod = "keep-old";
    };
    Service = {
      Type = "oneshot";
      Environment = [
        "HOME=${config.home.homeDirectory}"
        "PATH=${servicePath}"
      ]
      # Kyber pulls VM Pool sessions (see the tokscale service); archive them
      # beside its own harness histories.
      ++ lib.optional inputs.host.isKyber "HARNESS_EXTRA_HISTORY_SPECS=${
        lib.concatStringsSep ";" (
          map (dir: "vm-pool-${lib.replaceStrings [ "/" ] [ "-" ] dir}:${vmPoolSessionsRoot}/${dir}") [
            "claude/projects"
            "claude-cliproxy/projects"
            "codex-cliproxy/sessions"
          ]
        )
      }";
      Nice = 15;
      IOSchedulingClass = "best-effort";
      IOSchedulingPriority = 7;
      TimeoutStartSec = "30m";
      UMask = "0077";
      NoNewPrivileges = true;
      LimitCORE = 0;
      LockPersonality = true;
      RestrictRealtime = true;
      RestrictSUIDSGID = true;
      RestrictAddressFamilies = "AF_UNIX AF_INET AF_INET6 AF_NETLINK";
      MemoryMax = "1G";
      TasksMax = 64;
      ExecStart = "${pkgs.bash}/bin/bash ${./archive.sh}";
    };
  };

  systemd.user.timers.opencode-history-archive = lib.mkIf pkgs.stdenv.hostPlatform.isLinux {
    Unit.Description = "Hourly archive of agent harness histories to R2 traces bucket";
    Timer = {
      OnCalendar = "hourly";
      Persistent = true;
      RandomizedDelaySec = "5m";
    };
    Install.WantedBy = [ "timers.target" ];
  };

  launchd.agents.opencode-history-archive = lib.mkIf pkgs.stdenv.hostPlatform.isDarwin {
    enable = true;
    config = {
      ProgramArguments = [
        "${pkgs.bash}/bin/bash"
        "${./archive.sh}"
      ];
      EnvironmentVariables = {
        HOME = config.home.homeDirectory;
        PATH = servicePath;
      };
      RunAtLoad = false;
      StartInterval = 3600;
      LowPriorityIO = true;
      Nice = 15;
      StandardOutPath = "${config.home.homeDirectory}/Library/Logs/opencode-history-archive.log";
      StandardErrorPath = "${config.home.homeDirectory}/Library/Logs/opencode-history-archive.error.log";
    };
  };
}
