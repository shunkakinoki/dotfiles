#!/usr/bin/env bash
# shellcheck disable=SC2329

Describe 'wifi mac rotation'
SCRIPT="$PWD/nix-darwin/services/wifi-mac-rotation/wifi-mac-rotation.sh"

setup() {
  mock_bin_setup networksetup ipconfig ifconfig curl openssl date
  export MOCK_LOG="${MOCK_LOG:?}"
  export WIFI_MAC_ROTATION_STATE_DIR="$MOCK_BIN/state"
  export PROBE_SCENARIO=online MOCK_NOW=1700000000
  export MOCK_ADDRESS=192.0.2.2 MOCK_ROUTER=192.0.2.1 MOCK_SSID=''
  export MOCK_RANDOM_HEX=0102030405
  export MOCK_POWER_OFF_EXIT=0 MOCK_POWER_ON_EXIT=0
  export MOCK_IFCONFIG_SET_EXIT=0 MOCK_IFCONFIG_READ_EXIT=0
  export MOCK_OPENSSL_EXIT=0 MOCK_READBACK_OVERRIDE=''

  cat >"$MOCK_BIN/networksetup" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
printf '%s\n' "networksetup $*" >>"$MOCK_LOG"
case ${1:-} in
  -listallhardwareports)
    printf 'Hardware Port: Ethernet\nDevice: en0\n\nHardware Port: Wi-Fi\nDevice: en7\n'
    ;;
  -setairportpower)
    case ${3:-} in
      off) exit "$MOCK_POWER_OFF_EXIT" ;;
      on) exit "$MOCK_POWER_ON_EXIT" ;;
    esac
    ;;
esac
EOF
  cat >"$MOCK_BIN/ipconfig" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
printf '%s\n' "ipconfig $*" >>"$MOCK_LOG"
case ${1:-} in
  getifaddr) printf '%s\n' "$MOCK_ADDRESS" ;;
  getoption) printf '%s\n' "$MOCK_ROUTER" ;;
  getsummary)
    if [[ -n $MOCK_SSID ]]; then
      printf '    SSID : %s\n' "$MOCK_SSID"
    fi
    ;;
esac
EOF
  cat >"$MOCK_BIN/ifconfig" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "ifconfig $*" >>"$MOCK_LOG"
if [[ ${2:-} == ether ]]; then
  if (( MOCK_IFCONFIG_SET_EXIT != 0 )); then
    exit "$MOCK_IFCONFIG_SET_EXIT"
  fi
  printf '%s\n' "$3" >"$MOCK_BIN/current-mac"
  exit 0
fi
if (( MOCK_IFCONFIG_READ_EXIT != 0 )); then
  exit "$MOCK_IFCONFIG_READ_EXIT"
fi
if [[ -n ${MOCK_READBACK_OVERRIDE:-} ]]; then
  printf '\tether %s\n' "$MOCK_READBACK_OVERRIDE"
else
  mac=''
  if [[ -f $MOCK_BIN/current-mac ]]; then
    mac=$(<"$MOCK_BIN/current-mac")
  fi
  printf '\tether %s\n' "${mac:-02:90:00:00:00:01}"
fi
EOF
  cat >"$MOCK_BIN/openssl" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
printf '%s\n' "openssl $*" >>"$MOCK_LOG"
if (( MOCK_OPENSSL_EXIT != 0 )); then
  exit "$MOCK_OPENSSL_EXIT"
fi
printf '%s\n' "$MOCK_RANDOM_HEX"
EOF
  cat >"$MOCK_BIN/date" <<'EOF'
#!/usr/bin/env bash
if [[ ${1:-} == +%s ]]; then
  printf '%s\n' "$MOCK_NOW"
else
  printf 'test-time\n'
fi
EOF
  cat >"$MOCK_BIN/curl" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
printf '%s\n' "curl $*" >>"$MOCK_LOG"
body_file=''
url=${!#}
while (( $# )); do
  if [[ $1 == --output ]]; then
    body_file=$2
    shift
  fi
  shift
done
status=200
case $url in
  *captive.apple.com*) body='<HTML><HEAD><TITLE>Success</TITLE></HEAD><BODY>Success</BODY></HTML>' ;;
  *gstatic.com*) status=204; body='' ;;
  *msftconnecttest.com*) body='Microsoft Connect Test' ;;
  *) exit 99 ;;
esac
case $PROBE_SCENARIO in
  timeout) exit 28 ;;
  dns) exit 6 ;;
  redirect) status=302; body='' ;;
  login) status=200; body='<html>Sign in</html>' ;;
  partial-login)
    if [[ $url == *captive.apple.com* ]]; then status=302; body=''; fi ;;
  partial-outage)
    if [[ $url == *captive.apple.com* ]]; then exit 28; fi ;;
esac
printf '%s' "$body" >"$body_file"
printf '%s' "$status"
EOF
}

