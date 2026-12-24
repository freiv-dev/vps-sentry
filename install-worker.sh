#!/usr/bin/env bash
set -euo pipefail

if [ "$(id -u)" -ne 0 ]; then
  echo "[ERROR] Please run as root (sudo ./install-worker.sh)."
  exit 1
fi

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
mkdir -p /etc/vps-sentry /usr/local/sbin /etc/systemd/journald.conf.d

echo ""
echo "=== VPS-Sentry (TunnelGuard) — WORKER Setup ==="
echo ""

read -rp "Telegram Bot Token (leave empty to skip alerts): " TG_TOKEN
read -rp "Telegram Chat ID: " TG_CHAT_ID
read -rp "External gateway IP/domain to monitor from this worker (Enter to skip): " GATEWAY_HOST
GATEWAY_PORT="443"
if [ -n "$GATEWAY_HOST" ]; then
  read -rp "External gateway port [443]: " GW_PORT_INPUT
  GATEWAY_PORT="${GW_PORT_INPUT:-443}"
fi

WARP_CONF="/etc/wireguard/proxy.conf"
WGCF_CONF="/etc/wireguard/wgcf.conf"
FRPC_SERVICE="frpc.service"
WARP_MODE="none"

# Auto-detect WARP implementation
if [ -f "$WARP_CONF" ]; then
  WARP_MODE="wireproxy"
elif systemctl list-unit-files 2>/dev/null | grep -q '^warp-svc\.service'; then
  WARP_MODE="warp-cli"
elif [ -f "$WGCF_CONF" ]; then
  WARP_MODE="wgcf"
fi

cat <<EOF > /etc/vps-sentry/config.env
ROLE="worker"
TG_TOKEN="${TG_TOKEN}"
TG_CHAT_ID="${TG_CHAT_ID}"
WARP_MODE="${WARP_MODE}"
WARP_PROXY="127.0.0.1:40000"
WARP_CONF="${WARP_CONF}"
WGCF_CONF="${WGCF_CONF}"
FRPC_SERVICE="${FRPC_SERVICE}"
GATEWAY_HOST="${GATEWAY_HOST}"
GATEWAY_PORT="${GATEWAY_PORT}"
DISK_THRESHOLD=90
EOF
chmod 600 /etc/vps-sentry/config.env

# Cap journald size to 100MB
cat <<'EOF' > /etc/systemd/journald.conf.d/size-limit.conf
[Journal]
SystemMaxUse=100M
RuntimeMaxUse=50M
EOF
systemctl restart systemd-journald 2>/dev/null || true

install_timer() {
  local name="$1"
  local interval="$2"
  local desc="$3"
  cp "${SCRIPT_DIR}/watchdogs/${name}.sh" "/usr/local/sbin/${name}.sh"
  chmod +x "/usr/local/sbin/${name}.sh"

  cat <<EOF > "/etc/systemd/system/vps-sentry-${name}.service"
[Unit]
Description=VPS-Sentry: ${desc}
After=network-online.target

[Service]
Type=oneshot
ExecStart=/usr/local/sbin/${name}.sh
EOF

  cat <<EOF > "/etc/systemd/system/vps-sentry-${name}.timer"
[Unit]
Description=Run vps-sentry-${name} every ${interval}

[Timer]
OnBootSec=1min
OnUnitActiveSec=${interval}
Unit=vps-sentry-${name}.service

[Install]
WantedBy=timers.target
EOF

  systemctl daemon-reload
  systemctl enable --now "vps-sentry-${name}.timer"
}

echo ""
INSTALLED=0
SUMMARY=()

# WARP watchdog
case "$WARP_MODE" in
  wireproxy)
    install_timer "warp-watchdog" "2min" "Cloudflare WARP (wireproxy) failover watchdog"
    INSTALLED=$((INSTALLED + 1))
    SUMMARY+=("  • warp-watchdog (every 2m): wireproxy (127.0.0.1:40000) — full 7-endpoint failover")
    ;;
  warp-cli)
    install_timer "warp-watchdog" "2min" "Cloudflare WARP (warp-svc) watchdog"
    INSTALLED=$((INSTALLED + 1))
    SUMMARY+=("  • warp-watchdog (every 2m): native warp-svc/warp-cli — reconnect & restart only (no endpoint rotation)")
    ;;
  wgcf)
    install_timer "warp-watchdog" "2min" "Cloudflare WARP (wgcf) watchdog"
    INSTALLED=$((INSTALLED + 1))
    SUMMARY+=("  • warp-watchdog (every 2m): native wg-quick@wgcf — interface check & restart")
    ;;
  *)
    echo "[SKIP] No WARP setup found (wireproxy / warp-svc / wgcf) -> skipping warp-watchdog"
    ;;
esac

# Auto-detect FRP client
if systemctl list-unit-files 2>/dev/null | grep -q "^${FRPC_SERVICE}"; then
  install_timer "frp-tunnel-watchdog" "5min" "FRP client tunnel watchdog"
  INSTALLED=$((INSTALLED + 1))
  SUMMARY+=("  • frp-tunnel-watchdog (every 5m): ${FRPC_SERVICE} health & journal errors")

  FRPC_CONF=$(systemctl cat "$FRPC_SERVICE" 2>/dev/null | grep -oE '/[^ ;"]+\.(toml|ini|yaml|json)' | head -n 1 || true)
  [ -z "$FRPC_CONF" ] && [ -f /etc/frp/frpc.toml ] && FRPC_CONF="/etc/frp/frpc.toml"
  if [ -n "$FRPC_CONF" ] && [ -f "$FRPC_CONF" ]; then
    PROXIES=$(grep -E '^\s*name\s*=' "$FRPC_CONF" | sed -E 's/.*=\s*"?([^"#]+)"?.*/\1/' | tr '\n' ' ' || true)
    if [ -n "${PROXIES// /}" ]; then
      SUMMARY+=("  • Detected frpc proxies (${FRPC_CONF}): ${PROXIES}")
    fi
  fi
else
  echo "[SKIP] ${FRPC_SERVICE} not found -> skipping frp-tunnel-watchdog"
fi

# External gateway check
if [ -n "$GATEWAY_HOST" ]; then
  install_timer "gateway-ping-watchdog" "5min" "External TCP check for gateway ${GATEWAY_HOST}:${GATEWAY_PORT}"
  INSTALLED=$((INSTALLED + 1))
  SUMMARY+=("  • gateway-ping-watchdog (every 5m): external TCP check -> ${GATEWAY_HOST}:${GATEWAY_PORT}")
fi

echo ""
echo "====================================================="
if [ "$INSTALLED" -eq 0 ]; then
  echo "[WARN] No matching services or external targets configured."
  echo "       Config saved to /etc/vps-sentry/config.env."
else
  echo "[OK] Worker setup complete (${INSTALLED} watchdog(s) enabled):"
  for line in "${SUMMARY[@]}"; do
    echo "$line"
  done
  echo ""
  systemctl list-timers 'vps-sentry-*' --no-pager
fi
echo "====================================================="