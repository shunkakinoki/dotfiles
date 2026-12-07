#!/usr/bin/env bash
# Shared PreToolUse hook for Claude Code, Codex, Devin, and Factory Droid Write/Edit operations.
# Blocks writes containing secrets detected by gitleaks.
# See: https://zenn.dev/takna/articles/secret-leak-prevention-4-layer
set -euo pipefail
umask 077

# Hook is supplementary, not primary defense. Skip silently if deps missing.
command -v jq >/dev/null 2>&1 || exit 0
command -v gitleaks >/dev/null 2>&1 || exit 0

PAYLOAD=$(cat)

# Extract content across Claude, Codex, Devin, and Factory payload shapes (Write/Edit/MultiEdit/ApplyPatch).
CONTENT=$(printf '%s' "$PAYLOAD" | jq -r '
  .tool_input.content //
  .tool_input.new_string //
  .tool.input.content //
  .tool.input.new_string //
  .toolInput.content //
  .toolInput.new_string //
  (.tool_input.edits // [] | map(.new_string) | join("\n")) //
  (.tool.input.edits // [] | map(.new_string) | join("\n")) //
  empty
' 2>/dev/null)

if [[ -z $CONTENT || $CONTENT == "null" ]]; then
  PATCH=$(printf '%s' "$PAYLOAD" | jq -r '
    .tool_input.patch //
    .tool_input.input //
    .tool.input.patch //
    .toolInput.patch //
    empty
  ' 2>/dev/null)
  if [[ -n $PATCH && $PATCH != "null" ]]; then
    # Scan only added patch lines so secret-removal edits (-SECRET) are allowed.
    CONTENT=$(printf '%s\n' "$PATCH" | awk '/^\+[^+]/ { print substr($0, 2) } /^\+$/ { print "" }')
  fi
fi

[[ -z $CONTENT || $CONTENT == "null" ]] && exit 0

TMP_DIR=$(mktemp -d -t secret-guard.XXXXXX)
trap 'rm -rf "$TMP_DIR"' EXIT
printf '%s' "$CONTENT" >"$TMP_DIR/payload.txt"

# Never trust a repo-local $PWD/.gitleaks.toml (an untrusted repo could ship
# an allowlist matching ".*" to disable scanning). Prefer explicit GITLEAKS_CONFIG
# or the user-managed ~/.config/gitleaks/config.toml.
CONFIG_ARG=()
if [[ -n ${GITLEAKS_CONFIG:-} && -f $GITLEAKS_CONFIG ]]; then
  CONFIG_ARG=(--config "$GITLEAKS_CONFIG")
elif [[ -f "$HOME/.config/gitleaks/config.toml" ]]; then
  CONFIG_ARG=(--config "$HOME/.config/gitleaks/config.toml")
fi

if gitleaks dir "$TMP_DIR" "${CONFIG_ARG[@]}" --no-banner --redact >/dev/null 2>&1; then
  exit 0
fi

cat >&2 <<'EOF'
secret-guard: Blocked Write/Edit due to detected secrets.
- Move credentials to .gitignore'd paths (_credentials/, *.secret.md, etc.)
- Use explicit placeholders like <PLACEHOLDER> or DUMMY_PASSWORD
- See: https://zenn.dev/takna/articles/secret-leak-prevention-4-layer
EOF
exit 2
