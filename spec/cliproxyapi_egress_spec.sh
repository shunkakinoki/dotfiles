#!/usr/bin/env bash
# shellcheck disable=SC2329,SC2016

Describe 'cliproxyapi/egress.sh'
SCRIPT="$PWD/home-manager/services/cliproxyapi/scripts/egress.sh"

setup_egress() {
  TEMP_EGRESS=$(mktemp -d)
  mkdir -p "$TEMP_EGRESS/bin" "$TEMP_EGRESS/dotfiles" "$TEMP_EGRESS/geo" \
    "$TEMP_EGRESS/.cli-proxy-api/objectstore/auths"
  printf '%s\n' 'CLIPROXY_MANAGEMENT_PASSWORD=test-management-key' >"$TEMP_EGRESS/dotfiles/.env"
  printf '%s\n' '[
    {"credential":"codex-dosages.json","host":"kamino1","port":1081},
    {"credential":"codex-inkiest.json","host":"kamino2","port":1082},
    {"credential":"codex-shun.json","host":"kamino3","port":1083},
    {"credential":"codex-scrappy.json","host":"kamino4","port":1084},
    {"credential":"claude-bears.json","host":"kamino5","port":1085},
    {"provider":"ollama-cloud","key_index":1,"host":"kamino7","port":1087}
  ]' >"$TEMP_EGRESS/kamino-tunnels.json"
  sed -e "s|@jq@|jq|g" \
    -e "s|@curl@|$TEMP_EGRESS/bin/curl|g" \
    -e "s|@flock@|flock|g" \
    -e "s|@ssh@|$TEMP_EGRESS/bin/ssh|g" \
    -e "s|@mapping@|$TEMP_EGRESS/kamino-tunnels.json|g" \
    -e "s|@management_url@|http://kyber.test/v0/management|g" \
    "$SCRIPT" >"$TEMP_EGRESS/egress.sh"
  chmod +x "$TEMP_EGRESS/egress.sh"

  auth_dir="$TEMP_EGRESS/.cli-proxy-api/objectstore/auths"
  write_credential "$auth_dir/codex-dosages.json" a1 acct-1 1081
  write_credential "$auth_dir/codex-inkiest.json" a2 acct-2 1082
  write_credential "$auth_dir/codex-shun.json" a3 acct-3 1083
  write_credential "$auth_dir/codex-scrappy.json" a4 acct-4 1084
  write_credential "$auth_dir/claude-bears.json" b1 acct-c 1085 claude

  # Fake curl: logs every request (argv, then body) and answers from fixtures.
  cat >"$TEMP_EGRESS/bin/curl" <<'STUB'
#!/usr/bin/env bash
url="" body=""
for arg in "$@"; do
  case "$arg" in
  http*) url="$arg" ;;
  @-) body="$(cat)" ;;
  esac
