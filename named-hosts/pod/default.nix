# Pod - RunPod GPU cloud host configuration
{
  inputs,
  username ? "root",
  system ? "x86_64-linux",
}:
let
  inherit (inputs) home-manager;
  overlays = import ../../overlays { inherit inputs; };
  nixpkgsConfig = import ../../lib/nixpkgs-config.nix {
    nixpkgsLib = inputs.nixpkgs.lib;
  };
  pkgs = import inputs.nixpkgs {
    inherit system overlays;
    config = nixpkgsConfig;
  };
in
home-manager.lib.homeManagerConfiguration {
  inherit pkgs;
  extraSpecialArgs = {
    inherit username pkgs;
    isRunner = false;
    inputs = inputs // {
      host = (import ../../lib/host.nix) // {
        isPod = true;
        isGalactica = false;
        isMatic = false;
        isDesktop = false;
      };
    };
  };
  modules = [
    ../../home-manager/default.nix
    (
      { lib, ... }:
      {
        home = {
          inherit username;
          homeDirectory = lib.mkForce (if username == "root" then "/root" else "/home/${username}");
          activation.backupExistingFiles = lib.mkForce {
            before = [ "checkLinkTargets" ];
            after = [ ];
            data = ''
              ${pkgs.bash}/bin/bash "${../../hosts/linux/activate-backup-files.sh}" "$newGenPath/home-files"
            '';
          };
        };
        programs.home-manager.enable = true;
        modules.uvGlobals.gpuTools = true;

        # NVIDIA/CUDA paths for vLLM and PyTorch on RunPod
        home.sessionVariables = {
          CUDA_HOME = "/usr/local/cuda";
          CUDA_PATH = "/usr/local/cuda";
        };
        programs.bash.bashrcExtra = lib.mkAfter ''
          # Ensure host NVIDIA/CUDA paths are available
          export PATH="/usr/local/cuda/bin''${PATH:+:$PATH}"
          export LD_LIBRARY_PATH="/usr/local/cuda/lib64:/usr/lib/x86_64-linux-gnu''${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
        '';
        programs.fish.interactiveShellInit = lib.mkAfter ''
          # Ensure host NVIDIA/CUDA paths are available
          fish_add_path -g /usr/local/cuda/bin
          set -gx LD_LIBRARY_PATH /usr/local/cuda/lib64 /usr/lib/x86_64-linux-gnu $LD_LIBRARY_PATH
        '';
      }
    )
  ];
}
