#!/usr/bin/env bash
# Serve public HTTPS ingress for cliproxy.shunkakinoki.com on beskar.
# Binds only to the host's public IPv4 so port 443 never collides with
# tailscaled on the tailnet interface.
set -euo pipefail
umask 077

HOST_NAME="${CLIPROXY_INGRESS_HOST:-cliproxy.shunkakinoki.com}"
UPSTREAM="${CLIPROXY_INGRESS_UPSTREAM:-http://127.0.0.1:8317}"
BIND_IP="${CLIPROXY_INGRESS_BIND:-}"

if [ -z "$BIND_IP" ]; then
  # shellcheck disable=SC2016
  BIND_IP="$(@ip@ -4 route get 1.1.1.1 | @awk@ '{for (i = 1; i <= NF; i++) if ($i == "src") { print $(i + 1); exit }}')"
fi

if [ -z "$BIND_IP" ]; then
  echo "cliproxyapi-ingress: could not determine public IPv4 bind address" >&2
  exit 1
fi

STATE_DIR="${CLIPROXY_INGRESS_STATE_DIR:-${XDG_STATE_HOME:-$HOME/.local/state}/cliproxyapi-ingress}"
install -d -m 700 "$STATE_DIR"
CADDYFILE="${STATE_DIR}/Caddyfile"

cat >"$CADDYFILE" <<EOF
{
	admin off
	default_bind ${BIND_IP}
}

${HOST_NAME} {
	bind ${BIND_IP}
	header {
		-Server
		Strict-Transport-Security "max-age=31536000; includeSubDomains"
		X-Content-Type-Options "nosniff"
		X-Frame-Options "DENY"
		Referrer-Policy "no-referrer"
	}
	@management path /management.html /v0/management*
	respond @management 403
	@management_ci path_regexp (?i)(^|/)(v0/management|management\.html)
	respond @management_ci 403
	reverse_proxy ${UPSTREAM} {
		flush_interval -1
		transport http {
			read_timeout 600s
			write_timeout 600s
			response_header_timeout 600s
		}
	}
}
EOF
chmod 600 "$CADDYFILE"

exec @caddy@ run --config "$CADDYFILE" --adapter caddyfile