done
printf 'ARGV %s\n' "$*" >>"$CURL_LOG"
[ -z "$body" ] || printf 'BODY %s\n' "$body" >>"$CURL_LOG"
listed() { case " ${1:-} " in *" ${2} "*) return 0 ;; esac; return 1; }
case "$url" in
*/auth-files)
  base="$(cat <<'JSON'
{"files":[
  {"name":"codex-dosages.json","auth_index":"a1","provider":"codex","disabled":false,
   "id_token":{"chatgpt_account_id":"acct-1"}},
  {"name":"codex-inkiest.json","auth_index":"a2","provider":"codex","disabled":false,
   "id_token":{"chatgpt_account_id":"acct-2"}},
  {"name":"codex-shun.json","auth_index":"a3","provider":"codex","disabled":false,
   "id_token":{"chatgpt_account_id":"acct-3"}},
  {"name":"codex-scrappy.json","auth_index":"a4","provider":"codex","disabled":false,
   "id_token":{"chatgpt_account_id":"acct-4"}},
  {"name":"claude-bears.json","auth_index":"b1","provider":"claude","disabled":false},
  {"name":"codex-off.json","auth_index":"d9","provider":"codex","disabled":true}
]}
JSON
)"
  jq --arg ports "${FAKE_COOLDOWN_PORTS:-}" --arg names "${FAKE_COOLDOWN_NAMES:-}" '
    ($ports | split(" ") | map(select(. != ""))) as $cool
    | ($names | split(" ") | map(select(. != "")) | map(split("=")) | map({key: .[0], value: .[1]}) | from_entries) as $named
    | {"codex-dosages.json": "1081", "codex-inkiest.json": "1082",
       "codex-shun.json": "1083", "codex-scrappy.json": "1084"} as $port_of
    | .files |= map(
        . as $f | ($port_of[$f.name] // "") as $port
        | if $port != "" and ($cool | index($port)) != null
          then . + {cooldowns: [{scope: "model", model_key: "gpt-6.3-astra",
                                 http_status: 503, remaining_seconds: 120}]}
          else . end
        | if ($named[($f.name)] // "") != ""
          then ($named[($f.name)]) as $m
          | . + {cooldowns: (((.cooldowns // []) | map(select(.model_key != $m)))
                             + [{scope: "model", model_key: $m,
                                 http_status: 503, remaining_seconds: 120}])}
          else . end)' <<<"$base"
  ;;
*/reset-quota)
  echo '{}'
  ;;
*/api-call)
  port="$(grep -o '127\.0\.0\.1:[0-9]*' <<<"$body" | head -1 | cut -d: -f2)"
  if listed "${FAKE_DOWN_PORTS:-}" "$port"; then
    echo '{"error":"request failed"}'
    exit 22
  fi
  host_for_port() {
    case "${1:-}" in
    1081) echo kamino1 ;;
    1082) echo kamino2 ;;
    1083) echo kamino3 ;;
    1084) echo kamino4 ;;
    *) echo "" ;;
    esac
  }
  index="$(jq -r '.auth_index // ""' <<<"$body")"
  if listed "${FAKE_FAIL_INDEXES:-}" "$index"; then
    jq -nc '{status_code: 503, body: ({error: {type: "server_is_overloaded"}} | tojson)}'
    exit 0
  fi
  geo="$(cat "$GEO_DIR/$(host_for_port "$port")" 2>/dev/null || true)"
  if [ -n "${FAKE_SETTLE_GEO:-}" ] && [ "$geo" = "$FAKE_SETTLE_GEO" ] \
    && [ ! -f "$CURL_LOG.settled.$port" ]; then
    : >"$CURL_LOG.settled.$port"
    echo '{"error":"request failed"}'
    exit 22
  fi
  if [ -n "$geo" ] && listed "${FAKE_OVERLOAD_GEOS:-}" "$geo"; then
    jq -nc '{status_code: 503, body: ({error: {type: "server_is_overloaded"}} | tojson)}'
    exit 0
  fi
  if listed "${FAKE_OVERLOAD_PORTS:-}" "$port"; then
    jq -nc '{status_code: 503, body: ({error: {type: "server_is_overloaded"}} | tojson)}'
    exit 0
  fi
  if listed "${FAKE_FLAKY_PORTS:-}" "$port"; then
    flaky="$CURL_LOG.flaky.$port"
    seen="$(cat "$flaky" 2>/dev/null || echo 0)"
    echo "$((seen + 1))" >"$flaky"
    if [ "$seen" = 0 ]; then
      jq -nc '{status_code: 200, body: ({type: "response.failed", code: "server_is_overloaded"} | tojson)}'
      exit 0
    fi
  fi
  if listed "${FAKE_DRIFT_PORTS:-}" "$port"; then
    # A region that serves one probe and then refuses the rest: the first call
    # records where that happened, and only that region keeps refusing.
    drift="$CURL_LOG.drift.$port"
    if [ -f "$drift" ]; then
      if [ "$geo" = "$(cat "$drift")" ]; then
        jq -nc '{status_code: 503, body: ({error: {type: "server_is_overloaded"}} | tojson)}'
        exit 0
      fi
    else
      printf '%s' "$geo" >"$drift"
    fi
  fi
  if listed "${FAKE_QUOTA_PORTS:-}" "$port"; then
    jq -nc '{status_code: 429, body: ({error: {type: "usage_limit_reached"}} | tojson)}'
    exit 0
  fi
  jq -nc '{status_code: 200, body: ({output: []} | tojson)}'
  ;;
*) exit 7 ;;
esac
STUB
  chmod +x "$TEMP_EGRESS/bin/curl"
  export CURL_LOG="$TEMP_EGRESS/curl.log"
  export CLIPROXY_EGRESS_RETRY_SECONDS=0
  export CLIPROXY_EGRESS_GEO_SETTLE_SECONDS=0
  : >"$CURL_LOG"

  # Fake ssh: records the exit-node switch and makes the stubbed region answer
  # from whatever node the host is actually on.
  cat >"$TEMP_EGRESS/bin/ssh" <<'STUB'
#!/usr/bin/env bash
node="" host=""
for arg in "$@"; do
  case "$arg" in
  *--exit-node=*) node="${arg##*--exit-node=}" ;;
  root@*) host="${arg#root@}" ;;
  esac
done
printf '%s %s\n' "$host" "$node" >>"$SSH_LOG"
printf '%s\n' "$node" >"$GEO_DIR/$host"
STUB
  chmod +x "$TEMP_EGRESS/bin/ssh"
  export SSH_LOG="$TEMP_EGRESS/ssh.log"
  export GEO_DIR="$TEMP_EGRESS/geo"
  : >"$SSH_LOG"
}

write_credential() {
  local path="$1" index="$2" account="$3" port="$4" provider="${5:-codex}"
  jq -n --arg index "$index" --arg account "$account" --arg port "$port" \
    --arg provider "$provider" \
    '{provider: $provider, access_token: "secret-access-token", id_token: {chatgpt_account_id: $account},
      auth_index: $index, priority: 300, proxy_url: ("socks5://127.0.0.1:" + $port)}' \
    >"$path"
}

cleanup_egress() {
  rm -rf "$TEMP_EGRESS"
}

