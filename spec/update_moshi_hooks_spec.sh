#!/usr/bin/env bash
# shellcheck disable=SC2016,SC2329,SC2034

Describe 'update-moshi-hooks.sh'
SCRIPT="$PWD/scripts/update-moshi-hooks.sh"

Describe 'script structure'
It 'exists and is executable'
The path "$SCRIPT" should be exist
The path "$SCRIPT" should be executable
End

It 'normalizes dcg hooks through the guarded wrapper without installing'
TEMP_DIR="$(mktemp -d)"
HOOKS_JSON="$TEMP_DIR/hooks.json"
cat >"$HOOKS_JSON" <<'JSON'
{
  "hooks": [
    { "command": "dcg" },
    { "command": "/nix/store/example-dcg/bin/dcg" },
    { "command": "command -v dcg >/dev/null 2>&1 && dcg" },
    { "command": "command -v dcg \u003e/dev/null 2\u003e\u00261 \u0026\u0026 dcg" },
    { "command": "unrelated-hook" }
  ]
}
JSON
When run bash -c 'bash "$1" --normalize-only "$2" && jq -r ".hooks[].command" "$2"' _ "$SCRIPT" "$HOOKS_JSON"
The status should be success
The output should eq '! command -v dcg >/dev/null 2>&1 || $HOME/dotfiles/config/shared/hooks/dcg-guard.sh
! command -v dcg >/dev/null 2>&1 || $HOME/dotfiles/config/shared/hooks/dcg-guard.sh
! command -v dcg >/dev/null 2>&1 || $HOME/dotfiles/config/shared/hooks/dcg-guard.sh
! command -v dcg >/dev/null 2>&1 || $HOME/dotfiles/config/shared/hooks/dcg-guard.sh
unrelated-hook'
rm -rf "$TEMP_DIR"
End
End

Describe 'isolated install'
setup() {
  TEMP_DIR="$(mktemp -d)"
  LIVE_HOME="$TEMP_DIR/home"
  OUT_DIR="$TEMP_DIR/generated"
  mkdir -p "$TEMP_DIR/bin" "$TEMP_DIR/store/bin" "$TEMP_DIR/tmp" "$LIVE_HOME"
  # Mimics moshi-hook: writes adapters under $HOME and embeds its resolved
  # path, reached through a PATH symlink as in a Home Manager profile.
  cat >"$TEMP_DIR/store/bin/moshi-hook" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
self="$(readlink -f "$0")"
for ts in .omp/agent/extensions .pi/agent/extensions .config/opencode/plugins; do
  mkdir -p "$HOME/$ts"
  printf 'const helperBinary = "%s"\n' "$self" >"$HOME/$ts/moshi-hooks.ts"
done
for json in .claude/settings.json .codex/hooks.json .cursor/hooks.json .gemini/settings.json .grok/hooks/moshi-hooks.json; do
  mkdir -p "$(dirname "$HOME/$json")"
  printf '{"hooks":{"Stop":[{"hooks":[{"command":"%s agent-hook"}]}]}}\n' "'$self'" >"$HOME/$json"
done
EOF
  printf '#!/usr/bin/env bash\n' >"$TEMP_DIR/bin/nix"
  chmod +x "$TEMP_DIR/store/bin/moshi-hook" "$TEMP_DIR/bin/nix"
  ln -s "$TEMP_DIR/store/bin/moshi-hook" "$TEMP_DIR/bin/moshi-hook"
}

cleanup() {
  rm -rf "$TEMP_DIR"
}

Before 'setup'
After 'cleanup'

It 'regenerates portable adapters without writing to the live HOME'
When run env HOME="$LIVE_HOME" PATH="$TEMP_DIR/bin:$PATH" TMPDIR="$TEMP_DIR/tmp" GENERATED_ROOT="$OUT_DIR" bash "$SCRIPT"
The status should be success
The output should include 'Review changes and commit if needed'
The contents of file "$OUT_DIR/omp/moshi-hooks.ts" should eq 'const helperBinary = "moshi-hook"'
The contents of file "$OUT_DIR/claude/settings.json" should include '"command": "! command -v moshi-hook >/dev/null 2>&1 || moshi-hook agent-hook"'
The path "$LIVE_HOME/.claude" should not be exist
The path "$LIVE_HOME/.omp" should not be exist
The path "$TEMP_DIR/tmp" should be empty directory
End

It 'leaves tracked adapters untouched in an automated make update'
When run env AUTOMATED_UPDATE=true PATH="$TEMP_DIR/bin:$PATH" make -s moshi-update
The status should be success
The output should include 'Skipping moshi-hook regeneration in automated update'
The path "$TEMP_DIR/home/.omp" should not be exist
End
End

End
