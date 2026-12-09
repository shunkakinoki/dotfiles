#!/usr/bin/env bash
# Usage: hosts.sh REX JQ LABEL ENDPOINT [LABEL ENDPOINT ...]
# Adds every listed host except this machine; machines outside the list are left alone.
rex="$1"
jq="$2"
shift 2

self=$(printf '%s' "${REX_SELF:-$(uname -n | cut -d. -f1)}" | tr '[:upper:]' '[:lower:]')

member=false
for arg in "$@"; do
  if [ "$(printf '%s' "$arg" | tr '[:upper:]' '[:lower:]')" = "$self" ]; then
    member=true
    break
  fi
done
if [ "$member" != true ]; then
  exit 0
fi

if [ ! -x "$rex" ]; then
  echo "rex not found at $rex; skipping Rex host setup"
  exit 0
fi

if ! existing=$("$rex" hosts list --json 2>&1); then
  echo "warning: rex hosts list failed; skipping Rex host setup: $existing" >&2
  exit 0
fi

while [ "$#" -ge 2 ]; do
  label="$1"
  endpoint="$2"
  shift 2
  if [ "$(printf '%s' "$label" | tr '[:upper:]' '[:lower:]')" = "$self" ]; then
    continue
  fi
  # shellcheck disable=SC2016
  if printf '%s' "$existing" | "$jq" -e --arg l "$label" \
    'any(.hosts[]; (.host.label | ascii_downcase) == ($l | ascii_downcase))' >/dev/null; then
    continue
  fi
  if ! "$rex" hosts add "$label" "$endpoint" >/dev/null; then
    echo "warning: rex hosts add $label $endpoint failed" >&2
  fi
done
