#!/usr/bin/env bash
set -euo pipefail

# --- Configurable parameters ---
REPO_URL="https://github.com/BreadJS/elnino.git"
REPO_DIR="/opt/elnino"
REPO_BRANCH="main"
AP_IFACE="wlan0"
WAN_IFACE="eth0"
AP_IP_CIDR="192.168.50.1/24"
AP_IP="192.168.50.1"
DHCP_START="192.168.50.10"
DHCP_END="192.168.50.50"
AP_SSID="PS5-Host"
AP_PSK="ChangeMeStrongPass"
SYNC_INTERVAL="4h"
# -------------------------------

if [ "${EUID}" -ne 0 ]; then
  echo "Run as root: sudo bash $0" >&2
  exit 1
fi

export DEBIAN_FRONTEND=noninteractive
apt-get update
apt-get install -y --no-install-recommends git hostapd dnsmasq nftables nginx ca-certificates

systemctl unmask hostapd

# 1. Clone or refresh elnino (shallow-safe)
if [ ! -d "${REPO_DIR}/.git" ]; then
  mkdir -p "${REPO_DIR}"
  git clone --depth 1 --branch "${REPO_BRANCH}" "${REPO_URL}" "${REPO_DIR}"
else
  git -C "${REPO_DIR}" fetch --depth 1 origin "${REPO_BRANCH}"
  git -C "${REPO_DIR}" reset --hard FETCH_HEAD
fi

# 2. Prevent NetworkManager/dhcpcd from clobbering wlan0 if present
if [ -d /etc/NetworkManager/conf.d ]; then
  cat >/etc/NetworkManager/conf.d/99-unmanage-wlan0.conf <<EOF
[keyfile]
unmanaged-devices=interface-name:${AP_IFACE}
EOF
fi

# 3. Static IP persistence for wlan0 via systemd-networkd drop-in or rc service
cat >/usr/local/bin/ps5-ap-net.sh <<EOF
#!/usr/bin/env bash
set -euo pipefail
ip link set dev ${AP_IFACE} down || true
ip addr flush dev ${AP_IFACE} || true
ip addr add ${AP_IP_CIDR} dev ${AP_IFACE}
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

# 4. hostapd AP config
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
    iif "${AP_IFACE}" tcp dport { 53, 80 } accept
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

# 6. dnsmasq DHCP + Sony DNS sinkhole
cat >/etc/dnsmasq.d/ps5.conf <<EOF
interface=${AP_IFACE}
bind-interfaces
dhcp-range=${DHCP_START},${DHCP_END},255.255.255.0,12h
dhcp-option=option:router,${AP_IP}
dhcp-option=option:dns-server,${AP_IP}
no-resolv
server=1.1.1.1
server=9.9.9.9

address=/update.playstation.net/0.0.0.0
address=/fus01.ps5.update.playstation.net/0.0.0.0
address=/feu01.ps5.update.playstation.net/0.0.0.0
address=/telemetry.api.playstation.com/0.0.0.0
EOF

# 7. nginx static host for elnino
cat >/etc/nginx/sites-available/elnino <<EOF
server {
    listen 80 default_server;
    server_name _;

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

# 8. Periodic git sync timer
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

echo "Done. AP SSID: ${AP_SSID} | GW/DNS/Host IP: ${AP_IP}"
