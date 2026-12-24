#!/usr/bin/env bash
set -euo pipefail

if [ "$(id -u)" -ne 0 ]; then
  echo "[ERROR] Please run as root (sudo ./install-gateway.sh)."
  exit 1
fi

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
mkdir -p /etc/vps-sentry /usr/local/sbin /etc/systemd/journald.conf.d

echo ""
echo "=== VPS-Sentry (TunnelGuard) — GATEWAY Setup ==="
echo ""

read -rp "Telegram Bot Token (leave empty to skip alerts): " TG_TOKEN
read -rp "Telegram Chat ID: " TG_CHAT_ID
read -rp "Optional local SOCKS5 ports for Telegram fallback (space-separated, Enter to skip): " SOCKS_PORTS

cat <<EOF > /etc/vps-sentry/config.env
ROLE="gateway"
TG_TOKEN="${TG_TOKEN}"
TG_CHAT_ID="${TG_CHAT_ID}"
FRPS_SERVICE="frps.service"
PROXY443_SERVICE="nginx.service"
SOCKS_PORTS="${SOCKS_PORTS}"
EXPECTED_TUNNEL_PORTS=""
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

# Install gateway-watchdog timer
cp "${SCRIPT_DIR}/watchdogs/gateway-watchdog.sh" "/usr/local/sbin/gateway-watchdog.sh"
chmod +x "/usr/local/sbin/gateway-watchdog.sh"

cat <<'EOF' > /etc/systemd/system/vps-sentry-gateway-watchdog.service
[Unit]
Description=VPS-Sentry: Gateway watchdog (frps, nginx, tunnel ports, disk)
After=network-online.target

[Service]
Type=oneshot
ExecStart=/usr/local/sbin/gateway-watchdog.sh
EOF

cat <<'EOF' > /etc/systemd/system/vps-sentry-gateway-watchdog.timer
[Unit]
Description=Run vps-sentry-gateway-watchdog every 2min

[Timer]
OnBootSec=1min
OnUnitActiveSec=2min
Unit=vps-sentry-gateway-watchdog.service

[Install]
WantedBy=timers.target
EOF

systemctl daemon-reload
systemctl enable --now vps-sentry-gateway-watchdog.timer

# Detect active frps tunnel ports on 127.0.0.1
DETECTED_PORTS=$(ss -tulnp 2>/dev/null | grep '"frps"' | grep -oE '127\.0\.0\.1:[0-9]+' | cut -d: -f2 | sort -nu | tr '\n' ' ' || true)

# Try to extract connected worker/proxy names from frps journal logs
WORKER_NAMES=$(journalctl -u frps.service --since "24 hours ago" --no-pager 2>/dev/null \
  | grep -oE '\[[a-zA-Z0-9._-]+\] (new proxy|client login)' \
  | sed -E 's/^\[([^]]+)\].*/\1/' \
  | sort -u | tr '\n' ' ' || true)

echo ""
echo "====================================================="
echo "[OK] Gateway setup complete!"
echo "  • gateway-watchdog (every 2m): frps, nginx TCP 443, disk >= 90%"
if [ -n "${DETECTED_PORTS// /}" ]; then
  echo "  • Detected frps local tunnel ports (127.0.0.1): ${DETECTED_PORTS}"
else
  echo "  • Detected frps local tunnel ports: none yet (will auto-capture on first run)"
fi
if [ -n "${SOCKS_PORTS// /}" ]; then
  echo "  • Telegram fallback SOCKS5 ports: ${SOCKS_PORTS}"
fi
echo ""
echo "NEXT STEP — Run worker setup on your client VPS nodes:"
if [ -n "${WORKER_NAMES// /}" ]; then
  echo "  Detected recent frps client/proxy names: ${WORKER_NAMES}"
fi
echo "  On each worker VPS, clone this repo and run:"
echo "    sudo ./install-worker.sh"
echo ""
systemctl list-timers 'vps-sentry-*' --no-pager
echo "====================================================="