set fn (status dirname)/../../home-manager/programs/fish/functions
source $fn/_git_index_lock_wait.fish
source $fn/_gco_function.fish

set call_log (mktemp)

function git
    echo $argv >> $call_log
    switch "$argv[1]"
        case symbolic-ref
            if contains -- refs/remotes/origin/HEAD $argv
                echo "refs/remotes/origin/main"
            else
                echo "topic"
            end
        case rev-parse
            if contains -- '--verify' $argv
                if string match -q 'refs/remotes/origin/*' -- "$argv[-1]"
                    echo fetched-commit
                else
                    echo local-commit
                end
            end
        case config
            printf '\n!bun -e "broken"\n'
    end
end

_gco_function

@test "overrides local GitHub credential helper on checkout" (grep -c "^-c credential.https://github.com.helper= -c credential.https://github.com.helper=!gh auth git-credential checkout main --\$" $call_log) -eq 1
@test "overrides local GitHub credential helper on fetch" (grep -c "^-c credential.https://github.com.helper= -c credential.https://github.com.helper=!gh auth git-credential fetch origin refs/heads/main:refs/remotes/origin/main\$" $call_log) -eq 1

rm -f $call_log
