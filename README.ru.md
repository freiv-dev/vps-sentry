# vps-sentry (TunnelGuard)

[English](README.md) | **Русский**

> **Ещё нет обратных FRP-туннелей?** Поднимите их за 2 минуты с помощью [**frp-easy**](https://github.com/freiv-dev/frp-easy/blob/main/README.ru.md).

**TunnelGuard и набор самовосстанавливающихся сторожей для VPS** — лёгкий мониторинг на чистом Bash + `systemd` (без лишних зависимостей) для обратных туннелей (`frps`/`frpc` поверх QUIC), входных шлюзов Nginx stream, Cloudflare WARP (`wireproxy`, нативный `warp-cli` или `wgcf`), свободного места на диске и Telegram-алертов с **двойным контролем (изнутри + снаружи)**.

---

## Архитектура

```text
                       [ Интернет / Клиенты ]
                                 │
                         TCP 443 │ UDP 443 (QUIC)
                                 ▼
              ┌──────────────────────────────────────┐
              │       GATEWAY VPS (install-gateway)  │
              │  • nginx (stream SNI / TCP 443)      │
              │  • frps  (локальные порты 127.0.0.1) │
              │  • gateway-watchdog.sh (каждые 2 м)  │
              └──────────────────┬───────────────────┘
                                 │
                  Обратные FRP/QUIC туннели
              (автозахват в expected_ports.list)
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
              │       Прямые TG-алерты (снаружи)          │
              └──────────────────┬────────────────────────┘
                                 ▼
                         [ Telegram Alerts ]
```

---

## Структура репозитория

```text
vps-sentry/
├── install-gateway.sh               # 1) Запускается ПЕРВЫМ на сервере frps + nginx
├── install-worker.sh                # 2) Запускается ВТОРЫМ на каждом клиенте frpc / WARP
├── config.env.example               # Шаблон общего конфига (-> /etc/vps-sentry/config.env)
├── .gitattributes                   # Принудительные переводы строк LF для Linux
├── README.md                        # Документация (English)
├── README.ru.md                     # Документация (Русский)
└── watchdogs/
    ├── gateway-watchdog.sh          # Внутренний сторож шлюза (frps, nginx, порты, диск)
    ├── gateway-ping-watchdog.sh     # Внешняя TCP-проверка с воркера -> gateway:443
    ├── warp-watchdog.sh             # wireproxy (failover 7 шлюзов), warp-cli, wgcf
    └── frp-tunnel-watchdog.sh       # Контроль frpc.service и свежих ошибок в journalctl
```

---

## Поддержка WARP (честно о возможностях)

`install-worker.sh` автоматически определяет, какой клиент Cloudflare WARP установлен на сервере:

| Режим | Как определяется | Что умеет `warp-watchdog.sh` |
| :--- | :--- | :--- |
| **`wireproxy`** | `/etc/wireguard/proxy.conf` | **Полный failover:** проверяет `127.0.0.1:40000`, сам перебирает **7 резервных шлюзов Cloudflare** и перезапускает `wireproxy`. |
| **`warp-cli`** (нативный) | `warp-svc.service` | **Только переподключение и алерт:** выполняет `warp-cli disconnect/connect` и перезапускает `warp-svc`. **Не может вручную менять IP шлюзов**, так как официальный клиент закрытый. |
| **`wgcf`** (нативный WG) | `/etc/wireguard/wgcf.conf` | **Восстановление интерфейса и алерт:** проверяет интерфейс `wgcf` и перезапускает `wg-quick@wgcf`. |

---

## Порядок установки (важно!)

Всегда устанавливайте **сначала на входной шлюз (`gateway`)**, и только потом — **на клиентские ноды (`worker`)**:

### Шаг 1. Входной шлюз (`frps` + `nginx`)
```bash
git clone [https://github.com/freiv-dev/vps-sentry.git](https://github.com/freiv-dev/vps-sentry.git)
cd vps-sentry
chmod +x install-gateway.sh install-worker.sh
sudo ./install-gateway.sh
```
В конце работы `install-gateway.sh` выводит:
* все обнаруженные активные локальные порты `frps` через `ss -tulnp`;
* недавно подключавшиеся имена клиентов/прокси из логов `frps` (если они есть);
* напоминание запустить `install-worker.sh` на каждом клиентском сервере.

### Шаг 2. Каждый клиентский VPS (`frpc` и/или WARP)
```bash
git clone [https://github.com/freiv-dev/vps-sentry.git](https://github.com/freiv-dev/vps-sentry.git)
cd vps-sentry
chmod +x install-worker.sh
sudo ./install-worker.sh
```
`install-worker.sh` сам найдёт `frpc.service`, режим WARP (`wireproxy` / `warp-cli` / `wgcf`) и при желании поставит **`gateway-ping-watchdog.sh`** для **внешнего контроля шлюза** — тогда алерт напрямую прилетит в Telegram, даже если единственный туннель или весь `gateway` полностью легли.

---

## Управление таймерами и логами

```bash
systemctl list-timers 'vps-sentry-*' --no-pager
journalctl -t vps-sentry-gateway -n 20 --no-pager
journalctl -t vps-sentry-gateway-ping -n 20 --no-pager
journalctl -t vps-sentry-warp -n 20 --no-pager
journalctl -t vps-sentry-frpc -n 20 --no-pager
```

## Лицензия
MIT

## Поддержка

Если эти скрипты сэкономили вам вечер на настройке, проект можно поддержать:

* **TON / USDT (сеть TON):** `UQCSeJuuv2aB3n6MWZhC9USzPZbLnbyqAfcpXCulJegTFqCB`
* **USDT (TRC20):** `TDdCBzxCBJFmnPZuTbLb5CJ3TVop6edtco`