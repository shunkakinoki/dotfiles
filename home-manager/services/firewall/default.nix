{
  config,
  lib,
  pkgs,
  inputs,
  ...
}:
let
  inherit (inputs) host;
  manageUfw = host.isBeskar || host.isKamino;
  activateScript = pkgs.replaceVars ./activate.sh {
    iptables = "${pkgs.iptables}/bin/iptables";
    ip6tables = "${pkgs.iptables}/bin/ip6tables";
    ip = "${pkgs.iproute2}/bin/ip";
    awk = "${pkgs.gawk}/bin/awk";
    manageUfw = if manageUfw then "1" else "0";
  };
in
lib.mkIf (host.isKyber || host.isKamino || host.isAndor || host.isBeskar) {
  home.activation.setupFirewall = config.lib.dag.entryAfter [ "writeBoundary" ] ''
    $DRY_RUN_CMD ${pkgs.bash}/bin/bash "${activateScript}"
  '';

  # Re-apply the WAN drop-by-default iptables/ip6tables rules on every boot
  # (activation only runs on switch, so iptables rules would otherwise be lost
  # after a host reboot until the next updater cycle).
  systemd.user.services.wan-firewall = {
    Unit = {
      Description = "Converge WAN iptables/ip6tables drop-by-default firewall";
      After = [ "network-online.target" ];
      Wants = [ "network-online.target" ];
    };
    Service = {
      Type = "oneshot";
      RemainAfterExit = true;
      ExecStart = "${pkgs.bash}/bin/bash ${activateScript}";
      UMask = "0077";
    };
    Install = {
      WantedBy = [ "default.target" ];
    };
  };
}
