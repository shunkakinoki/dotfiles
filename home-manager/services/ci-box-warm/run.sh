#!/usr/bin/env bash
set -euo pipefail

git_bin="@git@/bin/git"

# The warm command's own self-heal cannot run from a checkout that predates it,
# so a clean main checkout is fast-forwarded before any repository code runs.
# Other branches and checkouts with tracked changes are left alone.
fast_forward_clean_main() {
  local repository_dir=$1
  local git=("$git_bin" -C "$repository_dir")
  local shallow_file
  shallow_file=$("${git[@]}" rev-parse --git-path shallow 2>/dev/null) || return 0
  case $shallow_file in /*) ;; *) shallow_file=$repository_dir/$shallow_file ;; esac
  # Git never writes or updates a commit-graph in a shallow repository, so a
  # graph present there predates the shallow conversion and names pruned
  # commits, which surfaces as "Could not read <sha>" on every fetch.
  if [ -f "$shallow_file" ]; then
    rm -rf "${shallow_file%/shallow}/objects/info/commit-graph" "${shallow_file%/shallow}/objects/info/commit-graphs"
  fi
  [ "$("${git[@]}" rev-parse --abbrev-ref HEAD 2>/dev/null)" = main ] || return 0
  [ -z "$("${git[@]}" status --porcelain --untracked-files=no 2>/dev/null)" ] || return 0
  local head previous_main
  head=$("${git[@]}" rev-parse HEAD) || return 0
  previous_main=$("${git[@]}" rev-parse --verify --quiet origin/main) || previous_main=
  if ! "${git[@]}" fetch --quiet --update-shallow origin main; then
    echo "ci-box-warm: skipped fast-forward of $repository_dir: fetch failed" >&2
    return 0
  fi
  # A shallow origin moves its roots on each sync, so the fetched main can share
  # no history with HEAD; a HEAD with no local commits moves anyway.
  if [ "$head" = "$previous_main" ]; then
    "${git[@]}" reset --quiet --keep origin/main ||
      echo "ci-box-warm: skipped fast-forward of $repository_dir: reset refused" >&2
  else
    "${git[@]}" merge --quiet --ff-only origin/main ||
      echo "ci-box-warm: skipped fast-forward of $repository_dir: not a fast-forward" >&2
  fi
}

found_checkout=false
attempted_run=false
while IFS= read -r -d '' package_json; do
  if ! warm_command=$("@jq@/bin/jq" -r '(.scripts? // {})["ci:box-warm"] | select(type == "string" and length > 0)' "$package_json"); then
    continue
  fi
  [ -n "$warm_command" ] || continue
  found_checkout=true
  repository_dir=${package_json%/package.json}
  cd "$repository_dir" || continue
  fast_forward_clean_main "$repository_dir" || true
  attempted_run=true
  if "@bunBin@" run ci:box-warm; then
    exit 0
  fi
done < <("@findutils@/bin/find" "$HOME/ghq/github.com" -mindepth 3 -maxdepth 3 -type f -name package.json -print0 2>/dev/null)

if [ "$attempted_run" = true ]; then
  echo "all ghq checkouts exposing ci:box-warm failed" >&2
  exit 1
fi
if [ "$found_checkout" = true ]; then
  echo "could not enter any ghq checkout exposing ci:box-warm" >&2
  exit 1
fi
echo "could not find a ghq checkout exposing ci:box-warm" >&2
exit 1
