{
  config,
  lib,
  pkgs,
  inputs,
  ...
}:
let
  cliproxy = import ../shared/cliproxy-base-url.nix;
  modelsYml = cliproxy.rewriteFile {
    inherit pkgs;
    inherit (inputs) host;
    name = "omp-models.yml";
    src = ./models.yml;
  };
in
{
  # Use activation script instead of home.file symlink.
  # Keep the generated config files in dotfiles and leave runtime state untouched.
  home.activation.ompConfig = config.lib.dag.entryAfter [ "writeBoundary" ] ''
    $DRY_RUN_CMD ${pkgs.bash}/bin/bash "${./activate.sh}" "${./config.yml}"
  '';

  home.file.".omp/agent/models.yml" = {
    source = modelsYml;
  };

  home.file.".omp/agent/extensions/moshi-hooks.ts" = {
    source = ../../generated/hooks/moshi/omp/moshi-hooks.ts;
  };

  home.file.".omp/agent/extensions/secret-scrub.ts" = {
    source = ../pi/secret-scrub.ts;
  };
}
