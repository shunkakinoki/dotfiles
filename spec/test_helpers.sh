#!/usr/bin/env bash

set -euo pipefail

# Portable alternative to `dirname "$(readlink -f "$(command -v cmd)")"`.
# macOS BSD readlink lacks -f; this uses Python as fallback.
resolve_cmd_dir() {
  local cmd_path
  cmd_path="$(command -v "$1")"
  if readlink -f "$cmd_path" >/dev/null 2>&1; then
    dirname "$(readlink -f "$cmd_path")"
  else
    dirname "$(python3 -c "import os; print(os.path.realpath('$cmd_path'))")"
  fi
}

# Portable file permission query (octal). macOS stat uses -f, GNU uses -c.
portable_stat_perms() {
  if stat -c '%a' "$1" 2>/dev/null; then
    return
  fi
  stat -f '%Lp' "$1"
}

mock_bin_setup() {
  MOCK_BIN="$(mktemp -d)"
  MOCK_LOG="$MOCK_BIN/mock.log"
  : >"$MOCK_LOG"

  MOCK_ORIGINAL_PATH="${PATH:-}"
  export MOCK_BIN MOCK_LOG MOCK_ORIGINAL_PATH
  export PATH="$MOCK_BIN:$MOCK_ORIGINAL_PATH"

  local cmd
  for cmd in "$@"; do
    cat >"$MOCK_BIN/$cmd" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
: "${MOCK_LOG:?MOCK_LOG must be set}"
printf '%s\n' "$0 $*" >>"$MOCK_LOG"
exit 0
EOF
    chmod +x "$MOCK_BIN/$cmd"
  done
}

mock_bin_cleanup() {
  if [[ -n ${MOCK_ORIGINAL_PATH:-} ]]; then
    export PATH="$MOCK_ORIGINAL_PATH"
  fi
  if [[ -n ${MOCK_BIN:-} ]]; then
    rm -rf "$MOCK_BIN"
  fi
  unset MOCK_BIN MOCK_LOG MOCK_ORIGINAL_PATH
}
