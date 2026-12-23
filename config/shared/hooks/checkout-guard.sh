#!/usr/bin/env bash

# Refuses agent shell commands that recursively delete a canonical checkout, a
# directory holding one, or its git history. Follows `cd` across the command, so a
# relative `rm -rf repo` is judged by where it would actually run.
# Returns exit code 2 to block, exit code 0 to allow.

export PATH="$HOME/.cargo/bin:/etc/profiles/per-user/shunkakinoki/bin:/run/current-system/sw/bin:/nix/var/nix/profiles/default/bin:/opt/homebrew/bin:/usr/local/bin:/usr/sbin:/usr/bin:/bin:${PATH:-}"

set -euo pipefail

if ! command -v jq >/dev/null 2>&1; then
  echo "BLOCKED by checkout-guard.sh: jq is required to inspect shell commands" >&2
  exit 2
fi

input=$(cat)

command=$(echo "$input" | jq -r '
  .command
  // .tool.input.command
  // .tool_input.command
  // (.toolArgs | if type == "object" then .command else empty end)
  // (.toolArgs | if type == "string" then (fromjson? | .command) else empty end)
  // .toolInput.command
  // empty
' 2>/dev/null || true)
[[ $command == *rm* ]] || exit 0

# Directories that hold canonical checkouts. Linked worktrees keep a `.git` file
# instead of a directory, so they stay deletable.
checkout_home="$(cd -P "$HOME" 2>/dev/null && pwd -P || printf '%s' "$HOME")"
checkout_parent="$(cd -P "$checkout_home/ghq" 2>/dev/null && pwd -P || printf '%s' "$checkout_home/ghq")"
checkout_single="$(cd -P "$checkout_home/dotfiles" 2>/dev/null && pwd -P || printf '%s' "$checkout_home/dotfiles")"

# Resolve a shell word against a directory. Existing directories resolve through symlinks.
resolve_shell_path() {
  local word="${1//[\'\"\\]/}" base="$2" part out=""
  # shellcheck disable=SC2016,SC2088
  case "$word" in
  '~' | '~/'*) word="$checkout_home${word:1}" ;;
  '$HOME' | '$HOME/'*) word="$checkout_home${word:5}" ;;
  '${HOME}' | '${HOME}/'*) word="$checkout_home${word:7}" ;;
  esac
  [[ $word == /* ]] || word="$base/$word"
  if [[ -d $word ]]; then
    (cd -P "$word" 2>/dev/null && pwd -P) && return 0
  fi
  while [[ -n $word ]]; do
    part="${word%%/*}"
    if [[ $word == */* ]]; then word="${word#*/}"; else word=""; fi
    case "$part" in
    '' | .) ;;
    ..) out="${out%/*}" ;;
    *) out="$out/$part" ;;
    esac
  done
  printf '%s\n' "${out:-/}"
}

# True when deleting the path would take a canonical checkout with it. The `history`
# scope also covers the checkout's git objects, refs, and worktree registrations.
holds_canonical_checkout() {
  local target="${1%/}" scope="$2" dir rest nested
  [[ -z $target || $checkout_parent == "$target" || $checkout_parent == "$target"/* ]] && return 0
  [[ $target == "$checkout_single" || $target == "$checkout_single"/* || $target == "$checkout_parent"/* ]] || return 1

  # The outermost repository on the way down decides, so clones nested inside a
  # checkout or a linked worktree stay deletable.
  dir="${checkout_single%/*}"
  [[ $target == "$checkout_parent"/* ]] && dir="$checkout_parent"
  rest="${target#"$dir"/}"
  while [[ -n $rest ]]; do
    dir="$dir/${rest%%/*}"
    if [[ $rest == */* ]]; then rest="${rest#*/}"; else rest=""; fi
    [[ -f $dir/.git ]] && return 1
    [[ -d $dir/.git ]] || continue
    [[ -z $rest ]] && return 0
    [[ $scope == history ]] || return 1
    case "$rest" in
    .git | .git/objects | .git/objects/* | .git/refs | .git/refs/* | .git/worktrees) return 0 ;;
    *) return 1 ;;
    esac
  done
  for nested in "$target"/*/.git "$target"/*/*/.git "$target"/*/*/*/.git; do
    [[ -d $nested ]] && return 0
  done
  return 1
}

