{ config, pkgs, ... }:
{
  home.activation.fxHooks = config.lib.dag.entryAfter [ "writeBoundary" ] ''
    $DRY_RUN_CMD ${pkgs.bash}/bin/bash "${./activate.sh}" "${./hooks.json}" "${pkgs.fx-harness}/bin/fx" "${pkgs.jq}/bin/jq" "${pkgs.flock}/bin/flock"
  '';
}
