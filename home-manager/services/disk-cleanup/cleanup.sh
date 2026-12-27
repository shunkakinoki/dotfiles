#!/usr/bin/env bash
# Reclaims regenerable caches, scratch trees, and Docker build state.
# Volumes, images used in the last week, running containers, and worktrees with
# unpushed or uncommitted work are never touched.
set -uo pipefail

# A managed Linux checkout owns its storage policy, install leases, and lane
# custody. Its machine-local adapter keeps repository scope out of dotfiles.
platform=$(uname -s)
reclaimer="${XDG_CONFIG_HOME:-$HOME/.config}/disk-cleanup/reclaim"
if [ "$platform" = Linux ] && [ -x "$reclaimer" ]; then
  exec "$reclaimer"
fi

age_days="${DISK_CLEANUP_AGE_DAYS:-1}"
var_tmp="${DISK_CLEANUP_VAR_TMP:-/var/tmp}"
# Orphaned scratch checkouts reach 8G each and pile up several per day.
scratch_minutes=$((${DISK_CLEANUP_SCRATCH_HOURS:-1} * 60))
# A live CI run can go quiet for longer than other scratch owners.
ci_run_minutes=$((${DISK_CLEANUP_CI_RUN_HOURS:-3} * 60))
bun_cache_dir="${BUN_INSTALL_CACHE_DIR:-$HOME/.bun/install/cache}"
bun_cache_cap_kb=$((${DISK_CLEANUP_BUN_CACHE_CAP_MB:-4096} * 1024))
bun_cache_max_age_days="${DISK_CLEANUP_BUN_CACHE_MAX_AGE_DAYS:-7}"
bun_cache_check="${XDG_STATE_HOME:-$HOME/.local/state}/disk-cleanup/bun-cache-check"
bun_cache_check_minutes=360
turbo_cache_dir="${XDG_CACHE_HOME:-$HOME/.cache}/turbo"
status=0

# pgrep reads its pattern as a regex, so path characters like . and + must be literal.
has_live_argv() {
  pgrep -f -- "$(printf '%s' "$1" | sed 's/[][\.*^$+?(){}|]/\\&/g')" >/dev/null 2>&1
}

# macOS has no /proc; a process can use a tree without naming it in argv.
# Refresh it per entry: a process may enter a tree during a long cleanup pass.

