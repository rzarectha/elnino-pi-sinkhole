#!/usr/bin/env bash
set -euo pipefail

# Everything is inside main() so a truncated copy fails before changing anything.
# Do not indent the body: heredoc terminators must stay at column 0.
main() {

# ==============================================================================
# pi-elnino-ap (v3) — Raspberry Pi 4 Isolated PS5 Exploit Host & AP Setup
#
# AI Generation Notice:
# This script and its generated configs/helpers were generated with AI assistance
# and should be reviewed against your target Raspberry Pi / PS5 environment
# before execution. Review all network, firewall, and DNS rules. Use at own risk.
# ==============================================================================

CONFIG_DIR="/etc/pi-elnino-ap"
STATE_DIR="/var/lib/pi-elnino-ap"
BACKUP_DIR="/var/backups/pi-elnino-ap/orig"

die() { echo "ERROR: $*" >&2; exit 1; }
warn() { echo "WARN: $*" >&2; }

# Capture explicit caller environment overrides before loading saved state
ENV_REPO_URL="${REPO_URL-}"
ENV_REPO_DIR="${REPO_DIR-}"
ENV_REPO_BRANCH="${REPO_BRANCH-}"
ENV_REQUIRED_FILES="${REQUIRED_FILES-}"
ENV_AP_IFACE="${AP_IFACE-}"
ENV_WAN_IFACE="${WAN_IFACE-}"
ENV_SSH_PORT="${SSH_PORT-}"
ENV_COUNTRY_CODE="${COUNTRY_CODE-}"
ENV_AP_CHANNEL="${AP_CHANNEL-}"
ENV_AP_CIDR="${AP_CIDR-}"
ENV_DHCP_START="${DHCP_START-}"
ENV_DHCP_END="${DHCP_END-}"
ENV_AP_SSID="${AP_SSID-}"
ENV_AP_PSK="${AP_PSK-}"
ENV_WAN_MODE="${WAN_MODE-}"
ENV_ENABLE_MANUALS_SPOOF="${ENABLE_MANUALS_SPOOF-}"
ENV_DNS_LOG_QUERIES="${DNS_LOG_QUERIES-}"
ENV_AUTO_SYNC="${AUTO_SYNC-}"
ENV_SYNC_INTERVAL="${SYNC_INTERVAL-}"

[[ "${EUID}" -eq 0 ]] || die "Run as root: sudo -E bash $0"

# Load saved settings if re-running on an existing installation
SAVED_AP_CIDR=""
SAVED_WAN_MODE=""
if [[ -f "${CONFIG_DIR}/config.env" ]]; then
  # shellcheck source=/dev/null
  source "${CONFIG_DIR}/config.env"
  SAVED_AP_CIDR="${AP_CIDR:-}"
fi
if [[ -f "${CONFIG_DIR}/psk.env" ]]; then
  # shellcheck source=/dev/null
  source "${CONFIG_DIR}/psk.env"
fi
if [[ -f "${CONFIG_DIR}/wan_mode" ]]; then
  SAVED_WAN_MODE="$(cat "${CONFIG_DIR}/wan_mode" 2>/dev/null || true)"
fi

# Precedence: explicit env var > saved value > default
REPO_URL="${ENV_REPO_URL:-${REPO_URL:-https://github.com/BreadJS/elnino.git}}"
REPO_DIR="${ENV_REPO_DIR:-${REPO_DIR:-/opt/elnino}}"
REPO_BRANCH="${ENV_REPO_BRANCH:-${REPO_BRANCH:-main}}"
REQUIRED_FILES="${ENV_REQUIRED_FILES:-${REQUIRED_FILES:-index.html elfldr.elf}}"
AP_IFACE="${ENV_AP_IFACE:-${AP_IFACE:-wlan0}}"
WAN_IFACE="${ENV_WAN_IFACE:-${WAN_IFACE:-eth0}}"
COUNTRY_CODE="${ENV_COUNTRY_CODE:-${COUNTRY_CODE:-}}"
[[ -n "${COUNTRY_CODE}" ]] || die "Set COUNTRY_CODE on first install, e.g. sudo -E COUNTRY_CODE=RO bash $0"
AP_CHANNEL="${ENV_AP_CHANNEL:-${AP_CHANNEL:-6}}"
AP_CIDR="${ENV_AP_CIDR:-${AP_CIDR:-192.168.50.1/24}}"
AP_SSID="${ENV_AP_SSID:-${AP_SSID:-PS5-Host}}"
WAN_MODE="${ENV_WAN_MODE:-${SAVED_WAN_MODE:-off}}"
ENABLE_MANUALS_SPOOF="${ENV_ENABLE_MANUALS_SPOOF:-${ENABLE_MANUALS_SPOOF:-true}}"
DNS_LOG_QUERIES="${ENV_DNS_LOG_QUERIES:-${DNS_LOG_QUERIES:-false}}"
AUTO_SYNC="${ENV_AUTO_SYNC:-${AUTO_SYNC:-false}}"
SYNC_INTERVAL="${ENV_SYNC_INTERVAL:-${SYNC_INTERVAL:-4h}}"

if [[ -n "${ENV_SSH_PORT}" ]]; then
  SSH_PORT="${ENV_SSH_PORT}"
elif [[ -z "${SSH_PORT:-}" ]]; then
  if [[ -n "${SSH_CONNECTION:-}" ]]; then
    SSH_PORT="$(awk '{print $4}' <<< "${SSH_CONNECTION}")"
  elif command -v sshd >/dev/null 2>&1; then
    SSH_PORT="$(sshd -T 2>/dev/null | awk '$1=="port"{print $2; exit}' || true)"
  fi
  SSH_PORT="${SSH_PORT:-22}"
fi

# Re-derive DHCP bounds if AP_CIDR changed and caller did not set DHCP_*
if [[ -n "${SAVED_AP_CIDR}" && "${AP_CIDR}" != "${SAVED_AP_CIDR}" ]]; then
  [[ -n "${ENV_DHCP_START}" ]] || DHCP_START=""
  [[ -n "${ENV_DHCP_END}" ]] || DHCP_END=""
fi
DHCP_START="${ENV_DHCP_START:-${DHCP_START:-}}"
DHCP_END="${ENV_DHCP_END:-${DHCP_END:-}}"

# --- Helpers ------------------------------------------------------------------
validate_ip() {
  local ip="$1" IFS=. a b c d
  # Reject leading zeros in octets so configs always receive canonical IPv4 strings
  [[ "${ip}" =~ ^(0|[1-9][0-9]{0,2})(\.(0|[1-9][0-9]{0,2})){3}$ ]] || return 1
  read -r a b c d <<< "${ip}"
  (( a <= 255 && b <= 255 && c <= 255 && d <= 255 ))
}

ip_to_int() {
  local IFS=. a b c d
  read -r a b c d <<< "$1"
  printf '%u\n' $(( (a << 24) | (b << 16) | (c << 8) | d ))
}

int_to_ip() {
  local n="$1"
  printf '%u.%u.%u.%u\n' \
    $(( (n >> 24) & 255 )) $(( (n >> 16) & 255 )) $(( (n >> 8) & 255 )) $(( n & 255 ))
}

generate_psk() {
  local out="" chunk
  while (( ${#out} < 16 )); do
    chunk="$(dd if=/dev/urandom bs=64 count=1 2>/dev/null | LC_ALL=C tr -dc 'A-Za-z0-9')"
    out+="${chunk}"
  done
  printf '%s\n' "${out:0:16}"
}

backup_once() {
  local src="$1" dst
  [[ -e "${src}" ]] || return 0
  dst="${BACKUP_DIR}${src}"
  if [[ ! -e "${dst}" ]]; then
    mkdir -p "$(dirname "${dst}")"
    cp -a "${src}" "${dst}"
  fi
}

# --- Pre-flight validation (before mutating system state) ---------------------
[[ "${AP_IFACE}" != "${WAN_IFACE}" ]] || die "AP_IFACE and WAN_IFACE must differ"
[[ -d "/sys/class/net/${AP_IFACE}" ]] || die "AP interface '${AP_IFACE}' not found"
[[ -d "/sys/class/net/${WAN_IFACE}" ]] || die "WAN interface '${WAN_IFACE}' not found"

WAN_IP="$(ip -4 -o addr show dev "${WAN_IFACE}" scope global 2>/dev/null | awk '{print $4}' | cut -d/ -f1 | head -n1 || true)"
[[ -n "${WAN_IP}" ]] || die "WAN interface '${WAN_IFACE}' has no IPv4 address; connect and run over Ethernet (${WAN_IFACE})"

[[ "${SSH_PORT}" =~ ^[0-9]+$ ]] && (( SSH_PORT >= 1 && SSH_PORT <= 65535 )) || die "Invalid SSH_PORT: ${SSH_PORT}"

# Anti-lockout guard: verify active SSH does not terminate on AP_IFACE
AP_CURRENT_IPS="$(ip -o addr show dev "${AP_IFACE}" 2>/dev/null | awk '{print $4}' | cut -d/ -f1 || true)"
if [[ -n "${SSH_CONNECTION:-}" ]]; then
  SSH_DST_IP="$(awk '{print $3}' <<< "${SSH_CONNECTION}")"
  if [[ -n "${AP_CURRENT_IPS}" ]] && grep -qxF "${SSH_DST_IP}" <<< "${AP_CURRENT_IPS}"; then
    die "Active SSH session terminates on ${AP_IFACE} (${SSH_DST_IP}); reconnect via ${WAN_IFACE} (${WAN_IP}) to avoid lockout"
  fi
elif [[ -n "${AP_CURRENT_IPS}" ]] && command -v ss >/dev/null 2>&1; then
  # Fallback if caller used sudo without -E (which strips SSH_CONNECTION)
  SSH_LOCAL_IPS="$(ss -tnH state established "( sport = :${SSH_PORT} )" 2>/dev/null \
    | awk '{print $4}' | sed -E 's/^\[?([^]]+)\]:[0-9]+$/\1/; s/^::ffff://' || true)"
  if [[ -n "${SSH_LOCAL_IPS}" ]]; then
    while IFS= read -r ap_addr; do
      [[ -n "${ap_addr}" ]] || continue
      if grep -qxF "${ap_addr}" <<< "${SSH_LOCAL_IPS}"; then
        die "Established SSH session detected on ${AP_IFACE} (${ap_addr}); reconnect via ${WAN_IFACE} (${WAN_IP}) before running"
      fi
    done <<< "${AP_CURRENT_IPS}"
  fi
fi

[[ "${COUNTRY_CODE}" =~ ^[A-Z]{2}$ ]] || die "COUNTRY_CODE must be 2 uppercase letters (got '${COUNTRY_CODE}')"
[[ "${AP_CHANNEL}" =~ ^[0-9]+$ ]] && (( AP_CHANNEL >= 1 && AP_CHANNEL <= 13 )) \
  || die "Invalid AP_CHANNEL: ${AP_CHANNEL} (must be 1-13 for 2.4 GHz 802.11g/n)"
if (( AP_CHANNEL > 11 )) && [[ "${COUNTRY_CODE}" == "US" || "${COUNTRY_CODE}" == "CA" ]]; then
  warn "Channel ${AP_CHANNEL} is disallowed in ${COUNTRY_CODE}; use channels 1-11"
fi
[[ "${WAN_MODE}" == "on" || "${WAN_MODE}" == "off" ]] || die "WAN_MODE must be 'on' or 'off'"
[[ "${ENABLE_MANUALS_SPOOF}" == "true" || "${ENABLE_MANUALS_SPOOF}" == "false" ]] || die "ENABLE_MANUALS_SPOOF must be true/false"
[[ "${DNS_LOG_QUERIES}" == "true" || "${DNS_LOG_QUERIES}" == "false" ]] || die "DNS_LOG_QUERIES must be true/false"
[[ "${AUTO_SYNC}" == "true" || "${AUTO_SYNC}" == "false" ]] || die "AUTO_SYNC must be true/false"
[[ "${AP_SSID}" != *$'\n'* && "${AP_SSID}" != *$'\r'* ]] || die "AP_SSID must not contain line breaks"

SSID_BYTES="$(LC_ALL=C printf '%s' "${AP_SSID}" | wc -c)"
(( SSID_BYTES >= 1 && SSID_BYTES <= 32 )) || die "AP_SSID must be 1-32 bytes (got ${SSID_BYTES})"

GENERATED_PSK="false"
AP_PSK="${ENV_AP_PSK:-${AP_PSK:-}}"
if [[ -z "${AP_PSK}" ]]; then
  AP_PSK="$(generate_psk)"
  GENERATED_PSK="true"
fi
[[ "${AP_PSK}" != "ChangeMeStrongPass" ]] || die "Refusing public placeholder AP_PSK; set AP_PSK or leave unset to auto-generate"
[[ "${AP_PSK}" != *$'\n'* && "${AP_PSK}" != *$'\r'* ]] || die "AP_PSK must not contain line breaks"
PSK_BYTES="$(LC_ALL=C printf '%s' "${AP_PSK}" | wc -c)"
(( PSK_BYTES >= 8 && PSK_BYTES <= 63 )) || die "AP_PSK must be 8-63 bytes (got ${PSK_BYTES})"

# Subnet math & DHCP range validation
[[ "${AP_CIDR}" =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}/([0-9]{1,2})$ ]] || die "Invalid AP_CIDR: ${AP_CIDR}"
AP_IP="${AP_CIDR%%/*}"
AP_PREFIX="${AP_CIDR##*/}"
validate_ip "${AP_IP}" || die "Invalid AP IPv4 address (no leading zeros): ${AP_IP}"
(( AP_PREFIX >= 8 && AP_PREFIX <= 30 )) || die "AP_PREFIX must be 8-30 (got /${AP_PREFIX})"

MASK_INT=$(( (0xFFFFFFFF << (32 - AP_PREFIX)) & 0xFFFFFFFF ))
AP_MASK="$(int_to_ip "${MASK_INT}")"
AP_INT="$(ip_to_int "${AP_IP}")"
NET_INT=$(( AP_INT & MASK_INT ))
BCAST_INT=$(( NET_INT | (~MASK_INT & 0xFFFFFFFF) ))
HOST_MIN=$(( NET_INT + 1 ))
HOST_MAX=$(( BCAST_INT - 1 ))

(( AP_INT > NET_INT && AP_INT < BCAST_INT )) || die "AP_IP ${AP_IP} cannot be network or broadcast address"

if [[ -z "${DHCP_START}" || -z "${DHCP_END}" ]]; then
  if (( BCAST_INT - NET_INT >= 64 && AP_INT < NET_INT + 10 )); then
    DHCP_START="$(int_to_ip $(( NET_INT + 10 )))"
    DHCP_END="$(int_to_ip $(( NET_INT + 50 )))"
  elif (( AP_INT == HOST_MIN )); then
    DHCP_START="$(int_to_ip $(( HOST_MIN + 1 )))"
    DHCP_END="$(int_to_ip "${HOST_MAX}")"
  else
    DHCP_START="$(int_to_ip "${HOST_MIN}")"
    DHCP_END="$(int_to_ip $(( AP_INT - 1 )))"
  fi
fi

validate_ip "${DHCP_START}" || die "Invalid DHCP_START: ${DHCP_START}"
validate_ip "${DHCP_END}" || die "Invalid DHCP_END: ${DHCP_END}"
START_INT="$(ip_to_int "${DHCP_START}")"
END_INT="$(ip_to_int "${DHCP_END}")"
(( START_INT >= HOST_MIN && END_INT <= HOST_MAX && START_INT <= END_INT )) \
  || die "DHCP range ${DHCP_START}-${DHCP_END} outside usable subnet for ${AP_CIDR}"
(( AP_INT < START_INT || AP_INT > END_INT )) \
  || die "AP_IP ${AP_IP} overlaps DHCP range ${DHCP_START}-${DHCP_END}"

# --- Persist configuration safely (%q escaping; secrets in 0600 file) ---------
mkdir -p "${CONFIG_DIR}" "${STATE_DIR}" "${BACKUP_DIR}"
# Take backups only on the first install, so our own files are never saved as originals
if [[ ! -e "${BACKUP_DIR}/.done" && ! -e "${CONFIG_DIR}/config.env" ]]; then
  for f in /etc/nftables.conf /etc/hostapd/hostapd.conf /etc/default/hostapd \
           /etc/default/dnsmasq /etc/nginx/sites-enabled/default /etc/dhcpcd.conf; do
    backup_once "$f"
  done
  touch "${BACKUP_DIR}/.done"
fi

{
  printf 'REPO_URL=%q\n' "${REPO_URL}"
  printf 'REPO_DIR=%q\n' "${REPO_DIR}"
  printf 'REPO_BRANCH=%q\n' "${REPO_BRANCH}"
  printf 'REQUIRED_FILES=%q\n' "${REQUIRED_FILES}"
  printf 'AP_IFACE=%q\n' "${AP_IFACE}"
  printf 'WAN_IFACE=%q\n' "${WAN_IFACE}"
  printf 'SSH_PORT=%q\n' "${SSH_PORT}"
  printf 'COUNTRY_CODE=%q\n' "${COUNTRY_CODE}"
  printf 'AP_CHANNEL=%q\n' "${AP_CHANNEL}"
  printf 'AP_CIDR=%q\n' "${AP_CIDR}"
  printf 'AP_IP=%q\n' "${AP_IP}"
  printf 'AP_PREFIX=%q\n' "${AP_PREFIX}"
  printf 'AP_MASK=%q\n' "${AP_MASK}"
  printf 'DHCP_START=%q\n' "${DHCP_START}"
  printf 'DHCP_END=%q\n' "${DHCP_END}"
  printf 'AP_SSID=%q\n' "${AP_SSID}"
  printf 'ENABLE_MANUALS_SPOOF=%q\n' "${ENABLE_MANUALS_SPOOF}"
  printf 'DNS_LOG_QUERIES=%q\n' "${DNS_LOG_QUERIES}"
  printf 'AUTO_SYNC=%q\n' "${AUTO_SYNC}"
  printf 'SYNC_INTERVAL=%q\n' "${SYNC_INTERVAL}"
} >"${CONFIG_DIR}/config.env"
chmod 644 "${CONFIG_DIR}/config.env"

(
  umask 077
  printf 'AP_PSK=%q\n' "${AP_PSK}" >"${CONFIG_DIR}/psk.env"
)

# --- 1. Base packages (dnsmasq installed after AP IP & configs are staged) ----
export DEBIAN_FRONTEND=noninteractive
apt-get update
apt-get install -y --no-install-recommends \
  git hostapd nftables nginx openssl ca-certificates rfkill iw dnsutils curl netcat-openbsd

systemctl unmask hostapd

# --- 2. Unmanage AP_IFACE in NetworkManager / wpa_supplicant / dhcpcd ---------
if [[ -d /etc/NetworkManager/conf.d ]]; then
  cat >/etc/NetworkManager/conf.d/99-unmanage-ps5-ap.conf <<EOF
[keyfile]
unmanaged-devices=interface-name:${AP_IFACE}
EOF
  if systemctl is-active --quiet NetworkManager; then
    systemctl reload NetworkManager || true
  fi
fi

if command -v nmcli >/dev/null 2>&1 && systemctl is-active --quiet NetworkManager; then
  nmcli dev disconnect "${AP_IFACE}" 2>/dev/null || true
  nmcli dev set "${AP_IFACE}" managed no 2>/dev/null || true
fi

# Stop any standalone wpa_supplicant holding AP_IFACE so hostapd can bind nl80211
systemctl disable --now "wpa_supplicant@${AP_IFACE}.service" 2>/dev/null || true
if command -v wpa_cli >/dev/null 2>&1; then
  wpa_cli -i "${AP_IFACE}" terminate 2>/dev/null || true
fi

if [[ -f /etc/dhcpcd.conf ]] && ! grep -qxF "denyinterfaces ${AP_IFACE}" /etc/dhcpcd.conf; then
  printf '\n# Managed by pi-elnino-ap\ndenyinterfaces %s\n' "${AP_IFACE}" >>/etc/dhcpcd.conf
  if systemctl is-active --quiet dhcpcd; then
    systemctl restart dhcpcd || true
  fi
fi

# --- 3. Persistent AP interface init (waits for device unit on cold boot) -----
cat >/usr/local/bin/ps5-ap-net.sh <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
# shellcheck source=/etc/pi-elnino-ap/config.env
source /etc/pi-elnino-ap/config.env

rfkill unblock wifi || true
iw reg set "${COUNTRY_CODE}" 2>/dev/null || true

ip link set dev "${AP_IFACE}" down || true
ip addr flush dev "${AP_IFACE}" || true
ip addr add "${AP_IP}/${AP_PREFIX}" dev "${AP_IFACE}"
ip link set dev "${AP_IFACE}" up
# Disable Pi 4 brcmfmac Wi-Fi power management to prevent AP stalls/latency spikes
iw dev "${AP_IFACE}" set power_save off 2>/dev/null || true
EOF
chmod 755 /usr/local/bin/ps5-ap-net.sh

cat >/etc/systemd/system/ps5-ap-net.service <<EOF
[Unit]
Description=Configure static IP and RF state for PS5 AP interface
Wants=sys-subsystem-net-devices-${AP_IFACE}.device
After=sys-subsystem-net-devices-${AP_IFACE}.device
Before=hostapd.service dnsmasq.service

[Service]
Type=oneshot
ExecStart=/usr/local/bin/ps5-ap-net.sh
RemainAfterExit=yes

[Install]
WantedBy=multi-user.target
EOF

/usr/local/bin/ps5-ap-net.sh

# --- 4. Pre-seed dnsmasq defaults & configs, then install dnsmasq -------------
mkdir -p /etc/dnsmasq.d

# Critical on Debian/Pi OS: prevent dnsmasq postinst/systemd-helper from hijacking
# the Pi's own /etc/resolv.conf with 127.0.0.1 (which would break git clone / apt).
cat >/etc/default/dnsmasq <<'EOF'
ENABLED=1
IGNORE_RESOLVCONF=yes
DNSMASQ_EXCEPT="lo"
CONFIG_DIR=/etc/dnsmasq.d,.dpkg-dist,.dpkg-old,.dpkg-new
EOF

cat >/etc/dnsmasq.d/ps5-blocklist.conf <<'EOF'
# PS5 Firmware & System Update Servers (apex matches all subdomains)
address=/update.playstation.net/0.0.0.0
address=/update.playstation.org.edgesuite.net/0.0.0.0
address=/playstation.sony.akadns.net/0.0.0.0
address=/ps5-system.sec.np.dl.playstation.net/0.0.0.0
address=/gs2.ww.prod.dl.playstation.net/0.0.0.0
address=/nsx.np.dl.playstation.net/0.0.0.0

# Sony Telemetry, Analytics & Network Checks
address=/telemetry-console.api.playstation.com/0.0.0.0
address=/telemetry-web.api.playstation.com/0.0.0.0
address=/smetrics.aem.playstation.com/0.0.0.0
address=/telemetry-schema-app.rnps.dl.playstation.net/0.0.0.0
address=/get.net.playstation.net/0.0.0.0
address=/post.net.playstation.net/0.0.0.0
address=/ena.net.playstation.net/0.0.0.0

# Public DoH / DoT bootstrap domains
address=/cloudflare-dns.com/0.0.0.0
address=/dns.google/0.0.0.0
address=/dns.quad9.net/0.0.0.0
address=/doh.opendns.com/0.0.0.0
address=/dns.nextdns.io/0.0.0.0
address=/dns.adguard-dns.com/0.0.0.0
EOF

write_dnsmasq_main_conf() {
  local include_filter_aaaa="$1"
  {
    cat <<EOF
interface=${AP_IFACE}
except-interface=lo
listen-address=${AP_IP}
bind-interfaces
no-resolv
bogus-priv
domain-needed
dhcp-authoritative
dhcp-range=${DHCP_START},${DHCP_END},${AP_MASK},12h
dhcp-option=option:router,${AP_IP}
dhcp-option=option:dns-server,${AP_IP}

# Local RFC 8375 hostnames (avoids mDNS .local conflicts)
address=/elnino.home.arpa/${AP_IP}
address=/ps5.home.arpa/${AP_IP}
EOF
    [[ "${include_filter_aaaa}" == "true" ]] && echo "filter-AAAA"
    [[ "${DNS_LOG_QUERIES}" == "true" ]] && echo "log-queries"
    [[ "${ENABLE_MANUALS_SPOOF}" == "true" ]] && echo "address=/manuals.playstation.net/${AP_IP}"
  } >/etc/dnsmasq.d/ps5.conf
}

# Stage without filter-AAAA first so apt-get install never fails on older dnsmasq (<2.87)
write_dnsmasq_main_conf "false"
apt-get install -y --no-install-recommends dnsmasq

# Enable filter-AAAA if supported by the installed dnsmasq version (Bookworm 2.89+, Trixie 2.90+)
if dnsmasq --test --conf-file=/dev/null --filter-AAAA >/dev/null 2>&1; then
  write_dnsmasq_main_conf "true"
else
  warn "Installed dnsmasq does not support filter-AAAA; IPv6 AAAA records will not be filtered"
fi

# Ordering overrides (and enforce power_save off after hostapd initializes AP mode)
mkdir -p /etc/systemd/system/dnsmasq.service.d /etc/systemd/system/hostapd.service.d
cat >/etc/systemd/system/dnsmasq.service.d/ps5-order.conf <<'EOF'
[Unit]
After=ps5-ap-net.service
Requires=ps5-ap-net.service
EOF

cat >/etc/systemd/system/hostapd.service.d/ps5-order.conf <<EOF
[Unit]
After=ps5-ap-net.service
Requires=ps5-ap-net.service

[Service]
ExecStartPost=-/bin/sh -c 'iw dev ${AP_IFACE} set power_save off 2>/dev/null || true'
EOF

systemctl daemon-reload

# --- 5. hostapd AP config (umask 077 before write) ----------------------------
(
  umask 077
  cat >/etc/hostapd/hostapd.conf <<EOF
country_code=${COUNTRY_CODE}
ieee80211d=1
interface=${AP_IFACE}
driver=nl80211
ssid=${AP_SSID}
hw_mode=g
channel=${AP_CHANNEL}
ieee80211n=1
wmm_enabled=1
auth_algs=1
wpa=2
wpa_key_mgmt=WPA-PSK
rsn_pairwise=CCMP
wpa_passphrase=${AP_PSK}
EOF
)
chmod 600 /etc/hostapd/hostapd.conf

if [[ -f /etc/default/hostapd ]]; then
  sed -i 's|^#\?DAEMON_CONF=.*|DAEMON_CONF="/etc/hostapd/hostapd.conf"|' /etc/default/hostapd
else
  printf 'DAEMON_CONF="/etc/hostapd/hostapd.conf"\n' >/etc/default/hostapd
fi

# --- 6. Atomic firewall + DNS upstream renderer (Air-Gap vs Filtered-WAN) -----
cat >/usr/local/bin/ps5-render-nft.sh <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
# shellcheck source=/etc/pi-elnino-ap/config.env
source /etc/pi-elnino-ap/config.env

MODE="${1:-$(cat /etc/pi-elnino-ap/wan_mode 2>/dev/null || echo off)}"
[[ "${MODE}" == "on" || "${MODE}" == "off" ]] || { echo "Invalid mode: ${MODE}" >&2; exit 1; }

TMP_NFT="$(mktemp /etc/nftables.conf.XXXXXX)"
UPSTREAM_FILE="/etc/dnsmasq.d/ps5-upstream.conf"
UPSTREAM_BAK="$(mktemp)"
HAD_UPSTREAM="false"
[[ -f "${UPSTREAM_FILE}" ]] && { cp -a "${UPSTREAM_FILE}" "${UPSTREAM_BAK}"; HAD_UPSTREAM="true"; }

cleanup() {
  rm -f "${TMP_NFT}" "${UPSTREAM_BAK}"
}
trap cleanup EXIT

restore_upstream() {
  if [[ "${HAD_UPSTREAM}" == "true" ]]; then
    cp -a "${UPSTREAM_BAK}" "${UPSTREAM_FILE}"
  else
    rm -f "${UPSTREAM_FILE}"
  fi
}

if [[ "${MODE}" == "on" ]]; then
  cat >"${TMP_NFT}" <<NFT
flush ruleset

table inet filter {
  set rfc1918_v4 {
    type ipv4_addr
    flags interval
    elements = {
      10.0.0.0/8,
      100.64.0.0/10,
      169.254.0.0/16,
      172.16.0.0/12,
      192.168.0.0/16
    }
  }

  set doh_v4 {
    type ipv4_addr
    flags interval
    elements = {
      1.1.1.1, 1.0.0.1,
      8.8.8.8, 8.8.4.4,
      9.9.9.9, 149.112.112.112,
      208.67.222.222, 208.67.220.220,
      94.140.14.14, 94.140.15.15,
      45.90.28.0/24, 45.90.30.0/24
    }
  }

  chain input {
    type filter hook input priority 0; policy drop;
    ct state established,related accept
    iifname "lo" accept
    icmp type echo-request accept
    icmpv6 type { echo-request, nd-neighbor-solicit, nd-neighbor-advert, nd-router-advert } accept
    iifname "${WAN_IFACE}" udp sport 67 udp dport 68 accept
    iifname "${WAN_IFACE}" tcp dport ${SSH_PORT} accept
    iifname "${AP_IFACE}" udp dport { 53, 67 } accept
    iifname "${AP_IFACE}" tcp dport { 53, 80, 443 } accept
  }

  chain forward {
    type filter hook forward priority 0; policy drop;
    ct state established,related accept
    # Isolate home LAN and block DNS-over-TLS/QUIC, leaked DNS, and known DoH IPs
    iifname "${AP_IFACE}" ip daddr @rfc1918_v4 drop
    iifname "${AP_IFACE}" tcp dport { 53, 853 } drop
    iifname "${AP_IFACE}" udp dport { 53, 853 } drop
    iifname "${AP_IFACE}" ip daddr @doh_v4 tcp dport 443 drop
    iifname "${AP_IFACE}" ip daddr @doh_v4 udp dport 443 drop
    # IPv4-only egress prevents IPv6 sinkhole bypass
    meta nfproto ipv4 iifname "${AP_IFACE}" oifname "${WAN_IFACE}" accept comment "ps5-wan-egress"
  }
}

table ip nat {
  chain prerouting {
    type nat hook prerouting priority dstnat; policy accept;
    iifname "${AP_IFACE}" udp dport 53 redirect to :53
    iifname "${AP_IFACE}" tcp dport 53 redirect to :53
  }
  chain postrouting {
    type nat hook postrouting priority srcnat; policy accept;
    oifname "${WAN_IFACE}" masquerade
  }
}
NFT
  printf 'server=1.1.1.1\nserver=9.9.9.9\n' >"${UPSTREAM_FILE}"
  SYSCTL_VAL=1
else
  cat >"${TMP_NFT}" <<NFT
flush ruleset

table inet filter {
  chain input {
    type filter hook input priority 0; policy drop;
    ct state established,related accept
    iifname "lo" accept
    icmp type echo-request accept
    icmpv6 type { echo-request, nd-neighbor-solicit, nd-neighbor-advert, nd-router-advert } accept
    iifname "${WAN_IFACE}" udp sport 67 udp dport 68 accept
    iifname "${WAN_IFACE}" tcp dport ${SSH_PORT} accept
    iifname "${AP_IFACE}" udp dport { 53, 67 } accept
    iifname "${AP_IFACE}" tcp dport { 53, 80, 443 } accept
  }

  chain forward {
    type filter hook forward priority 0; policy drop;
  }
}

table ip nat {
  chain prerouting {
    type nat hook prerouting priority dstnat; policy accept;
    iifname "${AP_IFACE}" udp dport 53 redirect to :53
    iifname "${AP_IFACE}" tcp dport 53 redirect to :53
  }
}
NFT
  # Sinkhole all unmatched domains immediately to 0.0.0.0 instead of returning REFUSED
  # (avoids PS5 resolver retry stalls; specific address= rules still take precedence).
  printf 'address=/#/0.0.0.0\n' >"${UPSTREAM_FILE}"
  SYSCTL_VAL=0
fi

# Validate both nftables and dnsmasq BEFORE mutating live rules
if ! nft -c -f "${TMP_NFT}"; then
  restore_upstream
  exit 1
fi
if ! dnsmasq --test -7 /etc/dnsmasq.d,.dpkg-dist,.dpkg-old,.dpkg-new; then
  restore_upstream
  exit 1
fi

chmod 644 "${TMP_NFT}"
mv "${TMP_NFT}" /etc/nftables.conf
printf 'net.ipv4.ip_forward=%s\n' "${SYSCTL_VAL}" >/etc/sysctl.d/99-ps5-ap.conf
sysctl -q -p /etc/sysctl.d/99-ps5-ap.conf
nft -f /etc/nftables.conf

if systemctl is-active --quiet dnsmasq; then
  systemctl restart dnsmasq
fi

printf '%s\n' "${MODE}" >/etc/pi-elnino-ap/wan_mode
EOF
chmod 755 /usr/local/bin/ps5-render-nft.sh
/usr/local/bin/ps5-render-nft.sh "${WAN_MODE}"

# --- 7. Validated git sync script + opt-in systemd timer ----------------------
cat >/usr/local/bin/sync-elnino.sh <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
umask 022
# shellcheck source=/etc/pi-elnino-ap/config.env
source /etc/pi-elnino-ap/config.env

PIN_FILE="/etc/pi-elnino-ap/pinned"
PREV_FILE="/var/lib/pi-elnino-ap/prev_commit"
FORCE="false"

if [[ "${1:-}" == "--force" ]]; then
  FORCE="true"
  if [[ -s "${PIN_FILE}" ]]; then
    echo "Force sync: clearing pin ($(cat "${PIN_FILE}"))"
    rm -f "${PIN_FILE}"
  fi
fi

if [[ -s "${PIN_FILE}" && "${FORCE}" != "true" ]]; then
  echo "Sync skipped: pinned to $(cat "${PIN_FILE}") (run 'ps5-ctl unpin' or 'ps5-ctl sync --force')"
  exit 0
fi

cd "${REPO_DIR}" || exit 1
OLD_HEAD="$(git rev-parse HEAD)"
git fetch --tags origin "${REPO_BRANCH}"
NEW_HEAD="$(git rev-parse FETCH_HEAD)"

if [[ "${OLD_HEAD}" == "${NEW_HEAD}" ]]; then
  echo "elnino already up to date (${OLD_HEAD:0:8})"
  exit 0
fi

read -r -a req_files <<< "${REQUIRED_FILES}"
for required in "${req_files[@]}"; do
  if ! git cat-file -e "${NEW_HEAD}:${required}" 2>/dev/null; then
    echo "ABORT: upstream ${NEW_HEAD:0:8} missing '${required}'; keeping ${OLD_HEAD:0:8}" >&2
    exit 1
  fi
done

printf '%s\n' "${OLD_HEAD}" >"${PREV_FILE}"
git reset --hard "${NEW_HEAD}"
chmod -R a+rX "${REPO_DIR}"
echo "elnino updated: ${OLD_HEAD:0:8} -> ${NEW_HEAD:0:8}"
EOF
chmod 755 /usr/local/bin/sync-elnino.sh

cat >/etc/systemd/system/sync-elnino.service <<'EOF'
[Unit]
Description=Sync BreadJS elnino repository with entrypoint validation
After=network-online.target nftables.service
Wants=network-online.target

[Service]
Type=oneshot
ExecStart=/usr/local/bin/sync-elnino.sh
EOF

cat >/etc/systemd/system/sync-elnino.timer <<EOF
[Unit]
Description=Run elnino git sync periodically (opt-in via ps5-ctl autosync on)

[Timer]
OnBootSec=5m
OnUnitActiveSec=${SYNC_INTERVAL}
RandomizedDelaySec=10m
Unit=sync-elnino.service

[Install]
WantedBy=timers.target
EOF

# --- 8. Clone or sync BreadJS/elnino (full history; world-readable for nginx) -
(
  umask 022
  if [[ ! -d "${REPO_DIR}/.git" ]]; then
    mkdir -p "${REPO_DIR}"
    git clone --branch "${REPO_BRANCH}" "${REPO_URL}" "${REPO_DIR}"
    read -r -a req_files <<< "${REQUIRED_FILES}"
    for required in "${req_files[@]}"; do
      [[ -f "${REPO_DIR}/${required}" ]] || die "Cloned repo missing required file: ${required}"
    done
    chmod -R a+rX "${REPO_DIR}"
  else
    # Unshallow if migrating from an older shallow clone so check/rollback/pin always work
    if [[ -f "${REPO_DIR}/.git/shallow" ]]; then
      git -C "${REPO_DIR}" fetch --unshallow origin "${REPO_BRANCH}" 2>/dev/null || true
    fi
    git -C "${REPO_DIR}" remote set-url origin "${REPO_URL}"
    /usr/local/bin/sync-elnino.sh
  fi
)

# --- 9. Self-signed TLS cert (exact IP verification + modern X.509 extensions)
mkdir -p /etc/nginx/certs
if [[ ! -f /etc/nginx/certs/ps5.crt ]] || \
   ! openssl x509 -in /etc/nginx/certs/ps5.crt -noout -checkip "${AP_IP}" 2>/dev/null | grep -q "does match"; then
  (
    umask 077
    openssl req -x509 -nodes -newkey rsa:2048 -days 825 \
      -keyout /etc/nginx/certs/ps5.key \
      -out /etc/nginx/certs/ps5.crt \
      -subj "/CN=manuals.playstation.net" \
      -addext "basicConstraints=CA:FALSE" \
      -addext "keyUsage=digitalSignature,keyEncipherment" \
      -addext "extendedKeyUsage=serverAuth" \
      -addext "subjectAltName=DNS:manuals.playstation.net,DNS:elnino.home.arpa,DNS:ps5.home.arpa,IP:${AP_IP}"
  )
  chmod 644 /etc/nginx/certs/ps5.crt
fi

# --- 10. nginx HTTP/HTTPS host (blocks dotfiles, redirects User's Guide) ------
cat >/etc/nginx/sites-available/elnino <<EOF
server {
    listen 80 default_server;
    listen 443 ssl default_server;
    server_name _;

    ssl_certificate /etc/nginx/certs/ps5.crt;
    ssl_certificate_key /etc/nginx/certs/ps5.key;

    root ${REPO_DIR};
    index index.html;

    access_log /var/log/nginx/elnino-access.log;
    error_log  /var/log/nginx/elnino-error.log warn;

    gzip off;
    add_header Cache-Control "no-store, no-cache, must-revalidate" always;

    # Rewrite hardcoded raw GitHub payload URLs to local HTTP for air-gapped elfldr
    sub_filter_types text/javascript application/javascript;
    sub_filter_once off;
    sub_filter 'https://raw.githubusercontent.com/BreadJS/elnino/main/' 'http://${AP_IP}/';

    location ~ /\. {
        deny all;
    }

    location ^~ /document/ {
        return 302 \$scheme://\$host/;
    }

    location / {
        try_files \$uri \$uri/ =404;
    }
}
EOF
rm -f /etc/nginx/sites-enabled/default
ln -sf /etc/nginx/sites-available/elnino /etc/nginx/sites-enabled/elnino
nginx -t

# --- 11. Unified management, lease & payload CLI (/usr/local/bin/ps5-ctl) -----
cat >/usr/local/bin/ps5-ctl <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
# shellcheck source=/etc/pi-elnino-ap/config.env
source /etc/pi-elnino-ap/config.env

PIN_FILE="/etc/pi-elnino-ap/pinned"
PREV_FILE="/var/lib/pi-elnino-ap/prev_commit"
MODE_FILE="/etc/pi-elnino-ap/wan_mode"
HOSTS_FILE="/etc/dnsmasq.d/ps5-hosts.conf"
BACKUP_DIR="/var/backups/pi-elnino-ap/orig"
DNSMASQ_TEST_ARGS=(--test -7 "/etc/dnsmasq.d,.dpkg-dist,.dpkg-old,.dpkg-new")

require_root() {
  [[ "${EUID}" -eq 0 ]] || { echo "Run with sudo: sudo ps5-ctl $*" >&2; exit 1; }
}

validate_ip() {
  local ip="$1" IFS=. a b c d
  [[ "${ip}" =~ ^(0|[1-9][0-9]{0,2})(\.(0|[1-9][0-9]{0,2})){3}$ ]] || return 1
  read -r a b c d <<< "${ip}"
  (( a <= 255 && b <= 255 && c <= 255 && d <= 255 ))
}

ip_to_int() {
  local IFS=. a b c d
  read -r a b c d <<< "$1"
  printf '%u\n' $(( (a << 24) | (b << 16) | (c << 8) | d ))
}

validate_mac() {
  [[ "$1" =~ ^([0-9A-Fa-f]{2}:){5}[0-9A-Fa-f]{2}$ ]]
}

ip_in_ap_subnet() {
  local ip="$1" mask_int ap_int net_int bcast_int target_int
  validate_ip "${ip}" || return 1
  mask_int=$(( (0xFFFFFFFF << (32 - AP_PREFIX)) & 0xFFFFFFFF ))
  ap_int="$(ip_to_int "${AP_IP}")"
  net_int=$(( ap_int & mask_int ))
  bcast_int=$(( net_int | (~mask_int & 0xFFFFFFFF) ))
  target_int="$(ip_to_int "${ip}")"
  (( target_int > net_int && target_int < bcast_int && target_int != ap_int ))
}

resolve_ps5_ip() {
  local pinned_ip lease_count
  if [[ -s "${HOSTS_FILE}" ]]; then
    pinned_ip="$(awk -F',' '/^dhcp-host=/{print $3; exit}' "${HOSTS_FILE}" 2>/dev/null || true)"
    if [[ -n "${pinned_ip}" ]] && validate_ip "${pinned_ip}"; then
      printf '%s\n' "${pinned_ip}"
      return 0
    fi
  fi
  if [[ -s /var/lib/misc/dnsmasq.leases ]]; then
    lease_count="$(wc -l < /var/lib/misc/dnsmasq.leases)"
    if (( lease_count == 1 )); then
      awk '{print $3; exit}' /var/lib/misc/dnsmasq.leases
      return 0
    fi
  fi
  return 1
}

cmd_status() {
  local rc=0 saved_mode live_fwd fwd_chain live_mode wan_ip head_sha head_date pin_state
  local svc state dns_block dns_catchall dns_manual https_code ug_code req code req_files
  local timer_state auto_sync_cfg

  saved_mode="$(cat "${MODE_FILE}" 2>/dev/null || echo off)"
  auto_sync_cfg="${AUTO_SYNC:-false}"
  live_fwd="$(cat /proc/sys/net/ipv4/ip_forward 2>/dev/null || echo '?')"
  if [[ "${EUID}" -eq 0 ]]; then
    fwd_chain="$(nft list chain inet filter forward 2>/dev/null || true)"
    if [[ "${live_fwd}" == "0" ]] && grep -q 'policy drop;' <<< "${fwd_chain}" && ! grep -q 'comment "ps5-wan-egress"' <<< "${fwd_chain}"; then
      live_mode="AIR-GAPPED (verified live: ip_forward=0, forward=drop)"
    elif [[ "${live_fwd}" == "1" ]] && grep -q 'comment "ps5-wan-egress"' <<< "${fwd_chain}"; then
      live_mode="FILTERED-WAN (verified live: NAT + RFC1918/DoT/DoH block)"
    else
      live_mode="DEGRADED (ip_forward=${live_fwd}, saved=${saved_mode}; re-run 'sudo ps5-ctl wan ${saved_mode}')"
      rc=1
    fi
  else
    live_mode="saved=${saved_mode}, ip_forward=${live_fwd} (run with sudo for live nft check)"
  fi

  wan_ip="$(ip -4 -o addr show dev "${WAN_IFACE}" scope global 2>/dev/null | awk '{print $4}' | cut -d/ -f1 | head -n1)" || true
  wan_ip="${wan_ip:-none}"
  head_sha="$(git -c safe.directory="${REPO_DIR}" -C "${REPO_DIR}" rev-parse --short HEAD 2>/dev/null)" || true
  head_sha="${head_sha:-unknown}"
  head_date="$(git -c safe.directory="${REPO_DIR}" -C "${REPO_DIR}" show -s --format=%ci HEAD 2>/dev/null)" || true
  head_date="${head_date:-unknown}"
  pin_state="$([[ -s "${PIN_FILE}" ]] && echo "PINNED ($(cut -c1-8 "${PIN_FILE}"))" || echo "TRACKING ${REPO_BRANCH}")"

  echo "=== pi-elnino-ap status ==="
  echo "Mode      : ${live_mode}"
  echo "Network   : WAN=${WAN_IFACE}(${wan_ip}, ssh:${SSH_PORT}) | AP=${AP_IFACE}(${AP_IP}/${AP_PREFIX}) | SSID=${AP_SSID}"
  echo "Repo      : ${head_sha} (${head_date}) | ${pin_state} | auto-sync=${auto_sync_cfg}"
  echo ""
  echo "--- Services ---"
  for svc in ps5-ap-net nftables hostapd dnsmasq nginx; do
    state="$(systemctl is-active "${svc}" 2>/dev/null)" || true
    state="${state:-inactive}"
    printf "  %-20s : %s\n" "${svc}" "${state}"
    [[ "${state}" == "active" ]] || rc=1
  done
  timer_state="$(systemctl is-active sync-elnino.timer 2>/dev/null)" || true
  timer_state="${timer_state:-inactive}"
  if [[ "${auto_sync_cfg}" == "true" ]]; then
    printf "  %-20s : %s\n" "sync-elnino.timer" "${timer_state}"
    [[ "${timer_state}" == "active" ]] || rc=1
  else
    printf "  %-20s : %s (manual sync; enable via 'sudo ps5-ctl autosync on')\n" "sync-elnino.timer" "${timer_state}"
  fi

  echo ""
  echo "--- Functional Probes ---"
  dns_block="$(dig +time=2 +tries=1 @"${AP_IP}" update.playstation.net +short 2>/dev/null | head -n1)" || true
  dns_block="${dns_block:-FAIL}"
  printf "  DNS sinkhole (update) : %s (expected 0.0.0.0)\n" "${dns_block}"
  [[ "${dns_block}" == "0.0.0.0" ]] || rc=1

  if [[ "${saved_mode}" == "off" ]]; then
    dns_catchall="$(dig +time=2 +tries=1 @"${AP_IP}" airgap-probe.invalid +short 2>/dev/null | head -n1)" || true
    dns_catchall="${dns_catchall:-FAIL}"
    printf "  DNS air-gap catch-all : %s (expected 0.0.0.0)\n" "${dns_catchall}"
    [[ "${dns_catchall}" == "0.0.0.0" ]] || rc=1
  fi

  if [[ "${ENABLE_MANUALS_SPOOF}" == "true" ]]; then
    dns_manual="$(dig +time=2 +tries=1 @"${AP_IP}" manuals.playstation.net +short 2>/dev/null | head -n1)" || true
    dns_manual="${dns_manual:-FAIL}"
    ug_code="$(curl -sk -o /dev/null -w '%{http_code}' --max-time 2 -H "Host: manuals.playstation.net" "https://${AP_IP}/document/en/ps5/index.html" 2>/dev/null)" || true
    ug_code="${ug_code:-000}"
    printf "  DNS spoof (manuals)   : %s (expected %s)\n" "${dns_manual}" "${AP_IP}"
    printf "  User Guide HTTPS 302  : %s (expected 302)\n" "${ug_code}"
    [[ "${dns_manual}" == "${AP_IP}" && "${ug_code}" == "302" ]] || rc=1
  else
    echo "  DNS spoof (manuals)   : disabled"
  fi

  https_code="$(curl -sk -o /dev/null -w '%{http_code}' --max-time 2 "https://${AP_IP}/" 2>/dev/null)" || true
  https_code="${https_code:-000}"
  printf "  HTTPS /               : %s (expected 200)\n" "${https_code}"
  [[ "${https_code}" == "200" ]] || rc=1

  read -r -a req_files <<< "${REQUIRED_FILES}"
  for req in "${req_files[@]}"; do
    code="$(curl -s -o /dev/null -w '%{http_code}' --max-time 2 "http://${AP_IP}/${req}" 2>/dev/null)" || true
    code="${code:-000}"
    printf "  HTTP /%-15s : %s (expected 200)\n" "${req}" "${code}"
    [[ "${code}" == "200" ]] || rc=1
  done

  echo ""
  echo "--- Static PS5 Lease ---"
  if [[ -s "${HOSTS_FILE}" ]]; then
    sed 's/^/  /' "${HOSTS_FILE}"
  else
    echo "  (none pinned; run 'sudo ps5-ctl lease auto' after PS5 connects)"
  fi

  echo ""
  echo "--- Connected Clients ---"
  if [[ -s /var/lib/misc/dnsmasq.leases ]]; then
    awk '{printf "  MAC=%-17s IP=%-15s HOST=%s\n", $2, $3, $4}' /var/lib/misc/dnsmasq.leases
  else
    echo "  (no active DHCP leases)"
  fi

  return "${rc}"
}

cmd_wan() {
  require_root "wan ${1:-}"
  local target="${1:-}"
  [[ "${target}" == "on" || "${target}" == "off" ]] || { echo "Usage: ps5-ctl wan <on|off>" >&2; exit 1; }
  /usr/local/bin/ps5-render-nft.sh "${target}"
  echo "WAN forwarding set to: ${target}"
  if [[ "${target}" == "on" ]]; then
    echo "NOTE: Filtered-WAN blocks known update/telemetry/DoH endpoints, but strict Air-Gap ('wan off') remains the safest mode for keeping PS5 firmware frozen."
  fi
}

cmd_autosync() {
  require_root "autosync ${1:-}"
  local target="${1:-}" val tmp
  case "${target}" in
    on)  val="true" ;;
    off) val="false" ;;
    *)   echo "Usage: ps5-ctl autosync <on|off>" >&2; exit 1 ;;
  esac
  tmp="$(mktemp /etc/pi-elnino-ap/config.env.XXXXXX)"
  if grep -q '^AUTO_SYNC=' /etc/pi-elnino-ap/config.env; then
    sed "s|^AUTO_SYNC=.*|AUTO_SYNC=${val}|" /etc/pi-elnino-ap/config.env >"${tmp}"
  else
    cat /etc/pi-elnino-ap/config.env >"${tmp}"
    printf 'AUTO_SYNC=%s\n' "${val}" >>"${tmp}"
  fi
  chmod 644 "${tmp}"
  mv "${tmp}" /etc/pi-elnino-ap/config.env
  if [[ "${val}" == "true" ]]; then
    systemctl enable --now sync-elnino.timer
    echo "Auto-sync ENABLED (interval: ${SYNC_INTERVAL})."
  else
    systemctl disable --now sync-elnino.timer 2>/dev/null || true
    echo "Auto-sync DISABLED (use 'sudo ps5-ctl check' and 'sudo ps5-ctl sync' manually)."
  fi
}

