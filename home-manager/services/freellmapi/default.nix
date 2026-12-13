{
  config,
  lib,
  pkgs,
  ...
}:
let
  startScript = ./scripts/start.sh;

  dockerStartScript = pkgs.writeShellScript "freellmapi-docker-start" (
    builtins.readFile (
      pkgs.replaceVars ./scripts/docker-start.sh {
        inherit (pkgs) bash;
        start_script = startScript;
        inherit (pkgs) docker;
      }
    )
  );
in
{
  launchd.agents.freellmapi = lib.mkIf pkgs.stdenv.hostPlatform.isDarwin {
    enable = true;
    config = {
      ProgramArguments = [
        "${pkgs.bash}/bin/bash"
        "${startScript}"
      ];
      EnvironmentVariables = {
        PATH = "/usr/local/bin:/opt/homebrew/bin:/usr/bin:/bin";
      };
      RunAtLoad = true;
      KeepAlive = {
        SuccessfulExit = false;
      };
      StandardOutPath = "${config.home.homeDirectory}/Library/Logs/freellmapi.log";
      StandardErrorPath = "${config.home.homeDirectory}/Library/Logs/freellmapi.error.log";
    };
  };

  systemd.user.services.freellmapi = lib.mkIf pkgs.stdenv.hostPlatform.isLinux {
    Unit = {
      Description = "FreeLLMAPI local free-tier LLM aggregator";
      After = [
        "network-online.target"
        "docker.service"
      ];
      Wants = [
        "network-online.target"
        "docker.service"
      ];
      Before = [ "cliproxyapi.service" ];
      X-SwitchMethod = "keep-old";
    };
    Service = {
      Type = "simple";
      Restart = "on-failure";
      RestartSec = 15;
      Environment = "PATH=${
        lib.makeBinPath [
          pkgs.bash
          pkgs.coreutils
          pkgs.docker
        ]
      }";
      ExecStart = "${dockerStartScript}";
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