has_live_cwd() {
  local entry="$1" physical="$2" cwd process_cwds pattern
  if [ "$platform" = Darwin ]; then
    # An unreadable inventory cannot authorize deletion.
    if ! process_cwds=$(lsof -nP -a -d cwd -Fn 2>/dev/null); then
      status=1
      return 0
    fi
    while IFS= read -r cwd; do
      case "$cwd" in
      "n$entry" | "n$entry/"* | "n$physical" | "n$physical/"*) return 0 ;;
      esac
    done <<<"$process_cwds"
    return 1
  fi
  # -lname takes a pattern, so glob characters in the path must be literal.
  pattern=$(printf '%s' "$physical" | sed 's/[][*?\\]/\\&/g')
  [ -n "$(find /proc -mindepth 2 -maxdepth 2 -name cwd \( -lname "$pattern" -o -lname "$pattern/*" \) -print -quit 2>/dev/null)" ]
}

# Heavy dependency, build-cache, and VCS object trees can hold hundreds of
# thousands of files. Test each directory's own mtime first so fresh installs
# or rebuilds still count as recent activity, then prune its subtree while
# continuing to inspect source files and git metadata (.git/HEAD, index, logs).
find_recent_entry() {
  local entry="$1" minutes="$2" target="$1"
  # Appending "/." for real directories gives depth 0 a basename of ".", so an
  # entry named like a pruned directory (for example "target" or ".cache") is
  # never pruned at the root while still checking its own mtime.
  if [ -d "$entry" ] && [ ! -L "$entry" ]; then
    target="$entry/."
  fi
  find "$target" \
    \( -newermt "-$minutes minutes" -print -quit \) \
    -o \( -type d \( \
    -name node_modules \
    -o -name .turbo \
    -o -name .next \
    -o -name .nuxt \
    -o -name .svelte-kit \
    -o -name .vite \
    -o -name .parcel-cache \
    -o -name .venv \
    -o -name venv \
    -o -name target \
    -o -name .cache \
    -o -name __pycache__ \
    -o -name .mypy_cache \
    -o -name .pytest_cache \
    -o -name .ruff_cache \
    -o -name .pnpm-store \
    -o -name .gradle \
    -o -name Pods \
    -o -name DerivedData \
    -o -path '*/.git/objects' \
    -o -path '*/.git/lfs/objects' \
    -o -path '*/.git/modules/*/objects' \
    \) -prune \) \
    2>/dev/null
}

# Any error or timeout means the commit cannot be proven pushed.
is_pushed() {
  local entry="$1" missing
  [ -e "$entry/.git" ] || return 1
  missing=$(timeout 60 git -C "$entry" rev-list --max-count=1 HEAD --not --remotes -- 2>/dev/null) || return 1
  [ -z "$missing" ]
}

# One query per repository covers the HEAD of every linked worktree. Loading
# thousands of remote refs again for each tree would dominate the pass.
declare -A unpushed_commits=()
is_known_unpushed() {
  local entry="$1" ids common
  ids=$(git -C "$entry" rev-parse --path-format=absolute --git-common-dir HEAD 2>/dev/null) || return 0
  common="${ids%$'\n'*}"
  if [ -z "${unpushed_commits[$common]+set}" ]; then
    unpushed_commits[$common]=$(timeout 120 git --git-dir="$common" rev-list --all --not --remotes 2>/dev/null) ||
      unpushed_commits[$common]=
  fi
  [[ ${unpushed_commits[$common]} == *"${ids##*$'\n'}"* ]]
}

# The macOS process inventory takes seconds per call, so drop trees that some
# cheaper check already keeps. This never authorizes deletion: every check runs
# again, in full, on the trees that pass.
is_plainly_kept() {
  local entry="$1" minutes="$2" recent
  [ -e "$entry/.git" ] || return 0
  is_known_unpushed "$entry" && return 0
  [ -z "$(find "$entry" -maxdepth 1 -name '.env*' -exec git -C "$entry" check-ignore -q {} \; -print -quit 2>/dev/null)" ] || return 0
  [ -z "$(GIT_OPTIONAL_LOCKS=0 git -C "$entry" status --porcelain 2>/dev/null || echo dirty)" ] || return 0
  recent=$(find_recent_entry "$entry" "$minutes") || return 0
  [ -n "$recent" ]
}

git_tree_is_safe_to_remove() {
  local entry="$1" git_dirs missing
  [ -e "$entry/.git" ] || return 0
  [ -z "$(GIT_OPTIONAL_LOCKS=0 git -C "$entry" status --porcelain --untracked-files=all 2>/dev/null || echo dirty)" ] || return 1
  [ -z "$(git -C "$entry" ls-files --others --ignored --exclude-standard -- ':(glob)**/.env*' 2>/dev/null || echo kept)" ] || return 1
  [ -n "$(git -C "$entry" branch -r --contains HEAD 2>/dev/null)" ] || return 1
  git_dirs=$(git -C "$entry" rev-parse --path-format=absolute --git-dir --git-common-dir 2>/dev/null) || return 1
  # Other branches and stashes of a linked worktree live in its main repository
  # and outlast it. A standalone clone takes them with it.
  [ "${git_dirs%%$'\n'*}" = "${git_dirs##*$'\n'}" ] || return 0
  missing=$(timeout 60 git -C "$entry" rev-list --max-count=1 --all --not --remotes 2>/dev/null) || return 1
  [ -z "$missing" ]
}

# Bare mktemp names say nothing about their owner, so only the files a CI run
# writes, or the suffix it renames to before deleting, identify its state.
is_ci_run_state() {
  local entry="$1"
  [ -d "$entry" ] && [ ! -L "$entry" ] || return 1
  case "${entry##*/}" in
  tmp.*.reaping.*) return 0 ;;
  esac
  [ -f "$entry/candidate.patch" ] && [ -f "$entry/main.patch" ]
}

# A launcher can reference its state only through its environment, so it records
# its PID in the directory. Anything short of proof that it exited means keep.
ci_run_owner_is_gone() {
  local entry="$1" file="$1/owner.pid" pid error
  if [ ! -e "$file" ] && [ ! -L "$file" ]; then
    # The launcher renames its state only while exiting.
    case "${entry##*/}" in tmp.*.reaping.*) return 0 ;; esac
    return 1
  fi
  [ -f "$file" ] && pid=$(cat -- "$file" 2>/dev/null) || return 1
  [[ $pid =~ ^[1-9][0-9]{0,8}$ ]] || return 1
  # A failed signal can also mean no permission to signal a live process.
  error=$(LC_ALL=C kill -0 "$pid" 2>&1) && return 1
  [[ $error == *"No such process"* ]]
}

