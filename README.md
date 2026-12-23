# vps-sentry (TunnelGuard)

**TunnelGuard & self-healing VPS watchdog suite** — lightweight, zero-dependency Bash + `systemd` monitoring for reverse tunnels (`frps`/`frpc` over QUIC), Nginx stream gateways, Cloudflare WARP (`wireproxy` + `tun2socks`) endpoint failover, disk usage, and Telegram alerts.

---

## Architecture

```text
                       [ Internet / Clients ]
                                 │
                         TCP 443 │ UDP 443 (QUIC)
                                 ▼
              ┌──────────────────────────────────────┐
              │       GATEWAY VPS (ROLE=gateway)     │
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
│   WORKER VPS (worker #1)  │               │   WORKER VPS (worker #2)  │
│  • frpc.service           │               │  • frpc.service           │
│  • wireproxy :40000 (WARP)│               │  • wireproxy :40000 (WARP)│
│  • frp-tunnel-watchdog.sh │               │  • frp-tunnel-watchdog.sh │
│  • warp-watchdog.sh       │               │  • warp-watchdog.sh       │
└─────────────┬─────────────┘               └─────────────┬─────────────┘
              │                                           │
              └──────────── SOCKS5 cascade ───────────────┘
                        (fallback if TG is blocked)
                                 │
                                 ▼
                         [ Telegram Alerts ]
```

---

## Repository Structure

```text
vps-sentry/
├── install.sh                       # Interactive installer + auto-detection of services
├── config.env.example               # Shared config template (-> /etc/vps-sentry/config.env)
├── .gitattributes                   # Enforces LF line endings for Linux scripts
├── README.md
└── watchdogs/
    ├── gateway-watchdog.sh          # Monitors frps, nginx (443), tunnel ports, disk + SOCKS5 TG alerts
    ├── warp-watchdog.sh             # Checks wireproxy (:40000) & rotates 7 Cloudflare WARP endpoints
    └── frp-tunnel-watchdog.sh       # Monitors frpc.service & recent journalctl errors
```

---

## Features

- **Gateway Watchdog** (`ROLE=gateway`, runs every 2 min):
  - Monitors `frps` and `nginx` (TCP 443) and restarts them automatically on failure.
  - Auto-captures all active local `127.0.0.1` `frps` tunnel ports into `expected_ports.list` on first run and alerts if any worker drops off.
  - **SOCKS5-cascade Telegram alerts:** if `api.telegram.org` is blocked on the gateway VPS itself, alerts automatically fail over through local SOCKS5 tunnel ports (`14001–14004`), with direct fallback.
  - Disk usage alerts (default `>= 90%`).
- **Worker Watchdogs** (`ROLE=worker`, **auto-detected** by `install.sh`):
  - **WARP Failover Watchdog** (every 2 min): enabled if `/etc/wireguard/proxy.conf` exists. Checks `wireproxy` (`127.0.0.1:40000`) against Cloudflare trace and automatically rotates across 7 backup endpoints on outage.
  - **FRP Tunnel Watchdog** (every 5 min): enabled if `frpc.service` exists. Monitors service health and recent `journalctl` errors (`broken pipe`, `login to server failed`, etc.), restarting cleanly on disconnect.
- **Disk hygiene:** caps `systemd-journald` size (`SystemMaxUse=100M`, `RuntimeMaxUse=50M`).
- **Zero dependencies:** pure Bash, `curl`, `systemd`, `ss`.

---

## Prerequisites

`vps-sentry` monitors and self-heals **existing** services — it does **not** install tunnels or proxies from scratch. Before running `install.sh`, make sure you already have:

- **Gateway role (`gateway`):** `frps.service` and `nginx.service` (listening on TCP 443).
- **Worker role (`worker`):** `frpc.service` and/or `wireproxy` (listening on `127.0.0.1:40000` with config at `/etc/wireguard/proxy.conf`).
- Root access (`sudo`), `systemd`, `curl`, and `ss` (`iproute2`).

---

## Quick Start

```bash
git clone [https://github.com/freiv-dev/vps-sentry.git](https://github.com/freiv-dev/vps-sentry.git)
cd vps-sentry
chmod +x install.sh
sudo ./install.sh
```

The interactive wizard lets you pick the server role (`gateway` or `worker`), saves your Telegram Bot Token and Chat ID into `/etc/vps-sentry/config.env`, auto-detects installed services, installs the watchdogs to `/usr/local/sbin/`, and enables the `systemd` timers.

---

## Managing Timers & Logs

```bash
systemctl list-timers 'vps-sentry-*' --no-pager
journalctl -t vps-sentry-gateway -n 20 --no-pager
journalctl -t vps-sentry-warp -n 20 --no-pager
journalctl -t vps-sentry-frpc -n 20 --no-pager
```

---

## Turnkey Setup & Consulting

Don't have the tunnels set up yet or want a production-ready multi-node stack deployed for you?

I offer **turnkey setup and configuration** for small teams and independent admins, including:
- Reverse **FRP / QUIC** tunnels (`frps` ↔ `frpc`) behind **Nginx stream** SNI routing (TCP + UDP)
- **Cloudflare WARP** policy routing (`wireproxy` + `tun2socks` + `warp-on`/`off`/`status`)
- Full **multi-node monitoring & Telegram alerting** (including SOCKS5 cascade for restricted networks)
- Hardened `systemd` timers, journal limits, and SSL auto-renewal

To request a setup or custom configuration, **open an issue** on GitHub with your use case.

## License
MIT