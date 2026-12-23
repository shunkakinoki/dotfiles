#!/usr/bin/env bash
# shellcheck disable=SC2034,SC2154 # Home Manager's activate script owns both variables.

# Home Manager registers current-home only when an activation finishes. Without
# it sd-switch gets no old units, ignores X-SwitchMethod=keep-old, and stops the
# updater that is running the activation, so no later run can finish either.
if [[ ! -v oldGenPath && -e "$genProfilePath/home-files" ]]; then
  oldGenPath="$(readlink -e "$genProfilePath")"
fi
