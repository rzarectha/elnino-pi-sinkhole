# elnino-pi-sinkhole

Turn a **dedicated** Raspberry Pi 4 into an **air-gapped Wi-Fi Access Point** that self-hosts [`BreadJS/elnino`](https://github.com/BreadJS/elnino) for PS5, intercepts the PS5 User's Guide, blocks Sony update/telemetry domains at the DNS and firewall layers, serves a built-in offline Payload Manager repository (`/opt/ps5-payloads`), and pushes `.elf`/`.bin` payloads directly from the Pi.

> **AI Generation & Safety Notice:** This script and its generated configs/helpers were generated with AI assistance (Gemini) and modify system networking, firewall (`nftables`), DNS (`dnsmasq`), Wi-Fi AP (`hostapd`), and web server (`nginx`) configurations. Review `setup-ps5-pi.sh` before running. Designed for a **dedicated** Raspberry Pi 4 (`nftables` flushes the ruleset to guarantee deterministic air-gap isolation — do not run alongside Docker, Pi-hole, UFW, or fail2ban).

---

## How It Works

* **Ethernet (`eth0`)** stays connected to your home router for SSH management (including `raspberrypi.local` mDNS) and manual/optional `git` updates from GitHub.
* **Wi-Fi (`wlan0`)** becomes a dedicated 2.4 GHz 802.11n WPA2 Access Point exclusively for your PS5.
* **Strict Air-Gap by Default (`WAN_MODE=off`):** IPv4 forwarding is disabled (`ip_forward=0`), `nftables` drops all forwarded traffic, `hostapd` fails closed if `nftables` is not active, and `dnsmasq` sinkholes unmatched DNS queries to `0.0.0.0`.
* **Automatic Offline Hosting & Local Payload Repo:** `nginx` serves `/opt/elnino` over HTTP/HTTPS, redirects `manuals.playstation.net/document/...` (PS5 User's Guide) to `/`, dynamically rewrites `raw.githubusercontent.com` and `*.github.io` URLs derived from `REPO_URL`/`REPO_BRANCH`, and serves `/opt/ps5-payloads` at `/my-payloads/` with a built-in `ps5-gen-repo` catalog generator.

---

## Requirements

* **Hardware:** Dedicated Raspberry Pi 4 (onboard Wi-Fi + Ethernet)
* **OS:** Raspberry Pi OS Lite (Debian Bookworm or Trixie recommended; `dnsmasq >= 2.87` enables `filter-AAAA`)
* **Network:** Pi connected to your router via **Ethernet cable**.
  * **Router subnet clash note:** The AP defaults to `192.168.50.1/24`. Many ASUS routers also use `192.168.50.0/24`. The installer detects overlaps and aborts safely — if your home LAN uses `192.168.50.x`, pass a non-overlapping subnet such as `AP_CIDR=10.77.0.1/24`.
* **Access:** SSH into the Pi over its **Ethernet IP** (`WAN_IFACE`). If connecting via a secondary interface (e.g., Tailscale, WireGuard, USB Ethernet), pass `MGMT_IFACES="tailscale0"` so the firewall keeps your session reachable.

---

## Step-by-Step Installation

### 1. SSH into your Pi over Ethernet

Find your Pi's Ethernet IP from your router (or `hostname -I` on a local screen) and connect via SSH.

### 2. Install `git` and clone this repository

All other dependencies (`hostapd`, `dnsmasq`, `nftables`, `nginx`, `openssl`, `iw`, `rfkill`, `dnsutils`, `curl`, `netcat-openbsd`, `python3`) are installed automatically with non-interactive dpkg flags.

```bash
command -v git >/dev/null || (sudo apt-get update && sudo apt-get install -y git)
mkdir -p ~/elnino-pi-sinkhole && cd ~/elnino-pi-sinkhole
git clone https://github.com/rzarectha/elnino-pi-sinkhole.git .
chmod +x setup-ps5-pi.sh
```

### 3. Verify your network interface names and router subnet

```bash
ip -br a
```

Confirm `eth0` has an IPv4 address outside `192.168.50.0/24` (if it is in `192.168.50.x`, pass `AP_CIDR=10.77.0.1/24` in Step 4). If your interfaces use different names (e.g., `end0`), pass `WAN_IFACE=...` / `AP_IFACE=...`.

### 4. Run the installer

Set `COUNTRY_CODE` to your 2-letter uppercase ISO country code (e.g., `RO`, `US`, `GB`, `DE`). **Keep `-E`** so `sudo` preserves your environment variables and SSH anti-lockout check.

**Option A — Default SSID (`PS5-Host`) with an auto-generated 16-character WPA2 password:**

```bash
sudo -E COUNTRY_CODE=RO bash setup-ps5-pi.sh
```

*(The generated password prints at the end; view it anytime with `sudo ps5-ctl show-psk`.)*

**Option B — Custom Wi-Fi name and password (8–63 bytes) without leaving the password in shell history:**

```bash
read -rsp 'Wi-Fi password: ' p; echo
(umask 077; printf '%s\n' "$p" > ~/ap.psk); unset p
sudo -E COUNTRY_CODE=RO AP_SSID="PS5Jailbreak" AP_PSK_FILE="$HOME/ap.psk" bash setup-ps5-pi.sh
rm -f ~/ap.psk
```

> **Re-running later:** Saved settings live in `/etc/pi-elnino-ap/`. Re-running preserves existing settings, your current `elnino` checkout (no silent git updates), custom DNS rules (`/etc/dnsmasq.d/ps5-user.conf`), custom nginx snippets (`/etc/pi-elnino-ap/nginx.d/*.conf`), and `/opt/ps5-payloads`. Live `sshd` ports are re-detected automatically unless `SSH_PORTS` is explicitly passed.

### 5. Verify the status readout

The installer waits up to 15 seconds for services to settle and runs `ps5-ctl status`. Confirm every check passes:

* **Mode:** `AIR-GAPPED (verified live: ip_forward=0, forward=drop)`
* **Services:** `ps5-ap-net`, `nftables`, `hostapd`, `dnsmasq`, `nginx` all `active`
* **Probes:**
  * `Wi-Fi interface mode` → `AP`
  * `DNS sinkhole (A)` → `0.0.0.0`, `DNS sinkhole (TXT)` → `empty`
  * `DNS air-gap catch-all` → `0.0.0.0`
  * `DNS spoof (manuals)` → `<AP_IP>` and `User Guide HTTPS 302` → `302`
  * `HTTPS /`, `HTTP /index.html`, `HTTP /elfldr.elf` → `200`

*(Reboot once with `sudo reboot`, reconnect over Ethernet SSH, and run `sudo ps5-ctl status` to confirm cold-boot startup.)*

---

## Connecting & Running the Exploit on PS5

### 1. Connect the PS5 to the Pi's Wi-Fi AP

1. On the PS5, go to **Settings → Network → Settings → Set Up Internet Connection**.
2. Select your AP (`PS5-Host` or your custom `AP_SSID`) and enter your WPA2 password.
3. Leave IP Address and DNS settings on **Automatic**.
4. **PS5 doesn't list the network?** Press **Options** on your DualSense → **Wi-Fi Frequency Bands** → select **Automatic** or **2.4 GHz**, then rescan (or use **Set Up Manually → Use Wi-Fi → Enter Manually** with `WPA-PSK/WPA2-PSK`).
5. **"Obtain IP Address" succeeds** and **"Internet Connection" says Failed** — this confirms the air-gap is active.

### 2. Pin the PS5's static IP on the Pi

```bash
sudo ps5-ctl lease auto
```

*(To pin a specific IP such as `192.168.50.20`: `sudo ps5-ctl lease auto 192.168.50.20`, then toggle Wi-Fi off/on on the PS5 if it already held another IP.)*

### 3. Trigger the exploit via User's Guide

1. On the PS5, open **Settings → User's Guide, Health and Safety, and Other Information → User's Guide**.
2. The Pi redirects the User's Guide to your local `elnino` host (`<AP_IP>`).
3. Once `elfldr` loads, it fetches Payload Manager locally from the Pi over HTTP with zero internet access.

---

## Built-In Local Payload Repository (for Payload Manager)

The installer creates `/opt/ps5-payloads` (owned by your SSH user), exposes it at `http://<AP_IP>/my-payloads/`, and installs `/usr/local/bin/ps5-gen-repo` (`ps5-ctl gen-repo`). Both survive installer re-runs and git syncs.

### 1. Copy `.elf` / `.bin` payloads from your PC to the Pi

Replace `<pi_user>@<pi_eth0_ip>` with your Pi's username and Ethernet IP:

**Windows PowerShell:**

```powershell
# Single folder (.elf files)
scp (Get-ChildItem "C:\path\to\your\payloads\*.elf").FullName <pi_user>@<pi_eth0_ip>:/opt/ps5-payloads/

# Recursive (.elf and .bin)
scp (Get-ChildItem "C:\path\to\your\payloads" -Include *.elf,*.bin -Recurse).FullName <pi_user>@<pi_eth0_ip>:/opt/ps5-payloads/
```

**Linux / macOS:**

```bash
scp /path/to/your/payloads/*.{elf,bin} <pi_user>@<pi_eth0_ip>:/opt/ps5-payloads/
```

### 2. Rebuild `catalog.json` on the Pi

```bash
ps5-ctl gen-repo
curl -s http://192.168.50.1/my-payloads/catalog.json
```

### 3. Add the repository in Payload Manager (one-time)

Open Payload Manager (`http://127.0.0.1:8084` on the PS5) and add a **Custom Repository**:

```text
http://192.168.50.1/my-payloads/catalog.json
```

*(Replace `192.168.50.1` if you changed `AP_CIDR`.)*

### Bonus: Control Payload Manager from Your PC Browser

Tunnel to Payload Manager over Ethernet SSH without breaking the air-gap (replace `192.168.50.20` with your pinned PS5 IP):

```powershell
ssh -L 8084:192.168.50.20:8084 <pi_user>@<pi_eth0_ip>
```

Open **`http://127.0.0.1:8084`** in your PC browser to configure repositories and Autoload with keyboard and mouse.

---

## Sending Payloads Directly (`ps5-ctl send`)

Push a single `.elf`/`.bin` directly to PS5 `elfldr` (default port `9021`):

```bash
ps5-ctl send /opt/ps5-payloads/my_payload.elf
ps5-ctl send /opt/ps5-payloads/my_payload.elf 9020
ps5-ctl send /opt/ps5-payloads/my_payload.elf 192.168.50.20 9021
```

---

## Customizing DNS & Nginx (Preserved Across Re-Runs)

* **Custom DNS rules:** Edit `/etc/dnsmasq.d/ps5-user.conf` (add both `local=/domain/` and `address=/domain/0.0.0.0` so non-A queries are also blocked in WAN mode), then run `sudo ps5-ctl blocklist-reload`.
* **Custom `nginx` rules:** Drop `.conf` files into `/etc/pi-elnino-ap/nginx.d/`, then run `sudo nginx -t && sudo systemctl reload nginx`.

---

## Managing the Host (`ps5-ctl`)

| Command | Description |
| --- | --- |
| `sudo ps5-ctl status` | Verify live firewall mode, AP mode, services, DNS A/TXT/catch-all, HTTP/HTTPS probes, unhandled URLs, and leases (exits non-zero on failure) |
| `sudo ps5-ctl show-psk` | Print configured Wi-Fi SSID and WPA2 passphrase |
| `sudo ps5-ctl lease auto [IP]` | Pin sole active PS5 client to a static DHCP lease |
| `sudo ps5-ctl lease set <MAC> <IP>` | Pin a MAC address to a static IP inside `AP_CIDR` |
| `sudo ps5-ctl lease show \| clear` | View or remove the static lease |
| `ps5-ctl send <file> [ip] [port]` | Stream an `.elf`/`.bin` payload to PS5 `elfldr` (default port `9021`) |
| `ps5-ctl gen-repo` | Rebuild `/opt/ps5-payloads/catalog.json` with SHA-256 checksums |
| `sudo ps5-ctl check` | Dry-run check for upstream commits |
| `sudo ps5-ctl sync [--force]` | Fetch & validate `REQUIRED_FILES` (`--force` clears pin) |
| `sudo ps5-ctl pin [current\|<sha\|tag>]` | Lock a known-good commit or tag |
| `sudo ps5-ctl unpin` | Unlock branch tracking |
| `sudo ps5-ctl rollback` | Revert to prior commit and auto-pin |
| `sudo ps5-ctl autosync <on\|off>` | Enable/disable periodic git sync timer (**off** by default) |
| `sudo ps5-ctl wan <off\|on>` | Toggle strict **Air-Gap** (`off`) vs. best-effort **Filtered-WAN** (`on`) |
| `sudo ps5-ctl blocklist-reload` | Validate `/etc/dnsmasq.d` and restart `dnsmasq` |
| `ps5-ctl logs <dns\|ap\|sync\|web>` | View live or recent service logs |
| `sudo ps5-ctl uninstall [--yes]` | Stop AP, delete created configs/PSK, restore original backups, release `wlan0` |

### Recommended Update Workflow

After confirming your initial `elnino` commit works on the PS5, lock it with `sudo ps5-ctl pin` so neither `sync` nor `autosync` can overwrite it without `--force` or `unpin`.

```bash
sudo ps5-ctl pin            # Lock current known-good commit after testing on PS5
sudo ps5-ctl check          # Inspect upstream commits when ready to update
sudo ps5-ctl sync --force   # Pull & validate REQUIRED_FILES (pin stays intact if sync fails)
# Test the new commit on the PS5, then lock it again:
sudo ps5-ctl pin            # Re-pin once verified working
# Or if the new commit misbehaves:
sudo ps5-ctl rollback       # Instant revert + auto-pin
```

---

## Configuration Overrides (Environment Variables)

Pass before `bash setup-ps5-pi.sh` (always with `sudo -E`):

| Variable | Default | Notes |
| --- | --- | --- |
| `COUNTRY_CODE` | *(required on first run)* | 2-letter uppercase ISO code (`RO`, `US`, `GB`, `DE`) |
| `AP_SSID` | `PS5-Host` | Wi-Fi SSID (1–32 bytes) |
| `AP_PSK` / `AP_PSK_FILE` | *(auto-generated 16 chars)* | WPA2 passphrase (8–63 bytes); `AP_PSK_FILE` avoids shell history |
| `AP_CHANNEL` | `6` | 2.4 GHz channel `1–13` (`1–11` enforced for `US`/`CA`) |
| `AP_CIDR` | `192.168.50.1/24` | AP static IP/subnet (`/8`–`/30`); must not overlap home LAN |
| `DHCP_START` / `DHCP_END` | `.10` – `.50` | Set both or leave both unset to auto-derive from `AP_CIDR` |
| `AP_IFACE` / `WAN_IFACE` | `wlan0` / `eth0` | Wi-Fi AP interface and Ethernet uplink interface |
| `MGMT_IFACES` | *(empty)* | Optional space-separated extra SSH interfaces (e.g. `tailscale0 wg0`) |
| `SSH_PORTS` / `SSH_PORT` | *(live `sshd` ports / `22`)* | Space/comma-separated inbound SSH ports allowed in `nftables` |
| `WAN_MODE` | `off` | `off` = strict air-gap (recommended); `on` = best-effort filtered NAT (cannot block direct-IP or unlisted DoH) |
| `ENABLE_MANUALS_SPOOF` | `true` | Spoof `manuals.playstation.net` for PS5 User's Guide |
| `DNS_LOG_QUERIES` | `false` | Log DNS queries to `journalctl -u dnsmasq` |
| `AUTO_SYNC` | `false` | Enable periodic git sync timer |
| `SYNC_INTERVAL` | `4h` | Systemd timespan when `AUTO_SYNC=true` |
| `REPO_URL` / `REPO_BRANCH` | `BreadJS/elnino` / `main` | Upstream repo and branch (auto-updates `nginx` `sub_filter` rules) |
| `REQUIRED_FILES` | `index.html elfldr.elf` | Space-separated files verified on clone, sync, pin, and `status` |

---

## Troubleshooting

* **Installer aborts with `"AP_CIDR ... overlaps interface ..."`:** Your router already uses `192.168.50.0/24`. Re-run with `AP_CIDR=10.77.0.1/24`.
* **Installer aborts with `"Active SSH session terminates on ..."`:** Reconnect via `eth0`, or if using VPN/Tailscale/second NIC pass `MGMT_IFACES="<iface>"`.
* **PS5 shows `[elfldr.elf] Error reading HTTP payload`:** The exploit succeeded and `elfldr` is listening on port `9021`, but an upstream URL changed outside `nginx`'s rewrite rule.
  1. Push Payload Manager manually (picking a single file, not a multi-file wildcard):
     ```bash
     ps5-ctl send "$(ls -1 /opt/elnino/payloads/pldmgr_*.elf | head -n1)"
     ```
  2. Check `sudo ps5-ctl status` for any `WARN unhandled URL` lines and add an extra `sub_filter` snippet under `/etc/pi-elnino-ap/nginx.d/custom-rewrite.conf`.
* **Uninstall cleanly:** Run `sudo ps5-ctl uninstall` (or `sudo ps5-ctl uninstall --yes` non-interactively). Created files (including `/etc/hostapd/hostapd.conf` containing the Wi-Fi passphrase) are deleted, custom DNS/nginx files (`ps5-user.conf`, `nginx.d/`) are archived under `/var/backups/pi-elnino-ap/user-customizations-*`, pre-existing backups are restored, only our managed `dhcpcd.conf` block is stripped, and `/opt/elnino` + `/opt/ps5-payloads` are retained unless removed manually.