cleanup() {
  unset WIFI_MAC_ROTATION_STATE_DIR PROBE_SCENARIO MOCK_NOW
  unset MOCK_ADDRESS MOCK_ROUTER MOCK_SSID MOCK_RANDOM_HEX
  unset MOCK_POWER_OFF_EXIT MOCK_POWER_ON_EXIT
  unset MOCK_IFCONFIG_SET_EXIT MOCK_IFCONFIG_READ_EXIT
  unset MOCK_OPENSSL_EXIT MOCK_READBACK_OVERRIDE
  mock_bin_cleanup
}

run_rotation() {
  bash "$SCRIPT"
}

state_value() {
  awk -F= -v key="$1" '$1 == key { print $2; exit }' \
    "$WIFI_MAC_ROTATION_STATE_DIR/state"
}

arm_rotation() {
  PROBE_SCENARIO=login run_rotation >/dev/null 2>&1
}

run_with_calls() {
  run_rotation
  cat "$MOCK_LOG"
}

arm_response() {
  PROBE_SCENARIO=login run_with_calls
  cat "$WIFI_MAC_ROTATION_STATE_DIR/state"
}

early_state() {
  arm_rotation
  PROBE_SCENARIO=login MOCK_NOW=1700003599 run_rotation >/dev/null 2>&1
  cat "$MOCK_LOG"
  state_value armed_at
  state_value status
}

rotation_sequence() {
  arm_rotation
  PROBE_SCENARIO=login MOCK_NOW=1700003600 run_rotation >/dev/null 2>&1
  awk '/^networksetup -setairportpower|^ifconfig / { print }' "$MOCK_LOG" | tr '\n' '|'
}

rotates_once() {
  arm_rotation
  PROBE_SCENARIO=login MOCK_NOW=1700003600 run_rotation >/dev/null 2>&1
  PROBE_SCENARIO=login MOCK_NOW=1700003630 run_rotation >/dev/null 2>&1
  awk '/^networksetup -setairportpower en7 off/ { count++ } END { print count + 0 }' "$MOCK_LOG"
  state_value status
}

changed_network_state() {
  arm_rotation
  PROBE_SCENARIO=login MOCK_NOW=1700003600 MOCK_ROUTER=192.0.2.254 \
    run_rotation >/dev/null 2>&1
  cat "$MOCK_LOG"
  cat "$WIFI_MAC_ROTATION_STATE_DIR/state"
}

ssid_arm_state() {
  MOCK_SSID=hotel PROBE_SCENARIO=login MOCK_ROUTER=10.0.0.126 \
    run_rotation >/dev/null 2>&1
  cat "$WIFI_MAC_ROTATION_STATE_DIR/state"
}

captive_login_ssid_rotation() {
  MOCK_SSID=hotel PROBE_SCENARIO=login MOCK_ROUTER=10.0.0.126 \
    run_rotation >/dev/null 2>&1
  MOCK_SSID=hotel PROBE_SCENARIO=online MOCK_ROUTER=192.0.2.1 MOCK_NOW=1700003600 \
    run_rotation >/dev/null 2>&1
  awk '/^networksetup -setairportpower en7 off/ { count++ } END { print count + 0 }' "$MOCK_LOG"
  state_value status
}

changed_ssid_state() {
  MOCK_SSID=hotel PROBE_SCENARIO=online MOCK_NOW=1700000000 \
    run_rotation >/dev/null 2>&1
  MOCK_SSID=other PROBE_SCENARIO=online MOCK_NOW=1700003600 \
    run_rotation >/dev/null 2>&1
  state_value network_key
  state_value armed_at
  state_value status
}

short_offline_state() {
  arm_rotation
  PROBE_SCENARIO=timeout MOCK_NOW=1700000100 run_rotation >/dev/null 2>&1
  PROBE_SCENARIO=timeout MOCK_NOW=1700000699 run_rotation >/dev/null 2>&1
  state_value status
  state_value offline_since
  PROBE_SCENARIO=online MOCK_NOW=1700000700 run_rotation >/dev/null 2>&1
  state_value status
  state_value offline_since
}

offline_reset_state() {
  arm_rotation
  PROBE_SCENARIO=timeout MOCK_NOW=1700000100 run_rotation >/dev/null 2>&1
  PROBE_SCENARIO=timeout MOCK_NOW=1700000700 run_rotation >/dev/null 2>&1
  if [[ -f $WIFI_MAC_ROTATION_STATE_DIR/state ]]; then
    cat "$WIFI_MAC_ROTATION_STATE_DIR/state"
  else
    printf 'reset\n'
  fi
}

failed_rotation() {
  arm_rotation
  PROBE_SCENARIO=login MOCK_NOW=1700003600 \
    MOCK_READBACK_OVERRIDE=02:ff:ff:ff:ff:ff \
    run_rotation 2>&1 || true
  PROBE_SCENARIO=login MOCK_NOW=1700003630 run_rotation >/dev/null 2>&1
  cat "$MOCK_LOG"
  cat "$WIFI_MAC_ROTATION_STATE_DIR/state"
}

