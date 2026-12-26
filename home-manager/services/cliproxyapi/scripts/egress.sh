#!/usr/bin/env bash
# Keep Codex credentials on an egress node whose region still accepts work.
#
# A saturated region answers `server_is_overloaded`, and CLIProxyAPI cannot hide
# that while every Codex credential sits on one fixed tunnel: its pre-output
# retry needs another credential to try. Regions also fill and drain with the
# hour, so a fixed city per host is not enough. Two levers, both regional:
#
# * A red host is moved to another exit node from its `exit_node` pool, which
#   keeps the account on its own tunnel. Only the custody host holding the row's
#   credential may switch it. Candidate order comes from what each region did at
#   this UTC hour, because a region's peak follows its own local day.
# * A credential whose host has no green exit node left is rebound to another
#   tunnel by rewriting `proxy_url` in its auth file. CLIProxyAPI hot-reloads
#   auth files, and a request that already started keeps the proxy it dialled,
#   so no live turn is cut.
#
# The candidate set is the mapping's `codex-` entries. Every other host carries a
# different provider's OAuth, whose egress this daemon must not move.
#
# A move is sticky: nothing returns on its own, because rebinding costs a cold
# binding and a fresh upstream session. `reset` re-derives every binding from the
# mapping and puts each host back on its baseline exit node, which is also the
# baseline start.sh stamps on a service start or a config reload.
#
# jq programs and the server-side $TOKEN$ placeholder stay single-quoted.
# shellcheck disable=SC2016
set -euo pipefail
umask 077

JQ="@jq@"
CURL="@curl@"
FLOCK="@flock@"
SSH="${CLIPROXY_EGRESS_SSH:-@ssh@}"
MAPPING_FILE="@mapping@"
DEFAULT_MANAGEMENT_URL="@management_url@"

CONFIG_DIR="${HOME}/.cli-proxy-api"
AUTH_DIR="${CLIPROXY_EGRESS_AUTH_DIR:-${CONFIG_DIR}/objectstore/auths}"
STATE_FILE="${CLIPROXY_EGRESS_STATE:-${HOME}/.local/state/cliproxyapi/egress.json}"
# start.sh stamps proxy_url through this same lock.
LOCK_FILE="${CONFIG_DIR}/proxy-url.lock"
PROBE_MODEL="${CLIPROXY_EGRESS_MODEL:-gpt-6.2-sol}"
RED_SECONDS="${CLIPROXY_EGRESS_RED_SECONDS:-900}"
# The upstream reports saturation per request, not per region: sequential calls
# from the same account seconds apart disagree, so a run of failures is what
# makes a region red, not one.
PROBE_RETRY_SECONDS="${CLIPROXY_EGRESS_RETRY_SECONDS:-3}"
PROBE_ATTEMPTS="${CLIPROXY_EGRESS_PROBE_ATTEMPTS:-3}"
# A live cooldown means real traffic is already being refused, so one more
# refusal is proof and one green ping is not: a flaky region serves a 16-token
# probe and then fails the turns it carries, which is how a host stays green
# while the client keeps reconnecting. A cooling account therefore has to pass
# this many probes in a row.
COOL_PROBE_PASSES="${CLIPROXY_EGRESS_COOL_PROBE_PASSES:-3}"
# A tunnel that answers nothing is usually being re-established rather than gone,
# so its account is left where it is until it has been silent this long.
REBIND_DOWN_SECONDS="${CLIPROXY_EGRESS_REBIND_DOWN_SECONDS:-900}"
# A region's capacity depends on the hour, so a red node is first moved to
# another exit node on the same host. The switch only takes effect once
# tailscaled has reconciled the new netmap, and probing before that measures the
# old region.
GEO_SETTLE_SECONDS="${CLIPROXY_EGRESS_GEO_SETTLE_SECONDS:-8}"
# Below this many probes for the current hour, a region's record is noise and the
# pool's own order decides.
MIN_GEO_SAMPLES="${CLIPROXY_EGRESS_MIN_GEO_SAMPLES:-3}"
# When the whole service is saturated, no city is better than the last one, so the
# walk is bounded: the record picks the order and these are the only tries.
GEO_TRIES="${CLIPROXY_EGRESS_GEO_TRIES:-2}"
# An exit-node switch changes the source address of every connection through the
# tunnel, so it drops the streams that are open on it; a long turn cannot survive
# a walk every pass. A walk therefore buys the host this much quiet after it,
# whether it found a green region or fell back to where it was.
MOVE_SETTLE_SECONDS="${CLIPROXY_EGRESS_MOVE_SETTLE_SECONDS:-1800}"
DRY_RUN="${CLIPROXY_EGRESS_DRY_RUN:-0}"
CODEX_RESPONSES_URL="https://chatgpt.com/backend-api/codex/responses"
CODEX_USER_AGENT="codex-tui/0.149.1 (Mac OS 26.5.2; arm64) iTerm.app/3.6.11 (codex-tui; 0.149.1)"

usage() {
  cat <<'EOF'
Usage: cliproxy-egress [rotate|sweep|status|reset]

  rotate  Probe every Codex egress node, move a red host to another exit node
          from its pool, then rebind any credential that still has no green node
          (default; runs from cliproxyapi-egress.timer).
  sweep   Probe each account the router is holding out of a 5xx model once and
          clear the cooldown if it answers (runs from
          cliproxyapi-egress-sweep.timer).
  status  Print each node's last probe, its exit node, the region with the best
          record at this hour and the credentials on it.
  reset   Drop every move and re-derive bindings and exit nodes from
          kamino-tunnels.json.

CLIPROXY_EGRESS_DRY_RUN=1 probes and reports without rewriting auth files.
EOF
}

die() {
  echo "cliproxy-egress: $*" >&2
  exit 1
}

