#!/usr/bin/env bash
# Reconcile ownership without restarting a healthy server or taking over work.
set -euo pipefail

systemctl="${T3_SYSTEMCTL:-systemctl}"
# A hand-written repair drop-in pinned its ExecStartPost to Nix store paths.
# Once garbage collected, systemd kills every start with 203/EXEC. The
# native-runtime drop-in already runs the same ownership check.
rm -f "${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user/t3code.service.d/ownership-readiness.conf"
# An image build runs without systemd, so there is no user bus to reach and no
# service to reconcile. A booted host never matches: a missing bus there is a
# real failure that the reload below must report.
systemd_run="${T3_SYSTEMD_RUN_DIR:-/run/systemd}"
if [ -z "${DBUS_SESSION_BUS_ADDRESS:-}" ] && [ -z "${XDG_RUNTIME_DIR:-}" ] &&
  { [ ! -d "$systemd_run/system" ] || [ ! -S "$systemd_run/private" ]; }; then
  echo "Skipping T3 service setup: systemd is not running and there is no user bus." >&2
  exit 0
fi
"$systemctl" --user daemon-reload
if ! "$systemctl" --user cat t3code.service >/dev/null 2>&1; then
  "${T3_SERVICE_CLI:?}" service install
fi
if "$systemctl" --user is-failed --quiet t3code.service; then
  "$systemctl" --user reset-failed t3code.service
fi
ready_timeout="${T3_SERVICE_READY_TIMEOUT_MS:-300000}"
start_status=0
"$systemctl" --user enable --now t3code.service || start_status=$?
# The unit's own ownership check fails the start, so a failed start still needs
# the check to tell an unmanaged owner apart. Nothing is left to wait for then.
[ "$start_status" -eq 0 ] || ready_timeout=0
status=0
T3_SERVICE_READY_TIMEOUT_MS="$ready_timeout" node "${T3_CHECK_SERVICE:?}" || status=$?
[ "$status" -ne 0 ] || status=$start_status
# check-service reserves status 42 for an unmanaged owner. Preserve that
# process and let the rest of the Home Manager activation continue.
if [ "$status" -eq 42 ]; then
  echo "WARNING: T3 service ownership is unmanaged; continuing activation without taking it over." >&2
elif [ "$status" -ne 0 ]; then
  exit "$status"
fi