cmd_check() {
  require_root "check"
  cd "${REPO_DIR}" || exit 1
  git fetch -q --tags origin "${REPO_BRANCH}"
  local cur up
  cur="$(git rev-parse HEAD)"
  up="$(git rev-parse FETCH_HEAD)"
  if [[ "${cur}" == "${up}" ]]; then
    echo "Up to date at ${cur:0:8}"
  else
    echo "Update available: ${cur:0:8} -> ${up:0:8}"
    git log --oneline "${cur}..${up}" 2>/dev/null || true
  fi
}

cmd_pin() {
  require_root "pin ${1:-}"
  local ref="${1:-current}" sha old_head required req_files
  cd "${REPO_DIR}" || exit 1
  old_head="$(git rev-parse HEAD)"
  if [[ "${ref}" == "current" ]]; then
    sha="${old_head}"
  else
    git fetch -q --tags origin "${REPO_BRANCH}" 2>/dev/null || true
    if sha="$(git rev-parse --verify -q "${ref}^{commit}")"; then
      :
    elif git fetch -q origin "${ref}" 2>/dev/null; then
      sha="$(git rev-parse --verify 'FETCH_HEAD^{commit}')"
    else
      echo "Commit or tag not found: ${ref}" >&2
      exit 1
    fi
    read -r -a req_files <<< "${REQUIRED_FILES}"
    for required in "${req_files[@]}"; do
      git cat-file -e "${sha}:${required}" 2>/dev/null \
        || { echo "ABORT: ${sha:0:8} missing '${required}'" >&2; exit 1; }
    done
    if [[ "${old_head}" != "${sha}" ]]; then
      printf '%s\n' "${old_head}" >"${PREV_FILE}"
      ( umask 022; git reset --hard "${sha}"; chmod -R a+rX "${REPO_DIR}" )
    fi
  fi
  printf '%s\n' "${sha}" >"${PIN_FILE}"
  echo "Pinned elnino to ${sha:0:8}"
}

