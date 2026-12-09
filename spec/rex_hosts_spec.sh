#!/usr/bin/env bash
# shellcheck disable=SC2016,SC2329

Describe 'config/rex/hosts.sh'
SCRIPT="$PWD/config/rex/hosts.sh"

setup() {
  mock_bin_setup rex
  cat >"$MOCK_BIN/rex" <<'MOCK'
#!/usr/bin/env bash
printf 'rex %s\n' "$*" >>"$MOCK_LOG"
if [ "$1 $2" = "hosts list" ]; then
  if [ "${MOCK_LIST_FAILURE:-false}" = true ]; then echo 'no server' >&2; exit 1; fi
  printf '%s\n' '{"hosts":[{"host":{"label":"Matic","endpoints":["ssh://matic"]},"from":"home"}]}'
fi
MOCK
  chmod +x "$MOCK_BIN/rex"
}
cleanup() { mock_bin_cleanup; }
Before setup
After cleanup

It 'adds only labels that are not already hosts, ignoring case'
When run bash -c 'REX_SELF=galactica bash "$1" "$MOCK_BIN/rex" jq galactica ssh://galactica matic ssh://matic kyber ssh://kyber && cat "$MOCK_LOG"' _ "$SCRIPT"
The status should be success
The output should include 'rex hosts add kyber ssh://kyber'
The output should not include 'rex hosts add matic'
The output should not include 'rex hosts add galactica'
End

It 'detects this machine from uname without hostname on PATH'
When run bash -c 'printf "#!/bin/sh\necho Galactica.local\n" >"$MOCK_BIN/uname"; printf "#!/bin/sh\nexit 127\n" >"$MOCK_BIN/hostname"; chmod +x "$MOCK_BIN/uname" "$MOCK_BIN/hostname"; PATH="$MOCK_BIN:/usr/bin:/bin" bash "$1" "$MOCK_BIN/rex" jq galactica ssh://galactica kyber ssh://kyber && cat "$MOCK_LOG"' _ "$SCRIPT"
The status should be success
The output should include 'rex hosts add kyber ssh://kyber'
The output should not include 'rex hosts add galactica'
End

It 'does nothing on machines outside the host list'
When run bash -c 'REX_SELF=kamino1 bash "$1" "$MOCK_BIN/rex" jq kyber ssh://kyber; cat "$MOCK_LOG" 2>/dev/null' _ "$SCRIPT"
The status should be success
The output should eq ''
End

It 'skips when rex is not installed'
When run env REX_SELF=galactica bash "$SCRIPT" "$MOCK_BIN/missing-rex" jq galactica ssh://galactica kyber ssh://kyber
The status should be success
The output should include 'skipping Rex host setup'
End

It 'warns without failing activation when the host list is unavailable'
When run bash -c 'MOCK_LIST_FAILURE=true REX_SELF=galactica bash "$1" "$MOCK_BIN/rex" jq galactica ssh://galactica kyber ssh://kyber; rc=$?; cat "$MOCK_LOG"; exit $rc' _ "$SCRIPT"
The status should be success
The stderr should include 'rex hosts list failed'
The output should not include 'rex hosts add'
End
End
