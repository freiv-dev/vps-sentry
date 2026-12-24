#!/usr/bin/env bash
set -u

CONFIG="/etc/vps-sentry/config.env"
[ -f "$CONFIG" ] && source "$CONFIG"

TG_TOKEN="${TG_TOKEN:-}"
TG_CHAT_ID="${TG_CHAT_ID:-}"
WARP_MODE="${WARP_MODE:-wireproxy}"
WARP_PROXY="${WARP_PROXY:-127.0.0.1:40000}"
WARP_CONF="${WARP_CONF:-/etc/wireguard/proxy.conf}"
WGCF_CONF="${WGCF_CONF:-/etc/wireguard/wgcf.conf}"
HOST="$(hostname -s)"

send_alert() {
  local text="$1"
  [ -z "$TG_TOKEN" ] || [ -z "$TG_CHAT_ID" ] && return 0
  curl -s --max-time 10 -X POST "https://api.telegram.org/bot${TG_TOKEN}/sendMessage" \
    -d "chat_id=${TG_CHAT_ID}" \
    -d "parse_mode=HTML" \
    --data-urlencode "text=${text}" >/dev/null 2>&1 || true
}

# --- Mode 1: Native Cloudflare WARP (warp-svc / warp-cli) ---
if [ "$WARP_MODE" = "warp-cli" ]; then
  if warp-cli --accept-tos status 2>/dev/null | grep -q "Connected"; then
    exit 0
  fi
  logger -t vps-sentry-warp "Native warp-cli disconnected, attempting reconnect..."
  warp-cli --accept-tos disconnect >/dev/null 2>&1 || true
  sleep 2
  warp-cli --accept-tos connect >/dev/null 2>&1 || true
  sleep 3
  if warp-cli --accept-tos status 2>/dev/null | grep -q "Connected"; then
    send_alert "🔄 <b>[${HOST}] Native WARP (warp-cli) reconnected</b>"
  else
    systemctl restart warp-svc.service 2>/dev/null || true
    send_alert "🚨 <b>[${HOST}] Native WARP (warp-cli) failed!</b> Attempted warp-svc restart."
  fi
  exit 0
fi

# --- Mode 2: Native WireGuard (wgcf / wg-quick@wgcf) ---
if [ "$WARP_MODE" = "wgcf" ]; then
  if ip link show wgcf >/dev/null 2>&1; then
    exit 0
  fi
  logger -t vps-sentry-warp "Interface wgcf missing, restarting wg-quick@wgcf..."
  systemctl restart wg-quick@wgcf 2>/dev/null || true
  sleep 3
  if ip link show wgcf >/dev/null 2>&1; then
    send_alert "🔄 <b>[${HOST}] WARP (wgcf) interface recovered</b>"
  else
    send_alert "🚨 <b>[${HOST}] WARP (wgcf) failed to come up!</b>"
  fi
  exit 0
fi

# --- Mode 3: wireproxy (SOCKS5) with 7-endpoint failover ---
[ ! -f "$WARP_CONF" ] && exit 1

check_warp() {
  curl -s --max-time 8 --socks5-hostname "$WARP_PROXY" "https://www.cloudflare.com/cdn-cgi/trace" 2>/dev/null | grep -qE "warp=(on|plus)"
}

if check_warp; then
  exit 0
fi

ENDPOINTS=(
  "162.159.192.1:2408"
  "162.159.193.10:1701"
  "162.159.195.1:4500"
  "188.114.96.3:854"
  "188.114.97.7:942"
  "188.114.98.1:3138"
  "188.114.99.5:4198"
)

for ep in "${ENDPOINTS[@]}"; do
  sed -i -E "s|^Endpoint\s*=.*|Endpoint = ${ep}|" "$WARP_CONF"
  systemctl restart wireproxy 2>/dev/null || true
  sleep 4
  if check_warp; then
    logger -t vps-sentry-warp "WARP recovered on endpoint ${ep}"
    send_alert "🔄 <b>[${HOST}] WARP (wireproxy) failover</b>
Switched endpoint to <code>${ep}</code> and recovered."
    exit 0
  fi
done

logger -t vps-sentry-warp "CRITICAL: All WARP endpoints failed!"
send_alert "🚨 <b>[${HOST}] WARP (wireproxy) down!</b>
All 7 failover endpoints failed."