# A failed search cannot prove that no checkout is nested inside.
has_nested_checkout() {
  local found
  found=$(find "$1" -mindepth 2 -name .git -print -quit 2>/dev/null) || return 0
  [ -n "$found" ]
}

prune_stale_entries() {
  local dir="$1" name="${2:-*}" minutes="${3:-$((age_days * 1440))}" mode="${4:-}" entry recent base common physical_dir physical
  # Without this, git answers for an enclosing repository when an entry has no
  # usable .git of its own.
  local -x GIT_CEILING_DIRECTORIES="$dir"
  [ -d "$dir" ] || return 0
  # Liveness cannot be checked without the path the kernel reports.
  if ! physical_dir=$(CDPATH='' cd -P -- "$dir" 2>/dev/null && pwd -P); then
    status=1
    return 0
  fi
  while IFS= read -r -d '' entry; do
    if [ "$mode" = ci-run ]; then
      is_ci_run_state "$entry" || continue
      ci_run_owner_is_gone "$entry" || continue
    fi
    # Preserve Spotlight exclusion markers inside worktree parent directories.
    [ "${entry##*/}" = ".metadata_never_index" ] && continue
    # Only the parent is resolved: an entry that is a symlink stands for itself.
    physical="${physical_dir%/}/${entry##*/}"
    # A long-lived npx server lazily requires files from its cache directory.
    if has_live_argv "$entry" || has_live_argv "$physical"; then
      continue
    fi
    if [ "$mode" = pushed ] && is_plainly_kept "$entry" "$minutes"; then
      continue
    fi
    # A build can run inside a tree without naming it on its command line.
    if has_live_cwd "$entry" "$physical"; then
      continue
    fi
    # Unpushed worktrees are never removed; skip walking their trees entirely.
    if [ "$mode" = pushed ]; then
      is_pushed "$entry" || continue
    fi
    # Temporary CI trees may still hold uncommitted or unpublished work. Keep
    # Git-owned entries unless their contents and remote custody are clean.
    case "$mode" in custody | ci-run) git_tree_is_safe_to_remove "$entry" || continue ;; esac
    # A tool can keep writing inside a directory whose own mtime stays old.
    # A scan that fails partway cannot prove the tree is idle, so keep it.
    if [ -d "$entry" ] && [ ! -L "$entry" ]; then
      recent=$(find_recent_entry "$entry" "$minutes") || continue
      [ -n "$recent" ] && continue
    fi
    common=
    # Markers for a kept directory must stay, or its owner sees a missing build.
    if [ "$mode" = markers ]; then
      case "$entry" in
      *.lock | *.ready) [ -d "${entry%.*}" ] && continue ;;
      esac
    elif [ "$mode" = pushed ]; then
      [ -z "$(git -C "$entry" status --porcelain 2>/dev/null || echo dirty)" ] || continue
      # Ignored files are build output except local secrets, which exist nowhere else.
      [ -z "$(git -C "$entry" ls-files --others --ignored --exclude-standard -- ':(glob)**/.env*' 2>/dev/null || echo kept)" ] || continue
      # Re-check pushed state right before deletion in case a commit landed during the scan.
      is_pushed "$entry" || continue
      common=$(git -C "$entry" rev-parse --path-format=absolute --git-common-dir 2>/dev/null) || continue
    fi
    case "$mode" in custody | ci-run) git_tree_is_safe_to_remove "$entry" || continue ;; esac
    if [ "$mode" = ci-run ]; then
      has_nested_checkout "$entry" && continue
      ci_run_owner_is_gone "$entry" || continue
      # An interrupted delete can lose the patches that identify the state.
      case "${entry##*/}" in
      *.reaping.*) ;;
      *)
        if ! mv -- "$entry" "$entry.reaping.$$"; then
          status=1
          continue
        fi
        entry="$entry.reaping.$$"
        ;;
      esac
    fi
    rm -rf -- "$entry" || status=1
    # The main repository keeps the branch checked out until its stale worktree is pruned.
    # A standalone clone took its git directory with it, so there is nothing to prune.
    if [ -n "$common" ] && [ -d "$common" ]; then
      # git-annex marks worktree annex directories read-only, which makes
      # `git worktree prune` abort with Permission denied on stale entries.
      if [ -d "$common/worktrees" ]; then
        find "$common/worktrees" -maxdepth 2 -name annex -type d -exec chmod -R u+w {} + 2>/dev/null || true
      fi
      git --git-dir="$common" worktree prune || status=1
    fi
    if [ "$mode" = markers ] && [ ! -d "$entry" ]; then
      base="${entry%.lock}"
      base="${base%.ready}"
      rm -f -- "$base.lock" "$base.ready"
    fi
  done < <(find "$dir" -mindepth 1 -maxdepth 1 -name "$name" -mmin +"$minutes" -print0)
}