cmd_unpin() {
  require_root "unpin"
  rm -f "${PIN_FILE}"
  echo "Unpinned; branch '${REPO_BRANCH}' unlocked for sync."
}

cmd_rollback() {
  require_root "rollback"
  [[ -s "${PREV_FILE}" ]] || { echo "No previous commit recorded." >&2; exit 1; }
  local prev cur
  prev="$(cat "${PREV_FILE}")"
  cd "${REPO_DIR}" || exit 1
  cur="$(git rev-parse HEAD)"
  [[ "${cur}" != "${prev}" ]] || { rm -f "${PREV_FILE}"; echo "Already at ${prev:0:8}; no rollback target." >&2; exit 1; }
  git cat-file -e "${prev}^{commit}" 2>/dev/null || { echo "Previous commit ${prev} not in local history." >&2; exit 1; }
  ( umask 022; git reset --hard "${prev}"; chmod -R a+rX "${REPO_DIR}" )
  printf '%s\n' "${prev}" >"${PIN_FILE}"
  rm -f "${PREV_FILE}"
  echo "Rolled back to ${prev:0:8} and auto-pinned (run 'ps5-ctl unpin' when ready)."
}

cmd_lease() {
  local action="${1:-show}" mac ip lease_count bak had_hosts="false"
  case "${action}" in
    show)
      if [[ -s "${HOSTS_FILE}" ]]; then
        cat "${HOSTS_FILE}"
      else
        echo "No static PS5 lease configured."
      fi
      ;;
    auto)
      require_root "lease auto"
      [[ -s /var/lib/misc/dnsmasq.leases ]] || { echo "No active DHCP leases found; connect PS5 first." >&2; exit 1; }
      lease_count="$(wc -l < /var/lib/misc/dnsmasq.leases)"
      if (( lease_count != 1 )); then
        echo "Expected 1 active lease for auto-pin, found ${lease_count}:" >&2
        awk '{printf "  MAC=%-17s IP=%-15s HOST=%s\n", $2, $3, $4}' /var/lib/misc/dnsmasq.leases >&2
        echo "Specify explicitly: sudo ps5-ctl lease set <MAC> <IP>" >&2
        exit 1
      fi
      mac="$(awk '{print $2; exit}' /var/lib/misc/dnsmasq.leases)"
      ip="${2:-$(awk '{print $3; exit}' /var/lib/misc/dnsmasq.leases)}"
      cmd_lease set "${mac}" "${ip}"
      ;;
    set)
      require_root "lease set ${2:-} ${3:-}"
      mac="${2:-}"
      ip="${3:-}"
      validate_mac "${mac}" || { echo "Invalid MAC address: '${mac}' (expected AA:BB:CC:DD:EE:FF)" >&2; exit 1; }
      ip_in_ap_subnet "${ip}" || { echo "IP '${ip}' is not a valid client IP inside ${AP_CIDR} (and cannot equal ${AP_IP})" >&2; exit 1; }
      bak="$(mktemp)"
      if [[ -f "${HOSTS_FILE}" ]]; then
        cp -a "${HOSTS_FILE}" "${bak}"
        had_hosts="true"
      fi
      printf 'dhcp-host=%s,ps5,%s,infinite\n' "${mac,,}" "${ip}" >"${HOSTS_FILE}"
      if ! dnsmasq "${DNSMASQ_TEST_ARGS[@]}" >/dev/null 2>&1; then
        if [[ "${had_hosts}" == "true" ]]; then cp -a "${bak}" "${HOSTS_FILE}"; else rm -f "${HOSTS_FILE}"; fi
        rm -f "${bak}"
        echo "ERROR: dnsmasq rejected lease config; reverted." >&2
        exit 1
      fi
      rm -f "${bak}"
      systemctl restart dnsmasq
      echo "Pinned PS5 static lease: MAC=${mac,,} -> IP=${ip} (hostname: ps5)"
      ;;
    clear)
      require_root "lease clear"
      rm -f "${HOSTS_FILE}"
      dnsmasq "${DNSMASQ_TEST_ARGS[@]}" >/dev/null
      systemctl restart dnsmasq
      echo "Cleared static PS5 lease."
      ;;
    *)
      echo "Usage: ps5-ctl lease <show|auto [IP]|set <MAC> <IP>|clear>" >&2
      exit 1
      ;;
  esac
}

