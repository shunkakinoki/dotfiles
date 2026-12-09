{
  config,
  lib,
  pkgs,
  inputs,
  ...
}:
let
  factorySettingsActivation = ./activate-settings.sh;
  cliproxy = import ../shared/cliproxy-base-url.nix;
  settingsJson = cliproxy.rewriteFile {
    inherit pkgs;
    inherit (inputs) host;
    name = "factory-settings.json";
    src = ./settings.json;
  };
in
{
  home.file.".factory/config.json" = {
    source = ./config.json;
  };

  # Factory owns settings.json and rewrites it as the app evolves. Merge only
  # the managed Droid model and git-ai hooks so unrelated Factory preferences
  # survive.
  home.activation.factorySettings = config.lib.dag.entryAfter [ "writeBoundary" ] ''
    $DRY_RUN_CMD ${pkgs.bash}/bin/bash "${factorySettingsActivation}" \
      "${settingsJson}" \
      "${pkgs.jq}/bin/jq"
  '';
}