failure_attempt_count() {
  arm_rotation
  PROBE_SCENARIO=login MOCK_NOW=1700003600 \
    MOCK_READBACK_OVERRIDE=02:ff:ff:ff:ff:ff \
    run_rotation >/dev/null 2>&1 || true
  PROBE_SCENARIO=login MOCK_NOW=1700003630 run_rotation >/dev/null 2>&1 || true
  awk '/^networksetup -setairportpower en7 off/ { count++ } END { print count + 0 }' "$MOCK_LOG"
}

ifconfig_failure() {
  arm_rotation
  PROBE_SCENARIO=login MOCK_NOW=1700003600 MOCK_IFCONFIG_SET_EXIT=1 \
    run_rotation 2>&1 || true
  cat "$MOCK_LOG"
  cat "$WIFI_MAC_ROTATION_STATE_DIR/state"
}

Before 'setup'
After 'cleanup'

It 'probes with the validated curl pattern and arms on first ONLINE without rotating'
When call run_with_calls
The status should be success
The output should include 'ONLINE'
The output should include 'curl --disable --noproxy * --interface en7 --silent --connect-timeout 2 --max-time 4 --max-filesize 65536'
The output should not include '--location'
The output should include 'ARMED Wi-Fi MAC rotation for en7:router:192.0.2.1 in 3600s'
The output should not include 'networksetup -setairportpower'
The path "$WIFI_MAC_ROTATION_STATE_DIR/state" should be file
End

It 'arms a timer on CAPTIVE without rotating immediately'
When call arm_response
The status should be success
The output should include 'CAPTIVE (login required)'
The output should include 'ARMED Wi-Fi MAC rotation for en7:router:192.0.2.1 in 3600s'
The output should include 'network_key=en7:router:192.0.2.1'
The output should include 'armed_at=1700000000'
The output should include 'status=armed'
The output should not include 'networksetup -setairportpower'
End

It 'uses the SSID as network key when available'
When call ssid_arm_state
The status should be success
The output should include 'network_key=en7:ssid:hotel'
The output should include 'armed_at=1700000000'
The output should include 'status=armed'
End

It 'keeps the armed timer across captive portal login when the SSID stays the same'
When call captive_login_ssid_rotation
The status should be success
The output should eq '1
rotated'
End

It 're-arms instead of rotating when the SSID changes'
When call changed_ssid_state
The status should be success
The output should eq 'en7:ssid:other
1700003600
armed'
End

It 'does not rotate before 3600 seconds have elapsed'
When call early_state
The status should be success
The output should not include 'networksetup -setairportpower'
The output should include '1700000000'
The output should include 'armed'
End

It 'powers off, sets the MAC, powers on, verifies readback, and rotates once'
When call rotation_sequence
The status should be success
The output should eq 'networksetup -setairportpower en7 off|ifconfig en7 ether 02:01:02:03:04:05|networksetup -setairportpower en7 on|ifconfig en7|'
End

It 'marks the network as rotated and does not rotate it again'
When call rotates_once
The status should be success
The output should eq '1
rotated'
End

It 'resets and re-arms instead of rotating when the network key changes'
When call changed_network_state
The status should be success
The output should not include 'networksetup -setairportpower'
The output should include 'network_key=en7:router:192.0.2.254'
The output should include 'armed_at=1700003600'
The output should include 'status=armed'
End

It 'keeps state through a short offline period and clears the offline timer on return'
When call short_offline_state
The status should be success
The output should eq 'armed
1700000100
armed
0'
End

It 'resets state only after at least 600 seconds offline'
When call offline_reset_state
The status should be success
The output should eq 'reset'
End

It 'does not probe when there is no Wi-Fi IPv4 address'
export MOCK_ADDRESS=''
When call run_with_calls
The status should be success
The output should include 'OFFLINE (no Wi-Fi IPv4 address)'
The output should not include 'curl '
End

It 'logs readback failure with the Private Wi-Fi Address hint'
When call failed_rotation
The status should be success
The output should include 'FAILED to rotate Wi-Fi MAC on en7: readback mismatch'
The output should include 'Private Wi-Fi Address'
The output should include 'Off'
The output should include 'networksetup -setairportpower en7 on'
The output should include 'status=failed'
End

It 'does not retry a failed rotation in a loop'
When call failure_attempt_count
The status should be success
The output should eq '1'
End

It 'restores Wi-Fi power when setting the MAC fails'
When call ifconfig_failure
The status should be success
The output should include 'FAILED to rotate Wi-Fi MAC on en7: could not set the MAC address'
The output should include 'Private Wi-Fi Address'
The output should include 'Off'
The output should include 'networksetup -setairportpower en7 off'
The output should include 'networksetup -setairportpower en7 on'
The output should include 'status=failed'
End

End
