{
  config,
  lib,
  pkgs,
  ...
}:
{
  # Karabiner-Elements refuses to open its settings unless karabiner.json is
  # writable, so install a copy instead of a symlink into the read-only store.
  # Runs before linkGeneration so a store symlink is replaced in one step and the
  # key mappings never drop out.
  home.activation.karabinerConfig = lib.mkIf pkgs.stdenv.hostPlatform.isDarwin (
    config.lib.dag.entryBetween [ "linkGeneration" ] [ "writeBoundary" ] ''
      $DRY_RUN_CMD ${pkgs.bash}/bin/bash "${./activate.sh}" \
        "${./karabiner.json}" \
        "${pkgs.jq}/bin/jq" \
        "${config.xdg.configHome}/karabiner/karabiner.json" \
        "${config.xdg.stateHome}/dotfiles/karabiner.json"
    ''
  );
}