cmd_send() {
  local payload="${1:-}" target_ip="${2:-}" port="${3:-9021}" nc_bin size
  [[ -n "${payload}" ]] || { echo "Usage: ps5-ctl send <payload.elf|bin> [ps5_ip] [port=9021]" >&2; exit 1; }
  [[ -f "${payload}" && -s "${payload}" ]] || { echo "Payload file missing or empty: ${payload}" >&2; exit 1; }

  # Allow shorthand: ps5-ctl send payload.elf 9020 (2nd arg is port, auto-resolve IP)
  if [[ -n "${target_ip}" && "${target_ip}" =~ ^[0-9]+$ && -z "${3:-}" ]]; then
    port="${target_ip}"
    target_ip=""
  fi

  if [[ -z "${target_ip}" ]]; then
    if ! target_ip="$(resolve_ps5_ip)"; then
      echo "Could not auto-detect a single PS5 IP." >&2
      if [[ -s /var/lib/misc/dnsmasq.leases ]]; then
        echo "Active leases:" >&2
        awk '{printf "  MAC=%-17s IP=%-15s HOST=%s\n", $2, $3, $4}' /var/lib/misc/dnsmasq.leases >&2
      fi
      echo "Pin the PS5 with 'sudo ps5-ctl lease auto' or pass IP: ps5-ctl send ${payload} <IP> [port]" >&2
      exit 1
    fi
  fi

  validate_ip "${target_ip}" || { echo "Invalid target IP: ${target_ip}" >&2; exit 1; }
  [[ "${port}" =~ ^[0-9]+$ ]] && (( port >= 1 && port <= 65535 )) || { echo "Invalid port: ${port}" >&2; exit 1; }

  if command -v nc.openbsd >/dev/null 2>&1; then
    nc_bin="nc.openbsd"
  elif command -v nc >/dev/null 2>&1; then
    nc_bin="nc"
  else
    echo "netcat not found; install netcat-openbsd" >&2
    exit 1
  fi

  size="$(wc -c < "${payload}")"
  echo "Sending $(basename "${payload}") (${size} bytes) -> ${target_ip}:${port} ..."
  if [[ "${nc_bin}" == "nc.openbsd" ]]; then
    "${nc_bin}" -N -w 5 "${target_ip}" "${port}" < "${payload}"
  else
    "${nc_bin}" -w 5 "${target_ip}" "${port}" < "${payload}"
  fi
  echo "Payload sent successfully."
}

