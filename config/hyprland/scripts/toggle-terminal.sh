#!/usr/bin/env bash
# Toggle Ghostty scratchpad terminal

CLASS="ghostty-scratchpad"

if hyprctl clients -j | grep -q "\"class\": \"$CLASS\""; then
  hyprctl dispatch 'hl.dsp.workspace.toggle_special("scratchpad")'
else
  ghostty --class="$CLASS" &
  sleep 0.3
  hyprctl dispatch 'hl.dsp.workspace.toggle_special("scratchpad")'
fi
