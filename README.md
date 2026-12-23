# elnino-pi-sinkhole
Headless Debian CLI bootstrap for Raspberry Pi 4: Wi-Fi AP, DNS sinkhole for Sony domains, nginx host, and auto-synced BreadJS/elnino payloads.
# pi-elnino-ap

Headless Debian CLI bootstrap for Raspberry Pi 4: sets up a dedicated Wi-Fi access point, DHCP/DNS sinkhole for Sony update/telemetry domains, local `nginx` payload host, and periodic `systemd` sync for [BreadJS/elnino](https://github.com/BreadJS/elnino).

This repository is a **host/infrastructure wrapper only**. It does not contain exploit code or modify upstream payloads.

## Architecture

- **AP (`hostapd`):** Broadcasts a WPA2 network on `wlan0` (`192.168.50.1/24`), uplinked via `eth0`.
- **Firewall/NAT (`nftables`):** Masquerades `wlan0 -> eth0`, restricts inbound access to SSH on `eth0` and DHCP/DNS/HTTP on `wlan0`.
- **DNS/DHCP (`dnsmasq`):** Hands out `192.168.50.1` as gateway and DNS, sinkholes listed Sony domains to `0.0.0.0`.
- **Web Host (`nginx`):** Serves `/opt/elnino` over port `80` with `no-store` cache headers.
- **Sync (`systemd.timer`):** Runs `git fetch --depth 1` and hard-resets to upstream every 4 hours, reloading `nginx` only when `HEAD` changes.

## Quick Setup

Tested on a fresh **Debian CLI** (no desktop) install on Raspberry Pi 4 with Ethernet (`eth0`) connected.

1. Download `setup-ps5-pi.sh` to the Pi.
2. Edit the configuration block at the top of the script before running:
   - `AP_SSID` / `AP_PSK` — set a strong WPA2 passphrase.
   - `REPO_BRANCH` — verify upstream default branch (`main` vs. `master`).
   - `SYNC_INTERVAL` — adjust timer frequency (default `4h`).
3. Run as root:
   ```bash
   sudo bash setup-ps5-pi.sh
