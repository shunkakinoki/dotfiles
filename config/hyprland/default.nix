{
  pkgs,
  ...
}:
{
  wayland.windowManager.hyprland = {
    enable = true;
    package = pkgs.hyprland;
    configType = "lua";
    systemd.enable = false;
    extraConfig = ''
      hl.on("hyprland.start", function()
        hl.exec_cmd("noctalia")
        hl.exec_cmd("${pkgs.hyprshell}/bin/hyprshell run &")
        hl.exec_cmd("${pkgs.hyprpolkitagent}/libexec/hyprpolkitagent")
        hl.exec_cmd("sleep 3 && ${pkgs.eww}/bin/eww open clock-widget")
      end)
    ''
    + "\n"
    + builtins.readFile ./hyprland.lua;
  };

  # Shells expose native addon dependencies through LD_LIBRARY_PATH. UWSM
  # sources the login profile before starting Hyprland, so keep that broad
  # loader override out of the graphical session and let Nix RUNPATHs select
  # the matching C++ runtime for the compositor closure.
  xdg.configFile."uwsm/env".text = ''
    unset LD_LIBRARY_PATH
    export XCURSOR_THEME=Adwaita
    export XCURSOR_SIZE=24
    export HYPRCURSOR_THEME=Adwaita
    export HYPRCURSOR_SIZE=24
  '';

  xdg.configFile."hypr/scripts/toggle-terminal.sh" = {
    source = ./scripts/toggle-terminal.sh;
    executable = true;
  };
  xdg.configFile."hypr/scripts/record-screen.sh" = {
    source = ./scripts/record-screen.sh;
    executable = true;
  };
}
