{
  config,

  lib,
  pkgs,
  inputs,
  ...
}:
let
  inherit (inputs.host) isGalactica isMatic;
  enabled = isGalactica || isMatic;
  startScript = ./start-postgres.sh;

  # Smart wrapper that handles both NixOS and non-NixOS Linux
  # On NixOS: docker group is properly inherited, or use /run/wrappers/bin/sg
  # On non-NixOS: systemd user session may lack docker group, use /usr/bin/sg
  startPostgresWrapper = pkgs.writeShellScript "start-postgres-wrapper" (
    builtins.readFile (
      pkgs.replaceVars ./start-postgres-wrapper.sh {
        inherit (pkgs) bash;
        start_script = startScript;
        inherit (pkgs) docker;
      }
    )
  );
in
lib.mkIf enabled {
  launchd.agents.docker-postgres = lib.mkIf pkgs.stdenv.hostPlatform.isDarwin {
    enable = true;
    config = {
      ProgramArguments = [
        "${pkgs.bash}/bin/bash"
        "${./start-postgres.sh}"
      ];
      EnvironmentVariables = {
        PATH = "/usr/local/bin:/opt/homebrew/bin:/usr/bin:/bin";
        DOCKER_WAIT_RETRIES = "6";
        DOCKER_SKIP_IF_UNAVAILABLE = "1";
      };
      RunAtLoad = true;
      StandardOutPath = "${config.home.homeDirectory}/Library/Logs/docker-postgres.log";
      StandardErrorPath = "${config.home.homeDirectory}/Library/Logs/docker-postgres.error.log";
    };
  };

  systemd.user.services.docker-postgres = lib.mkIf pkgs.stdenv.hostPlatform.isLinux {
    Unit = {
      Description = "PostgreSQL Docker container auto-start";
      After = [
        "network.target"
        "docker.service"
      ];
      Wants = [ "docker.service" ];
      X-SwitchMethod = "keep-old";
    };
    Service = {
      Type = "oneshot";
      RemainAfterExit = true;
      Restart = "on-failure";
      RestartSec = 30;
      # start-postgres.sh exits 78 when an existing container needs the manual
      # migration in README.md, which no retry can resolve.
      RestartPreventExitStatus = 78;
      Environment = "PATH=${
        lib.makeBinPath [
          pkgs.bash
          pkgs.coreutils
          pkgs.docker
        ]
      }";
      ExecStart = "${startPostgresWrapper}";
      NoNewPrivileges = true;
      UMask = "0077";
      LimitCORE = 0;
      LockPersonality = true;
      RestrictRealtime = true;
      RestrictSUIDSGID = true;
      MemoryDenyWriteExecute = true;
      RestrictAddressFamilies = "AF_UNIX AF_INET AF_INET6 AF_NETLINK";
    };
    Install = {
      WantedBy = [ "default.target" ];
    };
  };
}
