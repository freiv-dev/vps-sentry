# vps-sentry (TunnelGuard)

**TunnelGuard & self-healing VPS watchdog suite** — lightweight Bash + `systemd` monitoring for reverse tunnels (`frps`/`frpc` over QUIC), Nginx stream gateways, Cloudflare WARP (`wireproxy` + `tun2socks`) endpoint failover, disk usage, and Telegram alerts.

---

## Features

- **Gateway Watchdog** (`ROLE=gateway`):
  - Monitors `frps` and `nginx` (TCP 443) and restarts them automatically on failure.
  - Tracks all expected local `127.0.0.1` tunnel ports (`expected_ports.list`, auto-captured on first run).
  - Delivers Telegram alerts via a **SOCKS5 tunnel cascade** (with direct fallback) when Telegram API is blocked on the gateway host.
  - Disk usage alerts (default `>= 90%`).
- **Worker Watchdog** (`ROLE=worker`):
  - **WARP Failover Watchdog**: checks `wireproxy` (`127.0.0.1:40000`) against Cloudflare trace and automatically rotates across 7 backup endpoints on outage.
  - **FRP Tunnel Watchdog**: monitors `frpc.service` health and recent journal errors, restarting cleanly on disconnect.
- **Journald size cap** (`SystemMaxUse=100M`) to keep small VPS disks clean.
- **Zero dependencies**: pure Bash, `curl`, `systemd`, `ss`.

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

The interactive wizard lets you pick the server role (`gateway` or `worker`), saves your Telegram Bot Token and Chat ID into `/etc/vps-sentry/config.env`, installs the watchdogs to `/usr/local/sbin/`, and enables the `systemd` timers.

---

## Managing Timers

```bash
systemctl list-timers 'vps-sentry-*' --no-pager
journalctl -t vps-sentry-gateway -n 20 --no-pager
journalctl -t vps-sentry-warp -n 20 --no-pager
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