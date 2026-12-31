#!/usr/bin/env bash
# Toggle Ghostty scratchpad terminal

CLASS="ghostty-scratchpad"

if ! hyprctl clients -j | grep -q "\"class\": \"$CLASS\""; then
  ghostty --class="$CLASS" &
  sleep 0.3
fi
hyprctl dispatch 'hl.dsp.workspace.toggle_special("scratchpad")'