# Bun hardlinks packages from its install cache into project node_modules trees,
# so blindly rm -rf'ing aged entries breaks active installs. Delegate to Bun's
# own cache pruner once the cache grows past the configured size cap.
prune_bun_cache() {
  local bun_bin="" cache_kb=""
  [ -d "$bun_cache_dir" ] || return 0
  if command -v bun >/dev/null 2>&1; then
    bun_bin="bun"
  elif [ -x "$HOME/.bun/bin/bun" ]; then
    bun_bin="$HOME/.bun/bin/bun"
  else
    return 0
  fi
  # Sizing the cache walks every file in it. Only the marker's mtime counts, and
  # one in the future is ignored so a clock change cannot postpone the check.
  [ -z "$(find "$bun_cache_check" -maxdepth 0 -mmin "-$bun_cache_check_minutes" ! -newermt now 2>/dev/null)" ] || return 0
  # Marked before the scan so that a scan or prune that keeps failing or being
  # killed cannot run on every pass.
  { mkdir -p "${bun_cache_check%/*}" && touch "$bun_cache_check"; } || status=1
  read -r cache_kb _ < <(du -sk "$bun_cache_dir" 2>/dev/null) || return 0
  case "$cache_kb" in
  '' | *[!0-9]*) return 0 ;;
  esac
  if [ "$cache_kb" -gt "$bun_cache_cap_kb" ]; then
    "$bun_bin" pm cache prune --max-age "$bun_cache_max_age_days" || status=1
  fi
}

prune_stale_entries "${npm_config_cache:-$HOME/.npm}/_npx"
prune_bun_cache
prune_stale_entries "$turbo_cache_dir"
prune_stale_entries "${TMPDIR:-/tmp}/opencode"
prune_stale_entries "$var_tmp/opencode"
# Scratch trees from CI and stack-merge tooling are left behind when their
# owner is killed, and each holds a full checkout.
prune_stale_entries "${TMPDIR:-/tmp}/stack-merge-tooling" '*' "$scratch_minutes" markers
prune_stale_entries "$var_tmp" 'ci-ship-reference-*' "$scratch_minutes"
prune_stale_entries "$var_tmp" 'merged-tree-*' "$scratch_minutes"
# PR follow-through and queue verification leave a full checkout per run, and
# the worktree cache is rebuilt on demand.
for pattern in 'pr-followthrough-*' 'queue-head-*' 'queue-base*' 'worktree-cache'; do
  prune_stale_entries "${TMPDIR:-/tmp}" "$pattern" "$scratch_minutes"
done
prune_stale_entries "$var_tmp" 'worktree-cache' "$scratch_minutes"
for pattern in 'turbo-cache' 'turbo-cache-*' 'ci-remote-base-debt-probe-*'; do
  prune_stale_entries "${TMPDIR:-/tmp}" "$pattern" "$scratch_minutes" custody
  prune_stale_entries "$var_tmp" "$pattern" "$scratch_minutes" custody
done
# A CI run killed before its exit trap finishes leaves its indexes and patches.
prune_stale_entries "${TMPDIR:-/tmp}" 'tmp.*' "$ci_run_minutes" ci-run
# Codex keeps a full checkout per task and never removes it.
prune_stale_entries "$HOME/.codex/worktrees" '*' "$scratch_minutes" pushed
# It also nests checkouts as <id>/<repo>. The <id> directory has no .git, so it
# is kept; only the checkouts inside it are judged.
for group in "$HOME/.codex/worktrees"/*/; do
  group="${group%/}"
  if [ -L "$group" ] || [ -e "$group/.git" ] || ! compgen -G "$group/*/.git" >/dev/null; then continue; fi
  prune_stale_entries "$group" '*' "$scratch_minutes" pushed
