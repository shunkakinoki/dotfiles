#!/usr/bin/env bash

# Detect captive portals without interrupting the network connection.
set -euo pipefail

state_dir="${WIFI_MAC_ROTATION_STATE_DIR:-/var/db/wifi-mac-rotation}"
state_file="$state_dir/state"
umask 077

log() {
  printf '%s: %s\n' "$(date)" "$*"
}

log_error() {
  printf '%s: %s\n' "$(date)" "$*" >&2
}

stored_key=''
stored_armed_at=0
stored_offline_since=0
stored_status=''
state_valid=false

load_state() {
  stored_key=''
  stored_armed_at=0
  stored_offline_since=0
  stored_status=''
  state_valid=false
  [[ -f $state_file ]] || return 0

  local key value
  while IFS='=' read -r key value || [[ -n $key ]]; do
    case $key in
    network_key) stored_key=$value ;;
    armed_at) stored_armed_at=$value ;;
    offline_since) stored_offline_since=$value ;;
    status) stored_status=$value ;;
    esac
  done <"$state_file"

  if [[ -z $stored_key || ! $stored_armed_at =~ ^[0-9]{1,12}$ || ! $stored_offline_since =~ ^[0-9]{1,12}$ ]]; then
    rm -f "$state_file"
    return 0
  fi
  case $stored_status in
  armed | rotated | failed) ;;
  *)
    rm -f "$state_file"
    return 0
    ;;
  esac

  stored_armed_at=$((10#$stored_armed_at))
  stored_offline_since=$((10#$stored_offline_since))
  state_valid=true
}

write_state() {
  local tmp="$state_file.tmp.$$"
  mkdir -p "$state_dir"
  printf 'network_key=%s\narmed_at=%s\noffline_since=%s\nstatus=%s\n' \
    "$1" "$2" "$3" "$4" >"$tmp"
  mv -f "$tmp" "$state_file"
}

reset_state() {
  rm -f "$state_file"
  state_valid=false
  stored_key=''
  stored_armed_at=0
  stored_offline_since=0
  stored_status=''
}

handle_offline_state() {
  [[ $state_valid == true ]] || return 0
  if ((stored_offline_since == 0 || now < stored_offline_since)); then
    write_state "$stored_key" "$stored_armed_at" "$now" "$stored_status"
  elif ((now - stored_offline_since >= 600)); then
    reset_state
  fi
}

rotate_wifi_mac() {
  local random_bytes='' mac='' failure='' readback=''
  if ! random_bytes=$(openssl rand -hex 5 2>/dev/null); then
    failure='openssl could not generate random bytes'
  else
    random_bytes=$(printf '%s' "$random_bytes" | tr 'A-F' 'a-f')
    if [[ ! $random_bytes =~ ^[0-9a-f]{10}$ ]]; then
      failure='openssl returned an invalid random value'
    fi
  fi

  if [[ -z $failure ]]; then
    mac="02:${random_bytes:0:2}:${random_bytes:2:2}:${random_bytes:4:2}:${random_bytes:6:2}:${random_bytes:8:2}"
    if ! networksetup -setairportpower "$wifi_device" off; then
      failure='could not power Wi-Fi off'
    else
      if ! ifconfig "$wifi_device" ether "$mac"; then
        failure='could not set the MAC address'
      fi
      if ! networksetup -setairportpower "$wifi_device" on; then
        [[ -n $failure ]] || failure='could not power Wi-Fi on'
      fi
      if [[ -z $failure ]]; then
        readback=$(ifconfig "$wifi_device" 2>/dev/null | awk '$1 == "ether" { print tolower($2); exit }' || true)
        if [[ $readback != "$mac" ]]; then
          failure="readback mismatch (expected $mac, got ${readback:-none})"
        fi
      fi
    fi
  fi

  if [[ -n $failure ]]; then
    write_state "$stored_key" "$stored_armed_at" 0 failed
    log_error "FAILED to rotate Wi-Fi MAC on $wifi_device: $failure; set Private Wi-Fi Address to Off in Wi-Fi settings"
    return 1
  fi

  write_state "$stored_key" "$stored_armed_at" 0 rotated
  log "ROTATED Wi-Fi MAC on $wifi_device to $mac"
}

now=$(date +%s)
load_state

# SSID queries can be unavailable even while Wi-Fi is connected.
wifi_device=$(networksetup -listallhardwareports 2>/dev/null | awk '
  /^Hardware Port: (Wi-Fi|AirPort)$/ { wifi = 1; next }
  wifi && /^Device: / { print $2; exit }
' || true)
wifi_address=''
if [[ -n $wifi_device ]]; then
  wifi_address=$(ipconfig getifaddr "$wifi_device" 2>/dev/null || true)
fi
if [[ -z $wifi_address ]]; then
  log "OFFLINE (no Wi-Fi IPv4 address)"
  handle_offline_state
  exit 0
fi

wifi_router=$(ipconfig getoption "$wifi_device" router 2>/dev/null || true)
# SSID survives captive-portal login, when the gateway changes to the real router.
wifi_ssid=$(ipconfig getsummary "$wifi_device" 2>/dev/null | awk -F' : ' '
  {
    key = $1
    gsub(/[[:space:]]/, "", key)
    if (key == "SSID") {
      value = $2
      sub(/[[:space:]]+$/, "", value)
      if (value != "") {
        print value
        exit
      }
    }
  }
' || true)
if [[ -n $wifi_ssid ]]; then
  network_key="$wifi_device:ssid:$wifi_ssid"
else
  network_key="$wifi_device:router:$wifi_router"
fi
if [[ $state_valid == true && $stored_key != "$network_key" ]]; then
  reset_state
fi

probe_dir=$(mktemp -d)
trap 'rm -rf "$probe_dir"' EXIT
online=false
captive=false

probe() {
  local url=$1 expected=$2 status body
  # Ignore user curl config/proxies, preserve redirects, and bound each GET.
  if ! status=$(curl --disable --noproxy '*' --interface "$wifi_device" \
    --silent --connect-timeout 2 --max-time 4 --max-filesize 65536 \
    --output "$probe_dir/body" --write-out '%{http_code}' "$url"); then
    return 0
  fi
  body=$(cat "$probe_dir/body")
  case $status in
  200)
    if [[ $expected != 204 && $body == "$expected" ]]; then
      online=true
    else
      captive=true
    fi
    ;;
  204)
    if [[ $expected == 204 && ! -s $probe_dir/body ]]; then
      online=true
    fi
    ;;
  301 | 302 | 303 | 307 | 308 | 511)
    captive=true
    ;;
  esac
}

probe http://captive.apple.com/hotspot-detect.html \
  '<HTML><HEAD><TITLE>Success</TITLE></HEAD><BODY>Success</BODY></HTML>'
probe http://connectivitycheck.gstatic.com/generate_204 204
probe http://www.msftconnecttest.com/connecttest.txt 'Microsoft Connect Test'

if [[ $captive == true ]]; then
  # A whitelisted probe may succeed before login; interception takes precedence.
  log "CAPTIVE (login required)"
elif [[ $online == true ]]; then
  log "ONLINE"
else
  log "OFFLINE (connectivity probes unavailable)"
  handle_offline_state
  exit 0
fi

if [[ $state_valid == true && $stored_offline_since != 0 ]]; then
  write_state "$stored_key" "$stored_armed_at" 0 "$stored_status"
  stored_offline_since=0
fi

if [[ $captive == true && $state_valid != true ]]; then
  write_state "$network_key" "$now" 0 armed
  log "ARMED Wi-Fi MAC rotation for $network_key in 3600s"
  exit 0
fi

if [[ $state_valid == true && $stored_status == armed ]]; then
  if ((now < stored_armed_at)); then
    write_state "$stored_key" "$now" 0 armed
  elif ((now - stored_armed_at >= 3600)); then
    rotate_wifi_mac
  fi
fi
