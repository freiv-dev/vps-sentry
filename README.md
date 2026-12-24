# vps-sentry (TunnelGuard)

**English** | [Русский](README.ru.md)

> **Don't have reverse FRP tunnels yet?** Set them up in 2 minutes with [**frp-easy**](https://github.com/freiv-dev/frp-easy).


**TunnelGuard & self-healing VPS watchdog suite** — lightweight, zero-dependency Bash + `systemd` monitoring for reverse tunnels (`frps`/`frpc` over QUIC), Nginx stream gateways, Cloudflare WARP (`wireproxy`, native `warp-cli`, or `wgcf`), disk usage, and Telegram alerts with **double control (inside-out + outside-in)**.

---

## Architecture

```text
                       [ Internet / Clients ]
                                 │
                         TCP 443 │ UDP 443 (QUIC)
                                 ▼
              ┌──────────────────────────────────────┐
              │       GATEWAY VPS (install-gateway)  │
              │  • nginx (stream SNI / TCP 443)      │
              │  • frps  (127.0.0.1 tunnel ports)    │
              │  • gateway-watchdog.sh (every 2m)    │
              └──────────────────┬───────────────────┘
                                 │
                 Reverse FRP/QUIC tunnels
               (auto-captured in expected_ports.list)
                                 │
          ┌──────────────────────┼──────────────────────┐
          ▼                                             ▼
┌───────────────────────────┐               ┌───────────────────────────┐
│ WORKER #1 (install-worker)│               │ WORKER #2 (install-worker)│
│  • frpc.service           │               │  • frpc.service           │
│  • WARP (wireproxy/cli)   │               │  • WARP (wireproxy/cli)   │
│  • frp-tunnel-watchdog.sh │               │  • frp-tunnel-watchdog.sh │
│  • warp-watchdog.sh       │               │  • warp-watchdog.sh       │
│  • gateway-ping-watchdog  │               │  • gateway-ping-watchdog  │
└─────────────┬─────────────┘               └─────────────┬─────────────┘
              │         Direct TG alerts (outside-in)     │
              └──────────────────┬────────────────────────┘
                                 ▼
                         [ Telegram Alerts ]
```

---

## Repository Structure

```text
vps-sentry/
├── install-gateway.sh               # 1) Run FIRST on the frps + nginx gateway VPS
├── install-worker.sh                # 2) Run SECOND on each frpc / WARP worker VPS
├── config.env.example               # Shared config template (-> /etc/vps-sentry/config.env)
├── .gitattributes                   # Enforces LF line endings for Linux scripts
├── README.md
└── watchdogs/
    ├── gateway-watchdog.sh          # Internal gateway watchdog (frps, nginx, ports, disk)
    ├── gateway-ping-watchdog.sh     # External TCP check from worker -> gateway:443
    ├── warp-watchdog.sh             # Supports wireproxy (7-endpoint failover), warp-cli, wgcf
    └── frp-tunnel-watchdog.sh       # Monitors frpc.service & recent journalctl errors
```

---

## WARP Support (Honest Breakdown)

`install-worker.sh` automatically detects which Cloudflare WARP client is installed:

| Mode | Detection | What `warp-watchdog.sh` can do |
| :--- | :--- | :--- |
| **`wireproxy`** | `/etc/wireguard/proxy.conf` | **Full failover:** checks `127.0.0.1:40000`, automatically rotates across **7 backup Cloudflare endpoints**, and restarts `wireproxy`. |
| **`warp-cli`** (native) | `warp-svc.service` | **Reconnect & alert only:** runs `warp-cli disconnect/connect` and restarts `warp-svc` on failure. **Cannot rotate specific endpoint IPs** because the official client is closed-source. |
| **`wgcf`** (native WG) | `/etc/wireguard/wgcf.conf` | **Interface recovery & alert:** checks `wgcf` interface and restarts `wg-quick@wgcf`. |

---

## Installation Order (Important!)

Always install **gateway first**, then each **worker**:

### Step 1: Gateway VPS (runs `frps` + `nginx`)
```bash
git clone [https://github.com/freiv-dev/vps-sentry.git](https://github.com/freiv-dev/vps-sentry.git)
cd vps-sentry
chmod +x install-gateway.sh install-worker.sh
sudo ./install-gateway.sh
```
At the end of setup, `install-gateway.sh` prints:
- all active local `frps` tunnel ports detected via `ss -tulnp`;
- recently seen client/proxy names from `frps` logs (when available);
- a reminder to run `install-worker.sh` on each worker VPS.

### Step 2: Each Worker VPS (runs `frpc` and/or WARP)
```bash
git clone [https://github.com/freiv-dev/vps-sentry.git](https://github.com/freiv-dev/vps-sentry.git)
cd vps-sentry
chmod +x install-worker.sh
sudo ./install-worker.sh
```
`install-worker.sh` auto-detects `frpc.service`, WARP mode (`wireproxy` / `warp-cli` / `wgcf`), and optionally sets up **`gateway-ping-watchdog.sh`** for **outside-in** monitoring so alerts arrive in Telegram directly even if a single tunnel or the gateway goes down completely.

---

## Managing Timers & Logs

```bash
systemctl list-timers 'vps-sentry-*' --no-pager
journalctl -t vps-sentry-gateway -n 20 --no-pager
journalctl -t vps-sentry-gateway-ping -n 20 --no-pager
journalctl -t vps-sentry-warp -n 20 --no-pager
journalctl -t vps-sentry-frpc -n 20 --no-pager
```

## License
MIT

## Support

If these scripts saved you an evening of debugging, you can support the project:

* **TON / USDT (TON network):** `UQCSeJuuv2aB3n6MWZhC9USzPZbLnbyqAfcpXCulJegTFqCB`
* **USDT (TRC20):** `TDdCBzxCBJFmnPZuTbLb5CJ3TVop6edtco`