cmd_blocklist_reload() {
  require_root "blocklist-reload"
  dnsmasq "${DNSMASQ_TEST_ARGS[@]}"
  systemctl restart dnsmasq
  echo "dnsmasq validated and restarted."
}

cmd_show_psk() {
  require_root "show-psk"
  # shellcheck source=/etc/pi-elnino-ap/psk.env
  source /etc/pi-elnino-ap/psk.env
  printf 'SSID=%s\nPSK=%s\n' "${AP_SSID}" "${AP_PSK}"
}

cmd_uninstall() {
  require_root "uninstall"
  systemctl disable --now sync-elnino.timer ps5-ap-net.service hostapd.service dnsmasq.service 2>/dev/null || true
  rm -f /etc/systemd/system/sync-elnino.service /etc/systemd/system/sync-elnino.timer \
        /etc/systemd/system/ps5-ap-net.service \
        /etc/systemd/system/hostapd.service.d/ps5-order.conf \
        /etc/systemd/system/dnsmasq.service.d/ps5-order.conf \
        /etc/dnsmasq.d/ps5.conf /etc/dnsmasq.d/ps5-blocklist.conf \
        /etc/dnsmasq.d/ps5-upstream.conf /etc/dnsmasq.d/ps5-hosts.conf \
        /etc/nginx/sites-enabled/elnino /etc/nginx/sites-available/elnino \
        /etc/nginx/certs/ps5.crt /etc/nginx/certs/ps5.key \
        /etc/NetworkManager/conf.d/99-unmanage-ps5-ap.conf \
        /etc/sysctl.d/99-ps5-ap.conf
  rmdir --ignore-fail-on-non-empty /etc/nginx/certs 2>/dev/null || true
  rm -rf /etc/pi-elnino-ap /var/lib/pi-elnino-ap

  for f in /etc/nftables.conf /etc/hostapd/hostapd.conf /etc/default/hostapd \
           /etc/default/dnsmasq /etc/nginx/sites-enabled/default /etc/dhcpcd.conf; do
    if [[ -e "${BACKUP_DIR}${f}" ]]; then
      cp -a "${BACKUP_DIR}${f}" "${f}"
    fi
  done

  # Release AP interface back to host networking stack
  ip addr flush dev "${AP_IFACE}" 2>/dev/null || true
  if systemctl is-active --quiet NetworkManager; then
    systemctl reload NetworkManager 2>/dev/null || true
    if command -v nmcli >/dev/null 2>&1; then
      nmcli dev set "${AP_IFACE}" managed yes 2>/dev/null || true
    fi
  fi
  if systemctl is-active --quiet dhcpcd; then
    systemctl restart dhcpcd 2>/dev/null || true
  fi

  sysctl -w net.ipv4.ip_forward=0 >/dev/null 2>&1 || true
  if [[ -e "${BACKUP_DIR}/etc/nftables.conf" ]]; then
    nft -f /etc/nftables.conf
  else
    systemctl disable --now nftables 2>/dev/null || true
    rm -f /etc/nftables.conf
    nft flush ruleset
    echo "No original firewall config found: nftables stopped and ruleset flushed."
  fi

  # Clear backup marker so a future fresh install captures clean originals
  rm -rf "${BACKUP_DIR}"
  systemctl daemon-reload
  nginx -t 2>/dev/null && systemctl restart nginx || true
  rm -f /usr/local/bin/ps5-ap-net.sh /usr/local/bin/ps5-render-nft.sh /usr/local/bin/sync-elnino.sh /usr/local/bin/ps5-ctl
  echo "Uninstalled pi-elnino-ap. Repo retained at ${REPO_DIR} (remove manually if desired)."
}

