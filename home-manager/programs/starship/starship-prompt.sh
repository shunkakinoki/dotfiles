#!/usr/bin/env bash
# The starship path placeholder is substituted by pkgs.replaceVars.
# Prompt scans must never take index.lock, or they race `git checkout` in
# large repos. The env var reaches every git child starship spawns.
export GIT_OPTIONAL_LOCKS=0
exec "@starship@" "$@"
