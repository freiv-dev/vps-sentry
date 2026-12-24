#!/usr/bin/env bash
set -u

CONFIG="/etc/vps-sentry/config.env"
[ -f "$CONFIG" ] && source "$CONFIG"

TG_TOKEN="${TG_TOKEN:-}"
TG_CHAT_ID="${TG_CHAT_ID:-}"
GATEWAY_HOST="${GATEWAY_HOST:-}"
GATEWAY_PORT="${GATEWAY_PORT:-443}"
HOST="$(hostname -s)"
FLAG="/tmp/vps_sentry_gateway_down"

[ -z "$GATEWAY_HOST" ] && exit 0

send_alert() {
  local text="$1"
  [ -z "$TG_TOKEN" ] || [ -z "$TG_CHAT_ID" ] && return 0
  curl -s --max-time 10 -X POST "https://api.telegram.org/bot${TG_TOKEN}/sendMessage" \
    -d "chat_id=${TG_CHAT_ID}" \
    -d "parse_mode=HTML" \
    --data-urlencode "text=${text}" >/dev/null 2>&1 || true
}

check_tcp() {
  timeout 5 bash -c "echo >/dev/tcp/${GATEWAY_HOST}/${GATEWAY_PORT}" 2>/dev/null
}

# Double check with 5s pause to avoid false positives
if check_tcp; then
  if [ -f "$FLAG" ]; then
    rm -f "$FLAG"
    logger -t vps-sentry-gateway-ping "Gateway ${GATEWAY_HOST}:${GATEWAY_PORT} is back online"
    send_alert "✅ <b>[${HOST}] Gateway recovered</b>
External TCP check to <code>${GATEWAY_HOST}:${GATEWAY_PORT}</code> is healthy again."
  fi
  exit 0
fi

sleep 5
if check_tcp; then
  exit 0
fi

if [ ! -f "$FLAG" ]; then
  touch "$FLAG"
  logger -t vps-sentry-gateway-ping "CRITICAL: Gateway ${GATEWAY_HOST}:${GATEWAY_PORT} unreachable!"
  send_alert "🚨 <b>[${HOST}] Gateway unreachable!</b>
External TCP check to <code>${GATEWAY_HOST}:${GATEWAY_PORT}</code> failed (2 attempts)."
fi