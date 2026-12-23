#!/usr/bin/env bash
set -u

CONFIG="/etc/vps-sentry/config.env"
[ -f "$CONFIG" ] && source "$CONFIG"

TG_TOKEN="${TG_TOKEN:-}"
TG_CHAT_ID="${TG_CHAT_ID:-}"
FRPS_SERVICE="${FRPS_SERVICE:-frps.service}"
PROXY443_SERVICE="${PROXY443_SERVICE:-nginx.service}"
EXPECTED_TUNNEL_PORTS="${EXPECTED_TUNNEL_PORTS:-}"
SOCKS_PORTS="${SOCKS_PORTS:-}"
DISK_THRESHOLD="${DISK_THRESHOLD:-90}"

HOST=$(hostname -s)

send_alert() {
  local text="$1"
  [ -z "$TG_TOKEN" ] || [ -z "$TG_CHAT_ID" ] && return 0

  # Try SOCKS5 cascade first (useful when Telegram API is blocked locally)
  for sport in $SOCKS_PORTS; do
    if timeout 1 bash -c "echo >/dev/tcp/127.0.0.1/${sport}" 2>/dev/null; then
      RESP=$(curl -s --max-time 8 --socks5-hostname "127.0.0.1:${sport}" \
        -X POST "https://api.telegram.org/bot${TG_TOKEN}/sendMessage" \
        -d "chat_id=${TG_CHAT_ID}" \
        -d "parse_mode=HTML" \
        --data-urlencode "text=${text}" 2>/dev/null)
      if echo "$RESP" | grep -q '"ok":true'; then
        logger -t vps-sentry-gateway "Alert sent via SOCKS port ${sport}"
        return 0
      fi
    fi
  done

  # Fallback: direct send
  curl -s --max-time 10 -X POST "https://api.telegram.org/bot${TG_TOKEN}/sendMessage" \
    -d "chat_id=${TG_CHAT_ID}" \
    -d "parse_mode=HTML" \
    --data-urlencode "text=${text}" >/dev/null 2>&1
}

# 1. Check reverse tunnel server (frps)
if ! systemctl is-active --quiet "$FRPS_SERVICE"; then
  logger -t vps-sentry-gateway "$FRPS_SERVICE down. Restarting..."
  systemctl restart "$FRPS_SERVICE"
  sleep 3
  if systemctl is-active --quiet "$FRPS_SERVICE"; then
    send_alert "🔄 <b>[${HOST}] ${FRPS_SERVICE} restarted</b>
The reverse tunnel server stopped and was recovered automatically."
  else
    send_alert "🚨 <b>[${HOST}] CRITICAL: ${FRPS_SERVICE} failed!</b>
Failed to start after restart. All tunnels are down."
    exit 1
  fi
fi

# 2. Check reverse proxy (nginx) on TCP 443
if ! systemctl is-active --quiet "$PROXY443_SERVICE" || ! timeout 4 bash -c "echo >/dev/tcp/127.0.0.1/443" 2>/dev/null; then
  logger -t vps-sentry-gateway "Proxy TCP 443 check failed. Restarting $PROXY443_SERVICE..."
  systemctl restart "$PROXY443_SERVICE"
  sleep 2
  if systemctl is-active --quiet "$PROXY443_SERVICE" && timeout 4 bash -c "echo >/dev/tcp/127.0.0.1/443" 2>/dev/null; then
    send_alert "🔄 <b>[${HOST}] ${PROXY443_SERVICE} (TCP 443) recovered</b>
Port 443 stopped responding and was restarted."
  else
    send_alert "🚨 <b>[${HOST}] CRITICAL: ${PROXY443_SERVICE} (TCP 443) down!</b>
Port 443 is unreachable even after restart."
  fi
fi

# 3. Monitor expected client tunnel ports on 127.0.0.1
PORTS_FILE="/etc/vps-sentry/expected_ports.list"
ACTIVE_PORTS=$(ss -tulnp | grep '"frps"' | grep -oE '127\.0\.0\.1:[0-9]+' | cut -d: -f2 | sort -nu)

if [ -n "$EXPECTED_TUNNEL_PORTS" ]; then
  TARGET_PORTS="$EXPECTED_TUNNEL_PORTS"
elif [ -f "$PORTS_FILE" ]; then
  TARGET_PORTS=$(cat "$PORTS_FILE")
elif [ -n "$ACTIVE_PORTS" ]; then
  mkdir -p /etc/vps-sentry
  echo "$ACTIVE_PORTS" > "$PORTS_FILE"
  TARGET_PORTS="$ACTIVE_PORTS"
fi

if [ -n "${TARGET_PORTS:-}" ]; then
  MISSING=""
  for tport in $TARGET_PORTS; do
    if ! echo "$ACTIVE_PORTS" | grep -qx "$tport"; then
      MISSING="${MISSING} ${tport}"
    fi
  done

  FLAG="/tmp/vps_sentry_missing_tunnels"
  if [ -n "$MISSING" ]; then
    if [ ! -f "$FLAG" ]; then
      touch "$FLAG"
      send_alert "⚠️ <b>[${HOST}] Client tunnel disconnected</b>
Missing local frps ports: <code>${MISSING# }</code>"
    fi
  else
    if [ -f "$FLAG" ]; then
      rm -f "$FLAG"
      send_alert "✅ <b>[${HOST}] All client tunnels are back online</b>"
    fi
  fi
fi

# 4. Check disk usage
DISK_USE=$(df / | awk 'NR==2 {gsub("%",""); print $5}')
DISK_FLAG="/tmp/vps_sentry_disk_alert"
if [ "$DISK_USE" -ge "$DISK_THRESHOLD" ]; then
  if [ ! -f "$DISK_FLAG" ]; then
    touch "$DISK_FLAG"
    send_alert "💾 <b>[${HOST}] Low disk space!</b>
Root partition usage: <b>${DISK_USE}%</b>."
  fi
else
  rm -f "$DISK_FLAG" 2>/dev/null
fi