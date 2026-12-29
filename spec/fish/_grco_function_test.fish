set fn (status dirname)/../../home-manager/programs/fish/functions
source $fn/_grco_function.fish

set call_log (mktemp)

function git
    echo $argv >> $call_log
    if test "$argv[1]" = symbolic-ref
        echo "refs/remotes/origin/main"
    end
    test "$argv[1]" != "$failing"
end

_grco_function

@test "fetches default branch" (grep -c "fetch origin main" $call_log) -ge 1
@test "checks out default branch" (grep -c "checkout main" $call_log) -ge 1
@test "fixes upstream tracking" (grep -c "branch --set-upstream-to=origin/main main" $call_log) -ge 1
@test "resets hard to remote" (grep -c "reset --hard origin/main" $call_log) -ge 1

for step in fetch checkout
    set -g failing $step
    echo -n >$call_log
    _grco_function
    set -l function_status $status
    @test "$step failure is reported" $function_status -ne 0
    @test "$step failure never resets" (grep -c "reset --hard" $call_log) -eq 0
end

rm -f $call_log
