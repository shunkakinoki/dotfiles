#!/usr/bin/env bash
# shellcheck disable=SC2329

Describe 'named-hosts/matic/unlock-gnome-keyring.py'
SCRIPT="$PWD/named-hosts/matic/unlock-gnome-keyring.py"

Describe 'script properties'
It 'has python3 placeholder shebang'
When run bash -c "head -1 '$SCRIPT'"
The output should include '@python3@/bin/python3'
End

It 'passes Python syntax check after stripping shebang'
When run bash -c "tail -n +2 '$SCRIPT' | python3 -c 'import sys; compile(sys.stdin.read(), \"<string>\", \"exec\")'"
The status should be success
End
End

Describe 'protocol implementation'
It 'uses UNIX socket'
When run bash -c "grep 'AF_UNIX' '$SCRIPT'"
The output should include 'AF_UNIX'
End

It 'uses XDG_RUNTIME_DIR'
When run bash -c "grep 'XDG_RUNTIME_DIR' '$SCRIPT'"
The output should include 'XDG_RUNTIME_DIR'
End

It 'reads from stdin'
When run bash -c "grep 'stdin.read' '$SCRIPT'"
The output should include 'stdin.read'
End

It 'validates socket ownership and Nix-store peer executable via SO_PEERCRED'
When run bash -c "grep -F 'st.st_uid' '$SCRIPT'; grep -F 'SO_PEERCRED' '$SCRIPT'; grep -F 'os.readlink' '$SCRIPT'; grep -F 'CAP_IPC_LOCK_BIT' '$SCRIPT'; grep -F '\"/nix/store/\"' '$SCRIPT'; grep -F '\"gnome-keyring-daemon\"' '$SCRIPT'; grep -F '\".gnome-keyring-daemon-wrapped\"' '$SCRIPT'; grep -F 'refusing to unlock non-keyring peer' '$SCRIPT'"
The output should include 'st.st_uid'
The output should include 'SO_PEERCRED'
The output should include 'os.readlink'
The output should include 'CAP_IPC_LOCK_BIT'
The output should include '"/nix/store/"'
The output should include '"gnome-keyring-daemon"'
The output should include '".gnome-keyring-daemon-wrapped"'
The output should include 'refusing to unlock non-keyring peer'
End
End

Describe 'result codes'
It 'handles OK result'
When run bash -c "grep '\"OK\"' '$SCRIPT'"
The output should include 'OK'
End

It 'handles DENIED result'
When run bash -c "grep 'DENIED' '$SCRIPT'"
The output should include 'DENIED'
End

It 'exits non-zero on failure'
When run bash -c "grep 'sys.exit' '$SCRIPT'"
The output should include 'sys.exit'
End
End

End
