# ntp-watchdog

> **Language / Idioma:** **[🟢 English]** | [Português](README.md)

> **Note:** this project was developed with the help of Claude (AI). I only reviewed the code and tested it on the **MXQ PRO 4K (Allwinner H3)** box, running **kernel 3.4**, **Armbian 5.75** (**Ubuntu Xenial 16.04**). Review it before using in production.

Robust NTP synchronisation service for systems running kernel 3.4 (Allwinner H3 / Armbian).  
Replaces `systemd-timesyncd`, which does not work correctly on this kernel, using `ntpdate` with automatic network reconnection detection.

---

## Why this script?

`systemd-timesyncd` is incompatible with kernel 3.4. Solutions based on `if-up.d` only fire at the moment of connection — if the internet drops and comes back, the clock is never re-synced. This service continuously monitors connectivity and triggers synchronisation whenever the network transitions from *offline* to *online*.

---

## Requirements

- Armbian (Ubuntu/Debian) with kernel 3.4
- `ntpdate` installed (`apt install ntpdate`)
- `fake-hwclock` installed (`apt install fake-hwclock`) — recommended
- `systemd` available (default on Armbian)

---

## Files

```
ntp-watchdog.sh       # Main script
ntp-watchdog.service  # systemd unit file
install.sh            # Automated installer
```

---

## ⚠️ Prerequisite: Synchronise date and time

Before running `install.sh`, **the date and time must be correct**. `apt` will reject packages if the clock is out of sync (a common problem on systems without a battery-backed clock).

### Check current date/time
```sh
date
```

### Manually synchronise date and time (if needed)

**Option 1: Using `date` (format: MMDDhhmmYYYY)**
```sh
# Example: 15 March 2026 at 14:30
date 031514302026
```

**Option 2: Using `timedatectl` (more readable)**
```sh
# First, disable automatic NTP synchronisation to be able to set time manually
timedatectl set-ntp false

# Now you can set the date and time manually
timedatectl set-time "2026-03-15 14:30:00"
```

### Synchronise via NTP (if you have internet)
```sh
ntpdate 200.160.7.186
```

After synchronising, verify again with `date` and proceed to installation.

---

## Quick install

```sh
# 1. Copy files to the box (example via scp)
scp ntp-watchdog.sh ntp-watchdog.service install.sh root@<BOX_IP>:/tmp/

# 2. On the box, run the installer as root
cd /tmp
chmod +x install.sh
sh install.sh
```

The installer automatically:

- Copies `ntp-watchdog.sh` to `/usr/local/bin/ntp-watchdog`
- Installs the unit at `/etc/systemd/system/ntp-watchdog.service`
- Installs `ntpdate`, `fake-hwclock` and `iputils-ping` if missing
- Disables `systemd-timesyncd` (conflicts with `ntpdate` on kernel 3.4)
- Reloads systemd, enables the service at boot and (re)starts it

---

## Manual install (step by step)

If you prefer not to use the installer:

```sh
# Copy script and set permissions
cp ntp-watchdog.sh /usr/local/bin/ntp-watchdog
chmod 755 /usr/local/bin/ntp-watchdog

# Install the systemd unit
cp ntp-watchdog.service /etc/systemd/system/ntp-watchdog.service
chmod 644 /etc/systemd/system/ntp-watchdog.service

# Disable systemd-timesyncd (conflicts with ntpdate on kernel 3.4)
systemctl stop systemd-timesyncd
systemctl disable systemd-timesyncd

# Enable and start
systemctl daemon-reload
systemctl enable ntp-watchdog
systemctl restart ntp-watchdog
```

---

## Service management

```sh
# Check status
systemctl status ntp-watchdog

# Follow logs in real time
journalctl -u ntp-watchdog -f

# View sync history
journalctl -u ntp-watchdog --no-pager | grep "synced"

# Stop the service
systemctl stop ntp-watchdog

# Disable from boot (without removing)
systemctl disable ntp-watchdog

# Re-enable
systemctl enable ntp-watchdog
systemctl start ntp-watchdog
```

---

## How it works

The script runs a loop every 20 seconds:

1. Tests connectivity via `ping -c 1 -W 2` against the `pool.ntp.br` servers (`a.st1`, `b.st1`, `c.st1`)
2. On an **offline → online** transition, fires `ntpdate`
3. On failure, retries up to 3 times with a 5s delay, rotating across servers
4. If all attempts fail while the network is online, retries after 5 minutes (`FAIL_RETRY_INTERVAL`)
5. While the network stays online, re-syncs periodically every 6 hours (`RESYNC_INTERVAL`) to correct clock drift
6. After a successful sync, saves the time to `fake-hwclock` so it survives the next reboot
7. Logs all operations to standard output, captured by the systemd journal (`journalctl -u ntp-watchdog`)

> **Limitations:** network detection uses `ping` (ICMP) every `INTERVAL` seconds. An outage shorter than that interval may go unnoticed (the periodic re-sync covers this case), and networks that block ICMP but allow NTP (UDP 123) are not supported.

The process spends 99% of its time blocked in `sleep` — CPU and RAM impact is negligible.

---

## Configuration

Configuration variables are at the top of `/usr/local/bin/ntp-watchdog`:

| Variable | Default | Description |
|---|---|---|
| `NTP_SERVERS` | `pool.ntp.br` IPs | NTP server list (one per line) |
| `INTERVAL` | `20` | Seconds between connectivity checks |
| `RETRY_MAX` | `3` | `ntpdate` attempts per transition |
| `RETRY_DELAY` | `5` | Seconds between retries |
| `RESYNC_INTERVAL` | `21600` | Seconds between periodic re-syncs while online (6h) |
| `FAIL_RETRY_INTERVAL` | `300` | Seconds before retrying after a failed sync |

After editing the script, restart the service:

```sh
systemctl restart ntp-watchdog
```

---

## Timezone

The script is timezone-agnostic. `ntpdate` synchronises the kernel clock in UTC; the OS applies the timezone defined in `/etc/localtime` for display. To change the timezone:

```sh
timedatectl set-timezone America/Sao_Paulo
```

Service logs automatically reflect the active system timezone.

---

## Uninstall

```sh
systemctl stop ntp-watchdog
systemctl disable ntp-watchdog
rm /etc/systemd/system/ntp-watchdog.service
rm /usr/local/bin/ntp-watchdog
systemctl daemon-reload

# Re-enable systemd-timesyncd (optional)
systemctl enable systemd-timesyncd
systemctl start systemd-timesyncd
```

---

## NTP servers

| Hostname | IP | Operator |
|---|---|---|
| `a.st1.ntp.br` | `200.160.7.186` | NIC.br |
| `b.st1.ntp.br` | `200.189.40.8` | RNP |
| `c.st1.ntp.br` | `201.49.148.135` | Telemar |

To update the IPs, check [ntp.br](https://ntp.br/guia-linux.php) and edit the `NTP_SERVERS` variable in the script.

---

## License and contributing

Copyright © 2026 Pedro Rigolin

This program is free software: you can redistribute it and/or modify it under the terms of the [GNU General Public License](LICENSE) as published by the Free Software Foundation, either version 2 of the License, or (at your option) any later version. It is distributed **without any warranty**, without even the implied warranty of merchantability or fitness for a particular purpose.

Anyone may use it free of charge. If you distribute a modified version, it must also be licensed under the GPL, with source code available.

Contributions are welcome: open an issue or a pull request. By contributing, you agree that your contribution is licensed under the same license.
