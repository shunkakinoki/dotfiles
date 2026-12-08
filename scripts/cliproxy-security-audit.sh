#!/usr/bin/env bash
# Read-only, zero-secret security audit for cliproxyapi configuration, ingress,
# and host firewall posture. Never prints secret values or mutates host state.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="${CLIPROXY_AUDIT_REPO_ROOT:-$(cd "$SCRIPT_DIR/.." && pwd)}"
ENV_FILE="${CLIPROXY_AUDIT_ENV_FILE:-${HOME}/dotfiles/.env}"
CONFIG_FILE="${CLIPROXY_AUDIT_CONFIG_FILE:-${HOME}/.cli-proxy-api/config.yaml}"
AUTH_DIR="${CLIPROXY_AUDIT_AUTH_DIR:-${HOME}/.cli-proxy-api/objectstore/auths}"
TEMPLATE_FILE="${CLIPROXY_AUDIT_TEMPLATE_FILE:-${REPO_ROOT}/config/cliproxyapi/config.template.yaml}"
TPL_FILE="${CLIPROXY_AUDIT_TPL_FILE:-${REPO_ROOT}/config/cliproxyapi/config.tpl.yaml}"
INGRESS_SCRIPT="${CLIPROXY_AUDIT_INGRESS_SCRIPT:-${REPO_ROOT}/home-manager/services/cliproxyapi/scripts/ingress.sh}"
AUDIT_OS="${CLIPROXY_AUDIT_OS:-$(uname -s)}"
UFW_CMD="${CLIPROXY_AUDIT_UFW_CMD:-ufw}"
IPTABLES_CMD="${CLIPROXY_AUDIT_IPTABLES_CMD:-iptables}"
CLIPROXY_PORT="${CLIPROXY_AUDIT_PORT:-8317}"
INTERNAL_PORTS="${CLIPROXY_AUDIT_INTERNAL_PORTS:-18317 3307 8644}"
CODEX_SNAPSHOTS_DIR="${CLIPROXY_AUDIT_CODEX_SNAPSHOTS_DIR:-${HOME}/.codex/shell_snapshots}"
PI_SESSIONS_DIR="${CLIPROXY_AUDIT_PI_SESSIONS_DIR:-${HOME}/.pi/agent/sessions}"

PASS_COUNT=0
WARN_COUNT=0
FAIL_COUNT=0
SKIP_COUNT=0
STRICT=0

print_checklist() {
  cat <<'EOF'
cliproxyapi Host Firewall & Security Checklist:
  1. File permissions: ~/dotfiles/.env and ~/.cli-proxy-api/config.yaml must be mode 600 (chmod 600).
  2. OpenRouter routing: config.template.yaml and config.tpl.yaml must enforce provider.only
     for google-ai-studio, anthropic, and openai.
  3. Public ingress: home-manager/services/cliproxyapi/scripts/ingress.sh must block
     /management.html and /v0/management* with HTTP 403.
  4. Host firewall (Linux): keep ufw or an external-interface iptables firewall chain active;
     never expose internal ports (8317, 18317, 3307, 8644) on public interfaces.
  5. Trace & snapshot hygiene: keep raw provider keys out of ~/.codex/shell_snapshots
     and ~/.pi/agent/sessions.
EOF
}

usage() {
  cat <<'EOF'
Usage: cliproxy-security-audit.sh [--strict] [--checklist] [--help]

Read-only, zero-secret security audit for cliproxyapi.

Options:
  --strict     Exit non-zero on warnings as well as failures.
  --checklist  Print the host firewall & security checklist and exit.
  --help       Show this help text.
EOF
}

for arg in "$@"; do
  case "$arg" in
  --strict)
    STRICT=1
    ;;
  --checklist)
    print_checklist
    exit 0
    ;;
  --help | -h)
    usage
    exit 0
    ;;
  *)
    printf 'Unknown argument: %s\n' "$arg" >&2
    usage >&2
    exit 2
    ;;
  esac
done

pass() {
  PASS_COUNT=$((PASS_COUNT + 1))
  printf 'PASS: %s\n' "$1"
}

warn() {
  WARN_COUNT=$((WARN_COUNT + 1))
  printf 'WARN: %s\n' "$1" >&2
}

