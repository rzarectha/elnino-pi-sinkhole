# elnino-pi-sinkhole

Turn a Raspberry Pi 4 into a dedicated, **air-gapped Wi-Fi Access Point** that self-hosts [`BreadJS/elnino`](https://github.com/BreadJS/elnino) for PS5, intercepts the PS5 User's Guide, blocks Sony update/telemetry domains at the DNS and firewall layers, and lets you push `.elf` payloads straight from the Pi.

> **Disclaimer:** This script modifies system networking, firewall (`nftables`), DNS (`dnsmasq`), Wi-Fi AP (`hostapd`), and web server (`nginx`) configurations. Review `setup-ps5-pi.sh` before running it on a production machine. Tested on **Raspberry Pi 4** running **Raspberry Pi OS Lite (Debian Trixie)**.

---

## How It Works

* **Ethernet (`eth0`)** stays connected to your home router for SSH management and pulling exploit updates from GitHub.
* **Wi-Fi (`wlan0`)** becomes a dedicated 2.4 GHz WPA2 Access Point exclusively for your PS5.
* **Strict Air-Gap by Default (`WAN_MODE=off`):** IPv4 forwarding is disabled (`ip_forward=0`), `nftables` drops all forwarded traffic, and `dnsmasq` sinkholes all unmatched DNS queries to `0.0.0.0`. Your PS5 **cannot** reach Sony or the internet.
* **Automatic Offline Hosting:** `nginx` serves `/opt/elnino` over HTTP/HTTPS, redirects `manuals.playstation.net/document/...` (PS5 User's Guide) to the exploit page, and rewrites hardcoded `raw.githubusercontent.com` payload URLs on the fly so `elfldr` loads Payload Manager locally with zero internet access.

---

## Requirements

* **Hardware:** Raspberry Pi 4 (onboard Wi-Fi + Ethernet)
* **OS:** Raspberry Pi OS Lite (Debian Bookworm or Trixie recommended)
* **Network:** Pi connected to your router via **Ethernet cable**
* **Access:** SSH into the Pi over its **Ethernet IP** (not Wi-Fi — the script will refuse to run over a `wlan0` SSH session to prevent locking you out)

---

## Step-by-Step Installation

### 1. SSH into your Pi over Ethernet

Find your Pi's Ethernet IP from your router (or via `hostname -I` on a local screen) and connect with SSH / PuTTY.

### 2. Install `git` and clone this repository

Raspberry Pi OS Lite may not have `git` pre-installed. All other dependencies (`hostapd`, `dnsmasq`, `nftables`, `nginx`, `openssl`, `iw`, `rfkill`, `dnsutils`, `curl`, `netcat-openbsd`) are installed automatically by the script.

```bash
command -v git >/dev/null || (sudo apt-get update && sudo apt-get install -y git)
mkdir -p ~/elnino-pi-sinkhole && cd ~/elnino-pi-sinkhole
git clone https://github.com/rzarectha/elnino-pi-sinkhole.git .
chmod +x setup-ps5-pi.sh
```

### 3. Verify your network interface names

Run:

```bash
ip -br a
```

You should see `eth0` (with an IPv4 address from your router) and `wlan0`.

* If your interfaces have different names (for example `end0` instead of `eth0`), note them down and pass `WAN_IFACE=...` / `AP_IFACE=...` in Step 4.

### 4. Run the installer

Set `COUNTRY_CODE` to your 2-letter uppercase ISO country code (e.g., `US`, `GB`, `DE`, `RO`) so Wi-Fi regulatory channels work properly. **Keep `-E`** so `sudo` preserves your environment variables and SSH anti-lockout check.

**Option A — Default SSID (`PS5-Host`) with an auto-generated WPA2 password:**

```bash
sudo -E COUNTRY_CODE=RO bash setup-ps5-pi.sh
```

*(The generated password is printed at the end; you can view it anytime with `sudo ps5-ctl show-psk`.)*

**Option B — Custom Wi-Fi name and password (8–63 characters):**

```bash
sudo -E COUNTRY_CODE=RO AP_SSID="PS5Jailbreak" AP_PSK="YourStrongPass123" bash setup-ps5-pi.sh
```

> **Re-running later:** Saved settings are stored in `/etc/pi-elnino-ap/`. Re-running the script preserves existing settings and only changes the variables you explicitly pass.

### 5. Verify the status readout

At the end of the install, the script automatically runs `ps5-ctl status`. Confirm every check passes:

* **Mode:** `AIR-GAPPED (verified live: ip_forward=0, forward=drop)`
* **Services:** `ps5-ap-net`, `nftables`, `hostapd`, `dnsmasq`, and `nginx` are all `active`
* **Probes:**
  * `DNS sinkhole (update)` → `0.0.0.0`
  * `DNS air-gap catch-all` → `0.0.0.0`
  * `DNS spoof (manuals)` → `192.168.50.1`
  * `User Guide HTTPS 302` → `302`
  * `HTTPS /`, `HTTP /index.html`, `HTTP /elfldr.elf` → `200`

*(Optional: reboot the Pi once with `sudo reboot`, SSH back in, and run `sudo ps5-ctl status` to verify everything starts cleanly on a cold boot.)*

---

## Connecting & Running the Exploit on PS5

### 1. Connect the PS5 to the Pi's Wi-Fi AP

1. On the PS5, go to **Settings → Network → Settings → Set Up Internet Connection**.
2. Select your AP (`PS5-Host` or your custom `AP_SSID`) and enter your WPA2 password.
3. Leave IP Address and DNS settings on **Automatic**.
4. **Don't see the Wi-Fi network on the PS5 (even though your phone sees it)?**
   * The Pi broadcasts on **2.4 GHz (channel 6)**. In the *Set Up Internet Connection* screen, press the **Options** button on your DualSense → **Wi-Fi Frequency Bands** → select **Automatic** (or **2.4 GHz**), then rescan.
   * If your 2.4 GHz spectrum is crowded, scroll to **Set Up Manually → Use Wi-Fi → Enter Manually** and type the SSID and password (`WPA-PSK/WPA2-PSK`).
5. When the PS5 tests the connection, **"Obtain IP Address" will succeed** and **"Internet Connection" will say Failed**.
   * **This is expected and confirms the air-gap is working.** Do not disable air-gap mode to "fix" this.

### 2. Pin the PS5's static IP on the Pi

Back in your Pi SSH session, lock the PS5's MAC address to a permanent IP so `ps5-ctl send` can always find it automatically:

```bash
sudo ps5-ctl lease auto
```

*(To choose a specific IP like `192.168.50.20`: `sudo ps5-ctl lease auto 192.168.50.20`)*

### 3. Trigger the exploit via User's Guide

1. On the PS5, go to **Settings → User's Guide, Health and Safety, and Other Information → User's Guide**.
2. The Pi automatically redirects the User's Guide to your local `elnino` host (`192.168.50.1`).
3. Wait for the chain to complete — once `elfldr` loads, it automatically fetches Payload Manager from your Pi over local HTTP.

> **Note about Payload Manager in Air-Gap mode:** Because the PS5 has no internet access, Payload Manager's online catalog (`itsplk.github.io`) will show as unreachable — this is normal. Load additional payloads either via USB or directly from the Pi using `ps5-ctl send` below.

---

## Sending Custom Payloads from the Pi

Because the PS5 is isolated on the Pi's `wlan0` subnet, your desktop PC cannot connect directly to the PS5's port `9021`. Copy your `.elf` or `.bin` payloads to the Pi (e.g., via `scp` / WinSCP) and push them with `ps5-ctl send`:

```bash
# Auto-uses your pinned PS5 IP (or sole active lease) on default port 9021
ps5-ctl send /path/to/payload.elf

# Custom port (auto-resolves PS5 IP)
ps5-ctl send /path/to/payload.elf 9020

# Explicit IP and port
ps5-ctl send /path/to/payload.elf 192.168.50.20 9021
```

---

## Managing the Host (`ps5-ctl`)

All day-to-day tasks are handled by `/usr/local/bin/ps5-ctl`:

| Command | Description |
| --- | --- |
| `sudo ps5-ctl status` | Full live check of firewall mode, services, DNS/HTTP probes, repo state, and leases |
| `sudo ps5-ctl show-psk` | Print the configured Wi-Fi SSID and WPA2 passphrase |
| `sudo ps5-ctl lease auto [IP]` | Pin the connected PS5 to a permanent DHCP lease |
| `sudo ps5-ctl lease set <MAC> <IP>` | Manually pin a MAC address to an IP in the AP subnet |
| `sudo ps5-ctl lease show \| clear` | View or remove the pinned static lease |
| `ps5-ctl send <file> [ip] [port]` | Push an `.elf`/`.bin` payload from the Pi to PS5 `elfldr` (default port `9021`) |
| `sudo ps5-ctl check` | Dry-run check for new upstream commits in `BreadJS/elnino` |
| `sudo ps5-ctl sync [--force]` | Pull upstream updates (validates `REQUIRED_FILES` before applying; `--force` clears pin) |
| `sudo ps5-ctl pin [current\|<sha\|tag>]` | Lock a known-good commit or tag so sync won't overwrite it |
| `sudo ps5-ctl unpin` | Unlock branch tracking |
| `sudo ps5-ctl rollback` | Revert to the previous commit and auto-pin it |
| `sudo ps5-ctl autosync <on\|off>` | Enable/disable the periodic 4-hour git sync timer (**off** by default for safety) |
| `sudo ps5-ctl wan <off\|on>` | Toggle strict **Air-Gap** (`off`, recommended) vs. **Filtered-WAN** (`on`) |
| `sudo ps5-ctl blocklist-reload` | Validate `/etc/dnsmasq.d` and restart `dnsmasq` after editing blocklists |
| `ps5-ctl logs <dns\|ap\|sync\|web>` | Tail live `dnsmasq`, `hostapd`, `sync-elnino`, or `nginx` access logs |
| `sudo ps5-ctl uninstall` | Remove all managed services/configs, release `wlan0`, and restore original backups |

### Recommended Update Workflow

Auto-sync is **disabled by default** so an experimental upstream commit can't silently break a working setup. When you want to update:

```bash
sudo ps5-ctl check          # See what changed upstream
sudo ps5-ctl sync           # Pull and validate
# If the new commit has issues:
sudo ps5-ctl rollback       # Instant revert + auto-pin
```

---

## Configuration Overrides (Environment Variables)

Pass any of these before `bash setup-ps5-pi.sh` (always with `sudo -E`):

| Variable | Default | Notes |
| --- | --- | --- |
| `COUNTRY_CODE` | *(required on first run)* | 2-letter uppercase ISO code (e.g., `RO`, `US`, `DE`) |
| `AP_SSID` | `PS5-Host` | Wi-Fi network name (1–32 bytes) |
| `AP_PSK` | *(auto-generated 16 chars)* | WPA2 passphrase (8–63 bytes) |
| `AP_CHANNEL` | `6` | 2.4 GHz channel `1–13` (`1–11` for `US`/`CA`) |
| `AP_CIDR` | `192.168.50.1/24` | AP static IP and subnet (`/8`–`/30`) |
| `DHCP_START` / `DHCP_END` | `.10` – `.50` | Auto-derived from `AP_CIDR` if omitted |
| `AP_IFACE` / `WAN_IFACE` | `wlan0` / `eth0` | Wi-Fi AP interface and Ethernet uplink interface |
| `SSH_PORT` | *(auto-detected / `22`)* | Port allowed inbound on `WAN_IFACE` |
| `WAN_MODE` | `off` | `off` = strict air-gap (recommended); `on` = filtered NAT with RFC1918/DoT/DoH blocks |
| `ENABLE_MANUALS_SPOOF` | `true` | Spoof `manuals.playstation.net` for PS5 User's Guide |
| `DNS_LOG_QUERIES` | `false` | Log all DNS queries to `journalctl -u dnsmasq` |
| `AUTO_SYNC` | `false` | Enable automatic periodic git sync timer |
| `SYNC_INTERVAL` | `4h` | Systemd timer interval when `AUTO_SYNC=true` |
| `REPO_URL` / `REPO_BRANCH` | `BreadJS/elnino` / `main` | Upstream exploit repo and branch |
| `REQUIRED_FILES` | `index.html elfldr.elf` | Space-separated files verified on clone, sync, and `status` |

---

## Troubleshooting

* **Installer refuses to run with `"Active SSH session terminates on wlan0"`:** Connect an Ethernet cable to the Pi, reconnect your SSH client to the Pi's `eth0` IP address, and re-run.
* **PS5 cannot see the Wi-Fi network:** On the PS5, press **Options** in *Set Up Internet Connection* → **Wi-Fi Frequency Bands** → set to **Automatic** or **2.4 GHz**.
* **PS5 shows `[elfldr.elf] Error reading HTTP payload`:** This means the jailbreak succeeded and `elfldr` is already listening on port `9021`, but an upstream URL changed outside `nginx`'s rewrite rule.
  1. Push Payload Manager manually right away (no reboot needed): `ps5-ctl send /opt/elnino/payloads/pldmgr_*.elf`
  2. Check `/opt/elnino/src/main.js` for the new URL and update the `sub_filter` line in `/etc/nginx/sites-available/elnino`.
* **Checking live traffic when opening User's Guide:** Run `ps5-ctl logs web` in SSH while opening User's Guide on the PS5 to see incoming requests in real time.
* **Need to revert everything cleanly:** Run `sudo ps5-ctl uninstall`. Original configs are restored, `wlan0` is handed back to NetworkManager/`dhcpcd`, and `/opt/elnino` is left intact unless you delete it manually.