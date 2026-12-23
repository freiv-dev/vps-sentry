#!/usr/bin/env bash
set -u

CONFIG="/etc/vps-sentry/config.env"
[ -f "$CONFIG" ] && source "$CONFIG"

TG_TOKEN="${TG_TOKEN:-}"
TG_CHAT_ID="${TG_CHAT_ID:-}"
FRPC_SERVICE="${FRPC_SERVICE:-frpc.service}"
HOST=$(hostname -s)

send_alert() {
  local text="$1"
  [ -z "$TG_TOKEN" ] || [ -z "$TG_CHAT_ID" ] && return 0
  curl -s --max-time 10 -X POST "https://api.telegram.org/bot${TG_TOKEN}/sendMessage" \
    -d "chat_id=${TG_CHAT_ID}" \
    -d "parse_mode=HTML" \
    --data-urlencode "text=${text}" >/dev/null 2>&1
}

systemctl list-unit-files | grep -q "^${FRPC_SERVICE}" || exit 0

RECENT_ERR=$(journalctl -u "$FRPC_SERVICE" --since "5 minutes ago" --no-pager 2>/dev/null \
  | grep -iE "login to server failed|connect to server error|start proxy error|broken pipe" | tail -n 1)

if ! systemctl is-active --quiet "$FRPC_SERVICE" || [ -n "$RECENT_ERR" ]; then
  logger -t vps-sentry-frpc "frpc unhealthy. Restarting ${FRPC_SERVICE}..."
  systemctl restart "$FRPC_SERVICE"
  sleep 4
  POST_ERR=$(journalctl -u "$FRPC_SERVICE" --since "10 seconds ago" --no-pager 2>/dev/null \
    | grep -iE "login to server failed|connect to server error|start proxy error")
  if systemctl is-active --quiet "$FRPC_SERVICE" && [ -z "$POST_ERR" ]; then
    send_alert "🔄 <b>[${HOST}] FRP tunnel recovered</b>
<code>${FRPC_SERVICE}</code> was restarted and reconnected."
  else
    send_alert "🚨 <b>[${HOST}] CRITICAL: FRP tunnel down!</b>
<code>${POST_ERR:-service inactive}</code>"
    exit 1
  fi
fi