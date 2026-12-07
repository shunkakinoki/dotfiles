#!/usr/bin/env bash

# Claude Code Security Hook
# Blocks dangerous Bash commands by checking against deny patterns
# Based on: https://wasabeef.jp/blog/claude-code-secure-bash
#
# This script runs as a PreToolUse hook and returns:
# - Exit code 0: Command is allowed
# - Exit code 2: Command is blocked

set -euo pipefail

command -v jq >/dev/null 2>&1 || exit 0

# Read JSON input from stdin
input=$(cat)

# Extract tool name - only process Bash commands (supports real Claude Code .tool_name and legacy .tool.name)
tool_name=$(echo "$input" | jq -r '.tool_name // .tool.name // empty' 2>/dev/null)
[[ $tool_name != "Bash" ]] && exit 0

# Extract the command to be executed
command=$(echo "$input" | jq -r '((.tool_input? | if type == "object" then .command? elif type == "string" then . else empty end) // (.tool?.input? | if type == "object" then .command? elif type == "string" then . else empty end) // empty)' 2>/dev/null || true)
[[ -z $command ]] && exit 0

# Path to settings file with deny patterns (respects CLAUDE_CONFIG_DIR)
settings="${CLAUDE_CONFIG_DIR:-$HOME/.claude}/settings.json"
[[ ! -f $settings ]] && settings="$HOME/.claude/settings.json"
[[ ! -f $settings ]] && exit 0

# Read deny patterns from settings
mapfile -t deny_patterns < <(jq -r '.permissions.deny[]?' "$settings" 2>/dev/null)

# Function to check if a command matches a pattern
# Supports glob-style wildcards
matches_pattern() {
  local cmd="$1"
  local pattern="$2"

  # Extract pattern from Bash(...) format
  if [[ $pattern =~ ^Bash\((.+)\)$ ]]; then
    local check_pattern="${BASH_REMATCH[1]}"
    # Convert legacy trailing :* into a prefix glob (e.g. sudo:* -> sudo*)
    if [[ $check_pattern == *':*' ]]; then
      check_pattern="${check_pattern%:*}*"
    fi

    # Use bash glob matching (extended globbing)
    shopt -s extglob
    # shellcheck disable=SC2053
    if [[ $cmd == $check_pattern ]]; then
      return 0
    fi
    shopt -u extglob
  fi
  return 1
}

# Host secret-store paths that agents must never read or dump via shell commands.
secret_path_patterns=(
  ".cli-proxy-api/"
  ".config/agenix/"
  ".t3/userdata/secrets/"
  ".doppler/"
  ".ssh/id_"
  ".gnupg/private-keys"
  ".hermes/.env"
  ".hermes/config.yaml"
  ".openclaw/openclaw.json"
  ".roborev/config.toml"
  ".paperclip/generated.env"
  ".local/state/docker-postgres/password"
  ".claude/settings.json"
  ".claude/hooks/"
  "dotfiles/config/shared/hooks/"
  "config/database.yml"
  ".codex/auth.json"
  ".codex-t3/"
  ".factory/settings.json"
  ".kube/config"
  ".docker/config.json"
  ".netrc"
  ".git-credentials"
  ".aws/"
  "dotfiles/.env"
  "hm-dotenv.cache"
  "/proc/self/environ"
  "/etc/rancher/k3s/k3s.yaml"
  "/var/lib/rancher/k3s/server/cred/"
  "/var/lib/rancher/k3s/server/db/state.db"
)

# Split command at logical operators to catch hidden dangerous commands
# This handles: cmd1 ; cmd2, cmd1 && cmd2, cmd1 || cmd2, cmd1 | cmd2
IFS=$'\n' read -r -d '' -a segments < <(echo "$command" | sed -E 's/[;&|]+/\n/g' && printf '\0') || true

for segment in "${segments[@]}"; do
  # Pure-bash trim avoids xargs failing on unmatched quotes and skipping segments
  segment="${segment#"${segment%%[![:space:]]*}"}"
  segment="${segment%"${segment##*[![:space:]]}"}"
  [[ -z $segment ]] && continue

  if [[ $segment =~ (^|[[:space:]])doppler[[:space:]]+secrets([[:space:]]|$) ]]; then
    echo "BLOCKED by security.sh: Command '$segment' accesses Doppler secrets" >&2
    exit 2
  fi

  if [[ $segment =~ /proc/[^[:space:]]+/environ ]]; then
    echo "BLOCKED by security.sh: Command '$segment' reads process environment via /proc" >&2
    exit 2
  fi

  secret_dir_re="(^|[[:space:]/~'\"])(\\.aws|\\.cli-proxy-api|\\.config/agenix|\\.t3/userdata/secrets|\\.doppler|\\.codex-t3|\\.ssh)([[:space:]/'\"]|$)"
  if [[ $segment =~ $secret_dir_re ]]; then
    echo "BLOCKED by security.sh: Command '$segment' references protected credential directory" >&2
    exit 2
  fi

  if [[ $segment =~ (^|[[:space:]/\'\"])\.env(\.local|\.production|\.prod|\.staging|\.dev)?([[:space:]\'\"/]|$) ]]; then
    echo "BLOCKED by security.sh: Command '$segment' references protected .env file" >&2
    exit 2
  fi

  if [[ $segment =~ (^|[[:space:]/\'\"])(secrets|credentials)/ ]] || [[ $segment =~ credentials\.json ]]; then
    echo "BLOCKED by security.sh: Command '$segment' references protected secrets/credentials path" >&2
    exit 2
  fi

  for secret_path in "${secret_path_patterns[@]}"; do
    if [[ $segment == *"$secret_path"* ]]; then
      echo "BLOCKED by security.sh: Command '$segment' references protected secret path '$secret_path'" >&2
      exit 2
    fi
  done

  for pattern in "${deny_patterns[@]}"; do
    if matches_pattern "$segment" "$pattern"; then
      echo "BLOCKED by security.sh: Command '$segment' matches deny pattern '$pattern'" >&2
      exit 2
    fi
  done
done

# Command passed all checks
exit 0
