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

if ! command -v jq >/dev/null 2>&1; then
  echo "BLOCKED by security.sh: jq is required to inspect shell commands" >&2
  exit 2
fi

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

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
printf '%s' "$input" | bash "$SCRIPT_DIR/checkout-guard.sh" || exit 2

if [[ $command == *herdr* ]]; then
  if ! command -v python3 >/dev/null 2>&1; then
    echo "BLOCKED by Herdr worker admission: python3 is unavailable" >&2
    exit 2
  fi
  python3 "$SCRIPT_DIR/herdr-worker-admission.py" "$command"
fi

# Hardcoded deny patterns (mirrors claude settings.json deny list)
deny_patterns=(
  "chmod -R 777"
  "dd if="
  "docker system prune -a"
  "docker system prune -f"
  "doppler secrets"
  "git clean"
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

# Host secret-store paths that agents must never read or dump via shell commands.
# Kept separate from deny_patterns so sync-codex-security.sh never overwrites it.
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

# Strip leading env/wrapper tokens so `env sudo ...`, `FOO=1 sudo ...`,
# `command rm -rf /`, or `nohup ...` cannot bypass prefix deny patterns.
strip_command_wrappers() {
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
    env | command | nohup | time | setsid | nice | ionice) i=$((i + 1)) ;;
    timeout)
      i=$((i + 1))
      while ((i < n)); do
        w="${words[$i]}"
        case "$w" in
        -k | --kill-after | -s | --signal) i=$((i + 2)) ;;
        -*) i=$((i + 1)) ;;
        *)
          i=$((i + 1))
          break
          ;;
        esac
      done
      ;;
    -u | --unset | -C | --chdir | -S | --split-string | -n) i=$((i + 2)) ;;
    -- | [A-Za-z_][A-Za-z0-9_]*=*) i=$((i + 1)) ;;
    *) break ;;
    esac
  done
  if ((i >= n)); then
    printf ''
    return 0
  fi
  printf '%s' "${words[*]:i}"
}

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
  # Pure-bash trim avoids xargs interpreting quotes/backslashes in the deny list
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

  secret_dir_re="(^|[[:space:]/~'\"])(\\.aws|\\.cli-proxy-api|\\.config/agenix|\\.config/gh|\\.t3/userdata/secrets|\\.doppler|\\.codex-t3|\\.ssh)([[:space:]/'\"]|$)"
  if [[ $segment =~ $secret_dir_re ]]; then
    echo "BLOCKED by security.sh: Command '$segment' references protected credential directory" >&2
    exit 2
  fi

  env_file_re="(^|[[:space:]/~'\"])\\.env(\\.[^[:space:]'\"/]+)?([[:space:]'\"/]|$)"
  # Strip safe template filenames before checking so `cat .env.example .env` is still blocked.
  segment_without_env_templates=$(printf '%s' "$segment" | sed -E 's/\.env\.(example|sample|template)([^[:alnum:]_.-]|$)/\2/g')
  if [[ $segment_without_env_templates =~ $env_file_re ]]; then
    echo "BLOCKED by security.sh: Command '$segment' references protected .env file" >&2
    exit 2
  fi

  cred_dir_re="(^|[[:space:]/'\"])(secrets|credentials)/"
  if [[ $segment =~ $cred_dir_re ]] || [[ $segment =~ credentials\.json ]]; then
    echo "BLOCKED by security.sh: Command '$segment' references protected secrets/credentials path" >&2
    exit 2
  fi

  for secret_path in "${secret_path_patterns[@]}"; do
    if [[ $segment == *"$secret_path"* ]]; then
      echo "BLOCKED by security.sh: Command '$segment' references protected secret path '$secret_path'" >&2
      exit 2
    fi
  done

  normalized="$(strip_command_wrappers "$segment")"

  # Block environment dumps (`env`, `env -0`, `/usr/bin/env`, `printenv`, `export -p`,
  # `declare -p`, bare `set`) that leak host API keys; `env VAR=val cmd` stays allowed.
  if [[ $segment =~ ^(command[[:space:]]+)?(/usr/bin/|/bin/)?(env|printenv)([[:space:]]+(-0|--null))?[[:space:]]*$ ]] ||
    [[ $segment =~ ^(builtin[[:space:]]+)?set[[:space:]]*$ ]] ||
    [[ $segment =~ (^|[[:space:]])(export|declare|typeset)[[:space:]]+-[a-zA-Z]*[px]([[:space:]]|$) ]] ||
    [[ $normalized =~ ^printenv([[:space:]]|$) ]]; then
    echo "BLOCKED by security.sh: Command '$segment' dumps process environment variables" >&2
    exit 2
  fi

  if [[ $normalized =~ ^gh[[:space:]]+auth[[:space:]]+token([[:space:]]|$) ]]; then
    echo "BLOCKED by security.sh: Command '$segment' prints raw GitHub auth token" >&2
    exit 2
  fi

  if [[ $normalized =~ ^rm[[:space:]]+-[a-zA-Z]*[rR][a-zA-Z]*f|^rm[[:space:]]+-[a-zA-Z]*f[a-zA-Z]*[rR] ]] &&
    [[ $normalized =~ [[:space:]](/|\.|\\./|~|\$HOME|\$\{HOME\})([[:space:]]|$) ]]; then
    echo "BLOCKED by security.sh: Command '$segment' runs destructive rm -rf on root, home, or current directory" >&2
    exit 2
  fi

  if { [[ $segment =~ core\.hooksPath ]] && ! [[ $normalized =~ ^git([[:space:]]+-[a-zA-Z]+([[:space:]]+[^[:space:]]+)?)*[[:space:]]+config[[:space:]]+(--get|--get-all|--show-origin|--list|-l) ]]; } ||
    [[ $segment =~ ([>]|tee|cp|mv|install|chmod|ln|sed[[:space:]]+-i).*\.git/hooks ]]; then
    echo "BLOCKED by security.sh: Command '$segment' modifies git hooks" >&2
    exit 2
  fi

  if [[ $normalized =~ ^git([[:space:]]+-[a-zA-Z]+([[:space:]]+[^[:space:]]+)?)*[[:space:]]+push[[:space:]].*(--force|-f)([[:space:]]|$).*[[:space:]](main|master)([[:space:]]|$) ]]; then
    echo "BLOCKED by security.sh: Command '$segment' force-pushes to a protected branch" >&2
    exit 2
  fi

  for pattern in "${deny_patterns[@]}"; do
    # Only exempt positively recognized safe dry-run `git clean` invocations.
    [[ $pattern == "git clean" && $git_clean_rc -eq 2 ]] && continue
    if [[ $segment == $pattern* || ($normalized != "" && $normalized == $pattern*) ]]; then
      echo "BLOCKED by security.sh: Command '$segment' matches deny pattern '$pattern'" >&2
      exit 2
    fi
  done
done

exit 0