cmd_logs() {
  case "${1:-dns}" in
    dns)  journalctl -u dnsmasq -n 50 -f ;;
    ap)   journalctl -u hostapd -n 50 -f ;;
    sync) journalctl -u sync-elnino.service -n 50 --no-pager ;;
    web)  tail -n 50 -f /var/log/nginx/elnino-access.log ;;
    *)    echo "Usage: ps5-ctl logs <dns|ap|sync|web>" >&2; exit 1 ;;
  esac
}

case "${1:-status}" in
  status)           cmd_status ;;
  wan)              cmd_wan "${2:-}" ;;
  autosync)         cmd_autosync "${2:-}" ;;
  check)            cmd_check ;;
  sync)             require_root "sync"; /usr/local/bin/sync-elnino.sh "${2:-}" ;;
  pin)              cmd_pin "${2:-current}" ;;
  unpin)            cmd_unpin ;;
  rollback)         cmd_rollback ;;
  lease)            cmd_lease "${2:-show}" "${3:-}" "${4:-}" ;;
  send)             cmd_send "${2:-}" "${3:-}" "${4:-}" ;;
  blocklist-reload) cmd_blocklist_reload ;;
  show-psk)         cmd_show_psk ;;
  uninstall)        cmd_uninstall ;;
  logs)             cmd_logs "${2:-dns}" ;;
  *)
    cat <<USAGE
