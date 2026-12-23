> **AI Generation Notice:** All scripts, configuration templates, workflows, and documentation in this repository were generated entirely by AI (Gemini) and have not been verified end-to-end on target Raspberry Pi 4 / PS5 hardware. Review `setup-ps5-pi.sh`, firewall/DNS rules, and upstream changes before running them, and use at your own risk.

# pi-elnino-ap

Single-file Debian CLI bootstrap for a **dedicated** Raspberry Pi 4. It configures a WPA2 Wi-Fi access point (`wlan0`), enforces a strict air-gap by default (with an optional filtered-WAN NAT mode), sinkholes Sony update and telemetry domains via `dnsmasq`, serves [BreadJS/elnino](https://github.com/BreadJS/elnino) over HTTP (`80`) and self-signed HTTPS (`443`), and installs a management CLI (`ps5-ctl`) with validated sync, commit pinning, rollback, and uninstall support.

This repository is a **host/infrastructure wrapper only**. It does not contain exploit code or modify upstream payloads.

## Requirements

* **Dedicated** Raspberry Pi 4 running **Debian 12 (Bookworm) or newer** CLI (`dnsmasq >= 2.87` is required for `filter-AAAA`).
* **Ethernet (`eth0`) connected** with an active IPv4 address. Do **not** run the installer over an SSH session on `wlan0`—pre-flight checks will abort to prevent locking you out.
* **Dedicated firewall:** `nftables.conf` uses `flush ruleset` to guarantee deterministic air-gap isolation. Do not install alongside Docker, `fail2ban`, or other firewall managers.

## Architecture

* **Wi-Fi AP (`hostapd`):** 802.11n WPA2 AP on `wlan0` (`192.168.50.1/24` by default), ordered after `sys-subsystem-net-devices-wlan0.device` with `rfkill` unblock and regulatory domain configuration.
* **Firewall (`nftables`):**
  * **Air-Gap mode (default, `WAN_MODE=off`):** Sets `net.ipv4.ip_forward=0`, drops all `forward` traffic, and removes upstream forwarders from `dnsmasq`. `eth0` is used only for Pi SSH and `git` sync.
  * **Filtered-WAN mode (`WAN_MODE=on`):** Enables IPv4-only NAT (`wlan0 -> eth0`), blocks AP access to home LAN ranges (`RFC1918`, `CGNAT`, link-local), transparently redirects all UDP/TCP `:53` queries to local `dnsmasq`, and drops DoT/DoQ (`:853`) plus common public DoH IPv4 resolvers on `:443`.
* **DNS & DHCP (`dnsmasq`):** Bound exclusively to `AP_IP` (`except-interface=lo`) to avoid colliding with `systemd-resolved`, enables `filter-AAAA`, maps `elnino.home.arpa`, `ps5.home.arpa`, and optionally `manuals.playstation.net` to `AP_IP`, and disables query logging by default (`DNS_LOG_QUERIES=false`) to reduce SD card wear.
* **Web Host (`nginx`):** Serves `/opt/elnino` on ports `80` and `443` (with a locally generated self-signed SAN certificate), blocks dotfiles (`/.git`), sets `Cache-Control: no-store`, and redirects `/document/*` (the PS5 User's Guide path) to `/`.
* **Validated Sync (`systemd.timer`):** Fetches `--depth 20` every `4h`, verifies `index.html` and `elfldr.elf` exist inside `FETCH_HEAD` before updating `/opt/elnino`, skips automatically when pinned, and records the previous commit for one-command rollback.

## Quick Setup

1. SSH into the Pi over **Ethernet** (`eth0`).
2. Run the bootstrap script with your two-letter regulatory `COUNTRY_CODE` (required for valid Wi-Fi channels and TX power). Leave `AP_PSK` unset on first run to auto-generate a random 16-character passphrase:

   ```bash
   COUNTRY_CODE=DE AP_SSID="PS5-Host" sudo -E bash setup-ps5-pi.sh
   ```
3. **Safe re-runs:** Configuration precedence is `environment variable > saved config > default`. Re-running `sudo bash setup-ps5-pi.sh` with no environment variables preserves your saved WPA2 passphrase, `WAN_MODE`, active commit pin, SSID, and subnet.

### Environment Overrides

| Variable | Default | Notes |
| :--- | :--- | :--- |
| `COUNTRY_CODE` | `US` | ISO 3166-1 alpha-2 country code matching your region |
| `AP_SSID` | `PS5-Host` | 1–32 bytes, no line breaks |
| `AP_PSK` | *(auto-generated)* | 8–63 bytes; stored in `0600` `/etc/pi-elnino-ap/psk.env` |
| `AP_CIDR` | `192.168.50.1/24` | Prefix `/8`–`/30`; DHCP range auto-derived if unset |
| `DHCP_START` / `DHCP_END` | *(derived)* | Must lie inside `AP_CIDR` and not overlap `AP_IP` |
| `WAN_MODE` | `off` | `off` (strict air-gap) or `on` (filtered NAT) |
| `SSH_PORT` | *(auto-detected)* | Falls back to `22`; allowed inbound on `WAN_IFACE` |
| `ENABLE_MANUALS_SPOOF` | `true` | Redirects `manuals.playstation.net` to `AP_IP` |
| `DNS_LOG_QUERIES` | `false` | Set `true` to log all DNS queries to `journald` |
| `SYNC_INTERVAL` | `4h` | `systemd.timer` interval |
| `REPO_URL` / `REPO_BRANCH` | `BreadJS/elnino` / `main` | Upstream repository and tracked branch |

## Management (`ps5-ctl`)

| Command | Purpose |
| :--- | :--- |
| `sudo ps5-ctl status` | Verify live firewall mode (`nft` + `ip_forward`), services, repo commit, DNS/HTTP/HTTPS probes, and DHCP leases (exits non-zero on failure) |
| `sudo ps5-ctl show-psk` | Print the configured SSID and WPA2 passphrase |
| `sudo ps5-ctl wan <on\|off>` | Atomically validate and switch between filtered NAT and strict air-gap |
| `sudo ps5-ctl check` | Dry-run check for new upstream `elnino` commits |
| `sudo ps5-ctl sync [--force]` | Fetch and validate upstream immediately (`--force` clears an active pin) |
| `sudo ps5-ctl pin [current\|<sha\|tag>]` | Lock the current or an upstream commit/tag and pause automatic sync |
| `sudo ps5-ctl unpin` | Resume automatic branch tracking |
| `sudo ps5-ctl rollback` | Revert to the previous commit and auto-pin |
| `sudo ps5-ctl blocklist-reload` | Validate `/etc/dnsmasq.d` and restart `dnsmasq` |
| `sudo ps5-ctl logs <dns\|ap\|sync\|web>` | Inspect service logs |
| `sudo ps5-ctl uninstall` | Remove managed configs/units and restore initial backups from `/var/backups/pi-elnino-ap/orig` |

## Hardware Verification Checklist

Before relying on a fresh deployment, verify on the Pi:

* \[ \] Fresh install over Ethernet completes and `sudo ps5-ctl status` exits `0`.
* \[ \] Re-running with no environment variables leaves `AP_PSK`, `WAN_MODE`, and any active pin unchanged.
* \[ \] AP comes up reliably across multiple cold reboots.
* \[ \] A connected client receives a DHCP lease and `update.playstation.net` resolves to `0.0.0.0`.
* \[ \] With `wan off`, clients cannot reach the internet by hostname or IP.
* \[ \] With `wan on`, internet works while home LAN devices (`RFC1918`) remain unreachable.
* \[ \] A deliberate syntax error in `/etc/dnsmasq.d/ps5-blocklist.conf` is rejected by `ps5-ctl blocklist-reload` without stopping `dnsmasq`.
* \[ \] `pin`, `sync --force`, `unpin`, and `rollback` each leave `ps5-ctl status` reporting the commit actually served.

## Caveats & Limitations

* **WAN mode is best-effort:** DNS sinkholing cannot block direct IP connections, and no static DoH provider list is exhaustive. Keep `WAN_MODE=off` (default) whenever console internet access is unnecessary.
* **Upstream is WIP:** Automatic sync verifies required entrypoints (`index.html`, `elfldr.elf`), not full payload behavior. Run `sudo ps5-ctl pin` once you confirm a working commit for your firmware.
* **Self-signed TLS:** Port `443` uses a locally generated self-signed certificate.

## Upstream Attribution

Exploit assets and payloads are fetched unmodified from [BreadJS/elnino](https://github.com/BreadJS/elnino). Refer to the upstream repository for firmware compatibility, usage instructions, and licensing.

## License

MIT License — see `LICENSE`.
