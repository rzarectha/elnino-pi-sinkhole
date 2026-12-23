#!/usr/bin/env bash
set -euo pipefail

# AI Generation Notice: Generated with Gemini; review before running.

# --- Configurable parameters (leave AP_IP empty to derive from AP_CIDR) ---
REPO_URL="https://github.com/BreadJS/elnino.git"
REPO_DIR="/opt/elnino"
REPO_BRANCH="main"
AP_IFACE="wlan0"
WAN_IFACE="eth0"
AP_CIDR="192.168.50.1/24"
AP_IP=""
DHCP_START="192.168.50.10"
DHCP_END="192.168.50.50"
AP_SSID="PS5-Host"
AP_PSK="ChangeMeStrongPass"
SYNC_INTERVAL="4h"
ENABLE_MANUALS_SPOOF="true"
# -------------------------------------------------------------------------

if [ "${EUID}" -ne 0 ]; then
  echo "Run as root: sudo bash $0" >&2
  exit 1
fi

# Capture current WAN IPv4 (if up) and derive AP_IP from AP_CIDR if unset
WAN_IP="$(ip -4 -o addr show dev "${WAN_IFACE}" scope global 2>/dev/null | awk '{print $4}' | cut -d/ -f1 | head -n1 || true)"
if [ -z "${AP_IP}" ]; then
  AP_IP="${AP_CIDR%%/*}"
fi
AP_PREFIX="${AP_CIDR##*/}"
AP_NET_BASE="$(echo "${AP_IP}" | awk -F. '{print $1"."$2"."$3}')"
AP_MASK="255.255.255.0"

export DEBIAN_FRONTEND=noninteractive
apt-get update
apt-get install -y --no-install-recommends git hostapd dnsmasq nftables nginx openssl ca-certificates

systemctl unmask hostapd

# 1. Clone or refresh elnino (shallow-safe)
if [ ! -d "${REPO_DIR}/.git" ]; then
  mkdir -p "${REPO_DIR}"
  git clone --depth 1 --branch "${REPO_BRANCH}" "${REPO_URL}" "${REPO_DIR}"
else
  git -C "${REPO_DIR}" fetch --depth 1 origin "${REPO_BRANCH}"
  git -C "${REPO_DIR}" reset --hard FETCH_HEAD
fi

# 2. Prevent NetworkManager from managing wlan0
if [ -d /etc/NetworkManager/conf.d ]; then
  cat >/etc/NetworkManager/conf.d/99-unmanage-wlan0.conf <<EOF
[keyfile]
unmanaged-devices=interface-name:${AP_IFACE}
EOF
fi

# 3. Persistent AP IPv4 setup
cat >/usr/local/bin/ps5-ap-net.sh <<EOF
#!/usr/bin/env bash
set -euo pipefail
ip link set dev ${AP_IFACE} down || true
ip addr flush dev ${AP_IFACE} || true
ip addr add ${AP_IP}/${AP_PREFIX} dev ${AP_IFACE}
ip link set dev ${AP_IFACE} up
EOF
chmod +x /usr/local/bin/ps5-ap-net.sh

cat >/etc/systemd/system/ps5-ap-net.service <<EOF
[Unit]
Description=Configure static IP on PS5 AP interface
Before=hostapd.service dnsmasq.service
Wants=network-pre.target

[Service]
Type=oneshot
ExecStart=/usr/local/bin/ps5-ap-net.sh
RemainAfterExit=yes

[Install]
WantedBy=multi-user.target
EOF

# 4. hostapd config
cat >/etc/hostapd/hostapd.conf <<EOF
interface=${AP_IFACE}
driver=nl80211
ssid=${AP_SSID}
hw_mode=g
channel=6
wmm_enabled=0
auth_algs=1
wpa=2
wpa_key_mgmt=WPA-PSK
rsn_pairwise=CCMP
wpa_passphrase=${AP_PSK}
EOF
chmod 600 /etc/hostapd/hostapd.conf

if [ -f /etc/default/hostapd ]; then
  sed -i 's|^#\?DAEMON_CONF=.*|DAEMON_CONF="/etc/hostapd/hostapd.conf"|' /etc/default/hostapd
else
  printf 'DAEMON_CONF="/etc/hostapd/hostapd.conf"\n' >/etc/default/hostapd
fi

# 5. IPv4 forwarding + nftables NAT/firewall
cat >/etc/sysctl.d/99-ps5-ap.conf <<EOF
net.ipv4.ip_forward=1
EOF
sysctl -p /etc/sysctl.d/99-ps5-ap.conf

cat >/etc/nftables.conf <<EOF
flush ruleset

table inet filter {
  chain input {
    type filter hook input priority 0; policy drop;
    ct state established,related accept
    iif "lo" accept
    iif "${WAN_IFACE}" tcp dport 22 accept
    iif "${AP_IFACE}" udp dport { 53, 67 } accept
    iif "${AP_IFACE}" tcp dport { 53, 80, 443 } accept
  }
  chain forward {
    type filter hook forward priority 0; policy drop;
    ct state established,related accept
    iif "${AP_IFACE}" oif "${WAN_IFACE}" accept
  }
}

