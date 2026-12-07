#!/usr/bin/env bash

# Shared Codex/Copilot/Cursor/Factory Droid/Grok/Devin Security Hook
# Blocks dangerous Bash commands by checking against deny patterns.
# Returns exit code 2 to block, exit code 0 to allow.
#
# Claude has its own settings.json-driven security.sh; this shared hook covers
# Devin and the agents that don't read settings.json at runtime.
#
# Cursor on macOS launches GUI apps with a minimal PATH, so this script
# self-bootstraps PATH to find jq.

export PATH="$HOME/.cargo/bin:/etc/profiles/per-user/shunkakinoki/bin:/run/current-system/sw/bin:/nix/var/nix/profiles/default/bin:/opt/homebrew/bin:/usr/local/bin:/usr/sbin:/usr/bin:/bin:${PATH:-}"

set -euo pipefail

command -v jq >/dev/null 2>&1 || exit 0

input=$(cat)

# Only process shell commands when the hook input includes a tool name.
# Cursor sends only .command without a tool_name → empty passes through.
tool_name=$(echo "$input" | jq -r '.tool.name // .tool_name // .toolName // empty' 2>/dev/null)
case "$tool_name" in
"" | Bash | bash | Execute | execute | exec | shell | run_shell_command) ;;
*) exit 0 ;;
esac

# Extract command across Claude/Codex/Copilot/Cursor input shapes.
command=$(echo "$input" | jq -r '
  .command
  // .tool.input.command
  // .tool_input.command
  // (.toolArgs | if type == "object" then .command else empty end)
  // (.toolArgs | if type == "string" then (fromjson? | .command) else empty end)
  // .toolInput.command
  // empty
' 2>/dev/null)
[[ -z $command ]] && exit 0

if [[ $command == *herdr* ]]; then
  if ! command -v python3 >/dev/null 2>&1; then
    echo "BLOCKED by Herdr worker admission: python3 is unavailable" >&2
    exit 2
  fi
  SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
  python3 "$SCRIPT_DIR/herdr-worker-admission.py" "$command"
fi

# Hardcoded deny patterns (mirrors claude settings.json deny list)
deny_patterns=(
  "chmod -R 777"
  "dd if="
  "docker system prune -a"
  "docker system prune -f"
  "doppler secrets"
  "git push --force origin main"
  "git push --force origin master"
  "git push --force-with-lease origin main"
  "git push --force-with-lease origin master"
  "git push -f origin main"
  "git push -f origin master"
  "mkfs"
  "rm -rf /*"
  "rm -rf ~/*"
  "sudo"
)

# Workflow guardrail only: this evaluates the mutable checkout as root and still
# requires the tool runner to approve the requested activation and its changes.
# Require the literal absolute flake path below; shell variables and tilde forms
# are intentionally excluded, along with other arguments or environment values.
galactica_switch="sudo -n env HOMEBREW_NO_AUTO_UPDATE=1 HOST=galactica HOSTNAME=galactica NIXPKGS_ALLOW_UNFREE=1 /run/current-system/sw/bin/darwin-rebuild switch --flake $HOME/dotfiles#galactica --impure --no-update-lock-file"

# Host secret-store paths that agents must never read or dump via shell commands.
# Kept separate from deny_patterns so sync-codex-security.sh never overwrites it.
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

# Split command at logical operators
IFS=$'\n' read -r -d '' -a segments < <(echo "$command" | sed -E 's/[;&|]+/\n/g' && printf '\0') || true

for segment in "${segments[@]}"; do
  # Pure-bash trim avoids xargs interpreting quotes/backslashes in the deny list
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

  for secret_path in "${secret_path_patterns[@]}"; do
    if [[ $segment == *"$secret_path"* ]]; then
      echo "BLOCKED by security.sh: Command '$segment' references protected secret path '$secret_path'" >&2
      exit 2
    fi
  done

  for pattern in "${deny_patterns[@]}"; do
    if [[ $segment == $pattern* ]]; then
      if [[ $pattern == sudo && $segment == "$galactica_switch" ]] &&
        [[ $(uname -s) == Darwin && $(scutil --get LocalHostName 2>/dev/null) == galactica ]]; then
        continue
      fi
      echo "BLOCKED by security.sh: Command '$segment' matches deny pattern '$pattern'" >&2
      exit 2
    fi
  done
done

exit 0
