{
  pkgs,
  inputs,
  ...
}:
let
  cliproxy = import ../shared/cliproxy-base-url.nix;
  configYaml = cliproxy.rewriteFile {
    inherit pkgs;
    inherit (inputs) host;
    name = "aichat-config.yaml";
    src = ./config.yaml;
  };
in
{
  home.file.".config/aichat/config.yaml" = {
    source = configYaml;
  };
}
