#!/usr/bin/env bash
# Inlined into the Home Manager activation script, which provides oldGenPath and
# genProfilePath and uses oldGenPath afterwards.

# Home Manager records current-home only as its last step. Without that record,
# sd-switch gets no old units and stops every managed unit despite
# X-SwitchMethod=keep-old. A switch run by dotfiles-updater.service then stops
# itself before the record is written, on every run. The profile still names the
# previous generation until writeBoundary.
: "${genProfilePath:?set by the Home Manager activation script}"
if [[ ! -v oldGenPath && -e "$genProfilePath/home-files" ]]; then
  declare -g oldGenPath
  oldGenPath="$(readlink -e "$genProfilePath")"
fi
