{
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
  home.file.".pi/agent/models.json" = {
    source = modelsJson;
  };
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
  home.file.".pi/agent/extensions/security-guard.ts" = {
    source = ./security-guard.ts;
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
