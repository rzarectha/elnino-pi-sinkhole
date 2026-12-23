> **AI Generation Notice:** All scripts, configuration templates, workflows, and documentation in this repository were generated entirely by AI (Gemini) and have not been verified end-to-end on target Raspberry Pi 4 / PS5 hardware. Review `setup-ps5-pi.sh`, firewall/DNS rules, and upstream changes before running them, and use at your own risk.

# pi-elnino-ap

Single-file Debian CLI bootstrap for a **dedicated** Raspberry Pi 4: creates a WPA2 Wi-Fi access point (`wlan0`), enforces a strict air-gap by default (with an optional filtered-WAN NAT mode), sinkholes Sony update/telemetry domains via `dnsmasq`, serves [BreadJS/elnino](https://github.com/BreadJS/elnino) over HTTP (`80`) and self-signed HTTPS (`443`), and installs a management CLI (`ps5-ctl`) with validated sync, commit pinning, and rollback.

This repository is a **host/infrastructure wrapper only**. It does not contain exploit code or modify upstream payloads.

## Requirements

- **Dedicated** Raspberry Pi 4 running **Debian 12 (Bookworm) or newer** CLI (`dnsmasq >= 2.87` required for `filter-AAAA`).
- **Ethernet (`eth0`) connected** with an active IPv4 address. Do **not** run the installer over an SSH session on `wlan0` (pre-flight will abort to prevent lockout).
- Warning: `nftables.conf` uses `flush ruleset` to guarantee deterministic air-gap isolation. Do not install alongside Docker, fail2ban, or other firewall managers.

## Architecture

- **AP (`hostapd`):** 802.11n WPA2 AP on `wlan0` (`192.168.50.1/24` default), ordered after `sys-subsystem-net-devices-wlan0.device` with `rfkill` unblock and regulatory domain configuration.
- **Firewall (`nftables`):**
  - **Air-Gap mode (default, `WAN_MODE=off`):** `net.ipv4.ip_forward=0`, `forward` chain drops all packets, `dnsmasq` has zero upstream forwarders. `eth0` handles Pi SSH and `git` sync only.
  - **Filtered-WAN mode (`WAN_MODE=on`):** IPv4-only NAT (`wlan0 -> eth0`), drops PS5 access to RFC1918/CGNAT home LAN ranges, redirects all UDP/TCP `:53` queries to local `dnsmasq`, drops DoT/DoQ (`:853`) and common public DoH IPv4 resolvers on `:443`.
- **DNS/DHCP (`dnsmasq`):** Bound exclusively to `AP_IP` (`except-interface=lo`), `filter-AAAA`, optional query logging (`DNS_LOG_QUERIES=false` default to limit SD wear), maps `elnino.home.arpa`, `ps5.home.arpa`, and optionally `manuals.playstation.net` to `AP_IP`.
- **Web Host (`nginx`):** Serves `/opt/elnino` on ports `80` and `443` (self-signed SAN cert), denies dotfiles (`/.git`), sets `Cache-Control: no-store`, and redirects `/document/*` (PS5 User's Guide path) to `/`.
- **Repo Sync (`systemd.timer`):** Fetches `--depth 20` every `4h`, verifies `index.html` and `elfldr.elf` inside `FETCH_HEAD` before checkout, skips automatically when pinned, and records the previous commit for one-command rollback.

## Quick Setup

1. SSH into the Pi over **Ethernet** (`eth0`).
2. Run with your regulatory `COUNTRY_CODE` (required for legal Wi-Fi channels/TX power). Leave `AP_PSK` unset to auto-generate a 16-character passphrase:
   ```bash
   COUNTRY_CODE=RO AP_SSID="PS5-Host" sudo -E bash setup-ps5-pi.sh
   ```
3. Re-running with no environment variables preserves saved settings (`AP_PSK`, `WAN_MODE`, pins, SSID, subnet).

### Key Environment Overrides

| Variable | Default | Notes |
| :--- | :--- | :--- |
| `COUNTRY_CODE` | `US` | Two-letter ISO 3166-1 code matching your region |
| `AP_SSID` / `AP_PSK` | `PS5-Host` / random | Saved PSK stored in `0600` `/etc/pi-elnino-ap/psk.env` |
| `AP_CIDR` | `192.168.50.1/24` | `/8`–`/30`; DHCP range auto-derived if unset |
| `WAN_MODE` | `off` | `off` (air-gapped) or `on` (filtered NAT) |
| `SSH_PORT` | auto-detected (`22`) | Allowed inbound on `WAN_IFACE` |
| `ENABLE_MANUALS_SPOOF` | `true` | Redirects `manuals.playstation.net` to `AP_IP` |
| `DNS_LOG_QUERIES` | `false` | Set `true` to log all DNS queries to `journald` |
| `SYNC_INTERVAL` | `4h` | `systemd.timer` interval |

## Management (`ps5-ctl`)

| Command | Purpose |
| :--- | :--- |
| `sudo ps5-ctl status` | Verify live firewall mode, services, repo commit, DNS/HTTP/HTTPS probes, and DHCP leases (exits non-zero on failure) |
| `sudo ps5-ctl show-psk` | Display SSID and WPA2 passphrase |
| `sudo ps5-ctl wan <on\|off>` | Atomically switch between filtered NAT and strict air-gap |
| `sudo ps5-ctl check` | Dry-run check for new upstream commits |
| `sudo ps5-ctl sync [--force]` | Fetch and validate upstream immediately (`--force` clears active pin) |
| `sudo ps5-ctl pin [current\|<sha\|tag>]` | Lock a known-good commit or tag and pause auto-sync |
| `sudo ps5-ctl unpin` | Resume automatic branch tracking |
| `sudo ps5-ctl rollback` | Revert to prior commit and auto-pin |
| `sudo ps5-ctl blocklist-reload` | Validate `/etc/dnsmasq.d` and restart `dnsmasq` |
| `sudo ps5-ctl logs <dns\|ap\|sync\|web>` | Inspect service logs |
| `sudo ps5-ctl uninstall` | Remove managed configs/units and restore initial backups from `/var/backups/pi-elnino-ap/orig` |

## Caveats & Limitations

- **WAN mode is best-effort:** DNS sinkholing cannot block direct IP connections, and no static DoH provider list is exhaustive. Keep `WAN_MODE=off` (default) whenever console internet access is unnecessary.
- **Upstream is WIP:** Automatic sync pulls upstream `main` after entrypoint checks (`index.html`, `elfldr.elf`), not full code review. Run `sudo ps5-ctl pin` once you confirm a working commit.
- **TLS warning:** Port `443` uses a locally generated self-signed certificate.

## Hardware Verification Checklist

- [ ] Fresh install over Ethernet finishes; `sudo ps5-ctl status` exits `0`
- [ ] Re-running with no environment variables preserves PSK, WAN mode, and pin state
- [ ] AP comes up reliably across multiple cold boots
- [ ] Client receives DHCP lease and `update.playstation.net` resolves to `0.0.0.0`
- [ ] `WAN_MODE=off`: client cannot reach the internet by domain or IP
- [ ] `WAN_MODE=on`: internet works, home LAN RFC1918 devices remain unreachable
- [ ] Syntax error in `/etc/dnsmasq.d/ps5-blocklist.conf` is rejected by `blocklist-reload` without stopping DNS
- [ ] `pin`, `sync --force`, `unpin`, and `rollback` match the commit actually served
- [ ] SSH over `eth0` remains accessible after install and reboot

## Upstream Attribution

Exploit assets and payloads are fetched unmodified from [BreadJS/elnino](https://github.com/BreadJS/elnino). Refer to upstream for firmware compatibility and licensing.

## License

MIT License — see `LICENSE`.