# Follow `cd` across segments and report whether a recursive rm hits a canonical checkout.
# Reads and updates shell_cwd, and records every directory the command names in shell_dirs.
deletes_canonical_checkout() {
  local seg="$1" word name target match recursive=0 options=1 wrapped=0 dir
  local -a words=() operands=()
  seg="${seg//[()]/ }"
  local old_noglob=0
  [[ $- == *f* ]] && old_noglob=1
  set -f
  # shellcheck disable=SC2206
  words=($seg)
  while [[ ${#words[@]} -gt 0 ]]; do
    word="${words[0]//[\'\"\\]/}"
    case "${word##*/}" in
    '{' | '!' | if | then | else | elif | do | while | until) ;;
    env | command | builtin | exec | nohup | time | setsid | nice | ionice | timeout) wrapped=1 ;;
    bash | sh | zsh)
      [[ ${words[1]:-} == -*c ]] || break
      words=("${words[@]:1}")
      ;;
    *)
      if [[ $wrapped -eq 1 && $word =~ ^(-u|--unset|-C|--chdir|-k|--kill-after|-s|--signal)$ && ${#words[@]} -gt 2 ]]; then
        words=("${words[@]:2}")
        continue
      fi
      # Assignments, and the options and durations that wrappers take.
      [[ $word =~ ^[A-Za-z_][A-Za-z0-9_]*= ]] || { [[ $wrapped -eq 1 ]] && [[ $word =~ ^(-.*|[0-9.]+[smhd]?)$ ]]; } || break
      ;;
    esac
    words=("${words[@]:1}")
  done
  [[ $old_noglob -eq 0 ]] && set +f
  [[ ${#words[@]} -gt 0 ]] || return 1

  name="${words[0]//[\'\"\\]/}"
  case "${name##*/}" in
  cd | pushd)
    target="$checkout_home"
    for word in "${words[@]:1}"; do
      [[ $word == - ]] && return 1
      [[ $word == -* ]] && continue
      target="$(resolve_shell_path "$word" "$shell_cwd")"
      break
    done
    # A `cd` to a missing directory fails and stays put, unless the command creates it.
    [[ -d $target || $command =~ (mkdir|clone|worktree) ]] || return 1
    shell_cwd="$target"
    shell_dirs+=("$target")
    return 1
    ;;
  rm) ;;
  *) return 1 ;;
  esac

  for word in "${words[@]:1}"; do
    if [[ $options -eq 1 && $word == -- ]]; then
      options=0
    elif [[ $options -eq 1 && $word == --recursive ]]; then
      recursive=1
    elif [[ $options -eq 1 && $word == --* ]]; then
      continue
    elif [[ $options -eq 1 && $word == -* ]]; then
      [[ $word == *[rR]* ]] && recursive=1
    elif [[ $word != *[\<\>]* ]]; then
      operands+=("$word")
    fi
  done
  [[ $recursive -eq 1 && ${#operands[@]} -gt 0 ]] || return 1

  for word in "${operands[@]}"; do
    target="$(resolve_shell_path "$word" "$shell_cwd")"
    # Deleting everything inside a directory loses the same data as deleting it.
    [[ ${target##*/} == '*' || ${target##*/} == '.*' || ${target##*/} == '{,.}*' ]] && target="${target%/*}"
    holds_canonical_checkout "$target" history && return 0
    if [[ $target == *[*?[]* ]]; then
      while IFS= read -r match; do
        holds_canonical_checkout "$(resolve_shell_path "$match" /)" history && return 0
      done < <(compgen -G "$target")
    fi
    # Subshells, skipped branches, `cd -`, and `popd` can leave the shell in an earlier
    # directory, so a named operand must not reach a checkout from any of them.
    [[ ${word//[\'\"\\]/} =~ ^[./]*$ || $word == *[*?[]* ]] && continue
    for dir in "${shell_dirs[@]}"; do
      holds_canonical_checkout "$(resolve_shell_path "$word" "$dir")" checkout && return 0
    done
  done
  return 1
}

shell_cwd="$(echo "$input" | jq -r '[.cwd?, (.tool_input? | objects | .workdir?, .cwd?)] | map(select(type == "string" and startswith("/"))) | last // empty' 2>/dev/null || true)"
shell_cwd="${shell_cwd:-$PWD}"
shell_dirs=("$shell_cwd")

IFS=$'\n' read -r -d '' -a segments < <(printf '%s\n\0' "${command//[;&|]/$'\n'}") || true

for segment in "${segments[@]}"; do
  if deletes_canonical_checkout "$segment"; then
    echo "BLOCKED by checkout-guard.sh: Command '$segment' deletes a canonical checkout or its git history; work in a separate worktree or clone instead" >&2
    exit 2
  fi
done

exit 0
