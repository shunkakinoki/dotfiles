{
  config,

  pkgs,
  lib,
  inputs,
  ...
}:
let
  inherit (inputs.host) isGalactica isMatic;
  # isMatic disabled: ROCm build takes too long; re-enable when pre-built cache is available
  # enabled = isGalactica || isMatic;
  enabled = isGalactica;

  # Per-host ollama package:
  #   AMD GPU (ROCm): ollama-rocm (matic)
  #   NVIDIA GPU (CUDA): ollama-cuda
  #   CPU fallback: ollama
  ollamaPackage =
    # if isMatic then
    #   pkgs.ollama-rocm
    # else if isNvidiaHost then pkgs.ollama-cuda
    # else
    pkgs.ollama;

  ollamaEnv =
    # if isMatic then
    #   [
    #     "OLLAMA_HOST=127.0.0.1"
    #     "HSA_OVERRIDE_GFX_VERSION=11.5.0"
    #   ]
    # else
    [
      "OLLAMA_HOST=127.0.0.1"
    ];
in
lib.mkIf enabled {
  home.packages = [ ollamaPackage ];

  launchd.agents.ollama = lib.mkIf pkgs.stdenv.hostPlatform.isDarwin {
    enable = true;
    config = {
      ProgramArguments = [
        "${ollamaPackage}/bin/ollama"
        "serve"
      ];
      KeepAlive = true;
      RunAtLoad = true;
      EnvironmentVariables.OLLAMA_HOST = "127.0.0.1";
      StandardOutPath = "${config.home.homeDirectory}/Library/Logs/ollama.log";
      StandardErrorPath = "${config.home.homeDirectory}/Library/Logs/ollama.error.log";
    };
  };

  systemd.user.services.ollama = lib.mkIf pkgs.stdenv.hostPlatform.isLinux {
    Unit = {
      Description = "Ollama AI model server";
      After = [ "network.target" ];
    };
    Service = {
      Type = "simple";
      ExecStart = "${ollamaPackage}/bin/ollama serve";
      Environment = ollamaEnv;
      Restart = "always";
      RestartSec = 3;
      NoNewPrivileges = true;
      UMask = "0077";
    };
    Install = {
      WantedBy = [ "default.target" ];
    };
  };
}
