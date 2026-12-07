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
  # macOS (launchd)
  launchd.agents.neverssl-keepalive = lib.mkIf pkgs.stdenv.hostPlatform.isDarwin {
    enable = true;
    config = {
      ProgramArguments = [
        "${pkgs.bash}/bin/bash"
        "${./keepalive.sh}"
      ];
      EnvironmentVariables = {
        PATH =
          lib.makeBinPath [
            pkgs.curl
            pkgs.coreutils
          ]
          + ":/usr/bin:/bin:/usr/sbin:/sbin";
      };
      RunAtLoad = true;
      StartInterval = 30;
      StandardOutPath = "${config.home.homeDirectory}/Library/Logs/neverssl-keepalive.log";
      StandardErrorPath = "${config.home.homeDirectory}/Library/Logs/neverssl-keepalive.error.log";
    };
  };

  # Linux (systemd) — skip captive-portal probes on headless datacenter servers
  systemd.user.services.neverssl-keepalive =
    lib.mkIf (pkgs.stdenv.hostPlatform.isLinux && !isHeadlessServer)
      {
        Unit = {
          Description = "Detect captive portals with validated connectivity probes";
          Wants = [ "network-online.target" ];
          After = [ "network-online.target" ];
          X-SwitchMethod = "keep-old";
        };
        Service = {
          Type = "oneshot";
          Environment = "PATH=${
            lib.makeBinPath [
              pkgs.curl
              pkgs.bash
              pkgs.coreutils
            ]
          }";
          ExecStart = "${pkgs.bash}/bin/bash ${./keepalive.sh}";
          NoNewPrivileges = true;
          UMask = "0077";
        };
      };

  systemd.user.timers.neverssl-keepalive =
    lib.mkIf (pkgs.stdenv.hostPlatform.isLinux && !isHeadlessServer)
      {
        Unit = {
          Description = "Timer for captive portal detection";
        };
        Timer = {
          OnBootSec = "30s";
          OnUnitActiveSec = "30s";
          AccuracySec = "1s";
          Unit = "neverssl-keepalive.service";
        };
        Install = {
          WantedBy = [ "timers.target" ];
        };
      };
}
