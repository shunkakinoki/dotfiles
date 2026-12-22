{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:
let
  homeDir = config.home.homeDirectory;
  enabled = inputs.host.isCiBox or false;
  runWarm = pkgs.replaceVars ./run.sh {
    inherit (pkgs) findutils git jq;
    bunBin = "${homeDir}/.bun/bin/bun";
  };
in
lib.mkIf enabled {
  systemd.user.services.ci-box-warm = {
    Unit = {
      Description = "Warm the CI box Turbo cache from origin/main";
      X-SwitchMethod = "restart";
    };
    Service = {
      Type = "oneshot";
      WorkingDirectory = homeDir;
      Environment = [
        "PATH=${homeDir}/.bun/bin:${homeDir}/.nix-profile/bin:/usr/local/bin:/usr/bin:/bin"
      ];
      ExecStart = "${pkgs.bash}/bin/bash ${runWarm}";
      Nice = 10;
    };
  };

  systemd.user.timers.ci-box-warm = {
    Unit = {
      Description = "Warm the CI box Turbo cache after origin/main moves";
      X-SwitchMethod = "keep-old";
    };
    Timer = {
      OnBootSec = "5min";
      OnUnitInactiveSec = "5min";
      RandomizedDelaySec = "2min";
    };
    Install.WantedBy = [ "timers.target" ];
  };
}
