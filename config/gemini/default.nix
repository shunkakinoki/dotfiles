{
  config,
  pkgs,
  ...
}:
let
  mergeMoshiHooks = import ../shared/merge-moshi-hooks.nix { inherit pkgs; };
  baseSettings =
    if pkgs.stdenv.hostPlatform.isDarwin then
      ./settings.json
    else
      let
        raw = builtins.fromJSON (builtins.readFile ./settings.json);
        filtered = raw // {
          mcpServers = builtins.removeAttrs (raw.mcpServers or { }) [ "XcodeBuildMCP" ];
        };
      in
      pkgs.writeText "gemini-settings-base.json" (builtins.toJSON filtered);
  settings =
    mergeMoshiHooks "gemini-settings.json" baseSettings
      ../../generated/hooks/moshi/gemini/settings.json;
in
{
  # Use activation script to copy settings.json instead of symlinking
  # This allows ruler and other tools to modify the file
  home.activation.geminiSettings = config.lib.dag.entryAfter [ "writeBoundary" ] ''
    $DRY_RUN_CMD ${pkgs.bash}/bin/bash "${./activate.sh}" "${settings}"
  '';
}
