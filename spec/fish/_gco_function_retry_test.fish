set fn (status dirname)/../../home-manager/programs/fish/functions
source $fn/_git_index_lock_wait.fish
source $fn/_gco_function.fish

set call_log (mktemp)
set lock (mktemp)
rm -f $lock
set checkout_attempts 0

function sleep
end

function git
    echo $argv >> $call_log
    switch "$argv[1]"
        case symbolic-ref
            echo "refs/remotes/origin/main"
        case rev-parse
            test "$argv[2]" = --git-path; and echo $lock
        case checkout
            set checkout_attempts (math $checkout_attempts + 1)
            if test $checkout_attempts -eq 1
                touch $lock
                return 128
            end
    end
end

_gco_function 2>/dev/null

@test "retries checkout after a racing index.lock" (grep -c "^checkout main" $call_log) -eq 2
@test "clears the stale lock before retrying" (test -e $lock; echo $status) -eq 1
@test "continues to pull after retry" (grep -c "^pull" $call_log) -ge 1

rm -f $call_log $lock
