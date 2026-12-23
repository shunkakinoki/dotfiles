{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:
let
  inherit (inputs.host) isKamino;
  enabled = isKamino && inputs.host.nodeName == "kamino7";
  homeDir = config.home.homeDirectory;
in
lib.mkIf enabled {
  systemd.user.services.kamino7-test-postgres = {
    Unit = {
      Description = "RAM-backed PostgreSQL container for kamino test suites";
      After = [
        "network-online.target"
        "docker.service"
        "tailscaled.service"
      ];
      Wants = [ "network-online.target" ];
      X-SwitchMethod = "keep-old";
    };
    Service = {
      Type = "oneshot";
      RemainAfterExit = true;
      Restart = "on-failure";
      RestartSec = 30;
      EnvironmentFile = [
        "-/etc/kamino7-test-postgres.env"
        "-${homeDir}/dotfiles/.env"
      ];
      Environment = [
        "HOME=${homeDir}"
        "PATH=${
          lib.makeBinPath [
            pkgs.bash
            pkgs.coreutils
            pkgs.docker
            pkgs.doppler
            pkgs.gnugrep
            pkgs.gnused
            pkgs.tailscale
          ]
        }:/usr/local/bin:/usr/bin:/bin"
      ];
      ExecStart = "${pkgs.bash}/bin/bash ${./start.sh}";
      NoNewPrivileges = true;
      UMask = "0077";
      LimitCORE = 0;
      LockPersonality = true;
      RestrictRealtime = true;
      RestrictSUIDSGID = true;
    };
    Install = {
      WantedBy = [ "default.target" ];
    };
  };

  systemd.user.services.kamino7-test-postgres-reap = {
    Unit = {
      Description = "Reap orphaned etest_* scratch databases on kamino7-test-postgres";
      After = [
        "docker.service"
        "kamino7-test-postgres.service"
      ];
      X-SwitchMethod = "keep-old";
    };
    Service = {
      Type = "oneshot";
      Environment = [
        "PATH=${
          lib.makeBinPath [
            pkgs.bash
            pkgs.coreutils
            pkgs.docker
            pkgs.gnugrep
          ]
        }:/usr/local/bin:/usr/bin:/bin"
      ];
      ExecStart = "${pkgs.bash}/bin/bash ${./reap.sh}";
      Nice = 10;
      NoNewPrivileges = true;
      UMask = "0077";
      LimitCORE = 0;
      LockPersonality = true;
      RestrictRealtime = true;
      RestrictSUIDSGID = true;
    };
  };

  systemd.user.timers.kamino7-test-postgres-reap = {
    Unit = {
      Description = "Run kamino7-test-postgres orphaned database reaper every 30 minutes";
      X-SwitchMethod = "keep-old";
    };
    Timer = {
      OnBootSec = "10min";
      OnUnitActiveSec = "30min";
      Persistent = true;
    };
    Install = {
      WantedBy = [ "timers.target" ];
    };
  };
}
