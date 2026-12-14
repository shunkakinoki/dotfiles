#!/usr/bin/env bash
# Copy Codex config files and synchronize managed Desktop settings.
# Usage: activate.sh <config_toml> <hooks_json> <desktop_settings_json> <jq_bin> <sync_script> <profiles_dir>
set -euo pipefail
CONFIG_TOML="$1"
HOOKS_JSON="$2"
DESKTOP_SETTINGS_JSON="$3"
JQ_BIN="$4"
SYNC_SCRIPT="$5"
PROFILES_DIR="$6"

# Codex records directory trust ([projects.*]) and hook trust ([hooks.state.*])
# in the same files this script replaces. Carry those tables into the new copy
# so activation does not revoke trust and stall every session at a prompt.
TRUST_TABLE_PATTERN='^[[:space:]]*\[(projects\.|hooks\.state[].])'

# Prints the multiline string delimiter still open after a TOML line, given
# the one open before it. Single-line strings, escapes, and comments are
# scanned so their quote characters never open or close a multiline string.
toml_open_string() {
  local line="$1" state="$2" i=0 c
  while ((i < ${#line})); do
    c=${line:i:1}
    # shfmt normalizes the backslash literal to '\', which SC1003 misreads.
    # shellcheck disable=SC1003
    if [[ -z $state ]]; then
      [[ $c == '#' ]] && break
      if [[ $c == '"' || $c == "'" ]]; then
        if [[ ${line:i:3} == "$c$c$c" ]]; then state=$c$c$c; else state=$c; fi
        ((i += ${#state}))
        continue
      fi
    elif [[ $c == '\' && ${state:0:1} == '"' ]]; then
      ((i += 2))
      continue
    elif [[ $c == "${state:0:1}" && (${#state} == 1 || ${line:i:3} == "$state") ]]; then
      # A closing delimiter may carry up to two extra quote characters.
      while [[ ${line:i:1} == "$c" ]]; do ((i += 1)); done
      state=""
      continue
    fi
    ((i += 1))
  done
  # Only multiline strings continue onto the next line.
  if ((${#state} == 3)); then printf '%s' "$state"; fi
}

# Writes the config through a staged file so a concurrent reader (or a crash)
# never observes a half-appended file.
install_config() {
  local source="$1" destination="$2" keep=0 line delim="" key staged count=0
  local -a tables=()
  local -A seen=()
  if [[ -f $destination ]]; then
    while IFS= read -r line || [[ -n $line ]]; do
      # A bracketed line inside a multiline string is string content, not a
      # table header.
      if [[ -z $delim && $line =~ ^[[:space:]]*\[ ]]; then
        if [[ $line =~ $TRUST_TABLE_PATTERN ]]; then
          keep=1
          # Codex, a raced activation, or an interrupted write can leave the
          # same table twice; a duplicate key makes TOML load fail outright, so
          # only the first copy of each table survives.
          key=${line#"${line%%[![:space:]]*}"}
          key=${key%"${key##*[![:space:]]}"}
          if [[ -n ${seen[$key]:-} ]]; then
            keep=0
          else
            seen[$key]=1
            tables+=("$line"$'\n')
            ((count += 1))
          fi
        else
          keep=0
        fi
      elif ((keep)); then
        tables[count - 1]+="$line"$'\n'
      fi
      delim=$(toml_open_string "$line" "$delim")
    done <"$destination"
  fi
  staged=$(mktemp "$(dirname "$destination")/.$(basename "$destination").XXXXXX")
  cp -f "$source" "$staged"
  if ((count > 0)); then
    {
      printf '\n'
      printf '%s' "${tables[@]}"
    } >>"$staged"
  fi
  chmod 600 "$staged"
  mv -f "$staged" "$destination"
}

mkdir -p ~/.codex/hooks
for profile in "$PROFILES_DIR"/*.config.toml; do
  install_config "$profile" "$HOME/.codex/$(basename "$profile")"
done
install_config "$CONFIG_TOML" ~/.codex/config.toml
cp -f "$HOOKS_JSON" ~/.codex/hooks.json
chmod 644 ~/.codex/hooks.json

# T3 Code's codex-cliproxy instance runs with CODEX_HOME=~/.codex-t3/cliproxy, so
# it reads nothing from ~/.codex. Give it the same config, routed through the
# CLIProxy provider; a root-level key must precede the first table.
T3_CODEX_HOME="$HOME/.codex-t3/cliproxy"
mkdir -p "$T3_CODEX_HOME"
T3_CODEX_CONFIG=$(mktemp)
{
  printf 'model_provider = "cliproxyapi"\n'
  cat "$CONFIG_TOML"
} >"$T3_CODEX_CONFIG"
install_config "$T3_CODEX_CONFIG" "$T3_CODEX_HOME/config.toml"
rm -f "$T3_CODEX_CONFIG"
cp -f "$HOOKS_JSON" "$T3_CODEX_HOME/hooks.json"
chmod 644 "$T3_CODEX_HOME/hooks.json"

# Ruler writes global instructions to ~/AGENTS.md, while Codex reads
# $CODEX_HOME/AGENTS.md. Symlink both default and T3 CLIProxy Codex homes to it.
ln -sfn "$HOME/AGENTS.md" "$HOME/.codex/AGENTS.md"
ln -sfn "$HOME/AGENTS.md" "$T3_CODEX_HOME/AGENTS.md"

"$SYNC_SCRIPT" "$DESKTOP_SETTINGS_JSON" "$JQ_BIN"