done
# Nested agent worktrees created inside another worktree must be pruned before
# their enclosing worktree so the outer directory becomes eligible once idle.
for trees in \
  "$HOME/ghq"/*/*/*/.worktrees/*/.worktrees \
  "$HOME/ghq"/*/*/*/.worktrees/*/.claude/worktrees; do
  [ -d "$trees" ] || continue
  prune_stale_entries "$trees" '*' "$((age_days * 1440))" pushed
done
# Agent worktrees inside checkouts are never removed by their creators.
for trees in \
  "$HOME/dotfiles/.worktrees" \
  "$HOME/dotfiles/.claude/worktrees" \
  "$HOME/ghq"/*/*/*/.worktrees \
  "$HOME/ghq"/*/*/*/.claude/worktrees; do
  [ -d "$trees" ] || continue
  prune_stale_entries "$trees" '*' "$((age_days * 1440))" pushed
done
# T3 leaves one checkout per task under <root>/<repo>/<name>, and paused tasks
# resume within days, so only pushed trees idle that long go. Herdr worktrees
# are left to the fleet's herdr-worktree-gc, which also checks open PRs.
for repo in "$HOME/.t3/worktrees"/*/; do
  prune_stale_entries "${repo%/}" '*' "$((age_days * 1440))" pushed
done
# Antigravity uses the same <root>/<group>/<name> layout and never removes its
# agent checkouts, which reach terabytes across groups.
for group in "$HOME/.gemini/antigravity/worktrees"/*/; do
  prune_stale_entries "${group%/}" '*' "$((age_days * 1440))" pushed
done
# Ad hoc worktrees beside ghq clones are abandoned once their branch is pushed.
prune_stale_entries "$HOME/ghq" 'wt-*' "$((age_days * 1440))" pushed

# Proactively prune dead worktree registrations left behind when another tool
# removes a checkout directory directly.
for repo_git in "$HOME/ghq"/*/*/*/.git "$HOME/dotfiles/.git"; do
  [ -d "$repo_git/worktrees" ] || continue
  find "$repo_git/worktrees" -maxdepth 2 -name annex -type d -exec chmod -R u+w {} + 2>/dev/null || true
  git --git-dir="$repo_git" worktree prune || status=1
done

# Session databases, transcripts, and shell-history backups are durable data.
# Their age never authorizes this cache cleaner to delete them.

prune_launchd_logs() {
  [ "$platform" = Darwin ] || return 0
  local log_dir="${DISK_CLEANUP_LAUNCHD_LOG_DIR:-$HOME/Library/Logs}"
  [ -d "$log_dir" ] || return 0
  local cap_bytes=$((${DISK_CLEANUP_LAUNCHD_LOG_CAP_MB:-10} * 1024 * 1024))
  local keep_bytes=$((1024 * 1024))
  local max_age_days="${DISK_CLEANUP_LAUNCHD_LOG_MAX_AGE_DAYS:-14}"
  local log_file size tmp

  # Remove stale logs from retired launchd agents.
  find "$log_dir" -maxdepth 1 -type f -name '*.log' -mtime "+$max_age_days" -delete 2>/dev/null || true

  # Copy-truncate oversized active logs in place so open launchd file descriptors keep writing.
  for log_file in "$log_dir"/*.log; do
    [ -f "$log_file" ] && [ ! -L "$log_file" ] || continue
    size=$(wc -c <"$log_file" 2>/dev/null | tr -d '[:space:]')
    if [ -n "$size" ] && [ "$size" -gt "$cap_bytes" ]; then
      tmp=$(mktemp)
      if tail -c "$keep_bytes" "$log_file" >"$tmp" 2>/dev/null; then
        cat "$tmp" >"$log_file" 2>/dev/null || status=1
      fi
      rm -f "$tmp"
    fi
  done
}

prune_launchd_logs

if command -v docker >/dev/null 2>&1 && docker info >/dev/null 2>&1; then
  docker builder prune --force --filter until=24h || status=1
  docker image prune --all --force --filter until=168h || status=1
  docker container prune --force --filter until=24h || status=1
fi

df -h / || true
exit "$status"
