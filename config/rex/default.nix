{
  config,
  lib,
  pkgs,
  ...
}:
let
  hosts = {
    galactica = "ssh://galactica";
    matic = "ssh://matic";
    beskar = "ssh://beskar";
    kyber = "ssh://kyber";
  };
  # The Rex Home Manager module, and so services.rex, is only imported on Linux.
  rex =
    if pkgs.stdenv.hostPlatform.isDarwin then
      "/Applications/Rex Beta.app/Contents/Helpers/Rex Server.rex/Contents/MacOS/rex"
    else
      "${config.services.rex.package}/bin/rex";
in
{
  xdg.configFile."rex/init.lua".source = ./init.lua;

  # Rex keeps hosts in each machine's own home, not in init.lua, so every fleet
  # machine adds the others and only missing labels are written.
  home.activation.rexHosts = config.lib.dag.entryAfter [ "writeBoundary" ] ''
    $DRY_RUN_CMD ${pkgs.bash}/bin/bash "${./hosts.sh}" \
      "${rex}" \
      "${pkgs.jq}/bin/jq" \
      ${lib.concatStringsSep " " (lib.mapAttrsToList (l: e: "${l} ${e}") hosts)}
  '';
}
