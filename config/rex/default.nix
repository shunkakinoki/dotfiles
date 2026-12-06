{
  config,
  lib,
  pkgs,
  ...
}:
let
  hosts = {
    matic = "ssh://matic";
    beskar = "ssh://beskar";
    kyber = "ssh://kyber";
  };
in
{
  xdg.configFile."rex/init.lua".source = ./init.lua;

  # Rex keeps hosts in its synced home, not in init.lua, so only missing labels are added.
  home.activation.rexHosts = lib.mkIf pkgs.stdenv.hostPlatform.isDarwin (
    config.lib.dag.entryAfter [ "writeBoundary" ] ''
      $DRY_RUN_CMD ${pkgs.bash}/bin/bash "${./hosts.sh}" \
        "/Applications/Rex Beta.app/Contents/Helpers/Rex Server.rex/Contents/MacOS/rex" \
        "${pkgs.jq}/bin/jq" \
        ${lib.concatStringsSep " " (lib.mapAttrsToList (l: e: "${l} ${e}") hosts)}
    ''
  );
}
