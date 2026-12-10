{
  config,
  lib,
  pkgs,
  inputs,
  ...
}:
let
  inherit (inputs) host;
  homeDir = config.home.homeDirectory;
  cliproxy = import ../shared/cliproxy-base-url.nix;
  openclawTemplate = cliproxy.rewriteFile {
    inherit pkgs host;
    name = "openclaw.template.json";
    src = ./openclaw.template.json;
  };

  mode = if host.isBeskar then "gateway" else "client";

  # Use writeText instead of replaceVars to avoid builtins.toFile context warnings
  hydrateScript =
    let
      vars = {
        sed = "${pkgs.gnused}/bin/sed";
        awk = "${pkgs.gawk}/bin/awk";
        git = "${pkgs.git}/bin/git";
        template = "${openclawTemplate}";
        soul = "${../../SOUL.md}";
        tracesHookManifest = "${../../generated/hooks/traces/openclaw/HOOK.md}";
        tracesHookHandler = "${../../generated/hooks/traces/openclaw/handler.js}";
        inherit mode;
      }
      // (
        if host.isBeskar then
          {
            chromium = "${pkgs.chromium}";
            kubectl = "${pkgs.kubectl}/bin/kubectl";
          }
        else
          {
            chromium = "/unused";
            kubectl = "/usr/bin/true";
          }
      );
      names = builtins.attrNames vars;
    in
    pkgs.writeText "hydrate.sh" (
      builtins.replaceStrings (map (n: "@${n}@") names) (map (n: builtins.toString vars.${n}) names) (
        builtins.readFile ./hydrate.sh
      )
    );
in
{
  # Hydrate OpenClaw config from .env secrets
  # Gateway mode on Beskar, client mode everywhere else
  home.activation.hydrateOpenclawConfig = config.lib.dag.entryAfter [ "writeBoundary" ] ''
    ${pkgs.bash}/bin/bash "${hydrateScript}" || true
  '';
}
