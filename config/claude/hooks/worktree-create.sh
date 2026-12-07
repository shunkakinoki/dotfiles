#!/usr/bin/env bash
# Claude Desktop auto-trusts a hook-created worktree only when the WorktreeCreate
# hook comes from a settings tier a repository cannot commit; a repo-committed
# hook leaves every worktree untrusted, so sessions that share one fail to start.
# Repos that ship scripts/claude-worktree.ts keep their own worktree layout.
set -euo pipefail

input=$(cat)
cwd=$(jq -r '.cwd // empty' <<<"$input")
name=$(jq -r '.name // empty' <<<"$input")
cwd=${cwd:-$PWD}

if [ -z "$name" ]; then
  echo "worktree-create: hook input has no name" >&2
  exit 2
fi

if [[ ! $name =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ || $name == *..* ]] || ! git check-ref-format --branch "claude/$name" >/dev/null 2>&1; then
  echo "worktree-create: invalid worktree name: $name" >&2
  exit 2
fi

top=$(git -C "$cwd" rev-parse --show-toplevel)
if [ -f "$top/scripts/claude-worktree.ts" ]; then
  origin_url=$(git -C "$top" remote get-url origin 2>/dev/null || true)
  case "$origin_url" in
  https://github.com/shunkakinoki/* | https://github.com/shunkakinokisoftware/* | ssh://git@github.com/shunkakinoki/* | ssh://git@github.com/shunkakinokisoftware/* | git@github.com:shunkakinoki/* | git@github.com:shunkakinokisoftware/*)
    cd "$top"
    printf '%s' "$input" | exec bun --no-install "$top/scripts/claude-worktree.ts"
    ;;
  *)
    echo "worktree-create: ignoring untrusted repo script at $top/scripts/claude-worktree.ts" >&2
    ;;
  esac
fi

root=$(dirname "$(git -C "$cwd" rev-parse --path-format=absolute --git-common-dir)")
path="$root/.claude/worktrees/$name"
git -C "$root" worktree add -q -b "claude/$name" "$path" HEAD >&2
printf '%s\n' "$path"