env_file="${HOME}/dotfiles/.env"
if [ -f "$env_file" ]; then
  set -a
  # shellcheck source=/dev/null
  . "$env_file"
  set +a
fi

MANAGEMENT_URL="${CLIPROXY_EGRESS_URL:-$DEFAULT_MANAGEMENT_URL}"
MANAGEMENT_KEY="${CLIPROXY_MANAGEMENT_PASSWORD:-${CLIPROXY_MANAGEMENT_KEY:-}}"

# Keys go to curl through a config file descriptor, never through argv.
curl_bearer() {
  local token="${1//\\/\\\\}"
  token="${token//\"/\\\"}"
  printf 'header = "Authorization: Bearer %s"\n' "$token"
}

management() {
  local method="$1" path="$2" body="${3:-}" out
  [ -n "$MANAGEMENT_KEY" ] || die "no management key in CLIPROXY_MANAGEMENT_PASSWORD"
  if [ -n "$body" ]; then
    out="$(printf '%s' "$body" | "$CURL" -sS --fail-with-body --max-time 90 -X "$method" \
      --config <(curl_bearer "$MANAGEMENT_KEY") \
      -H 'Content-Type: application/json' --data-binary @- \
      "${MANAGEMENT_URL%/}${path}")" || {
        echo "cliproxy-egress: $method $path failed: ${out:-no response}" >&2
        return 1
      }
  else
    out="$("$CURL" -sS --fail-with-body --max-time 90 -X "$method" \
      --config <(curl_bearer "$MANAGEMENT_KEY") \
      "${MANAGEMENT_URL%/}${path}")" || {
        echo "cliproxy-egress: $method $path failed: ${out:-no response}" >&2
        return 1
      }
  fi
  printf '%s\n' "$out"
}

