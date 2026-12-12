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
DRY_RUN="${CLIPROXY_EGRESS_DRY_RUN:-0}"
CODEX_RESPONSES_URL="https://chatgpt.com/backend-api/codex/responses"
CODEX_USER_AGENT="codex-tui/0.149.1 (Mac OS 26.5.2; arm64) iTerm.app/3.6.11 (codex-tui; 0.149.1)"

usage() {
  cat <<'EOF'
Usage: cliproxy-egress [rotate|status|reset]

  rotate  Probe every Codex egress node, move a red host to another exit node
          from its pool, then rebind any credential that still has no green node
          (default; runs from cliproxyapi-egress.timer).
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

# Enabled Codex auth files the server has loaded, with what a probe needs.
codex_auths() {
  management GET /auth-files | "$JQ" -c '
    [ .files[]?
      | select((.disabled // false) | not)
      | select((.name // "") | startswith("codex-"))
      | {name: .name, auth_index: .auth_index,
         account_id: (.id_token.chatgpt_account_id // "")} ]'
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

tally_geo() {
  local host="$1" geo="$2" result="$3" state="$4" hour key
  [ -n "$geo" ] || {
    printf '%s' "$state"
    return 0
  }
  hour="$(geo_hour)"
  if [ "$result" = "healthy" ]; then key=ok; else key=bad; fi
  "$JQ" -c --arg host "$host" --arg geo "$geo" --arg hour "$hour" --arg key "$key" \
    '.["geo_stats"][$host][$geo][$hour][$key] += 1' <<<"$state"
}

# The pool in the order worth trying at this hour: a region measured green now
# first, then one with no record yet, then one measured red. The minimum sample
# count is what keeps a single bad probe from demoting a region for good.
geo_candidates() {
  local host="$1" state="$2" nodes="$3" hour
  hour="$(geo_hour)"
  "$JQ" -r --arg host "$host" --arg hour "$hour" --argjson min "$MIN_GEO_SAMPLES" \
    --argjson nodes "$nodes" --argjson state "$state" '
    ($state["geo_stats"] // {}) as $stats
    | [ $nodes[] | select(.host == $host) | .geos[] | select(. != "") ] as $pool
    | [ range(0; $pool | length) as $i
        | $pool[$i] as $geo
        | ($stats[$host][$geo][$hour] // {}) as $h
        | ($h.ok // 0) as $ok | ($h.bad // 0) as $bad
        | ($ok + $bad) as $n
        | {geo: $geo, i: $i, n: $n,
           rate: (if $n >= $min then ($ok / $n) else 1 end)} ]
    | sort_by([- (.rate), -(.n), .i]) | .[].geo' <<<"{}"
}

# "<region> <ok>/<n>" for the hour, from the same record geo_candidates reads.
geo_hour_record() {
  local host="$1" state="$2" nodes="$3" geo hour
  geo="$(geo_candidates "$host" "$state" "$nodes" | head -n 1)"
  [ -n "$geo" ] || return 0
  hour="$(geo_hour)"
  "$JQ" -r --arg host "$host" --arg geo "$geo" --arg hour "$hour" \
    '. as $s | ($s["geo_stats"][$host][$geo][$hour] // {}) as $h
     | "\($geo) \((($h.ok // 0)))/\((($h.ok // 0) + ($h.bad // 0)))"' <<<"$state"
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

probe_node() {
  local proxy="$1" auth="$2" attempt result
  for attempt in $(seq 1 "$PROBE_ATTEMPTS"); do
    result="$(probe_once "$proxy" "$auth")"
    if [ "$result" = "healthy" ]; then
      printf '%s' "$result"
      return 0
    fi
    if [ "$attempt" -lt "$PROBE_ATTEMPTS" ]; then
      sleep "$PROBE_RETRY_SECONDS"
    fi
  done
  printf '%s' "$result"
}

probe_once() {
  local proxy="$1" auth="$2" index account payload response code body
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
    --arg model "$PROBE_MODEL" \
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
  if [ -f "$STATE_FILE" ]; then
    "$JQ" -c 'if type == "object" then . else {} end' "$STATE_FILE" 2>/dev/null || echo '{}'
  else
    echo '{}'
  fi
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
  local nodes files targets probe_auth state now counts node host port credential auth result name current target port_of_target probed_geo candidates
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

  while IFS= read -r node; do
    host="$("$JQ" -r '.host' <<<"$node")"
    port="$("$JQ" -r '.port' <<<"$node")"
    credential="$("$JQ" -r '.credential // ""' <<<"$node")"
    # Each node is probed with the account whose mapping row owns it: that is the
    # account that would carry the traffic, and its token is the one in use.
    auth="$("$JQ" -c --arg name "$credential" 'map(select(.name == $name))[0] // empty' <<<"$files")"
    [ -n "$auth" ] || auth="$probe_auth"
    probed_geo="$(node_geo "$host" "$state" "$nodes")"
    result="$(probe_node "socks5://127.0.0.1:${port}" "$auth")"
    state="$(tally_geo "$host" "$probed_geo" "$result" "$state")"
    state="$(record_probe "$host" "$result" "$now" "$state")"
    printf '%s %s\n' "$host" "$result" >&2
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
    pool="$(node_geos "$host" "$nodes")"
    [ "$(printf '%s\n' "$pool" | grep -c .)" -gt 1 ] || continue
    current="$(node_geo "$host" "$state" "$nodes")"
    candidates="$(geo_candidates "$host" "$state" "$nodes" | grep -vx "$current" | head -n "$GEO_TRIES")"
    auth="$("$JQ" -c --arg name "$credential" 'map(select(.name == $name))[0] // empty' <<<"$files")"
    [ -n "$auth" ] || auth="$probe_auth"
    port="$("$JQ" -r '.port' <<<"$node")"
    switched=""
    while IFS= read -r geo; do
      if [ -z "$geo" ] || [ "$geo" = "$current" ]; then
        continue
      fi
      set_geo "$host" "$geo" || continue
      sleep "$GEO_SETTLE_SECONDS"
      result="$(probe_node "socks5://127.0.0.1:${port}" "$auth")"
      if [ "$result" = "unreachable" ]; then
        # A fresh exit node needs longer than the first probe to carry traffic:
        # until then tailscaled is still tearing the old netmap down, and calling
        # that red would move the host off a region that is already fine.
        sleep "$GEO_SETTLE_SECONDS"
        result="$(probe_node "socks5://127.0.0.1:${port}" "$auth")"
      fi
      state="$(tally_geo "$host" "$geo" "$result" "$state")"
      state="$(record_probe "$host" "$result" "$now" "$state" "$geo")"
      printf '%s %s on %s\n' "$host" "$result" "$geo" >&2
      if [ "$result" = "healthy" ]; then
        switched=1
        break
      fi
    done <<<"$candidates"
    # No region accepted work; go back to the road the host was on, so a later
    # pass starts from the same place instead of drifting through the pool.
    if [ -z "$switched" ] && [ -n "$current" ]; then
      set_geo "$host" "$current" || true
    fi
  done < <("$JQ" -c '.[]' <<<"$nodes")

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
      --argjson state "$state" --argjson now "$now" --arg current "$current" '
        [ $nodes[].host | select(. != $current)
          | select((($state["nodes"][.].red_until) // 0) <= $now) ]
        | sort_by([ ($counts[.] // 0), . ]) | .[0] // ""' <<<"{}")"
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

  state="$("$JQ" -c --argjson now "$now" '.updated_at = $now' <<<"$state")"
  [ "$DRY_RUN" = "1" ] || save_state "$state"
}

disk_codex_names() {
  local f
  for f in "$AUTH_DIR"/codex-*.json; do
    [ -f "$f" ] && basename "$f"
  done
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
