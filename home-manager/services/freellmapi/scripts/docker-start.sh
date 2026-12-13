#!/usr/bin/env bash
# Smart wrapper that handles both NixOS and non-NixOS Linux.
# Checks whether FreeLLMAPI is configured before touching Docker so hosts
# without FREELLMAPI_ENCRYPTION_KEY exit cleanly even when docker is absent.
# @bash@, @start_script@, @docker@ are substituted by pkgs.replaceVars.
SCRIPT="@bash@/bin/bash @start_script@"

if ! @bash@/bin/bash "@start_script@" --check-enabled; then
  exit $?
fi
if [ "$(@bash@/bin/bash "@start_script@" --is-enabled)" != "yes" ]; then
  exit 0
fi

if @docker@/bin/docker info >/dev/null 2>&1; then
  exec $SCRIPT
fi

if [ -x /run/wrappers/bin/sg ]; then
  exec /run/wrappers/bin/sg docker -c "$SCRIPT"
elif [ -x /usr/bin/sg ]; then
  exec /usr/bin/sg docker -c "$SCRIPT"
else
  echo "ERROR: Cannot access Docker. User not in docker group and no sg binary found." >&2
  exit 1
fi
