{
  config,
  pkgs,
  inputs,
  ...
}:
let
  cliproxy = import ../shared/cliproxy-base-url.nix;
  opencodeJsonc = cliproxy.rewriteFile {
    inherit pkgs;
    inherit (inputs) host;
    name = "opencode.jsonc";
    src = ./opencode.jsonc;
  };
  opencodeFallbackJsonc = cliproxy.rewriteFile {
    inherit pkgs;
    inherit (inputs) host;
    name = "opencode-fallback.jsonc";
    src = ./opencode-fallback.jsonc;
  };
in
{
  # Keeps v2 off the 1.x opencode.db so 1.x history is never read or rewritten.
  home.sessionVariables.OPENCODE_DB = "opencode-v2.db";

  # The v2 service takes its env from service.json plus whichever process
  # spawns it first, so a non-login caller would start it without provider API
  # keys. Merge OPENCODE_DB and provider keys from dotenv into service.json
  # (preserving its client password) and restart the service only on changes.
  home.activation.opencodeServiceEnv = config.lib.dag.entryAfter [ "writeBoundary" ] ''
    export PATH=${pkgs.jq}/bin:${pkgs.coreutils}/bin:$PATH
    export HM_PRINT_ENV_FILE=${../../home-manager/modules/dotenv/print-env-file.sh}
    $DRY_RUN_CMD ${pkgs.bash}/bin/bash ${./service-env.sh}
  '';

  # Install opencode.jsonc as a writable file seeded from the declarative Nix
  # store base so cliproxyapi-sync-surplus-models can automatically register
  # newly discovered Surplus bulk models without breaking Home Manager activation.
  home.activation.opencodeConfigJsonc = config.lib.dag.entryAfter [ "writeBoundary" ] ''
    mkdir -p "$HOME/.config/opencode"
    rm -f "$HOME/.config/opencode/opencode.jsonc"
    install -m 0644 "${opencodeJsonc}" "$HOME/.config/opencode/opencode.jsonc"
  '';

  home.file.".config/opencode/opencode-fallback.jsonc" = {
    source = opencodeFallbackJsonc;
  };

  # OpenCode reports lowercase bash; Claude's Bash matcher is case-sensitive.
  home.file.".config/opencode/hooks.json" = {
    source = ./hooks.json;
  };

  home.file.".config/opencode/tui.json" = {
    source = ./tui.json;
  };

  home.file.".config/opencode/themes/transparent.json" = {
    source = ./themes/transparent.json;
  };

  home.file.".config/opencode/plugins/moshi-hooks.ts" = {
    source = ../../generated/hooks/moshi/opencode/moshi-hooks.ts;
  };

  home.file.".config/opencode/plugins/claude-hooks.ts" = {
    source = ./plugins/claude-hooks.ts;
  };
}
