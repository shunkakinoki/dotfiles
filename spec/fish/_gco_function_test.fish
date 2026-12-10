set fn (status dirname)/../../home-manager/programs/fish/functions
source $fn/_git_index_lock_wait.fish
source $fn/_gco_function.fish

set call_log (mktemp)
set -g current_branch topic
set -g remote_head refs/remotes/origin/main
set -g tracking_branch ""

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
            if contains -- '@{upstream}' $argv
                test -n "$tracking_branch"; and echo "$tracking_branch"
            end
    end
end

_gco_function
@test "checks out the default branch from another branch" (grep -c "^checkout main --\$" $call_log) -eq 1
@test "fixes upstream tracking" (grep -c "^branch --set-upstream-to=origin/main main\$" $call_log) -eq 1
@test "pulls only by fast-forward from the explicit remote branch" (grep -c "^pull --ff-only origin main\$" $call_log) -eq 1

printf '' >$call_log
set current_branch main
set tracking_branch origin/main
_gco_function
@test "skips checkout when already on the default branch" (grep -c "^checkout " $call_log) -eq 0
@test "does not rewrite correct upstream tracking" (grep -c "^branch --set-upstream-to" $call_log) -eq 0
@test "still fast-forwards when already on the default branch" (grep -c "^pull --ff-only origin main\$" $call_log) -eq 1

printf '' >$call_log
set remote_head ''
_gco_function 2>/dev/null
set failed $status
@test "fails when origin has no known default branch" $failed -ne 0
@test "does not switch or pull when the default branch is unknown" (grep -Ec "^(checkout|pull) " $call_log) -eq 0

rm -f $call_log
