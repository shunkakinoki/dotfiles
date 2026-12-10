set fn (status dirname)/../../home-manager/programs/fish/functions
source $fn/_git_index_lock_wait.fish
source $fn/_gco_function.fish

set call_log (mktemp)
set -g current_branch topic
set -g remote_head refs/remotes/origin/main
set -g tracking_branch ""
set -g tracked_dirty 0
set -g staged_dirty 0
set -g diverged 0
set -g retaining_ref ""
set -g on_remote 0

function git
    echo $argv >> $call_log
    switch "$argv[1]"
        case symbolic-ref
            if contains -- refs/remotes/origin/HEAD $argv
                test -n "$remote_head"; and echo "$remote_head"
            else
                echo "$current_branch"
            end
        case rev-parse
            if contains -- '--verify' $argv
                if string match -q 'refs/remotes/origin/*' -- "$argv[-1]"
                    echo fetched-commit
                else if test "$argv[-1]" = "HEAD^{commit}"
                    echo detached-commit
                else
                    echo local-commit
                end
                return 0
            end
            if contains -- '@{upstream}' $argv
                test -n "$tracking_branch"; and echo "$tracking_branch"
            end
        case diff
            if contains -- '--cached' $argv
                return $staged_dirty
            end
            return $tracked_dirty
        case merge-base
            if contains -- detached-commit $argv
                test "$on_remote" -eq 1
                return
            end
            return $diverged
        case for-each-ref
            test -n "$retaining_ref"; and echo "$retaining_ref"
            return 0
    end
end

_gco_function
@test "checks out the default branch from another branch" (grep -c "^checkout main --\$" $call_log) -eq 1
@test "fixes upstream tracking" (grep -c "^branch --set-upstream-to=origin/main main\$" $call_log) -eq 1
@test "merges the fetched default branch only by fast-forward" (grep -c "^merge --ff-only --no-autostash fetched-commit\$" $call_log) -eq 1
@test "does not create an empty stash" (grep -c '^stash ' $call_log) -eq 0

printf '' >$call_log
set current_branch main
set tracking_branch origin/main
_gco_function
@test "skips checkout when already on the default branch" (grep -c "^checkout " $call_log) -eq 0
@test "does not rewrite correct upstream tracking" (grep -c "^branch --set-upstream-to" $call_log) -eq 0
@test "still fast-forwards when already on the default branch" (grep -c "^merge --ff-only --no-autostash fetched-commit\$" $call_log) -eq 1

printf '' >"$call_log"
set staged_dirty 1
_gco_function
@test "saves staged changes with a label before fast-forwarding" (grep -c '^stash push -m gco: main before fast-forward to origin/main$' "$call_log") -eq 1
@test "does not include untracked files in the stash" (grep -Ec '^stash .*--(all|include-untracked)' "$call_log") -eq 0

printf '' >"$call_log"
set diverged 1
_gco_function 2>/dev/null
set refused $status
@test "refuses divergent history before moving local work" $refused -ne 0
@test "does not stash or merge on divergence" (grep -Ec '^(stash|merge) ' "$call_log") -eq 0
set diverged 0

printf '' >"$call_log"
set current_branch ''
_gco_function 2>/dev/null
set refused $status
@test "refuses to leave an unanchored detached commit" $refused -ne 0
@test "does not stash or switch away from an unanchored detached commit" (grep -Ec '^(stash|checkout) ' "$call_log") -eq 0

printf '' >"$call_log"
set retaining_ref refs/tags/keep-work
_gco_function
@test "can leave detached work retained by a tag" (grep -c '^checkout main --$' "$call_log") -eq 1

printf '' >"$call_log"
set retaining_ref ''
set on_remote 1
_gco_function
@test "can leave detached work already in the fetched default" (grep -c '^checkout main --$' "$call_log") -eq 1

printf '' >$call_log
set remote_head ''
_gco_function 2>/dev/null
set failed $status
@test "fails when origin has no known default branch" $failed -ne 0
@test "does not switch or merge when the default branch is unknown" (grep -Ec "^(checkout|fetch|merge) " $call_log) -eq 0

rm -f $call_log