fail() {
  FAIL_COUNT=$((FAIL_COUNT + 1))
  printf 'FAIL: %s\n' "$1" >&2
}

skip() {
  SKIP_COUNT=$((SKIP_COUNT + 1))
  printf 'SKIP: %s\n' "$1"
}

file_mode() {
  local path="$1"
  local mode=""
  if mode="$(stat -c '%a' "$path" 2>/dev/null)"; then
    printf '%s\n' "$mode"
    return 0
  fi
  if mode="$(stat -f '%Lp' "$path" 2>/dev/null)"; then
    printf '%s\n' "$mode"
    return 0
  fi
  return 1
}

check_file_permissions() {
  local label="$1"
  local path="$2"

  if [ ! -e "$path" ]; then
    skip "${label} not present (${path})"
    return 0
  fi

  local mode=""
  if ! mode="$(file_mode "$path")"; then
    fail "${label} permissions unreadable (${path})"
    return 0
  fi

  if [ "$mode" = "600" ] || [ "$mode" = "0600" ]; then
    pass "${label} permissions are 600 (${path})"
  else
    fail "${label} permissions are ${mode}, expected 600 (${path}; run: chmod 600 \"${path}\")"
  fi
}

check_provider_only_rules() {
  local label="$1"
  local path="$2"

  if [ ! -f "$path" ]; then
    fail "${label} missing (${path})"
    return 0
  fi

  local provider=""
  for provider in google-ai-studio anthropic openai; do
    if grep -Eq "^[[:space:]]*\"provider\\.only\":[[:space:]]*'\\[\"${provider}\"\\]'([[:space:]]*(#.*)?)?$" "$path"; then
      pass "${label} enforces provider.only=${provider}"
    else
      fail "${label} missing provider.only rule for ${provider} (${path})"
    fi
  done
}

check_template_hardening() {
  local label="$1"
  local path="$2"

  if [ ! -f "$path" ]; then
    fail "${label} missing (${path})"
    return 0
  fi

  if grep -Eq '^ws-auth:[[:space:]]*true([[:space:]]*(#.*)?)?$' "$path"; then
    pass "${label} enforces ws-auth=true"
  else
    fail "${label} must set ws-auth: true (${path})"
  fi

  if grep -Eq '^[[:space:]]*disable-auto-update-panel:[[:space:]]*true([[:space:]]*(#.*)?)?$' "$path"; then
    pass "${label} disables management panel auto-update"
  else
    fail "${label} must set disable-auto-update-panel: true (${path})"
  fi

  if awk '/models:[[:space:]]*&priority-free-models/{p=1; next} p && /params:/{exit} p && /name:[[:space:]]*"openrouter\/free"/{found=1} END{exit !found}' "$path"; then
    pass "${label} applies zero-price ceiling to openrouter/free"
  else
    fail "${label} missing zero-price ceiling for openrouter/free (${path})"
  fi
}

check_auth_dir_permissions() {
  local dir="$1"

  if [ ! -d "$dir" ]; then
    skip "cliproxyapi auth dir not present (${dir})"
    return 0
  fi

  local found=0
  local f=""
  local mode=""
  while IFS= read -r -d '' f; do
    found=1
    if ! mode="$(file_mode "$f")"; then
      fail "cliproxyapi auth file permissions unreadable ($(basename "$f"))"
      continue
    fi
    if [ "$mode" != "600" ] && [ "$mode" != "0600" ]; then
      fail "cliproxyapi auth file permissions are ${mode}, expected 600 ($(basename "$f"))"
    fi
  done < <(find "$dir" -maxdepth 1 -type f -name '*.json' -print0 2>/dev/null)

  if [ "$found" -eq 0 ]; then
    skip "cliproxyapi auth dir has no credential files (${dir})"
  else
    pass "cliproxyapi auth dir credential files checked (${dir})"
  fi
}

