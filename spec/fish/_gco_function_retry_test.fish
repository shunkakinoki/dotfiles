set fn (status dirname)/../../home-manager/programs/fish/functions
source $fn/_git_index_lock_wait.fish
source $fn/_gco_function.fish

set call_log (mktemp)
set lock (mktemp)
rm -f "$lock"
set -g fail_command checkout
set -g failure collision
set -g attempts 0

function sleep
    if test "$failure" = collision
        rm -f "$lock"
    end
end

function git
    echo $argv >> $call_log
    switch "$argv[1]"
        case symbolic-ref
            if contains -- refs/remotes/origin/HEAD $argv
                echo refs/remotes/origin/main
            else
                echo topic
            end
        case rev-parse
            if contains -- '--verify' $argv
                if string match -q 'refs/remotes/origin/*' -- "$argv[-1]"
                    echo fetched-commit
                else
                    echo local-commit
                end
                return 0
            end
            if contains -- '--git-path' $argv
                echo "$lock"
            end
        case checkout merge
            if test "$argv[1]" = "$fail_command"
                set attempts (math $attempts + 1)
                if test "$attempts" -eq 1
                    touch "$lock"
                    if test "$failure" = unrelated
                        echo "fatal: unrelated Git failure" >&2
                    else
                        printf "fatal: Unable to create '%s/index.lock': File exists.\n" "$PWD/.git" >&2
                    end
                    return 128
                end
            end
    end
    return 0
end

_gco_function 2>/dev/null
set checkout_status $status
@test "succeeds after a checkout index-lock race clears" $checkout_status -eq 0
@test "retries checkout once" (grep -c "^checkout main" $call_log) -eq 2

printf '' >"$call_log"
set fail_command merge
set attempts 0
_gco_function 2>/dev/null
set pull_status $status
@test "succeeds after a merge index-lock race clears" $pull_status -eq 0
@test "retries fast-forward merge once" (grep -c "^merge --ff-only --no-autostash fetched-commit" $call_log) -eq 2

printf '' >"$call_log"
set fail_command checkout
set failure persistent
set attempts 0
_gco_function 2>/dev/null
set persistent_status $status
@test "preserves a lock that does not clear in time" (test -e "$lock"; echo $status) -eq 0
@test "propagates the checkout failure when the lock does not clear" $persistent_status -eq 128
@test "does not retry checkout while a lock remains" (grep -c "^checkout main" $call_log) -eq 1

rm -f "$lock"
printf '' >"$call_log"
set failure unrelated
set attempts 0
_gco_function 2>/dev/null
set unrelated_status $status
@test "does not retry an unrelated checkout error even if a lock exists" (grep -c "^checkout main" $call_log) -eq 1
@test "propagates an unrelated checkout error" $unrelated_status -eq 128
@test "does not merge if checkout failed" (grep -c "^merge " $call_log) -eq 0

rm -f "$call_log" "$lock"
