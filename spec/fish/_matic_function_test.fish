set fn (status dirname)/../../home-manager/programs/fish/functions
source $fn/_matic_function.fish

set log (mktemp)
function ssh; echo $argv >> $log; end

_matic_function

@test "calls ssh to matic" (grep -cx "matic" $log) -ge 1

rm -f $log
