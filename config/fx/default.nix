{
  config,
  pkgs,
  inputs,
  ...
}:
let
  cliproxy = import ../shared/cliproxy-base-url.nix;
  cliproxyBaseUrl = cliproxy.baseUrl inputs.host;
in
{
  home.activation.fxHooks = config.lib.dag.entryAfter [ "writeBoundary" ] ''
    $DRY_RUN_CMD ${pkgs.bash}/bin/bash "${./activate.sh}" "${./hooks.json}" "${pkgs.fx-harness}/bin/fx" "${pkgs.jq}/bin/jq" "${pkgs.flock}/bin/flock" "${cliproxyBaseUrl}"
  '';
}