# A pool makes the host's region a rotation target. The stub learns the baseline
# from the geo directory, the way real tailscaled already knows it from the
# mapping, so a probe before any switch measures the baseline region.
set_pool() {
  local geos
  if [ "$#" -gt 0 ]; then geos=("$@"); else geos=(geo1.mullvad.ts.net geo2.mullvad.ts.net); fi
  jq --argjson geos "$(printf '%s\n' "${geos[@]}" | jq -R . | jq -sc .)" \
    'map(if ((.credential // "") | startswith("codex-"))
        then .exit_node = $geos
        else . end)' "$TEMP_EGRESS/kamino-tunnels.json" >"$TEMP_EGRESS/map.json" &&
    mv -f "$TEMP_EGRESS/map.json" "$TEMP_EGRESS/kamino-tunnels.json"
  local h
  for h in 1 2 3 4; do
    printf '%s\n' "${geos[0]}" >"$GEO_DIR/kamino$h"
  done
}

# A region's record is what the pool order is read from, so seed one directly
# instead of depending on what a real probe would have measured. The optional
# latency makes two equally green regions distinguishable.
seed_geo_record() {
  local host="$1" geo="$2" ok="$3" bad="$4" ms_sum="${5:-0}" ms_n="${6:-0}" state='{}'
  mkdir -p "$(dirname "$(state_file)")"
  [ -f "$(state_file)" ] && state="$(cat "$(state_file)")"
  jq -c --arg host "$host" --arg geo "$geo" --arg hour "$(date -u +%H)" \
    --argjson ok "$ok" --argjson bad "$bad" --argjson ms_sum "$ms_sum" --argjson ms_n "$ms_n" '
    . as $s | ($s.geo_records[$geo][$hour] // {}) as $f
    | $s | .geo_records[$geo][$hour] = ($f
        + {ok: $ok, bad: $bad, ms_sum: $ms_sum, ms_n: $ms_n,
           hosts: (($f.hosts // {})
             + {($host): {ok: $ok, bad: $bad, ms_sum: $ms_sum, ms_n: $ms_n}})})' \
    <<<"$state" >"$(state_file)"
}

# Bindings decide where an account lives, so a test can place a displaced account
# on another tunnel without running a rotation first.
seed_binding() {
  local name="$1" host="$2" state='{}'
  mkdir -p "$(dirname "$(state_file)")"
  [ -f "$(state_file)" ] && state="$(cat "$(state_file)")"
  jq -c --arg name "$name" --arg host "$host" \
    '.bindings[$name] = $host' <<<"$state" >"$(state_file)"
}

# A host that was just moved has to be given time before it is judged again, so a
# test can date that move instead of waiting out the real window.
seed_move() {
  local host="$1" state='{}'
  mkdir -p "$(dirname "$(state_file)")"
  [ -f "$(state_file)" ] && state="$(cat "$(state_file)")"
  jq -c --arg host "$host" --argjson now "$(date +%s)" \
    '.nodes[$host] = ((.nodes[$host] // {}) + {moved_at: $now})' <<<"$state" >"$(state_file)"
}

# The same, but measured by another custody host: the fleet knows the region and
# this host has not sampled it yet. Latency goes with the fleet samples for the
# same reason it goes with local ones.
seed_fleet_record() {
  local geo="$1" ok="$2" bad="$3" ms_sum="${4:-0}" ms_n="${5:-0}" state='{}'
  mkdir -p "$(dirname "$(state_file)")"
  [ -f "$(state_file)" ] && state="$(cat "$(state_file)")"
  jq -c --arg geo "$geo" --arg hour "$(date -u +%H)" \
    --argjson ok "$ok" --argjson bad "$bad" --argjson ms_sum "$ms_sum" --argjson ms_n "$ms_n" '
    . as $s | ($s.geo_records[$geo][$hour] // {}) as $f
    | $s | .geo_records[$geo][$hour] = ($f
        + {ok: $ok, bad: $bad, ms_sum: $ms_sum, ms_n: $ms_n})' \
    <<<"$state" >"$(state_file)"
}

# Records are never pruned, so regions that left every pool keep their hours.
# Linux refuses a single argument over 128 KiB, and the state must not become one.
seed_large_state() {
  local state='{}'
  mkdir -p "$(dirname "$(state_file)")"
  [ -f "$(state_file)" ] && state="$(cat "$(state_file)")"
  jq -c '
    {ok: 1234, bad: 1234, ms_sum: 1234567, ms_n: 1234} as $sample
    | ($sample + {hosts: ([range(1; 5) | {key: "kamino\(.)", value: $sample}] | from_entries)}) as $record
    | reduce range(0; 30) as $region (.;
        .geo_records["retired\($region).mullvad.ts.net"] =
          ([range(0; 24) | {key: tostring, value: $record}] | from_entries))' \
    <<<"$state" >"$(state_file)"
  [ "$(wc -c <"$(state_file)")" -gt 153600 ]
}

Before 'setup_egress'
After 'cleanup_egress'

egress() {
  HOME="$TEMP_EGRESS" bash "$TEMP_EGRESS/egress.sh" "$@"
}

quiet_egress() {
  HOME="$TEMP_EGRESS" bash "$TEMP_EGRESS/egress.sh" 2>/dev/null
}

auth_file() { printf '%s/.cli-proxy-api/objectstore/auths/%s' "$TEMP_EGRESS" "$1"; }
state_file() { printf '%s/.local/state/cliproxyapi/egress.json' "$TEMP_EGRESS"; }
probe_calls_raw() {
  sed -n 's/^BODY //p' "$CURL_LOG" | jq -c 'select(.url == "https://chatgpt.com/backend-api/codex/responses")'
}
probe_calls() {
  quiet_egress
  probe_calls_raw
}
sweep_probe_count() {
  probe_calls_raw | jq -s --arg port "$1" \
    'map(select((.proxy_url // "") | endswith(":" + $port))) | length'
}
sweep_probe_index_count() {
  probe_calls_raw | jq -s --arg index "$1" \
    'map(select(.auth_index == $index)) | length'
}
probe_accounts() {
  probe_calls | jq -r '"\(.proxy_url | sub(".*:"; "")) \(.header["Chatgpt-Account-Id"])"' | sort
}
probe_models() {
  probe_calls | jq -r '"\(.proxy_url | sub(".*:"; "")) \(.data | fromjson | .model)"' | sort
}
probe_call_count() {
  probe_calls | jq -s --arg port "$1" \
    'map(select((.proxy_url // "") | endswith(":" + $port))) | length'
}
probe_index_count() {
  probe_calls | jq -s --arg index "$1" \
    'map(select(.auth_index == $index)) | length'
}
reset_calls() {
  grep -A1 'reset-quota' "$CURL_LOG" | sed -n 's/^BODY //p' | jq -r '.auth_index'
}
cleared_cooldowns() {
  quiet_egress
  reset_calls
}

Describe 'rotate'
It 'moves a credential off a saturated region onto a green node'
export FAKE_OVERLOAD_PORTS=1082
When call egress
The status should be success
The stderr should include 'kamino2 overloaded'
The stderr should include 'bound codex-inkiest.json -> kamino1 (socks5://127.0.0.1:1081)'
The contents of file "$(auth_file codex-inkiest.json)" should include '"proxy_url": "socks5://127.0.0.1:1081"'
The contents of file "$(state_file)" should include '"codex-inkiest.json": "kamino1"'
End

It 'moves a credential when the state file is larger than one argument may be'
seed_large_state
export FAKE_OVERLOAD_PORTS=1082
When call egress
The status should be success
The stderr should include 'bound codex-inkiest.json -> kamino1 (socks5://127.0.0.1:1081)'
The stderr should not include 'Argument list too long'
End

It 'leaves the other credentials on their mapped nodes'
export FAKE_OVERLOAD_PORTS=1082
When call quiet_egress
The contents of file "$(auth_file codex-dosages.json)" should include '"proxy_url": "socks5://127.0.0.1:1081"'
The contents of file "$(auth_file codex-shun.json)" should include '"proxy_url": "socks5://127.0.0.1:1083"'
The contents of file "$(auth_file codex-scrappy.json)" should include '"proxy_url": "socks5://127.0.0.1:1084"'
The contents of file "$(auth_file claude-bears.json)" should include '"proxy_url": "socks5://127.0.0.1:1085"'
End

It 'asks a failed probe again before calling the node red'
export FAKE_FLAKY_PORTS=1082
When call egress
The status should be success
The stderr should include 'kamino2 healthy'
The stderr should not include 'bound '
End

It 'treats a tunnel that answers nothing as red'
export FAKE_DOWN_PORTS=1083 CLIPROXY_EGRESS_REBIND_DOWN_SECONDS=0
When call egress
The status should be success
The stderr should include 'kamino3 unreachable'
The contents of file "$(auth_file codex-shun.json)" should include '"proxy_url": "socks5://127.0.0.1:1081"'
End

It 'leaves an account on a silent tunnel during the pass that first sees it'
export FAKE_DOWN_PORTS=1083
When call egress
The status should be success
The stderr should include 'kamino3 unreachable'
The stderr should not include 'bound '
The contents of file "$(auth_file codex-shun.json)" should include '"proxy_url": "socks5://127.0.0.1:1083"'
The contents of file "$(state_file)" should include '"down_since"'
End

It 'keeps a spent account on its node, because the region is fine'
export FAKE_QUOTA_PORTS=1081
When call egress
The status should be success
The stderr should include 'kamino1 healthy'
The contents of file "$(auth_file codex-dosages.json)" should include '"proxy_url": "socks5://127.0.0.1:1081"'
The contents of file "$(state_file)" should include '"red_until": 0'
End

It 'probes each node once, with the account its mapping row owns'
When call probe_accounts
The output should equal '1081 acct-1
1082 acct-2
1083 acct-3
1084 acct-4'
The output should not include '1085'
End

It 'probes with the model the router is cooling that account on'
export FAKE_COOLDOWN_PORTS=1083
When call probe_models
The output should include '1083 gpt-6.3-astra'
The output should not include '1083 gpt-6.2-sol'
The output should not include '1081 gpt-6.3-astra'
End

It 'clears a cooldown the node has outlived'
export FAKE_COOLDOWN_PORTS=1083
When call cleared_cooldowns
The output should equal 'a3'
End

It 'moves a cooling host and clears its cooldown once a region answers'
set_pool
export FAKE_OVERLOAD_GEOS='geo1.mullvad.ts.net' FAKE_COOLDOWN_PORTS=1081
When call egress
The status should be success
The stderr should include 'kamino1 healthy on geo2.mullvad.ts.net'
The contents of file "$CURL_LOG" should include 'reset-quota'
End

It 'retries a benched account when another tunnel proves the model is served'
export FAKE_COOLDOWN_PORTS='1081 1083' FAKE_OVERLOAD_PORTS=1083
When call cleared_cooldowns
The output should include 'a1'
The output should include 'a3'
End

It 'asks a cooling region to answer more than once before calling it healthy'
export FAKE_COOLDOWN_PORTS=1082
When call probe_call_count 1082
The output should equal '3'
End

It 'probes every cooling account on a tunnel with its own model'
seed_binding codex-dosages.json kamino2
export FAKE_COOLDOWN_NAMES='codex-dosages.json=gpt-6.3-astra codex-inkiest.json=gpt-6-luna'
When call probe_models
The output should include '1082 gpt-6.3-astra'
The output should include '1082 gpt-6-luna'
The output should not include '1081 gpt-6.3-astra'
End

It 'clears each cooldown only after that account own probe passes'
seed_binding codex-dosages.json kamino2
export FAKE_COOLDOWN_NAMES='codex-dosages.json=gpt-6.3-astra codex-inkiest.json=gpt-6-luna'
When call cleared_cooldowns
The output should equal 'a1
a2'
End

It 'moves a cooling host that fails after one green probe'
set_pool
export FAKE_COOLDOWN_PORTS=1081 FAKE_DRIFT_PORTS=1081
When call egress
The status should be success
The stderr should include 'kamino1 overloaded'
The stderr should include 'kamino1 healthy on geo2.mullvad.ts.net'
End

It 'does not retry a cooling account that was refused'
set_pool
export FAKE_COOLDOWN_PORTS=1082 FAKE_FAIL_INDEXES=a2
When call probe_index_count a2
The output should equal '1'
End

# A 503 is capacity, not a spent plan: while another account serves the model on
# this tunnel the benched one can answer the next request, so it is retried now
# instead of sitting out the five-minute deadline and failing the client.
It 'retries the benched account without moving a region that still serves the model'
set_pool
export FAKE_COOLDOWN_PORTS=1081 FAKE_FAIL_INDEXES=a1
When call egress
The status should be success
The stderr should include 'kamino1 serves gpt-6.3-astra to another account'
The stderr should not include 'set kamino1 exit node'
The contents of file "$CURL_LOG" should include 'reset-quota'
The contents of file "$CURL_LOG" should include '"auth_index":"a1"'
End

It 'moves the host when no account can get the model through it'
set_pool
export FAKE_COOLDOWN_PORTS=1081 FAKE_FAIL_INDEXES='a1 a2 a3 a4'
When call egress
The status should be success
The stderr should include 'set kamino1 exit node'
End

It 'probes through the management api-call endpoint without the access token'
When call probe_calls
The output should include '"proxy_url":"socks5://127.0.0.1:1082"'
The output should include '"Authorization":"Bearer $TOKEN$"'
The output should include '"Chatgpt-Account-Id":"acct-2"'
The output should include 'max_output_tokens'
The contents of file "$CURL_LOG" should not include 'test-management-key'
The contents of file "$CURL_LOG" should not include 'secret-access-token'
End

It 'does not move a credential when every node is red'
export FAKE_OVERLOAD_PORTS='1081 1082 1083 1084'
When call egress
The status should be success
The stderr should include 'every egress node is red; leaving codex-dosages.json on kamino1'
The stderr should not include 'bound '
The contents of file "$(auth_file codex-inkiest.json)" should include '"proxy_url": "socks5://127.0.0.1:1082"'
End

It 'spreads moves across green nodes instead of piling them on one'
export FAKE_OVERLOAD_PORTS='1081 1082'
When call quiet_egress
The contents of file "$(auth_file codex-dosages.json)" should include '"proxy_url": "socks5://127.0.0.1:1083"'
The contents of file "$(auth_file codex-inkiest.json)" should include '"proxy_url": "socks5://127.0.0.1:1084"'
End

It 'puts a displaced credential back on its own tunnel once the host answers'
jq --arg proxy 'socks5://127.0.0.1:1081' '.proxy_url = $proxy' \
  "$(auth_file codex-shun.json)" >"$TEMP_EGRESS/shun.tmp" &&
  mv -f "$TEMP_EGRESS/shun.tmp" "$(auth_file codex-shun.json)"
When call egress
The status should be success
The stderr should include 'bound codex-shun.json -> kamino3 (socks5://127.0.0.1:1083)'
The stderr should not include 'bound codex-dosages.json'
The contents of file "$(auth_file codex-shun.json)" should include '"proxy_url": "socks5://127.0.0.1:1083"'
The contents of file "$(state_file)" should include '"codex-shun.json": "kamino3"'
End

It 'reclaims its own credential from a crowded tunnel even while carrying a foreign one'
jq --arg proxy 'socks5://127.0.0.1:1082' '.proxy_url = $proxy' \
  "$(auth_file codex-dosages.json)" >"$TEMP_EGRESS/dosage.tmp" &&
  mv -f "$TEMP_EGRESS/dosage.tmp" "$(auth_file codex-dosages.json)"
jq --arg proxy 'socks5://127.0.0.1:1081' '.proxy_url = $proxy' \
  "$(auth_file codex-shun.json)" >"$TEMP_EGRESS/shun.tmp" &&
  mv -f "$TEMP_EGRESS/shun.tmp" "$(auth_file codex-shun.json)"
When call egress
The status should be success
The stderr should include 'bound codex-dosages.json -> kamino1 (socks5://127.0.0.1:1081)'
The contents of file "$(auth_file codex-dosages.json)" should include '"proxy_url": "socks5://127.0.0.1:1081"'
End

It 'leaves a displaced credential alone while its own tunnel is silent'
jq --arg proxy 'socks5://127.0.0.1:1081' '.proxy_url = $proxy' \
  "$(auth_file codex-shun.json)" >"$TEMP_EGRESS/shun.tmp" &&
  mv -f "$TEMP_EGRESS/shun.tmp" "$(auth_file codex-shun.json)"
export FAKE_DOWN_PORTS=1083
When call egress
The status should be success
The stderr should not include 'bound '
The contents of file "$(auth_file codex-shun.json)" should include '"proxy_url": "socks5://127.0.0.1:1081"'
End

It 'keeps a moved credential where it is on the next run'
export FAKE_OVERLOAD_PORTS=1082
When run bash -c 'HOME="$1" bash "$1/egress.sh" >/dev/null 2>&1 && HOME="$1" bash "$1/egress.sh"' _ "$TEMP_EGRESS"
The status should be success
The stderr should include 'kamino2 overloaded'
The stderr should not include 'bound '
The contents of file "$(auth_file codex-inkiest.json)" should include '"proxy_url": "socks5://127.0.0.1:1081"'
End

It 'reports without rewriting on a dry run'
export FAKE_OVERLOAD_PORTS=1082 CLIPROXY_EGRESS_DRY_RUN=1
When call egress
The status should be success
The stderr should include 'would bind codex-inkiest.json -> kamino1'
The contents of file "$(auth_file codex-inkiest.json)" should include '"proxy_url": "socks5://127.0.0.1:1082"'
The path "$(state_file)" should not be exist
End

It 'skips a host with no codex credential'
When run bash -c 'rm -f "$1/.cli-proxy-api/objectstore/auths/codex-"*.json && HOME="$1" bash "$1/egress.sh"' _ "$TEMP_EGRESS"
The status should be success
The stderr should include 'no enabled codex credential on this host'
End
End

Describe 'geo rotation'
It 'switches a saturated host to another exit node instead of moving the account'
set_pool
export FAKE_OVERLOAD_GEOS='geo1.mullvad.ts.net'
When call egress
The status should be success
The stderr should include 'kamino1 healthy on geo2.mullvad.ts.net'
The contents of file "$SSH_LOG" should include 'kamino1 geo2.mullvad.ts.net'
The contents of file "$(auth_file codex-dosages.json)" should include '"proxy_url": "socks5://127.0.0.1:1081"'
The contents of file "$(state_file)" should include '"geo": "geo2.mullvad.ts.net"'
The contents of file "$(state_file)" should not include '"bindings"'
End

It 'returns the host to its previous exit node when the whole pool is saturated'
set_pool
export FAKE_OVERLOAD_GEOS='geo1.mullvad.ts.net geo2.mullvad.ts.net'
When call egress
The status should be success
The stderr should include 'kamino1 overloaded on geo2.mullvad.ts.net'
The stderr should include 'every egress node is red'
The contents of file "$GEO_DIR/kamino1" should equal 'geo1.mullvad.ts.net'
The contents of file "$(state_file)" should include '"geo": "geo1.mullvad.ts.net"'
The contents of file "$(auth_file codex-dosages.json)" should include '"proxy_url": "socks5://127.0.0.1:1081"'
End

It 'holds a just-moved host on its new exit node instead of walking the pool again'
set_pool
seed_move kamino1
export FAKE_OVERLOAD_GEOS='geo1.mullvad.ts.net'
When call egress
The status should be success
The stderr should include 'kamino1 overloaded'
The contents of file "$SSH_LOG" should not include 'kamino1'
The contents of file "$GEO_DIR/kamino1" should equal 'geo1.mullvad.ts.net'
End

It 'leaves a host alone when another custody host holds its credential'
set_pool
rm -f "$(auth_file codex-inkiest.json)"
export FAKE_OVERLOAD_GEOS='geo1.mullvad.ts.net'
When call egress
The status should be success
The stderr should include 'kamino2 overloaded'
The contents of file "$SSH_LOG" should not include 'kamino2'
The contents of file "$GEO_DIR/kamino2" should equal 'geo1.mullvad.ts.net'
End

It 'reports the switch without calling the host on a dry run'
set_pool
export FAKE_OVERLOAD_GEOS='geo1.mullvad.ts.net' CLIPROXY_EGRESS_DRY_RUN=1
When call egress
The status should be success
The stderr should include 'would set kamino1 exit node -> geo2.mullvad.ts.net'
The contents of file "$SSH_LOG" should not include 'kamino1'
The path "$(state_file)" should not be exist
End

It 'restores the baseline exit node on reset'
set_pool
export FAKE_OVERLOAD_GEOS='geo1.mullvad.ts.net'
When run bash -c 'HOME="$1" bash "$1/egress.sh" >/dev/null 2>&1; HOME="$1" bash "$1/egress.sh" reset' _ "$TEMP_EGRESS"
The status should be success
The stderr should include 'set kamino1 exit node -> geo1.mullvad.ts.net'
The contents of file "$GEO_DIR/kamino1" should equal 'geo1.mullvad.ts.net'
The contents of file "$(state_file)" should not include '"geo"'
End

It 'shows the exit node a host was moved to'
set_pool
export FAKE_OVERLOAD_GEOS='geo1.mullvad.ts.net'
When run bash -c 'HOME="$1" bash "$1/egress.sh" >/dev/null 2>&1; HOME="$1" bash "$1/egress.sh" status' _ "$TEMP_EGRESS"
The output should match pattern '*kamino1*geo2.mullvad.ts.net*'
The output should match pattern '*kamino1*codex-dosages.json*'
End

It 'prefers the region whose record at this hour is green'
set_pool geo1.mullvad.ts.net geo2.mullvad.ts.net geo3.mullvad.ts.net
seed_geo_record kamino1 geo2.mullvad.ts.net 0 3
seed_geo_record kamino1 geo3.mullvad.ts.net 3 0
export FAKE_OVERLOAD_GEOS='geo1.mullvad.ts.net geo2.mullvad.ts.net'
When call egress
The status should be success
The stderr should include 'kamino1 healthy on geo3.mullvad.ts.net'
The stderr should not include 'kamino1 overloaded on geo2.mullvad.ts.net'
End

It 'ranks regions from a state file larger than one argument may be'
set_pool geo1.mullvad.ts.net geo2.mullvad.ts.net geo3.mullvad.ts.net
seed_geo_record kamino1 geo2.mullvad.ts.net 0 3
seed_geo_record kamino1 geo3.mullvad.ts.net 3 0
seed_large_state
export FAKE_OVERLOAD_GEOS='geo1.mullvad.ts.net geo2.mullvad.ts.net'
When call egress
The status should be success
The stderr should include 'kamino1 healthy on geo3.mullvad.ts.net'
The stderr should not include 'kamino1 overloaded on geo2.mullvad.ts.net'
The stderr should not include 'Argument list too long'
End

It 'retries a fresh exit node before calling it unreachable'
set_pool
export FAKE_OVERLOAD_GEOS='geo1.mullvad.ts.net' FAKE_SETTLE_GEO='geo2.mullvad.ts.net'
When call egress
The status should be success
The stderr should include 'kamino1 healthy on geo2.mullvad.ts.net'
The contents of file "$(state_file)" should include '"geo": "geo2.mullvad.ts.net"'
End

It 'keeps the pool order until a region has enough samples at this hour'
set_pool geo1.mullvad.ts.net geo2.mullvad.ts.net geo3.mullvad.ts.net
seed_geo_record kamino1 geo2.mullvad.ts.net 1 0
seed_geo_record kamino1 geo3.mullvad.ts.net 0 1
export FAKE_OVERLOAD_GEOS='geo1.mullvad.ts.net geo3.mullvad.ts.net'
When call egress
The status should be success
The stderr should include 'kamino1 healthy on geo2.mullvad.ts.net'
The stderr should not include 'on geo3.mullvad.ts.net'
End

It 'borrows the fleet record for a host that has no samples at this hour'
set_pool geo1.mullvad.ts.net geo2.mullvad.ts.net geo3.mullvad.ts.net
seed_fleet_record geo2.mullvad.ts.net 0 3
seed_fleet_record geo3.mullvad.ts.net 3 0
export FAKE_OVERLOAD_GEOS='geo1.mullvad.ts.net'
When call egress
The status should be success
The stderr should include 'kamino1 healthy on geo3.mullvad.ts.net'
The stderr should not include 'on geo2.mullvad.ts.net'
End

It 'keeps the host own green region ahead of a faster fleet-measured one'
set_pool geo1.mullvad.ts.net geo2.mullvad.ts.net geo3.mullvad.ts.net
seed_geo_record kamino1 geo2.mullvad.ts.net 3 0 9000 3
seed_fleet_record geo3.mullvad.ts.net 3 0 500 3
export FAKE_OVERLOAD_GEOS='geo1.mullvad.ts.net'
When call egress
The status should be success
The stderr should include 'kamino1 healthy on geo2.mullvad.ts.net'
End

It 'prefers the faster region when two are equally green at this hour'
set_pool geo1.mullvad.ts.net geo2.mullvad.ts.net geo3.mullvad.ts.net
seed_geo_record kamino1 geo2.mullvad.ts.net 3 0 9000 3
seed_geo_record kamino1 geo3.mullvad.ts.net 3 0 1500 3
export FAKE_OVERLOAD_GEOS='geo1.mullvad.ts.net'
When call egress
The status should be success
The stderr should include 'kamino1 healthy on geo3.mullvad.ts.net'
End

It 'records each region outcome under the hour it happened'
set_pool
export FAKE_OVERLOAD_GEOS='geo1.mullvad.ts.net'
When call egress
The status should be success
The stderr should include 'kamino1 healthy on geo2.mullvad.ts.net'
The contents of file "$(state_file)" should include '"bad": 1'
The contents of file "$(state_file)" should include '"ok": 1'
The contents of file "$(state_file)" should include '"ms_n": 1'
End

It 'carries an older host-keyed record into the shared shape'
set_pool geo1.mullvad.ts.net geo2.mullvad.ts.net geo3.mullvad.ts.net
mkdir -p "$(dirname "$(state_file)")"
jq -n --arg hour "$(date -u +%H)" '{
  geo_stats: {kamino2: {
    "geo2.mullvad.ts.net": {($hour): {ok: 0, bad: 3}},
    "geo3.mullvad.ts.net": {($hour): {ok: 3, bad: 0}}}},
  nodes: {kamino2: {geo: "geo3.mullvad.ts.net", result: "healthy", red_until: 0}},
  bindings: {"codex-inkiest.json": "kamino2"}}' >"$(state_file)"
export FAKE_OVERLOAD_GEOS='geo1.mullvad.ts.net'
When call egress
The status should be success
The stderr should include 'kamino1 healthy on geo3.mullvad.ts.net'
The contents of file "$(state_file)" should include '"geo_records"'
The contents of file "$(state_file)" should not include '"geo_stats"'
The contents of file "$(state_file)" should include '"geo": "geo3.mullvad.ts.net"'
The contents of file "$(state_file)" should include '"codex-inkiest.json": "kamino2"'
End

It 'keeps a silent tunnel out of the region record'
set_pool
export FAKE_DOWN_PORTS=1081
When call quiet_egress
The status should be success
The contents of file "$(state_file)" should include '"geo_records"'
The contents of file "$(state_file)" should not include '"bad"'
End

It 'shows the region with the best record at this hour'
set_pool geo1.mullvad.ts.net geo2.mullvad.ts.net
seed_geo_record kamino1 geo2.mullvad.ts.net 4 0
When call egress status
The status should be success
The line 1 of output should match pattern 'NODE*PROBE*RED*GEO*HOUR*CREDENTIALS'
The output should match pattern '*kamino1*geo2 4/4*'
End
End

Describe 'status'
It 'lists every node with the credential bound to it'
When call egress status
The status should be success
The line 1 of output should match pattern 'NODE*PROBE*RED*CREDENTIALS'
The output should match pattern '*kamino1*unknown*-*codex-dosages.json*'
The output should match pattern '*kamino4*unknown*-*codex-scrappy.json*'
The output should not include 'kamino5'
End

It 'shows a move recorded by a previous run'
export FAKE_OVERLOAD_PORTS=1082
When run bash -c 'HOME="$1" bash "$1/egress.sh" >/dev/null 2>&1; HOME="$1" bash "$1/egress.sh" status' _ "$TEMP_EGRESS"
The output should match pattern '*kamino1*healthy*-*codex-dosages.json, codex-inkiest.json*'
The output should match pattern '*kamino2*healthy*-*-*'
End
End

Describe 'reset'
It 'returns every credential to its mapped node'
export FAKE_OVERLOAD_PORTS=1082
When run bash -c 'HOME="$1" bash "$1/egress.sh" >/dev/null 2>&1; HOME="$1" bash "$1/egress.sh" reset >/dev/null 2>&1' _ "$TEMP_EGRESS"
The status should be success
The contents of file "$(auth_file codex-inkiest.json)" should include '"proxy_url": "socks5://127.0.0.1:1082"'
The contents of file "$(state_file)" should include '"bindings": {}'
End

sweep_summary() {
  egress sweep >/dev/null 2>&1 || true
  printf 'resets=%s probes=%s\n' \
    "$(reset_calls | paste -sd, -)" \
    "$(probe_calls_raw | jq -s 'length')"
}
sweep_port_counts() {
  egress sweep >/dev/null 2>&1 || true
  probe_calls_raw | jq -sr \
    'group_by(.proxy_url) | map("\(.[0].proxy_url | sub(".*:"; "")):\(length)") | sort | join(" ")'
}

Describe 'sweep'
It 'clears a cooldown the model no longer refuses'
export FAKE_COOLDOWN_PORTS=1083
When call sweep_summary
The output should equal 'resets=a3 probes=1'
End

It 'leaves the cooldown in place while the region still refuses'
export FAKE_COOLDOWN_PORTS=1083
export FAKE_OVERLOAD_PORTS=1083
When call sweep_summary
The output should equal 'resets= probes=1'
End

It 'probes every cooling account once, each on its own tunnel'
export FAKE_COOLDOWN_PORTS='1081 1082 1083 1084'
When call sweep_port_counts
The output should equal '1081:1 1082:1 1083:1 1084:1'
End

It 'clears only the accounts that answered'
export FAKE_COOLDOWN_PORTS='1081 1082'
export FAKE_OVERLOAD_PORTS=1082
When call sweep_summary
The output should equal 'resets=a1 probes=2'
End

It 'reports without clearing on a dry run'
export FAKE_COOLDOWN_PORTS=1083
export CLIPROXY_EGRESS_DRY_RUN=1
When call sweep_summary
The output should equal 'resets= probes=1'
End

It 'does nothing when no account is cooling'
When call sweep_summary
The output should equal 'resets= probes=0'
End
End

It 'fails on an unknown command'
When call egress nope
The status should be failure
The stderr should include 'Usage: cliproxy-egress'
End
End
End