table ip nat {
  chain postrouting {
    type nat hook postrouting priority 100;
    oif "${WAN_IFACE}" masquerade
  }
}
EOF
nft -f /etc/nftables.conf

# 6. Documented PS5 DNS blocklist (maintained separately from script)
cat >/etc/dnsmasq.d/ps5-blocklist.conf <<'EOF'
# Update servers
address=/update.playstation.net/0.0.0.0
address=/ps5.update.playstation.net/0.0.0.0
address=/fus01.ps5.update.playstation.net/0.0.0.0
address=/dus01.ps5.update.playstation.net/0.0.0.0
address=/feu01.ps5.update.playstation.net/0.0.0.0
address=/deu01.ps5.update.playstation.net/0.0.0.0
address=/fjp01.ps5.update.playstation.net/0.0.0.0
address=/djp01.ps5.update.playstation.net/0.0.0.0
address=/update.playstation.org.edgesuite.net/0.0.0.0
address=/playstation.sony.akadns.net/0.0.0.0

# Telemetry & analytics
address=/telemetry-console.api.playstation.com/0.0.0.0
address=/telemetry-web.api.playstation.com/0.0.0.0
address=/smetrics.aem.playstation.com/0.0.0.0
address=/telemetry-schema-app.rnps.dl.playstation.net/0.0.0.0

# Common DNS-bypass / CDN endpoints (review before enabling if you need PSN/store)
address=/cloudflare-dns.com/0.0.0.0
EOF

# 7. dnsmasq DHCP + AAAA filter + captured AP_IP
cat >/etc/dnsmasq.d/ps5.conf <<EOF
interface=${AP_IFACE}
listen-address=127.0.0.1,${AP_IP}
bind-interfaces
filter-AAAA
dhcp-range=${DHCP_START},${DHCP_END},${AP_MASK},12h
dhcp-option=option:router,${AP_IP}
dhcp-option=option:dns-server,${AP_IP}
no-resolv
server=1.1.1.1
server=9.9.9.9
EOF

if [ "${ENABLE_MANUALS_SPOOF}" = "true" ]; then
  echo "address=/manuals.playstation.net/${AP_IP}" >>/etc/dnsmasq.d/ps5.conf
fi

# 8. Self-signed TLS cert (for optional HTTPS / manuals.playstation.net flows)
mkdir -p /etc/nginx/certs
if [ ! -f /etc/nginx/certs/ps5.crt ]; then
  openssl req -x509 -nodes -newkey rsa:2048 -days 3650 \
    -keyout /etc/nginx/certs/ps5.key \
    -out /etc/nginx/certs/ps5.crt \
    -subj "/CN=manuals.playstation.net" \
    -addext "subjectAltName=DNS:manuals.playstation.net,IP:${AP_IP}"
fi

# 9. nginx HTTP + HTTPS host for elnino
cat >/etc/nginx/sites-available/elnino <<EOF
server {
    listen 80 default_server;
    listen 443 ssl default_server;
    server_name _;

    ssl_certificate /etc/nginx/certs/ps5.crt;
    ssl_certificate_key /etc/nginx/certs/ps5.key;

    root ${REPO_DIR};
    index index.html;

    add_header Cache-Control "no-store, no-cache, must-revalidate" always;

    location / {
        try_files \$uri \$uri/ =404;
    }
}
EOF
rm -f /etc/nginx/sites-enabled/default
ln -sf /etc/nginx/sites-available/elnino /etc/nginx/sites-enabled/elnino
nginx -t

# 10. Periodic git sync timer
cat >/usr/local/bin/sync-elnino.sh <<EOF
#!/usr/bin/env bash
set -euo pipefail

REPO_DIR="${REPO_DIR}"
BRANCH="\${1:-${REPO_BRANCH}}"

cd "\${REPO_DIR}"
OLD_HEAD="\$(git rev-parse HEAD)"
git fetch --depth 1 origin "\${BRANCH}"
git reset --hard FETCH_HEAD
NEW_HEAD="\$(git rev-parse HEAD)"

if [ "\${OLD_HEAD}" != "\${NEW_HEAD}" ]; then
  echo "elnino updated: \${OLD_HEAD} -> \${NEW_HEAD}"
  systemctl reload nginx || true
fi
EOF
chmod +x /usr/local/bin/sync-elnino.sh

cat >/etc/systemd/system/sync-elnino.service <<EOF
[Unit]
Description=Sync BreadJS elnino repository
After=network-online.target
Wants=network-online.target

[Service]
Type=oneshot
ExecStart=/usr/local/bin/sync-elnino.sh ${REPO_BRANCH}
EOF

cat >/etc/systemd/system/sync-elnino.timer <<EOF
[Unit]
Description=Run elnino git sync periodically

[Timer]
OnBootSec=5m
OnUnitActiveSec=${SYNC_INTERVAL}
RandomizedDelaySec=10m
Unit=sync-elnino.service

[Install]
WantedBy=timers.target
EOF

systemctl daemon-reload
systemctl enable --now ps5-ap-net.service nftables.service nginx.service dnsmasq.service hostapd.service sync-elnino.timer
systemctl restart nginx dnsmasq hostapd

echo "Done | WAN_IP=${WAN_IP:-none} | AP_IP=${AP_IP} | SSID=${AP_SSID}"
