{
  config,
  pkgs,
  inputs,
  ...
}:
let
  cliproxy = import ../shared/cliproxy-base-url.nix;
  extraOpenaiModelsYaml = cliproxy.rewriteFile {
    inherit pkgs;
    inherit (inputs) host;
    name = "llm-extra-openai-models.yaml";
    src = ./extra-openai-models.yaml;
  };
  hydrateScript = pkgs.writeText "llm-hydrate.sh" (
    builtins.replaceStrings [ "@jq@" "@yq@" ] [ "${pkgs.jq}/bin/jq" "${pkgs.yq}/bin/yq" ] (
      builtins.readFile ./hydrate.sh
    )
  );
in
{
  home.file."Library/Application Support/io.datasette.llm/extra-openai-models.yaml" = {
    enable = pkgs.stdenv.hostPlatform.isDarwin;
    source = extraOpenaiModelsYaml;
  };

  home.file."Library/Application Support/io.datasette.llm/default_model.txt" = {
    enable = pkgs.stdenv.hostPlatform.isDarwin;
    source = ./default_model.txt;
  };

  home.file.".config/io.datasette.llm/extra-openai-models.yaml" = {
    enable = pkgs.stdenv.hostPlatform.isLinux;
    source = extraOpenaiModelsYaml;
  };

  home.file.".config/io.datasette.llm/default_model.txt" = {
    enable = pkgs.stdenv.hostPlatform.isLinux;
    source = ./default_model.txt;
  };

  # LLM extra models only support stored key aliases, so keep the existing
  # cliproxyapi alias synchronized from the shared CLIProxy credential.
  home.activation.hydrateLlmCliproxyKey = config.lib.dag.entryAfter [ "writeBoundary" ] ''
    ${pkgs.bash}/bin/bash "${hydrateScript}" || true
  '';
}
