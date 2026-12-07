#!/usr/bin/env bash

# Generic Pushover notification sender
# Usage: pushover-notify "title" "message" [priority]
# Priority: -1=low, 0=normal (default), 1=high, 2=emergency

set -euo pipefail

title="${1:-Notification}"
message="${2:-}"
priority="${3:-0}"

[[ -z $message ]] && exit 0

# Source credentials only when the vars are unset. Explicitly blank values
# should disable notifications instead of falling back to ~/.env.
if [[ -z ${PUSHOVER_API_TOKEN+x} ]] || [[ -z ${PUSHOVER_USER_KEY+x} ]]; then
  if [[ -f "$HOME/dotfiles/.env" ]]; then
    set -a
    # shellcheck source=/dev/null
    source "$HOME/dotfiles/.env" 2>/dev/null
    set +a
  fi
fi

# Exit if still not configured
if [[ -z ${PUSHOVER_API_TOKEN:-} ]] || [[ -z ${PUSHOVER_USER_KEY:-} ]]; then
  exit 0
fi

# Pass Pushover credentials via curl config file descriptor so tokens never appear in argv.
escaped_token="${PUSHOVER_API_TOKEN//\\/\\\\}"
escaped_token="${escaped_token//\"/\\\"}"
escaped_user="${PUSHOVER_USER_KEY//\\/\\\\}"
escaped_user="${escaped_user//\"/\\\"}"

curl -s \
  --max-time 5 \
  --connect-timeout 3 \
  --config <(printf 'form-string = "token=%s"\nform-string = "user=%s"\n' "$escaped_token" "$escaped_user") \
  --form-string "message=${message}" \
  --form-string "priority=${priority}" \
  --form-string "title=${title}" \
  https://api.pushover.net/1/messages.json >/dev/null 2>&1 || exit 0