check_ingress_blocks_management() {
  local path="$1"

  if [ ! -f "$path" ]; then
    fail "ingress.sh missing (${path})"
    return 0
  fi

  local has_html=0
  local has_api=0
  local has_403=0

  if grep -Eq '^[[:space:]]*@management[[:space:]]+path([[:space:]]+[^[:space:]]+)*[[:space:]]+/management\.html([[:space:]]|$)' "$path"; then
    has_html=1
  fi
  if grep -Eq '^[[:space:]]*@management[[:space:]]+path([[:space:]]+[^[:space:]]+)*[[:space:]]+/v0/management\*([[:space:]]|$)' "$path"; then
    has_api=1
  fi
  if grep -Eq '^[[:space:]]*respond[[:space:]]+@management[[:space:]]+403([[:space:]]|$)' "$path"; then
    has_403=1
  fi

  if [ "$has_html" -eq 1 ] && [ "$has_api" -eq 1 ] && [ "$has_403" -eq 1 ]; then
    pass "ingress.sh blocks /management.html and /v0/management* with 403"
  else
    fail "ingress.sh must block /management.html and /v0/management* with 403 (${path})"
  fi
}

find_non_loopback_listeners() {
  local port="$1"
  local lines=""

  if command -v ss >/dev/null 2>&1; then
    lines="$(ss -H -ltn 2>/dev/null | awk -v p=":${port}" '
      {
        addr = $4
        if (length(addr) >= length(p) && substr(addr, length(addr) - length(p) + 1) == p) {
          host = substr(addr, 1, length(addr) - length(p))
          if (host != "127.0.0.1" && host != "[::1]" && host != "::1" && host != "localhost") {
            print addr
          }
        }
      }
    ' || true)"
  elif command -v netstat >/dev/null 2>&1; then
    lines="$(netstat -ltn 2>/dev/null | awk -v p=":${port}" '
      $1 ~ /^tcp/ {
        addr = $4
        if (length(addr) >= length(p) && substr(addr, length(addr) - length(p) + 1) == p) {
          host = substr(addr, 1, length(addr) - length(p))
          if (host != "127.0.0.1" && host != "[::1]" && host != "::1" && host != "localhost") {
            print addr
          }
        }
      }
    ' || true)"
  fi

  printf '%s\n' "$lines" | sed '/^$/d'
}

check_trace_secret_leaks() {
  local label="$1"
  local dir="$2"

  if [ ! -d "$dir" ]; then
    skip "${label} not present (${dir})"
    return 0
  fi

  local secret_regex='(sk-or-v1-[A-Za-z0-9]{16,}|sk-ant-(api|admin)[A-Za-z0-9_-]{20,}|sk-(proj|svcacct|live)-[A-Za-z0-9_-]{20,}|dp\.(st|pt|sa|ct)\.[A-Za-z0-9._-]{20,}|ghp_[A-Za-z0-9]{30,}|github_pat_[A-Za-z0-9_]{30,}|AIzaSy[A-Za-z0-9_-]{30,}|xox[baprs]-[A-Za-z0-9-]{20,}|AKIA[0-9A-Z]{16})'
  local matched_count=0
  local scanned_count=0
  local f=""
  while IFS= read -r -d '' f; do
    scanned_count=$((scanned_count + 1))
    if grep -Eq "$secret_regex" "$f" 2>/dev/null; then
      matched_count=$((matched_count + 1))
    fi
  done < <(find "$dir" -type f -print0 2>/dev/null)

  if [ "$matched_count" -gt 0 ]; then
    fail "${label} contains raw secrets in ${matched_count}/${scanned_count} files (${dir}; scrub or prune snapshots)"
  else
    pass "${label} contains no raw secrets (${scanned_count} files checked)"
  fi
}

check_iptables_firewall() {
  if ! command -v "$IPTABLES_CMD" >/dev/null 2>&1; then
    return 2
  fi

  local ipt_out=""
  local ipt_rc=0
  ipt_out="$("$IPTABLES_CMD" -S INPUT 2>&1)" || ipt_rc=$?
  if [ "$ipt_rc" -ne 0 ] || [ -z "$ipt_out" ]; then
    return 2
  fi

  if printf '%s\n' "$ipt_out" | grep -Eq '^-P[[:space:]]+INPUT[[:space:]]+(DROP|REJECT)\b'; then
    pass "iptables INPUT policy drops/rejects by default"
    return 0
  fi

  if printf '%s\n' "$ipt_out" | grep -Eqi '^-A[[:space:]]+INPUT[[:space:]]+.*-i[[:space:]]+[^[:space:]]+[[:space:]]+-j[[:space:]]+[^[:space:]]*firewall'; then
    pass "iptables external-interface firewall chain is active"
    return 0
  fi

  return 1
}

