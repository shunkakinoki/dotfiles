{
  lib,
  isRunner,
  pkgs,
}:
lib.mkIf (!isRunner) {
  launchd.daemons."com.shunkakinoki.wifi-mac-rotation" = {
    script = builtins.readFile ./wifi-mac-rotation.sh;
    serviceConfig = {
      RunAtLoad = true;
      StartInterval = 30;
      EnvironmentVariables = {
        PATH =
          lib.makeBinPath [
            pkgs.bash
            pkgs.coreutils
            pkgs.curl
            pkgs.openssl
          ]
          + ":/usr/bin:/bin:/usr/sbin:/sbin";
      };
      StandardOutPath = "/var/log/wifi-mac-rotation.log";
      StandardErrorPath = "/var/log/wifi-mac-rotation.error.log";
    };
  };
}
