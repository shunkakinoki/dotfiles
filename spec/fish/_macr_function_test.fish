set fn (status dirname)/../../home-manager/programs/fish/functions
source $fn/_macr_function.fish

set tmpdir (mktemp -d)
set -x WIFI_MAC_ROTATION_STATE_DIR $tmpdir/state
set -x SUDO_LOG $tmpdir/sudo.log
: >$SUDO_LOG

function uname
    echo Darwin
end
function sudo
    echo "sudo $argv" >>$SUDO_LOG
end

mkdir -p $tmpdir/state
printf 'network_key=en7:192.0.2.1\nstatus=armed\n' >$tmpdir/state/state

set status_out (_macr_function status)
@test "status prints persisted state" (string match -q '*network_key=en7:192.0.2.1*' -- "$status_out"; echo $status) = 0

_macr_function reset >/dev/null 2>&1
@test "reset returns success" $status = 0
@test "reset removes state through sudo on Darwin" (grep -qF "sudo rm -rf -- $tmpdir/state" $SUDO_LOG; echo $status) = 0

rm -rf $tmpdir/state
: >$SUDO_LOG
_macr_function >/dev/null 2>&1
@test "default reset succeeds when state is already clear" $status = 0
@test "clear state does not invoke sudo" (test ! -s $SUDO_LOG; echo $status) = 0

set clear_out (_macr_function status)
@test "status reports clear when no state file exists" (string match -q '*state: clear*' -- "$clear_out"; echo $status) = 0

_macr_function bogus >/dev/null 2>&1
@test "unknown argument returns 1" $status = 1

set usage (_macr_function bogus 2>&1)
@test "unknown argument prints usage" (string match -q '*Usage: macr*' -- "$usage"; echo $status) = 0

rm -rf $tmpdir
