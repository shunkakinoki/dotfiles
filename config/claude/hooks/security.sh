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
  ".config/opencode/service.json"
  ".config/opencode/hooks.json"
  ".config/opencode/plugins/"
  ".pi/agent/extensions/"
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
  "hm-dotenv.cache"
  "/proc/self/environ"
  "/etc/rancher/k3s/k3s.yaml"
  "/var/lib/rancher/k3s/server/cred/"
  "/var/lib/rancher/k3s/server/db/state.db"
)

# Classify a command segment for `git clean`:
#   0 -> destructive / unsafe / unparseable git clean (BLOCK)
#   1 -> not a git clean invocation (defer to other rules)
#   2 -> positively recognized safe dry-run git clean (ALLOW)
classify_git_clean() {
  local seg="$1"
  local -a words=()
  local old_noglob=0
  [[ $- == *f* ]] && old_noglob=1
  set -f
  # shellcheck disable=SC2206
  words=($seg)
  [[ $old_noglob -eq 0 ]] && set +f
  local i=0 n=${#words[@]} w uw
  while ((i < n)); do
    w="${words[$i]}"
    uw="${w//[\'\"\\]/}"
    case "$uw" in
    env | command | nohup | time) i=$((i + 1)) ;;
    -u | --unset | -C | --chdir | -S | --split-string) i=$((i + 2)) ;;
    -- | -* | [A-Za-z_]*=*) i=$((i + 1)) ;;
    *) break ;;
    esac
  done
  ((i < n)) || return 1
  local git_word="${words[$i]}"
  uw="${git_word//[\'\"\\]/}"
  [[ $uw == "git" ]] || return 1
  i=$((i + 1))
  while ((i < n)); do
    w="${words[$i]}"
    uw="${w//[\'\"\\]/}"
    case "$uw" in
    -C | -c | --git-dir | --work-tree | --namespace | --super-prefix | --config-env | --exec-path) i=$((i + 2)) ;;
    --)
      i=$((i + 1))
      break
      ;;
    -*) i=$((i + 1)) ;;
    *) break ;;
    esac
  done
  ((i < n)) || return 1
  local sub_word="${words[$i]}"
  uw="${sub_word//[\'\"\\]/}"
  [[ $uw == "clean" ]] || return 1

  # Fail closed on quoted command/subcommand tokens or shell expansion/redirection syntax.
  if [[ $git_word != "git" || $sub_word != "clean" ]]; then
    return 0
  fi
  if [[ $seg == *'$'* || $seg == *'`'* || $seg == *'<'* || $seg == *'>'* || $seg == *'('* || $seg == *')'* ]]; then
    return 0
  fi

  i=$((i + 1))
  local dry_run=0 has_force=0 j len ch
  while ((i < n)); do
    w="${words[$i]}"
    [[ $w == "--" ]] && break
    if [[ $w == --* ]]; then
      case "$w" in
      --dry-run) dry_run=1 ;;
      --no-dry-run) dry_run=0 ;;
      --force) has_force=1 ;;
      --quiet | --no-quiet) ;;
      --exclude)
        i=$((i + 1))
        ((i < n)) || return 0
        ;;
      --exclude=*) ;;
      *) return 0 ;;
      esac
    elif [[ $w == -* && $w != "-" ]]; then
      len=${#w}
      j=1
      while ((j < len)); do
        ch="${w:j:1}"
        case "$ch" in
        n) dry_run=1 ;;
        f) has_force=1 ;;
        d | q | x | X) ;;
        e)
          if ((j + 1 < len)); then
            break
          fi
          i=$((i + 1))
          ((i < n)) || return 0
          break
          ;;
        *) return 0 ;;
        esac
        j=$((j + 1))
      done
    elif [[ $w == *[\'\"\\]* ]]; then
      uw="${w//[\'\"\\]/}"
      [[ $uw == -* ]] && return 0
    fi
    i=$((i + 1))
  done

  if [[ $dry_run -eq 1 && $has_force -eq 0 ]]; then
    return 2
  fi
  return 0
}

IFS=$'\n' read -r -d '' -a segments < <(echo "$command" | sed -E 's/[;&|]+/\n/g' && printf '\0') || true

for segment in "${segments[@]}"; do
  # Pure-bash trim avoids xargs failing on unmatched quotes and skipping segments
  segment="${segment#"${segment%%[![:space:]]*}"}"
  segment="${segment%"${segment##*[![:space:]]}"}"
  [[ -z $segment ]] && continue

  git_clean_rc=0
  classify_git_clean "$segment" || git_clean_rc=$?
  if [[ $git_clean_rc -eq 0 ]]; then
    echo "BLOCKED by security.sh: Command '$segment' runs destructive git clean" >&2
    exit 2
  fi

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

  env_file_re="(^|[[:space:]/~'\"])\\.env(\\.[^[:space:]'\"/]+)?([[:space:]'\"/]|$)"
  env_template_re="(^|[[:space:]/~'\"])\\.env\\.(example|sample|template)([[:space:]'\"]|$)"
  if [[ $segment =~ $env_file_re ]] && ! [[ $segment =~ $env_template_re ]]; then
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
    # Only exempt positively recognized safe dry-run `git clean` invocations.
    [[ $pattern == "Bash(git clean:*)" && $git_clean_rc -eq 2 ]] && continue
    if matches_pattern "$segment" "$pattern"; then
      echo "BLOCKED by security.sh: Command '$segment' matches deny pattern '$pattern'" >&2
      exit 2
    fi
  done
done

# Command passed all checks
exit 0