check_extra_internal_ports_exposed() {
  local fw_label="$1"
  local port=""
  local exposed=""
  local joined=""
  for port in $INTERNAL_PORTS; do
    [ "$port" = "$CLIPROXY_PORT" ] && continue
    exposed="$(find_non_loopback_listeners "$port")"
    if [ -n "$exposed" ]; then
      joined="$(printf '%s\n' "$exposed" | paste -sd ',' -)"
      warn "${fw_label} is inactive while internal port ${port} is listening on non-loopback (${joined})"
    fi
  done
}

check_linux_ufw() {
  if [ "$AUDIT_OS" != "Linux" ]; then
    skip "ufw firewall check (non-Linux host: ${AUDIT_OS})"
    return 0
  fi

  if ! command -v "$UFW_CMD" >/dev/null 2>&1; then
    local ipt_status=0
    check_iptables_firewall || ipt_status=$?
    if [ "$ipt_status" -eq 0 ]; then
      return 0
    elif [ "$ipt_status" -eq 1 ]; then
      local exposed=""
      exposed="$(find_non_loopback_listeners "$CLIPROXY_PORT")"
      if [ -n "$exposed" ]; then
        local joined=""
        joined="$(printf '%s\n' "$exposed" | paste -sd ',' -)"
        warn "iptables firewall is inactive while port ${CLIPROXY_PORT} is listening on non-loopback (${joined})"
      else
        warn "iptables INPUT policy is ACCEPT with no external-interface firewall chain"
      fi
      check_extra_internal_ports_exposed "iptables firewall"
      return 0
    fi
    skip "ufw firewall check (ufw not installed)"
    return 0
  fi

  local ufw_out=""
  local ufw_rc=0
  ufw_out="$("$UFW_CMD" status 2>&1)" || ufw_rc=$?

  if printf '%s\n' "$ufw_out" | grep -qi '^Status:[[:space:]]*active'; then
    pass "ufw is active"
    return 0
  fi

  if printf '%s\n' "$ufw_out" | grep -qi '^Status:[[:space:]]*inactive'; then
    local exposed=""
    exposed="$(find_non_loopback_listeners "$CLIPROXY_PORT")"
    if [ -n "$exposed" ]; then
      local joined=""
      joined="$(printf '%s\n' "$exposed" | paste -sd ',' -)"
      warn "ufw is inactive while port ${CLIPROXY_PORT} is listening on non-loopback (${joined})"
    else
      pass "ufw is inactive, but port ${CLIPROXY_PORT} is not listening on non-loopback"
    fi
    check_extra_internal_ports_exposed "ufw"
    return 0
  fi

  if [ "$ufw_rc" -ne 0 ]; then
    warn "could not query ufw status (run as root or with sudo to verify firewall posture)"
  else
    warn "unexpected ufw status output"
  fi
}

check_file_permissions "dotfiles .env" "$ENV_FILE"
check_file_permissions "cliproxyapi config.yaml" "$CONFIG_FILE"
check_auth_dir_permissions "$AUTH_DIR"
check_trace_secret_leaks "codex shell snapshots" "$CODEX_SNAPSHOTS_DIR"
check_trace_secret_leaks "pi agent sessions" "$PI_SESSIONS_DIR"
check_provider_only_rules "config.template.yaml" "$TEMPLATE_FILE"
check_provider_only_rules "config.tpl.yaml" "$TPL_FILE"
check_template_hardening "config.template.yaml" "$TEMPLATE_FILE"
check_template_hardening "config.tpl.yaml" "$TPL_FILE"
check_ingress_blocks_management "$INGRESS_SCRIPT"
check_linux_ufw

printf 'Summary: pass=%d warn=%d fail=%d skip=%d\n' \
  "$PASS_COUNT" "$WARN_COUNT" "$FAIL_COUNT" "$SKIP_COUNT"

if [ "$FAIL_COUNT" -gt 0 ]; then
  exit 1
fi
if [ "$STRICT" -eq 1 ] && [ "$WARN_COUNT" -gt 0 ]; then
  exit 1
fi
exit 0
