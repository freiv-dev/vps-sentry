#!/usr/bin/env bash
set -euo pipefail

if [ "$(id -u)" -ne 0 ]; then
  echo "[ERROR] Please run as root (sudo ./install.sh)."
  exit 1
fi

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
mkdir -p /etc/vps-sentry /usr/local/sbin /etc/systemd/journald.conf.d

echo ""
echo "=== VPS-Sentry (TunnelGuard) Interactive Setup ==="
echo ""
echo "Select server role:"
echo "  1) gateway  (entry VPS running frps + nginx stream)"
echo "  2) worker   (backend VPS running frpc + wireproxy/WARP)"
read -rp "Choice [2]: " ROLE_CHOICE
ROLE="worker"
[ "${ROLE_CHOICE:-2}" = "1" ] && ROLE="gateway"

read -rp "Telegram Bot Token (leave empty to skip alerts): " TG_TOKEN
read -rp "Telegram Chat ID: " TG_CHAT_ID

cat <<EOF > /etc/vps-sentry/config.env
ROLE="${ROLE}"
TG_TOKEN="${TG_TOKEN}"
TG_CHAT_ID="${TG_CHAT_ID}"
FRPS_SERVICE="frps.service"
PROXY443_SERVICE="nginx.service"
SOCKS_PORTS="14001 14002 14003 14004"
EXPECTED_TUNNEL_PORTS=""
WARP_PROXY="127.0.0.1:40000"
WARP_CONF="/etc/wireguard/proxy.conf"
FRPC_SERVICE="frpc.service"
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

if [ "$ROLE" = "gateway" ]; then
  install_timer "gateway-watchdog" "2min" "Gateway watchdog (frps, nginx, tunnel ports, disk)"
else
  install_timer "warp-watchdog" "2min" "Cloudflare WARP wireproxy failover watchdog"
  install_timer "frp-tunnel-watchdog" "5min" "FRP client tunnel watchdog"
fi

echo ""
echo "[OK] VPS-Sentry installed for role: ${ROLE}"
systemctl list-timers 'vps-sentry-*' --no-pager