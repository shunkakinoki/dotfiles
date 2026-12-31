{
  config,
  lib,
  pkgs,
  ...
}:
let
  exe = lib.getExe config.programs.starship.package;
  promptExe = pkgs.writeShellScript "starship" (
    builtins.readFile (pkgs.replaceVars ./starship-prompt.sh { starship = exe; })
  );
  # Home Manager's integration spawns starship once or twice per shell just to
  # print an init script that only depends on the starship build.
  init =
    shell:
    pkgs.runCommand "starship-init-${shell}" { } ''
      ${exe} init ${shell} --print-full-init | sed 's|${exe}|${promptExe}|g' >$out
      grep -q '${promptExe}' $out
    '';
  # The bash init still forks starship for the clock and the continuation prompt.
  # Bash has its own clock, and the continuation prompt only depends on the config.
  bashInit = pkgs.runCommand "starship-init-bash-nofork" { } ''
    sed -e 's|$(${promptExe} time)|$(( 10#0''${EPOCHREALTIME//[!0-9]/} / 1000 ))|g' \
      -e '/^PS2=.*prompt --continuation/d' ${init "bash"} >$out
    ps2=$(HOME=$TMPDIR STARSHIP_SHELL=bash STARSHIP_CONFIG=${../../../config/starship/starship.toml} \
      ${exe} prompt --continuation)
    printf 'PS2=%q\n' "$ps2" >>$out
    ! grep -qF '$(${promptExe} time)' $out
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
      source ${bashInit}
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
