{
  config,
  inputs,
  pkgs,
  ...
}:
let
  inherit (pkgs) lib;
  inherit (inputs) host;
  isHeadlessServer =
    (host.isKyber or false)
    || (host.isBeskar or false)
    || (host.isKamino or false)
    || (host.isAndor or false)
    || (host.isPod or false);
in
{
  launchd.agents.code-syncer = lib.mkIf pkgs.stdenv.hostPlatform.isDarwin {
    enable = true;
    config = {
      ProgramArguments = [
        "${pkgs.bash}/bin/bash"
        "${./sync.sh}"
      ];
      EnvironmentVariables = {
        PATH = "${
          lib.makeBinPath [
            pkgs.fswatch
          ]
        }:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin";
      };
      RunAtLoad = true;
      KeepAlive = true;
      StandardOutPath = "${config.home.homeDirectory}/Library/Logs/code-syncer.log";
      StandardErrorPath = "${config.home.homeDirectory}/Library/Logs/code-syncer.error.log";
    };
  };

  systemd.user.services.code-syncer =
    lib.mkIf (pkgs.stdenv.hostPlatform.isLinux && !isHeadlessServer)
      {
        Unit = {
          Description = "VS Code settings syncer";
        };
        Service = {
          Type = "simple";
          Environment = "PATH=${
            lib.makeBinPath [
              pkgs.bash
              pkgs.coreutils
              pkgs.code-cursor
              pkgs.inotify-tools
              pkgs.vscode
            ]
          }";
          ExecStart = "${pkgs.bash}/bin/bash ${./sync.sh}";
          # A clean watcher exit must not turn the initial extension sync into a
          # restart loop. Unexpected watcher failures are still retried.
          Restart = "on-failure";
          RestartSec = 10;
          NoNewPrivileges = true;
          UMask = "0077";
        };
        Install = {
          WantedBy = [ "default.target" ];
        };
      };
}
