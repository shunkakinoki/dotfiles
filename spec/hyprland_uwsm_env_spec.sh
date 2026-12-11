#!/usr/bin/env bash
# shellcheck disable=SC2329

Describe 'Hyprland UWSM environment isolation'
MODULE="$PWD/config/hyprland/default.nix"
GTK_MODULE="$PWD/config/gtk/default.nix"
LUA_CONFIG="$PWD/config/hyprland/hyprland.lua"

It 'removes the shell-wide library override before starting Hyprland'
When run bash -c "grep -F 'xdg.configFile.\"uwsm/env\".text' '$MODULE' && grep -F 'unset LD_LIBRARY_PATH' '$MODULE'"
The output should include 'xdg.configFile."uwsm/env".text'
The output should include 'unset LD_LIBRARY_PATH'
End

It 'exports cursor theme and size in uwsm/env before Hyprland initializes'
When run bash -c "grep -F 'export XCURSOR_THEME=Adwaita' '$MODULE' && grep -F 'export HYPRCURSOR_THEME=Adwaita' '$MODULE' && grep -F 'export XCURSOR_SIZE=24' '$MODULE' && grep -F 'export HYPRCURSOR_SIZE=24' '$MODULE'"
The output should include 'export XCURSOR_THEME=Adwaita'
The output should include 'export HYPRCURSOR_THEME=Adwaita'
End

It 'enables declarative pointerCursor theme generation on Linux desktops'
When run bash -c "grep -F 'home.pointerCursor' '$GTK_MODULE' && grep -F 'hyprcursor.enable = true;' '$GTK_MODULE'"
The output should include 'home.pointerCursor'
The output should include 'hyprcursor.enable = true;'
End

It 'applies hyprctl setcursor on Hyprland start and config reload'
When run bash -c "grep -F 'hl.on(\"config.reloaded\"' '$LUA_CONFIG' && grep -F 'hyprctl setcursor' '$LUA_CONFIG'"
The output should include 'config.reloaded'
The output should include 'hyprctl setcursor'
End

End
