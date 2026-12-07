# From: https://github.com/nix-community/home-manager/blob/master/modules/programs/zoxide.nix
{
  config,
  lib,
  pkgs,
  ...
}:
let
  # The init script only depends on the zoxide build and options, so render it
  # once instead of spawning zoxide in every shell.
  init =
    shell:
    pkgs.runCommand "zoxide-init-${shell}" { } ''
      ${lib.getExe config.programs.zoxide.package} init ${shell} ${lib.concatStringsSep " " config.programs.zoxide.options} >$out
    '';
in
{
  programs.zoxide = {
    enable = true;
    enableBashIntegration = false;
    enableFishIntegration = false;
    enableZshIntegration = false;
  };

  programs.bash.initExtra = lib.mkOrder 2000 ''
    source ${init "bash"}
  '';

  # After compinit, like Home Manager's integration.
  programs.zsh.initContent = lib.mkOrder 851 ''
    source ${init "zsh"}
  '';

  programs.fish.interactiveShellInit = ''
    source ${init "fish"}
  '';
}
