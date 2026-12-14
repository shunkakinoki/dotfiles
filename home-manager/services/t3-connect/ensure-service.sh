#!/usr/bin/env bash
# Reconcile ownership without restarting a healthy server or taking over work.
set -euo pipefail

systemctl="${T3_SYSTEMCTL:-systemctl}"
# A hand-written repair drop-in pinned its ExecStartPost to Nix store paths.
# Once garbage collected, systemd kills every start with 203/EXEC. The
# native-runtime drop-in already runs the same ownership check.
rm -f "${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user/t3code.service.d/ownership-readiness.conf"
"$systemctl" --user daemon-reload
if ! "$systemctl" --user cat t3code.service >/dev/null 2>&1; then
  "${T3_SERVICE_CLI:?}" service install
fi
if "$systemctl" --user is-failed --quiet t3code.service; then
  "$systemctl" --user reset-failed t3code.service
fi
"$systemctl" --user enable --now t3code.service
set +e
T3_SERVICE_READY_TIMEOUT_MS="${T3_SERVICE_READY_TIMEOUT_MS:-300000}" \
  node "${T3_CHECK_SERVICE:?}"
status=$?
set -e
# check-service reserves status 42 for an unmanaged owner. Preserve that
# process and let the rest of the Home Manager activation continue.
if [ "$status" -eq 42 ]; then
  echo "WARNING: T3 service ownership is unmanaged; continuing activation without taking it over." >&2
elif [ "$status" -ne 0 ]; then
  exit "$status"
fi
