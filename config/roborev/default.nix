{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:
let
  hydrateScript =
    let
      vars = {
        ciEnabled = if inputs.host.isKamino && inputs.host.nodeName == "kamino7" then "true" else "false";
        # Dedicated RoboRev CI runner: give it 32 workers across the host's
        # full CPU/RAM budget; other hosts run eight lightweight local workers.
        maxWorkers = if inputs.host.isKamino && inputs.host.nodeName == "kamino7" then "32" else "8";
        # The CI runner posts reviews as its own fleet GitHub App.
        githubApp = if inputs.host.isKamino && inputs.host.nodeName == "kamino7" then "11" else "";
        base64 = "${pkgs.coreutils}/bin/base64";
        sed = "${pkgs.gnused}/bin/sed";
        template = "${./config.template.toml}";
      };
      names = builtins.attrNames vars;
    in
    pkgs.writeText "hydrate-roborev.sh" (
      builtins.replaceStrings (map (n: "@${n}@") names) (map (n: builtins.toString vars.${n}) names) (
        builtins.readFile ./hydrate.sh
      )
    );
in
{
  home.activation.hydrateRoborevConfig = config.lib.dag.entryAfter [ "writeBoundary" ] ''
    export PATH="${lib.makeBinPath [ pkgs.git ]}:$PATH"
    ${pkgs.bash}/bin/bash "${hydrateScript}" || true
  '';
}