codex_nodes() {
  "$JQ" -c '
    def geos:
      if type == "array" then .
      elif type == "string" and . != "" then [.]
      else [] end;
    [ .[] | select(.host and .port)
      | select((.credential // "") | startswith("codex-"))
      | {host: .host, port: .port, credential: .credential,
         geos: ((.exit_node // []) | geos)} ]
    | unique_by(.host)' "$MAPPING_FILE"
}

# "healthy" when another loaded account gets the same model through this tunnel.
# A cooling account's refusal can be about that account, not the region: a plan
# that is throttled keeps returning 503 wherever it is moved, and taking that as
# regional chases a ghost and displaces accounts that were fine where they were.
region_serves() {
  local port="$1" model="$2" skip="$3" other
  other="$("$JQ" -c --arg skip "$skip" '
    (map(select(.name != $skip and ((.cooldowns // {}) | length) == 0))[0])
    // (map(select(.name != $skip))[0]) // empty' <<<"$files")"
  if [ -z "$other" ]; then
    echo unreachable
    return 0
  fi
  probe_node "socks5://127.0.0.1:${port}" "$other" "$model" 1 0 | cut -d' ' -f1
}

# Enabled Codex auth files the server has loaded, with what a probe needs.
codex_auths() {
  management GET /auth-files | "$JQ" -c '
    [ .files[]?
      | select((.disabled // false) | not)
      | select((.name // "") | startswith("codex-"))
      | {name: .name, auth_index: .auth_index,
         account_id: (.id_token.chatgpt_account_id // ""),
         cooldowns: ([.cooldowns[]? | select((.http_status // 0) >= 500
                                             and (.remaining_seconds // 0) > 0)]
                     | max_by(.remaining_seconds) // {})} ]'
}

# "<credential> <model>" for each account the router is holding out of a 5xx
# model. That cooldown is the client's own evidence that a region refused the
# model in use, which is faster and more honest than probing a model nobody is
# calling: a region can serve one model and refuse another in the same minute.
cooling_models() {
  local files="$1"
  "$JQ" -r '
    .[] | select(.cooldowns != {})
    | "\(.name) \(.cooldowns.model_key)"' <<<"$files"
}

# A cooldown outlived by a passing probe is stale router state: clearing it lets
# the account retry now instead of waiting out the deadline, which is the whole
# difference between a two-minute recovery and a five-minute one.
clear_cooldown() {
  local name="$1" files="$2" index
  index="$("$JQ" -r --arg name "$name" 'map(select(.name == $name))[0].auth_index // ""' <<<"$files")"
  [ -n "$index" ] || return 0
  management POST /reset-quota "$("$JQ" -nc --arg index "$index" '{auth_index: $index}')" >/dev/null || true
}

port_host_map() {
  codex_nodes | "$JQ" -c 'map({key: (.port | tostring), value: .host}) | from_entries'
}

is_node() {
  local host="$1" nodes="$2"
  [ -n "$host" ] || return 1
  "$JQ" -e --arg host "$host" 'any(.[]; .host == $host)' <<<"$nodes" >/dev/null
}

node_geos() {
  local host="$1" nodes="$2"
  "$JQ" -r --arg host "$host" '.[] | select(.host == $host) | .geos[]' <<<"$nodes"
}

# The exit node a host is actually on: the daemon's last choice first, then the
# mapping baseline. Empty means the host egresses directly.
node_geo() {
  local host="$1" state="$2" nodes="$3"
  local recorded
  recorded="$("$JQ" -r --arg host "$host" '.["nodes"][$host].geo // ""' <<<"$state")"
  if [ -n "$recorded" ]; then
    printf '%s' "$recorded"
    return 0
  fi
  node_geos "$host" "$nodes" | head -n 1
}

node_is_red() {
  local nodes="$1" state="$2" host="$3" now="$4"
  is_node "$host" "$nodes" || return 1
  "$JQ" -e --arg host "$host" --argjson now "$now" \
    '((.["nodes"][$host].red_until // 0) > $now)' <<<"$state" >/dev/null
}

# A region fills and drains with its own local day, so its record is kept per UTC
# hour: an average across the day would describe no hour in particular.
geo_hour() { date -u +%H; }

now_ms() {
  local stamp="${EPOCHREALTIME//[!0-9]/}"
  printf '%s' "$((10#$stamp / 1000))"
}

# One record per region and hour, shared by every custody host, with each host's
# own samples kept inside it. A city's capacity is an upstream property, so a host
# that has not tried it yet can still rank it by what the other hosts measured;
# the host's own samples win once they are thick enough to speak for themselves.
tally_geo() {
  local host="$1" geo="$2" result="$3" state="$4" ms="${5:-0}" hour key
  [ -n "$geo" ] || {
    printf '%s' "$state"
    return 0
  }
  # A tunnel that answered nothing says nothing about the region; counting it
  # would sink a city that never refused work.
  [ "$result" != "unreachable" ] || {
    printf '%s' "$state"
    return 0
  }
  hour="$(geo_hour)"
  if [ "$result" = "healthy" ]; then key=ok; else
    key=bad
    ms=0
  fi
  "$JQ" -c --arg host "$host" --arg geo "$geo" --arg hour "$hour" --arg key "$key" \
    --argjson ms "$ms" '
    . as $s
    | ($s["geo_records"][$geo][$hour] // {}) as $f
    | ($f.hosts[$host] // {}) as $h
    | ($h + {($key): (($h[$key] // 0) + 1)}) as $h2
    | ($h2 + (if $ms > 0 then
                {ms_sum: (($h.ms_sum // 0) + $ms), ms_n: (($h.ms_n // 0) + 1)}
              else {} end)) as $h3
    | ($f + {($key): (($f[$key] // 0) + 1)}) as $f2
    | ($f2 + {hosts: (($f.hosts // {}) + {($host): $h3})}) as $f3
    | ($f3 + (if $ms > 0 then
                {ms_sum: (($f.ms_sum // 0) + $ms), ms_n: (($f.ms_n // 0) + 1)}
              else {} end)) as $f4
    | $s | .["geo_records"][$geo][$hour] = $f4' <<<"$state"
}

# The pool in the order worth trying at this hour, as "<geo> <ok> <n>": a region
# this host measured green now first, then a region the fleet measured green, then
# one with no record, then one measured red. Standing comes before latency, so a
# faster peer-measured city cannot outrank the host's own green one; latency only
# breaks ties inside the same standing. The minimum sample count is what keeps a
# single bad probe from demoting a region.
geo_candidates() {
  local host="$1" state="$2" nodes="$3" hour
  hour="$(geo_hour)"
  # The record is never pruned and Linux caps one argument at 128 KiB, so the
  # state goes to jq on stdin.
  "$JQ" -r --arg host "$host" --arg hour "$hour" --argjson min "$MIN_GEO_SAMPLES" \
    --argjson nodes "$nodes" '
    (.["geo_records"] // {}) as $records
    | [ $nodes[] | select(.host == $host) | .geos[] | select(. != "") ] as $pool
    | [ range(0; $pool | length) as $i
        | $pool[$i] as $geo
        | ($records[$geo][$hour] // {}) as $f
        | ($f.hosts[$host] // {}) as $h
        | ($h.ok // 0) as $hok | ($h.bad // 0) as $hbad
        | ($f.ok // 0) as $fok | ($f.bad // 0) as $fbad
        | ([$hok, $hbad] | add) as $hn
        | ([$fok, $fbad] | add) as $fn
        | (if $hn >= $min then {ok: $hok, n: $hn, seen: $h, standing: (if $hok == 0 then 3 else 0 end)}
           elif $fn >= $min then {ok: $fok, n: $fn, seen: $f, standing: (if $fok == 0 then 3 else 1 end)}
           else {ok: 0, n: 0, seen: {}, standing: 2} end) as $pick
        | {geo: $geo, i: $i, ok: $pick.ok, n: $pick.n, standing: $pick.standing,
           ms: (if ($pick.seen.ms_n // 0) > 0
                then ($pick.seen.ms_sum / $pick.seen.ms_n) else 1e9 end),
           rate: (if $pick.n >= $min then ($pick.ok / $pick.n) else 1 end)} ]
    | sort_by([.standing, - .rate, .ms, - .n, .i])
    | .[] | "\(.geo) \(.ok) \(.n)"' <<<"$state"
}

# "<region> <ok>/<n>" for the hour, from the record geo_candidates ordered by.
geo_hour_record() {
  local host="$1" state="$2" nodes="$3" geo ok n
  read -r geo ok n <<<"$(geo_candidates "$host" "$state" "$nodes" | head -n 1)" || true
  [ -n "${geo:-}" ] || return 0
  printf '%s %s/%s' "$geo" "$ok" "$n"
}

# The exit node is a host-level setting, so only the custody host that holds the
# row's credential may change it: two custody hosts probing the same tunnel
# would otherwise overwrite each other's region choice.
set_geo() {
  local host="$1" geo="$2"
  if [ "$DRY_RUN" = "1" ]; then
    echo "would set $host exit node -> $geo" >&2
    return 0
  fi
  "$SSH" -o BatchMode=yes -o ConnectTimeout=15 "root@${host}" \
    "tailscale set --exit-node=${geo}" >/dev/null || {
      echo "cliproxy-egress: could not set $host exit node to $geo" >&2
      return 1
    }
  echo "set $host exit node -> $geo" >&2
}

# Where a credential actually egresses now: the recorded move first, then the
# tunnel its auth file names. A credential on no tunnel prints nothing.
bound_host() {
  local name="$1" state="$2" nodes="$3" proxy port map host
  host="$("$JQ" -r --arg name "$name" '.bindings[$name] // ""' <<<"$state")"
  if is_node "$host" "$nodes"; then
    printf '%s' "$host"
    return 0
  fi
  proxy="$("$JQ" -r '.proxy_url // ""' "${AUTH_DIR}/${name}" 2>/dev/null || true)"
  port="$(sed -n 's|.*127\.0\.0\.1:\([0-9][0-9]*\)$|\1|p' <<<"$proxy")"
  [ -n "$port" ] || return 0
  map="$(port_host_map)"
  "$JQ" -r --arg port "$port" '.[$port] // ""' <<<"$map"
}

# healthy: the region answered. overloaded: the region refused the work, whether
# it says so on the wire or inside the streamed body, which is where this
# endpoint reports saturation. unreachable: nothing answered through the tunnel.
# A 4xx is healthy on purpose: a spent account or a bad token says nothing about
# the region, and moving every credential off it would be wrong.
classify() {
  local code="$1" body="$2"
  case "$code" in
  '' | 0 | null) echo unreachable ;;
  5*) echo overloaded ;;
  *)
    if printf '%s' "$body" | grep -Eqi 'server_is_overloaded|currently overloaded|at capacity'; then
      echo overloaded
    else
      echo healthy
    fi
    ;;
  esac
}

# Prints "<result> <ms>": the verdict and how long the attempt took. Latency is
# only meaningful for a green region, so callers record it with healthy probes.
# The model is the one the account is being refused, so a region is judged by
# the work it actually has to carry.
probe_node() {
  local proxy="$1" auth="$2" model="${3:-$PROBE_MODEL}" passes="${4:-1}" cool="${5:-0}"
  local attempt limit result start took ms
  start=0
  ms=0
  if [ "$cool" = 1 ]; then limit="$passes"; else limit="$PROBE_ATTEMPTS"; fi
  for attempt in $(seq 1 "$limit"); do
    start="$(now_ms)"
    result="$(probe_once "$proxy" "$auth" "$model")"
    took="$(($(now_ms) - start))"
    if [ "$result" = "healthy" ]; then
      ms="$took"
      if [ "$cool" != 1 ] || [ "$attempt" -ge "$passes" ]; then
        printf 'healthy %s' "$ms"
        return 0
      fi
    elif [ "$cool" = 1 ]; then
      # Already cooling, so this refusal is the second opinion: stop here rather
      # than spend the retries that exist to forgive a one-off error.
      printf '%s %s' "$result" "$took"
      return 0
    fi
    if [ "$attempt" -lt "$limit" ]; then
      sleep "$PROBE_RETRY_SECONDS"
    fi
  done
  printf '%s %s' "$result" "$took"
}

probe_once() {
  local proxy="$1" auth="$2" model="${3:-$PROBE_MODEL}" index account payload response code body
  index="$("$JQ" -r '.auth_index // ""' <<<"$auth")"
  account="$("$JQ" -r '.account_id // ""' <<<"$auth")"
  [ -n "$index" ] || {
    echo unreachable
    return 0
  }
  # The Codex backend rejects stream:false and a bare string input, so the probe
  # has to be a streaming Responses call. That is also why a saturated region can
  # only be seen in the body: there it arrives after a 200 has been sent.
  payload="$("$JQ" -nc \
    --arg index "$index" \
    --arg url "$CODEX_RESPONSES_URL" \
    --arg proxy "$proxy" \
    --arg model "$model" \
    --arg ua "$CODEX_USER_AGENT" \
    --arg account "$account" '
      {auth_index: $index, method: "POST", url: $url, proxy_url: $proxy,
       data: ({model: $model, stream: true, store: false, max_output_tokens: 16,
               input: [{role: "user", content: [{type: "input_text", text: "ping"}]}]} | tojson),
       header: ({"Authorization": "Bearer $TOKEN$", "Content-Type": "application/json",
                 "User-Agent": $ua, "Originator": "Codex Desktop"}
         + (if $account == "" then {} else {"Chatgpt-Account-Id": $account} end))}')"
  # Keep the body even when the management call exits non-zero: --fail-with-body
  # still prints it, and a proxy that rejected the call is not the same as a
  # region that answered badly.
  response="$(management POST /api-call "$payload" 2>/dev/null)" || true
  code="$("$JQ" -r '.status_code // 0' <<<"${response:-null}" 2>/dev/null || echo 0)"
  body="$("$JQ" -r 'if (.body | type) == "string" then .body else (.body | tostring) end' \
    <<<"${response:-null}" 2>/dev/null || true)"
  classify "$code" "$body"
}

# Records one probe outcome. down_since marks when a host first went silent, not
# when a region refused work: a silent tunnel usually refills on its own, while a
# region that answered with saturation is the reason to move the account.
record_probe() {
  local host="$1" result="$2" now="$3" state="$4" geo="${5:-}" down red
  down="$("$JQ" -r --arg host "$host" '.["nodes"][$host].down_since // 0' <<<"$state")"
  case "$result" in
  healthy)
    red=0
    down=0
    ;;
  unreachable)
    [ "$down" != "0" ] || down="$now"
    red="$((now + RED_SECONDS))"
    ;;
  *)
    down=0
    red="$((now + RED_SECONDS))"
    ;;
  esac
  "$JQ" -c --arg host "$host" --arg result "$result" --arg geo "$geo" \
    --argjson now "$now" --argjson down "$down" --argjson red "$red" '
    .["nodes"][$host] = ((.["nodes"][$host] // {})
      + {result: $result, probed_at: $now, red_until: $red, down_since: $down}
      + (if $geo == "" then {} else {geo: $geo} end))' <<<"$state"
}

load_state() {
  local state='{}'
  if [ -f "$STATE_FILE" ]; then
    state="$("$JQ" -c 'if type == "object" then . else {} end' "$STATE_FILE" 2>/dev/null || echo '{}')"
  fi
  # The record used to be keyed by custody host. Fold those samples into the
  # shared shape once, so an upgrade does not throw away the hour it learned.
  # The fold starts from the loaded object: bindings and node state have their
  # own meaning and must survive the migration.
  "$JQ" -c '
    if (.geo_records // null) == null and (.geo_stats // null) != null then
      reduce (.geo_stats | to_entries[]) as $h (.;
        reduce ($h.value | to_entries[]) as $g (.;
          reduce ($g.value | to_entries[]) as $o (.;
            (.["geo_records"][$g.key][$o.key] // {}) as $f
            | .["geo_records"][$g.key][$o.key] = {
                ok: (($f.ok // 0) + ($o.value.ok // 0)),
                bad: (($f.bad // 0) + ($o.value.bad // 0)),
                hosts: (($f.hosts // {}) + {($h.key): {
                  ok: ($o.value.ok // 0), bad: ($o.value.bad // 0)}})})))
      | del(.geo_stats)
    else . end' <<<"$state"
}

save_state() {
  local state="$1" tmp
  mkdir -p "$(dirname "$STATE_FILE")"
  tmp="${STATE_FILE}.tmp.$$"
  printf '%s\n' "$state" | "$JQ" -S '.' >"$tmp" && mv -f "$tmp" "$STATE_FILE"
}

bind_auth() {
  local name="$1" host="$2" port="$3" file="${AUTH_DIR}/${1}" proxy="socks5://127.0.0.1:${3}"
  [ -f "$file" ] || return 0
  if [ "$DRY_RUN" = "1" ]; then
    echo "would bind $name -> $host ($proxy)" >&2
    return 0
  fi
  mkdir -p "$(dirname "$LOCK_FILE")"
  (
    "$FLOCK" -w 30 200 || die "timed out waiting for $LOCK_FILE"
    local tmp="${file}.egress.$$"
    "$JQ" --arg proxy "$proxy" '.proxy_url = $proxy' "$file" >"$tmp" &&
      chmod 600 "$tmp" && mv -f "$tmp" "$file"
  ) 200>"$LOCK_FILE"
  echo "bound $name -> $host ($proxy)" >&2
}

rotate() {
  local nodes files targets probe_auth state now counts node host port credential auth result ms name current target port_of_target probed_geo candidates home cooling cooling_hosts model passes
  local cool cleared served verdict own host_cooling extra xname xmodel xauth xresult retry
  nodes="$(codex_nodes)" || die "invalid JSON in $MAPPING_FILE"
  if [ "$("$JQ" -r 'length' <<<"$nodes")" -eq 0 ]; then
    echo "no codex egress node in $MAPPING_FILE; nothing to rotate" >&2
    return 0
  fi
  if [ -z "$(disk_codex_names)" ]; then
    echo "no enabled codex credential on this host; nothing to rotate" >&2
    return 0
  fi
  files="$(codex_auths)" || die "could not list auth files"
  if [ "$("$JQ" -r 'length' <<<"$files")" -eq 0 ]; then
    echo "the server has not loaded a codex credential yet; nothing to rotate" >&2
    return 0
  fi
  probe_auth="$("$JQ" -c 'sort_by(.name)[0]' <<<"$files")"
  # A move is only ever applied to a file that exists and the server loaded.
  targets=""
  while IFS= read -r name; do
    if [ -f "${AUTH_DIR}/${name}" ]; then
      targets="${targets}${name}"$'\n'
    fi
  done <<<"$("$JQ" -r '.[].name' <<<"$files")"
  if [ -z "$targets" ]; then
    echo "no loaded codex credential has an auth file; nothing to rotate" >&2
    return 0
  fi
  state="$(load_state)"
  now="$(date +%s)"

  # A model the router is holding an account out of right now is the model to
  # judge that account's tunnel by. Cooldowns are per account and model, and a
  # tunnel can hold several cooling accounts once one was displaced onto it, so
  # they are kept per credential: each is probed with its own token and model,
  # and a cooldown is cleared only when that account's own probe passes.
  cooling="$(cooling_models "$files")"
  cooling_hosts='{}'
  while read -r name model; do
    [ -n "${model:-}" ] || continue
    current="$(bound_host "$name" "$state" "$nodes")"
    is_node "$current" "$nodes" || continue
    cooling_hosts="$("$JQ" -c --arg host "$current" --arg name "$name" --arg model "$model" \
      '.[$host] = ((.[$host] // []) + [{name: $name, model: $model}])' <<<"$cooling_hosts")"
  done <<<"$cooling"

  cleared=""
  served=""
  while IFS= read -r node; do
    host="$("$JQ" -r '.host' <<<"$node")"
    port="$("$JQ" -r '.port' <<<"$node")"
    credential="$("$JQ" -r '.credential // ""' <<<"$node")"
    host_cooling="$("$JQ" -c --arg host "$host" '.[$host] // []' <<<"$cooling_hosts")"
    # Each node is probed with the account whose mapping row owns it: that is the
    # account that would carry the traffic, and its token is the one in use.
    own="$("$JQ" -c --arg name "$credential" '[.[] | select(.name == $name)][0] // empty' <<<"$host_cooling")"
    model="$PROBE_MODEL"
    passes=1
    cool=0
    if [ -n "$own" ]; then
      model="$("$JQ" -r '.model' <<<"$own")"
      passes="$COOL_PROBE_PASSES"
      cool=1
    fi
    auth="$("$JQ" -c --arg name "$credential" 'map(select(.name == $name))[0] // empty' <<<"$files")"
    [ -n "$auth" ] || auth="$probe_auth"
    read -r result ms <<<"$(probe_node "socks5://127.0.0.1:${port}" "$auth" "$model" "$passes" "$cool")"
    [ "$result" = "healthy" ] && [ -n "$own" ] && {
      cleared="$cleared $credential"
      served="$served $model"
    }
    verdict="$result"
    if [ "$cool" = 1 ] && [ "$result" != "healthy" ]; then
      # The account is cooling, so blame the region only if another account
      # cannot get this model through the same tunnel either.
      if [ "$(region_serves "$port" "$model" "$credential")" = "healthy" ]; then
        verdict="healthy"
        # The model is being served on this tunnel right now, so this account's
        # refusal is capacity noise rather than a spent plan. Clearing the
        # cooldown lets routing retry it now; a turn that is still refused
        # re-arms the same cooldown. Without this, one overload burst benches
        # every account for the deadline and the client sees a hard 503.
        cleared="$cleared $credential"
        served="$served $model"
        printf '%s serves %s to another account\n' "$host" "$model" >&2
      fi
    fi
    # A displaced account cooling on this tunnel is judged by its own model, not
    # by whatever the host's mapped account was probed with: one model passing
    # says nothing about another one failing here.
    while IFS= read -r extra; do
      [ -n "$extra" ] || continue
      xname="$("$JQ" -r '.name' <<<"$extra")"
      xmodel="$("$JQ" -r '.model' <<<"$extra")"
      xauth="$("$JQ" -c --arg name "$xname" 'map(select(.name == $name))[0] // empty' <<<"$files")"
      [ -n "$xauth" ] || xauth="$probe_auth"
      read -r xresult _ <<<"$(probe_node "socks5://127.0.0.1:${port}" "$xauth" "$xmodel" "$COOL_PROBE_PASSES" 1)"
      printf '%s %s (%s)\n' "$host" "$xresult" "$xmodel" >&2
      if [ "$xresult" = "healthy" ]; then
        cleared="$cleared $xname"
        served="$served $xmodel"
      elif [ "$(region_serves "$port" "$xmodel" "$xname")" = "healthy" ]; then
        cleared="$cleared $xname"
        served="$served $xmodel"
        printf '%s serves %s to another account\n' "$host" "$xmodel" >&2
      elif [ "$verdict" = "healthy" ]; then
        verdict="$xresult"
      fi
    done < <("$JQ" -c --arg name "$credential" '.[] | select(.name != $name)' <<<"$host_cooling")
    probed_geo="$(node_geo "$host" "$state" "$nodes")"
    state="$(tally_geo "$host" "$probed_geo" "$verdict" "$state" "$ms")"
    state="$(record_probe "$host" "$verdict" "$now" "$state")"
    printf '%s %s\n' "$host" "$verdict" >&2
  done < <("$JQ" -c '.[]' <<<"$nodes")

  # A region's capacity depends on the hour, so a red host is first given a new
  # exit node instead of losing its account: walk the host's pool in the order its
  # regions have earned at this hour and keep the first that answers. The
  # credential stays on its own tunnel, so this costs no cold bind, and only the
  # custody host holding it makes the choice.
  while IFS= read -r node; do
    host="$("$JQ" -r '.host' <<<"$node")"
    credential="$("$JQ" -r '.credential // ""' <<<"$node")"
    [ -n "$credential" ] && [ -f "${AUTH_DIR}/${credential}" ] || continue
    node_is_red "$nodes" "$state" "$host" "$now" || continue
    # A host that was just moved is left alone until the move has had time to
    # answer; walking again on the next pass measures the netmap the previous
    # switch was still tearing down.
    "$JQ" -e --arg host "$host" --argjson now "$now" --argjson settle "$MOVE_SETTLE_SECONDS" \
      '($now - (.["nodes"][$host].moved_at // 0)) >= $settle' <<<"$state" >/dev/null || continue
    pool="$(node_geos "$host" "$nodes")"
    [ "$(printf '%s\n' "$pool" | grep -c .)" -gt 1 ] || continue
    current="$(node_geo "$host" "$state" "$nodes")"
    candidates="$(geo_candidates "$host" "$state" "$nodes" | awk -v c="$current" '$1 != c' | head -n "$GEO_TRIES")"
    auth="$("$JQ" -c --arg name "$credential" 'map(select(.name == $name))[0] // empty' <<<"$files")"
    [ -n "$auth" ] || auth="$probe_auth"
    host_cooling="$("$JQ" -c --arg host "$host" '.[$host] // []' <<<"$cooling_hosts")"
    model="$("$JQ" -r --arg name "$credential" '([.[] | select(.name == $name)][0].model) // ""' <<<"$host_cooling")"
    passes=1
    cool=0
    if [ -n "$model" ]; then
      passes="$COOL_PROBE_PASSES"
      cool=1
    else
      model="$PROBE_MODEL"
    fi
    port="$("$JQ" -r '.port' <<<"$node")"
    switched=""
    while read -r geo _ _; do
      if [ -z "$geo" ] || [ "$geo" = "$current" ]; then
        continue
      fi
      set_geo "$host" "$geo" || continue
      state="$("$JQ" -c --arg host "$host" --argjson now "$now" \
        '.["nodes"][$host] = ((.["nodes"][$host] // {}) + {moved_at: $now})' <<<"$state")"
      sleep "$GEO_SETTLE_SECONDS"
      read -r result ms <<<"$(probe_node "socks5://127.0.0.1:${port}" "$auth" "$model" "$passes" "$cool")"
      if [ "$result" = "unreachable" ]; then
        # A fresh exit node needs longer than the first probe to carry traffic:
        # until then tailscaled is still tearing the old netmap down, and calling
        # that red would move the host off a region that is already fine.
        sleep "$GEO_SETTLE_SECONDS"
        read -r result ms <<<"$(probe_node "socks5://127.0.0.1:${port}" "$auth" "$model" "$passes" "$cool")"
      fi
      state="$(tally_geo "$host" "$geo" "$result" "$state" "$ms")"
      state="$(record_probe "$host" "$result" "$now" "$state" "$geo")"
      printf '%s %s on %s\n' "$host" "$result" "$geo" >&2
      if [ "$result" = "healthy" ]; then
        switched=1
        # The move answered on this account's own cooling model, so the cooldown
        # it carries is stale now and clearing it lets routing retry at once.
        [ "$cool" = 1 ] && {
          cleared="$cleared $credential"
          served="$served $model"
        }
        break
      fi
    done <<<"$candidates"
    # No region accepted work; go back to the road the host was on, so a later
    # pass starts from the same place instead of drifting through the pool. The
    # record has to follow the revert too, or every later pass measures the host
    # as if it were somewhere it is not.
    if [ -z "$switched" ] && [ -n "$current" ]; then
      set_geo "$host" "$current" || true
      state="$("$JQ" -c --arg host "$host" --arg geo "$current" \
        '.["nodes"][$host].geo = $geo' <<<"$state")"
    fi
  done < <("$JQ" -c '.[]' <<<"$nodes")

  # A cooldown that the account's own probe has outlived is stale router state:
  # clear it so routing retries that account now instead of at the deadline.
  # An account benched on a model that another tunnel served is cleared too:
  # the refusal was this pool's capacity noise, not that plan. A retry that is
  # still refused re-arms the same cooldown, so the worst case is one extra
  # request per pass, while the alternative is every account benched at once.
  while read -r name model; do
    [ -n "${model:-}" ] || continue
    retry=0
    case " $cleared " in *" $name "*) retry=1 ;; esac
    case " $served " in *" $model "*) retry=1 ;; esac
    [ "$retry" = 1 ] && clear_cooldown "$name" "$files"
  done <<<"$cooling"

  # Current bindings come from the live auth files, so a manual proxy_url edit is
  # respected instead of being overwritten from a stale record.
  counts='{}'
  while IFS= read -r name; do
    current="$(bound_host "$name" "$state" "$nodes")"
    is_node "$current" "$nodes" || continue
    counts="$("$JQ" -c --arg host "$current" '.[$host] = ((.[$host] // 0) + 1)' <<<"$counts")"
  done < <(printf '%s' "$targets")

  while IFS= read -r name; do
    current="$(bound_host "$name" "$state" "$nodes")"
    is_node "$current" "$nodes" || continue
    # A region that answered with saturation has refused this account's work, so
    # moving it is justified. A tunnel that answered nothing is usually its own
    # netmap being rebuilt, so it has to stay silent for a while first, otherwise
    # one pass can pile every account onto whichever host happened to answer.
    "$JQ" -e --arg host "$current" --argjson now "$now" --argjson down "$REBIND_DOWN_SECONDS" '
      ((.["nodes"][$host].red_until // 0) > $now)
      and ((.["nodes"][$host].result // "") != "unreachable"
           or ($now - (.["nodes"][$host].down_since // 0)) >= $down)' <<<"$state" >/dev/null || continue
    # Least-loaded green node, never the one the credential is already on.
    target="$("$JQ" -r --argjson nodes "$nodes" --argjson counts "$counts" \
      --argjson now "$now" --arg current "$current" '
        . as $state
        | [ $nodes[].host | select(. != $current)
          | select((($state["nodes"][.].red_until) // 0) <= $now) ]
        | sort_by([ ($counts[.] // 0), . ]) | .[0] // ""' <<<"$state")"
    if [ -z "$target" ]; then
      echo "every egress node is red; leaving $name on $current" >&2
      continue
    fi
    port_of_target="$("$JQ" -r --arg host "$target" '.[] | select(.host == $host) | .port' <<<"$nodes")"
    bind_auth "$name" "$target" "$port_of_target"
    counts="$("$JQ" -c --arg from "$current" --arg to "$target" \
      '.[$from] = ((.[$from] // 1) - 1) | .[$to] = ((.[$to] // 0) + 1)' <<<"$counts")"
    state="$("$JQ" -c --arg name "$name" --arg host "$target" \
      '.["bindings"][$name] = $host' <<<"$state")"
  done < <(printf '%s' "$targets")

  # A rebind during an outage can leave one host holding two credentials and its
  # own tunnel empty, and a move is sticky, so that imbalance would outlive the
  # outage. Put a displaced credential back on its own host as soon as that host
  # answers again: four tunnels carrying one account each is the point of the
  # spread, and a crowded host serialises what should run in parallel. A host is
  # judged by whether its own credential is missing, not by its total, because a
  # mapping row can own more than one account.
  while IFS= read -r host; do
    is_node "$host" "$nodes" || continue
    "$JQ" -e --arg host "$host" --argjson now "$now" '
      (.["nodes"][$host].result // "") == "healthy"
      and ((.["nodes"][$host].red_until // 0) <= $now)' <<<"$state" >/dev/null || continue
    while IFS= read -r name; do
      home="$("$JQ" -r --arg name "$name" \
        'first(.[] | select(.credential == $name and .port)) | .host // ""' "$MAPPING_FILE")"
      [ "$home" = "$host" ] || continue
      current="$(bound_host "$name" "$state" "$nodes")"
      is_node "$current" "$nodes" || continue
      [ "$current" != "$host" ] || continue
      [ "$("$JQ" -r --arg host "$current" '.[$host] // 0' <<<"$counts")" -ge 2 ] || continue
      port="$("$JQ" -r --arg name "$name" \
        'first(.[] | select(.credential == $name and .port)) | .port // ""' "$MAPPING_FILE")"
      bind_auth "$name" "$host" "$port"
      counts="$("$JQ" -c --arg from "$current" --arg to "$host" \
        '.[$from] = ((.[$from] // 1) - 1) | .[$to] = ((.[$to] // 0) + 1)' <<<"$counts")"
      state="$("$JQ" -c --arg name "$name" --arg host "$host" \
        '.["bindings"][$name] = $host' <<<"$state")"
      break
    done < <(printf '%s' "$targets")
  done < <("$JQ" -r '.[].host' <<<"$nodes")

  state="$("$JQ" -c --argjson now "$now" '.updated_at = $now' <<<"$state")"
  [ "$DRY_RUN" = "1" ] || save_state "$state"
}

disk_codex_names() {
  local f
  for f in "$AUTH_DIR"/codex-*.json; do
    [ -f "$f" ] && basename "$f"
  done
}

# The tunnel a credential egresses now. A displaced credential's auth file was
# rewritten to its new tunnel, so the file wins over the mapping baseline.
auth_port() {
  local name="$1" proxy
  proxy="$("$JQ" -r '.proxy_url // ""' "${AUTH_DIR}/${name}" 2>/dev/null || true)"
  sed -n 's|.*127\.0\.0\.1:\([0-9][0-9]*\)$|\1|p' <<<"$proxy"
}

# The upstream hints a saturated model with a Retry-After of about five minutes,
# and the router benches every account for it. The full rotate spends longer than
# that walking hosts and regions, so a benched account can outlive the window in
# which the model was actually fine, and the client sees a hard 503 the whole
# time. One probe per cooling account closes that gap: a pass clears the cooldown
# and routing retries at once, and a refusal costs one 16-token request.
sweep() {
  local files cooling name model port auth result
  files="$(codex_auths)" || die "could not list auth files"
  cooling="$(cooling_models "$files")"
  [ -n "$cooling" ] || return 0
  while read -r name model; do
    [ -n "${name:-}" ] || continue
    port="$(auth_port "$name")"
    [ -n "$port" ] || continue
    auth="$("$JQ" -c --arg name "$name" 'map(select(.name == $name))[0] // empty' <<<"$files")"
    [ -n "$auth" ] || continue
    read -r result _ <<<"$(probe_node "socks5://127.0.0.1:${port}" "$auth" "$model" 1 1)"
    if [ "$result" = "healthy" ]; then
      if [ "$DRY_RUN" = "1" ]; then
        printf '%s %s healthy; dry run\n' "$name" "$model" >&2
      else
        clear_cooldown "$name" "$files"
        printf '%s %s healthy; cooldown cleared\n' "$name" "$model" >&2
      fi
    else
      printf '%s %s %s\n' "$name" "$model" "$result" >&2
    fi
  done <<<"$cooling"
}

status() {
  local nodes state host result probed red name place geo baseline record
  local -A placed=()
  nodes="$(codex_nodes)" || die "invalid JSON in $MAPPING_FILE"
  state="$(load_state)"
  while IFS= read -r name; do
    place="$(bound_host "$name" "$state" "$nodes")"
    [ -n "$place" ] || continue
    placed[$place]="${placed[$place]:-}${placed[$place]:+, }$name"
  done < <(disk_codex_names)
  printf '%-10s %-24s %-8s %-32s %-22s %s\n' NODE PROBE RED GEO HOUR CREDENTIALS
  while IFS= read -r host; do
    result="$("$JQ" -r --arg host "$host" '.["nodes"][$host].result // "unknown"' <<<"$state")"
    probed="$("$JQ" -r --arg host "$host" '.["nodes"][$host].probed_at // 0
      | if . == 0 then "-" else ((now - .) / 60 | floor | "\(.)m ago") end' <<<"$state")"
    red="$("$JQ" -r --arg host "$host" '.["nodes"][$host].red_until // 0
      | if . <= now then "-" else ((. - now) / 60 | floor | "\(.)m") end' <<<"$state")"
    geo="$(node_geo "$host" "$state" "$nodes")"
    baseline="$(node_geos "$host" "$nodes" | head -n 1)"
    if [ -z "$geo" ]; then
      geo="direct"
    elif [ "$geo" = "$baseline" ]; then
      geo="${geo} (baseline)"
    fi
    record="$(geo_hour_record "$host" "$state" "$nodes" | sed 's/\.mullvad\.ts\.net / /')"
    printf '%-10s %-24s %-8s %-32s %-22s %s\n' "$host" "$result $probed" "$red" "$geo" \
      "${record:--}" "${placed[$host]:--}"
  done < <("$JQ" -r '.[].host' <<<"$nodes")
}

reset() {
  local state nodes name host port credential recorded baseline
  state="$(load_state)"
  nodes="$(codex_nodes)" || die "invalid JSON in $MAPPING_FILE"
  while IFS= read -r node; do
    host="$("$JQ" -r '.host' <<<"$node")"
    credential="$("$JQ" -r '.credential // ""' <<<"$node")"
    [ -n "$credential" ] && [ -f "${AUTH_DIR}/${credential}" ] || continue
    recorded="$("$JQ" -r --arg host "$host" '.["nodes"][$host].geo // ""' <<<"$state")"
    if [ -z "$recorded" ]; then
      continue
    fi
    baseline="$(node_geos "$host" "$nodes" | head -n 1)"
    if [ "$recorded" != "$baseline" ] && [ -n "$baseline" ]; then
      set_geo "$host" "$baseline" || true
    fi
  done < <("$JQ" -c '.[]' <<<"$nodes")
  while IFS= read -r name; do
    host="$("$JQ" -r --arg name "$name" \
      'first(.[] | select(.credential == $name and .port)) | .host // ""' "$MAPPING_FILE")"
    port="$("$JQ" -r --arg name "$name" \
      'first(.[] | select(.credential == $name and .port)) | .port // ""' "$MAPPING_FILE")"
    if [ -z "$host" ]; then
      echo "skipped $name: not mapped" >&2
      continue
    fi
    bind_auth "$name" "$host" "$port"
  done < <(disk_codex_names)
  state="$("$JQ" -c '.bindings = {} | .nodes |= map_values(del(.geo))' <<<"$state")"
  [ "$DRY_RUN" = "1" ] || save_state "$state"
}

main() {
  case "${1:-rotate}" in
  rotate) rotate ;;
  sweep) sweep ;;
  status) status ;;
  reset) reset ;;
  -h | --help | help) usage ;;
  *)
    usage >&2
    exit 2
    ;;
  esac
}

main "$@"
