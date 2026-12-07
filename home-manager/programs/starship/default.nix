{
  config,
  lib,
  pkgs,
  ...
}:
let
  # Home Manager's integration spawns starship once or twice per shell just to
  # print an init script that only depends on the starship build.
  exe = lib.getExe config.programs.starship.package;
  promptExe = pkgs.writeShellScript "starship" (
    builtins.readFile (pkgs.replaceVars ./starship-prompt.sh { starship = exe; })
  );
  init =
    shell:
    pkgs.runCommand "starship-init-${shell}" { } ''
      ${exe} init ${shell} --print-full-init | sed 's|${exe}|${promptExe}|g' >$out
      grep -q '${promptExe}' $out
    '';
in
{
  programs.starship = {
    enable = true;
    enableBashIntegration = false;
    enableFishIntegration = false;
    enableZshIntegration = false;
  };

  programs.bash.initExtra = lib.mkOrder 1900 ''
    if [[ "$TERM" != "dumb" && "$TERM" != "linux" ]]; then
      source ${init "bash"}
    fi
  '';

  programs.zsh.initContent = ''
    if [[ "$TERM" != "dumb" && "$TERM" != "linux" ]]; then
      source ${init "zsh"}
    fi
  '';

  programs.fish.interactiveShellInit = ''
    if test "$TERM" != dumb -a "$TERM" != linux
      source ${init "fish"}
    end
  '';
}
