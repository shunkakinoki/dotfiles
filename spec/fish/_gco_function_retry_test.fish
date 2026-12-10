set fn (status dirname)/../../home-manager/programs/fish/functions
source $fn/_git_index_lock_wait.fish
source $fn/_gco_function.fish

set call_log (mktemp)
set lock (mktemp)
rm -f $lock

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
            echo $lock
        case checkout
            touch $lock
            return 128
    end
end

_gco_function 2>/dev/null
set checkout_status $status

@test "propagates a checkout failure" $checkout_status -eq 128
@test "does not retry a checkout that failed with a lock still present" (grep -c "^checkout main" $call_log) -eq 1
@test "does not unlink a lock acquired during checkout" (test -e $lock; echo $status) -eq 0
@test "does not pull if the checkout failed" (grep -c "^pull " $call_log) -eq 0

rm -f $call_log $lock
