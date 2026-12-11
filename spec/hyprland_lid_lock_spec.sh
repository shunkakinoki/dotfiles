#!/usr/bin/env bash
# shellcheck disable=SC2016,SC2329

Describe 'config/hyprland/hyprland.lua hyprlock bindings'
CONFIG="$PWD/config/hyprland/hyprland.lua"

It 'defines the transient hyprlock command'
When run bash -c "grep -F 'local lock = \"lock-screen\"' '$CONFIG'"
The output should include 'lock-screen'
End

It 'locks through hyprlock when Hyprland reports the lid switch closing'
When run bash -c "grep -F 'hl.bind(\"switch:on:Lid Switch\", hl.dsp.exec_cmd(lock), { locked = true })' '$CONFIG'"
The output should include 'switch:on:Lid Switch'
The output should include 'hl.dsp.exec_cmd(lock)'
End

It 'routes the power key through hyprlock'
When run bash -c "grep -F 'hl.bind(\"XF86PowerOff\", hl.dsp.exec_cmd(lock), { locked = true })' '$CONFIG'"
The output should include 'XF86PowerOff'
End

End
