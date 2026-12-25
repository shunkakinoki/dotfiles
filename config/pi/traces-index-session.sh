#!/usr/bin/env bash
# The Pi adapter passes this to the hook guard as TRACES_BIN.
#
# `traces hook agent` shares by trace id. An id missing from the local index
# makes Traces rescan every agent's sessions on the host, with two git processes
# per session directory, and that scan stops at 4000 Pi directories, so it can
# miss the very session it runs for. Indexing the session's own file first lets
# the share by id find it at once.
#
# The `off` target indexes the file and publishes nothing. Keep it: the hook
# alone decides whether a session is shared, where to, and who can see it.
set -u

event="${3:-}"
session_file="${TRACES_SESSION_FILE:-}"

if [ "$event" != "session-start" ] && [ -f "$session_file" ]; then
  traces share off --source-path "$session_file" --agent pi --source agent_hook --json </dev/null >/dev/null 2>&1
fi

exec traces "$@"
