{
  inputs,
  lib,
  pkgs,
  ...
}:
let
  inherit (inputs) host;
  cliproxyBaseUrl = import ../../../config/shared/cliproxy-base-url.nix;
  cpaUpstreamUrl = cliproxyBaseUrl.baseUrl host;
  startScript = pkgs.replaceVars ./start.sh {
    docker = "${pkgs.docker}/bin/docker";
    cpa_upstream_url = cpaUpstreamUrl;
  };
  dockerStartScript = pkgs.replaceVars ./docker-start.sh {
    inherit (pkgs) bash;
    docker = "${pkgs.docker}/bin/docker";
    start_script = startScript;
  };
in
lib.mkIf (pkgs.stdenv.hostPlatform.isLinux && host.isBeskar) {
  systemd.user.services.cpa-manager-plus = {
    Unit = {
      Description = "CPA Manager Plus analytics and management server";
      After = [
        "network-online.target"
        "docker.service"
        "cliproxyapi.service"
      ];
      Wants = [
        "network-online.target"
        "docker.service"
        "cliproxyapi.service"
      ];
      X-SwitchMethod = "restart";
      StartLimitIntervalSec = 300;
      StartLimitBurst = 10;
    };
    Service = {
      Type = "simple";
      ExecStart = "${pkgs.bash}/bin/bash ${dockerStartScript}";
      Environment = [
        "PATH=${
          lib.makeBinPath [
            pkgs.bash
            pkgs.coreutils
            pkgs.docker
          ]
        }:/usr/bin:/usr/sbin"
        "CPA_UPSTREAM_URL=${cpaUpstreamUrl}"
      ];
      TimeoutStopSec = 45;
      Restart = "always";
      RestartSec = 5;
      NoNewPrivileges = true;
      UMask = "0077";
      LimitCORE = 0;
      LockPersonality = true;
      RestrictRealtime = true;
      RestrictSUIDSGID = true;
      MemoryDenyWriteExecute = true;
      RestrictAddressFamilies = "AF_UNIX AF_INET AF_INET6 AF_NETLINK";
    };
    Install.WantedBy = [ "default.target" ];
  };
}
