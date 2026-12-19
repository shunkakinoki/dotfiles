{
  lib,
  pkgs,
  inputs,
  ...
}:
let
  cliproxy = import ../shared/cliproxy-base-url.nix;
  modelsJson = cliproxy.rewriteFile {
    inherit pkgs;
    inherit (inputs) host;
    name = "pi-models.json";
    src = ./models.json;
  };
in
{
  # Install models.json as a writable file seeded from the declarative Nix store
  # base so cliproxyapi-sync-surplus-models can automatically register newly
  # discovered Surplus bulk models without breaking Home Manager activation.
  home.activation.piModelsJson = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    mkdir -p "$HOME/.pi/agent"
    rm -f "$HOME/.pi/agent/models.json"
    install -m 0644 "${modelsJson}" "$HOME/.pi/agent/models.json"
  '';
  home.file.".pi/agent/settings.json" = {
    source = ./settings.json;
  };
  home.file.".pi/agent/keybindings.json" = {
    source = ./keybindings.json;
  };
  home.file.".pi/agent/extensions/moshi-hooks.ts" = {
    source = ../../generated/hooks/moshi/pi/moshi-hooks.ts;
  };
  home.file.".pi/agent/extensions/traces-hooks.ts" = {
    source = ./traces-hooks.ts;
  };
  home.file.".pi/agent/extensions/secret-scrub.ts" = {
    source = ./secret-scrub.ts;
  };
  home.file.".pi/agent/fallback.json" = {
    source = ./fallback.json;
  };
  home.file.".pi/agent/extensions/fallback.ts" = {
    source = ./fallback.ts;
  };
  home.file.".pi/agent/extensions/prompt-cache.ts" = {
    source = ./prompt-cache.ts;
  };
}