Usage: ps5-ctl <command>
  status                            Show live firewall mode, services, repo, probes, leases
  wan <on|off>                      Toggle filtered WAN NAT vs strict air-gap mode
  autosync <on|off>                 Enable or disable periodic elnino git sync timer
  check                             Dry-run check for upstream elnino commits
  sync [--force]                    Fetch & validate elnino (--force clears pin)
  pin [current|<sha|tag>]           Lock current or upstream commit/tag (pauses sync)
  unpin                             Unlock branch tracking for sync
  rollback                          Revert to prior commit and auto-pin
  lease <show|auto [IP]|set M I|clear> Manage static DHCP lease for the PS5
  send <file.elf> [ip] [port=9021]  Send ELF/BIN payload from Pi to PS5 elfldr
  blocklist-reload                  Validate /etc/dnsmasq.d and restart dnsmasq
  show-psk                          Print configured SSID and WPA2 passphrase
  logs <dns|ap|sync|web>            View live or recent logs
  uninstall                         Remove managed configs/units and restore backups
USAGE
    exit 1
    ;;
esac
EOF
chmod 755 /usr/local/bin/ps5-ctl

# --- 12. Enable & start services ----------------------------------------------
dnsmasq --test -7 /etc/dnsmasq.d,.dpkg-dist,.dpkg-old,.dpkg-new
systemctl daemon-reload
systemctl enable ps5-ap-net.service nftables.service nginx.service dnsmasq.service hostapd.service
systemctl restart nftables nginx dnsmasq hostapd

if [[ "${AUTO_SYNC}" == "true" ]]; then
  systemctl enable --now sync-elnino.timer
else
  systemctl disable --now sync-elnino.timer 2>/dev/null || true
fi

if [[ "${GENERATED_PSK}" == "true" ]]; then
  echo ""
  echo "Generated WPA2 passphrase for '${AP_SSID}': ${AP_PSK}"
  echo "(Retrieve later via: sudo ps5-ctl show-psk)"
fi

echo ""
/usr/local/bin/ps5-ctl status
}

main "$@"
