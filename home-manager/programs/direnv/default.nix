{
  config,
  lib,
  pkgs,
  ...
}:
let
  # The hook only depends on the direnv build, so render it once instead of
  # spawning direnv in every shell.
  hook =
    shell:
    pkgs.runCommand "direnv-hook-${shell}" { } ''
      ${lib.getExe config.programs.direnv.package} hook ${shell} >$out
    '';
in
{
  programs.direnv = {
    enable = true;
    enableBashIntegration = false;
    enableFishIntegration = false;
    enableZshIntegration = false;
    nix-direnv.enable = true;
  };

  programs.bash.initExtra = lib.mkAfter ''
    source ${hook "bash"}
  '';

  programs.zsh.initContent = ''
    source ${hook "zsh"}
  '';

  # shellInit, not interactiveShellInit, so `fish -c` also gets the hook.
  programs.fish.shellInit = ''
    source ${hook "fish"}
  '';
}
