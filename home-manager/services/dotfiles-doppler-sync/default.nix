{
  lib,
  pkgs,
  ...
}:
let
  syncScript = pkgs.replaceVars ./sync.sh {
    doppler = "${pkgs.doppler}/bin/doppler";
    bash = "${pkgs.bash}/bin/bash";
    cmp = "${pkgs.diffutils}/bin/cmp";
    chmod = "${pkgs.coreutils}/bin/chmod";
    env = "${pkgs.coreutils}/bin/env";
    mv = "${pkgs.coreutils}/bin/mv";
    mktemp = "${pkgs.coreutils}/bin/mktemp";
    rm = "${pkgs.coreutils}/bin/rm";
    tr = "${pkgs.coreutils}/bin/tr";
    uname = "${pkgs.coreutils}/bin/uname";
    flock =
      if pkgs.stdenv.hostPlatform.isLinux then
        "${pkgs.util-linux}/bin/flock"
      else
        "${pkgs.flock}/bin/flock";
  };
in
{
  systemd.user.services.dotfiles-doppler-sync = lib.mkIf pkgs.stdenv.hostPlatform.isLinux {
    Unit = {
      Description = "Sync Doppler secrets (dotfiles/prd) into ~/dotfiles/.env";
      ConditionPathExists = "%h/.config/doppler/dotfiles-prd.token";
      Wants = [ "network-online.target" ];
      After = [ "network-online.target" ];
      X-SwitchMethod = "keep-old";
    };
    Service = {
      Type = "oneshot";
      Nice = 19;
      IOSchedulingClass = "best-effort";
      CPUQuota = "25%";
      TimeoutStartSec = "90s";
      UMask = "0077";
      NoNewPrivileges = true;
      ExecStart = "${pkgs.bash}/bin/bash ${syncScript}";
    };
  };

  systemd.user.timers.dotfiles-doppler-sync = lib.mkIf pkgs.stdenv.hostPlatform.isLinux {
    Unit = {
      Description = "Periodic sync of Doppler secrets into ~/dotfiles/.env";
      X-SwitchMethod = "keep-old";
    };
    Timer = {
      OnBootSec = "2m";
      OnUnitActiveSec = "15m";
      RandomizedDelaySec = "60s";
      Persistent = true;
    };
    Install = {
      WantedBy = [ "timers.target" ];
    };
  };
}
