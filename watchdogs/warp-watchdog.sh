#!/usr/bin/env bash
set -u

CONFIG="/etc/vps-sentry/config.env"
[ -f "$CONFIG" ] && source "$CONFIG"

TG_TOKEN="${TG_TOKEN:-}"
TG_CHAT_ID="${TG_CHAT_ID:-}"
PROXY="${WARP_PROXY:-127.0.0.1:40000}"
CONF="${WARP_CONF:-/etc/wireguard/proxy.conf}"
HOST=$(hostname -s)

ENDPOINTS=(
  "engage.cloudflareclient.com:2408"
  "162.159.192.1:2408"
  "162.159.193.10:2408"
  "162.159.195.5:500"
  "188.114.97.3:500"
  "188.114.96.3:854"
  "188.114.98.224:894"
)

send_alert() {
  local text="$1"
  [ -z "$TG_TOKEN" ] || [ -z "$TG_CHAT_ID" ] && return 0
  curl -s --max-time 10 -X POST "https://api.telegram.org/bot${TG_TOKEN}/sendMessage" \
    -d "chat_id=${TG_CHAT_ID}" \
    -d "parse_mode=HTML" \
    --data-urlencode "text=${text}" >/dev/null 2>&1
}

check_warp() {
  curl -s --max-time 5 --socks5-hostname "$PROXY" https://www.cloudflare.com/cdn-cgi/trace | grep -qE "warp=(on|plus)"
}

check_warp && exit 0
sleep 3
check_warp && exit 0

[ ! -f "$CONF" ] && exit 1

CURRENT_EP=$(grep -E '^Endpoint\s*=' "$CONF" | awk -F'=' '{print $2}' | tr -d ' ')
logger -t vps-sentry-warp "WARP check failed on $PROXY (was $CURRENT_EP). Switching Endpoint..."

for ep in "${ENDPOINTS[@]}"; do
  [ "$ep" = "$CURRENT_EP" ] && continue
  sed -i "s|^Endpoint\s*=.*|Endpoint = $ep|" "$CONF"
  systemctl restart wireproxy
  sleep 4
  if check_warp; then
    logger -t vps-sentry-warp "Switched WARP Endpoint to $ep"
    send_alert "⚠️ <b>[${HOST}] WARP endpoint switched</b>
Old: <code>${CURRENT_EP}</code>
✅ New: <code>${ep}</code>"
    exit 0
  fi
done

logger -t vps-sentry-warp "ERROR: All WARP endpoints failed!"
send_alert "🚨 <b>[${HOST}] CRITICAL: WARP failed!</b>
All 7 Cloudflare endpoints are unreachable."
exit 1