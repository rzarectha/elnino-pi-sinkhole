#!/usr/bin/env bash
set -Eeuo pipefail

# Everything is inside main() so a truncated copy fails before changing anything.
# Do not indent the body: heredoc terminators must stay at column 0.
main() {

# ==============================================================================
# pi-elnino-ap (v4.2) — Raspberry Pi 4 Isolated PS5 Exploit Host & AP Setup
#
# AI Generation Notice:
# This script and its generated configs/helpers were generated with AI assistance
# and should be reviewed against your target Raspberry Pi / PS5 environment
# before execution. Review all network, firewall, and DNS rules. Use at own risk.
# ==============================================================================

CONFIG_DIR="/etc/pi-elnino-ap"
STATE_DIR="/var/lib/pi-elnino-ap"
BACKUP_DIR="/var/backups/pi-elnino-ap/orig"
PAYLOAD_DIR="/opt/ps5-payloads"
CURRENT_STEP="pre-flight"
SYSTEM_MUTATED="false"
ERR_REPORTED="false"

die() { echo "ERROR: $*" >&2; exit 1; }
warn() { echo "WARN: $*" >&2; }

# shellcheck disable=SC2317
on_error() {
  local rc="$1" line="$2"
  if (( BASH_SUBSHELL > 0 )); then
    return 0
  fi
  if [[ "${ERR_REPORTED}" == "true" ]]; then
    return 0
  fi
  ERR_REPORTED="true"
  echo "" >&2
  echo "==================================================================" >&2
  echo "INSTALL FAILED during step: ${CURRENT_STEP} (line ${line}, exit ${rc})" >&2
  if [[ "${SYSTEM_MUTATED}" == "true" ]]; then
    echo "System files were partially modified." >&2
    echo "Fix the error above and re-run this script, or clean up with:" >&2
    if [[ -x /usr/local/bin/ps5-ctl ]]; then
      echo "  sudo ps5-ctl uninstall --yes" >&2
    else
      echo "  (re-run installer once fixed; original backups are in ${BACKUP_DIR})" >&2
    fi
  else
    echo "No system files were modified (failed during pre-flight checks)." >&2
  fi
  echo "==================================================================" >&2
}
trap 'on_error "$?" "${LINENO}"' ERR

# Capture explicit caller environment overrides before loading saved state
ENV_REPO_URL="${REPO_URL-}"
ENV_REPO_DIR="${REPO_DIR-}"
ENV_REPO_BRANCH="${REPO_BRANCH-}"
ENV_REQUIRED_FILES="${REQUIRED_FILES-}"
ENV_AP_IFACE="${AP_IFACE-}"
ENV_WAN_IFACE="${WAN_IFACE-}"
ENV_MGMT_IFACES="${MGMT_IFACES-}"
ENV_SSH_PORTS="${SSH_PORTS-}"
ENV_SSH_PORT="${SSH_PORT-}"
ENV_COUNTRY_CODE="${COUNTRY_CODE-}"
ENV_AP_CHANNEL="${AP_CHANNEL-}"
ENV_AP_CIDR="${AP_CIDR-}"
ENV_DHCP_START="${DHCP_START-}"
ENV_DHCP_END="${DHCP_END-}"
ENV_AP_SSID="${AP_SSID-}"
ENV_AP_PSK="${AP_PSK-}"
ENV_AP_PSK_FILE="${AP_PSK_FILE-}"
ENV_WAN_MODE="${WAN_MODE-}"
ENV_ENABLE_MANUALS_SPOOF="${ENABLE_MANUALS_SPOOF-}"
ENV_DNS_LOG_QUERIES="${DNS_LOG_QUERIES-}"
ENV_AUTO_SYNC="${AUTO_SYNC-}"
ENV_SYNC_INTERVAL="${SYNC_INTERVAL-}"

[[ "${EUID}" -eq 0 ]] || die "Run as root: sudo -E bash $0"

# Load saved settings if re-running on an existing installation
SAVED_AP_CIDR=""
SAVED_AP_IFACE=""
SAVED_WAN_MODE=""
SAVED_SSH_PORTS=""
SAVED_REPO_URL=""
SAVED_REPO_BRANCH=""
IS_FRESH_INSTALL="true"
if [[ -f "${CONFIG_DIR}/config.env" ]]; then
  IS_FRESH_INSTALL="false"
  # shellcheck source=/dev/null
  source "${CONFIG_DIR}/config.env"
  SAVED_AP_CIDR="${AP_CIDR:-}"
  SAVED_AP_IFACE="${AP_IFACE:-}"
  SAVED_SSH_PORTS="${SSH_PORTS:-${SSH_PORT:-}}"
  SAVED_REPO_URL="${REPO_URL:-}"
  SAVED_REPO_BRANCH="${REPO_BRANCH:-}"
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
MGMT_IFACES="${ENV_MGMT_IFACES:-${MGMT_IFACES:-}}"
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

# SSH ports precedence: explicit env var > live detection > saved value > 22
detect_live_ssh_ports() {
  local raw=() p
  if [[ -n "${SSH_CONNECTION:-}" ]]; then
    p="$(awk '{print $4}' <<< "${SSH_CONNECTION}")"
    if [[ -n "${p}" ]]; then
      raw+=("${p}")
    fi
  fi
  if command -v sshd >/dev/null 2>&1; then
    while IFS= read -r p; do
      if [[ -n "${p}" ]]; then
        raw+=("${p}")
      fi
    done < <(sshd -T 2>/dev/null | awk '$1=="port"{print $2}' || true)
  fi
  if (( ${#raw[@]} > 0 )); then
    printf '%s\n' "${raw[@]}" | sort -nu | paste -sd' ' -
  fi
}

if [[ -n "${ENV_SSH_PORTS}" ]]; then
  SSH_PORTS="${ENV_SSH_PORTS}"
elif [[ -n "${ENV_SSH_PORT}" ]]; then
  SSH_PORTS="${ENV_SSH_PORT}"
else
  LIVE_SSH_PORTS="$(detect_live_ssh_ports)"
  SSH_PORTS="${LIVE_SSH_PORTS:-${SAVED_SSH_PORTS:-22}}"
fi
# Normalize whitespace/commas to single-space-separated deduplicated list
SSH_PORTS="$(tr ',' ' ' <<< "${SSH_PORTS}" | tr -s ' ' '\n' | awk 'NF' | sort -nu | paste -sd' ' -)"
SSH_PORT="${SSH_PORTS%% *}"

# Re-derive DHCP bounds if AP_CIDR changed and caller did not override DHCP_*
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

cidrs_overlap() {
  local p1="${1#*/}" p2="${2#*/}" p mask
  p=$(( p1 < p2 ? p1 : p2 ))
  if (( p == 0 )); then
    return 0
  fi
  mask=$(( (0xFFFFFFFF << (32 - p)) & 0xFFFFFFFF ))
  (( ($(ip_to_int "${1%/*}") & mask) == ($(ip_to_int "${2%/*}") & mask) ))
}

generate_psk() {
  local out="" chunk
  while (( ${#out} < 16 )); do
    chunk="$(dd if=/dev/urandom bs=64 count=1 2>/dev/null | LC_ALL=C tr -dc 'A-Za-z0-9')"
    out+="${chunk}"
  done
  printf '%s\n' "${out:0:16}"
}

validate_iface_name() {
  [[ "$1" =~ ^[a-zA-Z0-9._-]+$ ]]
}

iface_is_ssh_allowed() {
  local target="$1" m mgmt_arr=()
  [[ "${target}" == "${WAN_IFACE}" ]] && return 0
  if [[ -n "${MGMT_IFACES}" ]]; then
    read -r -a mgmt_arr <<< "${MGMT_IFACES}"
    for m in "${mgmt_arr[@]}"; do
      [[ "${target}" == "${m}" ]] && return 0
    done
  fi
  return 1
}

find_iface_by_ip() {
  local addr="${1%%%*}"
  addr="${addr#::ffff:}"
  ip -o addr show 2>/dev/null \
    | awk -v t="${addr}" '{
        a=$4; sub(/\/.*/, "", a); sub(/%.*/, "", a);
        if (a == t) { print $2; exit }
      }' || true
}

strip_dhcpcd_managed_block() {
  local conf="$1" tmp
  [[ -f "${conf}" ]] || return 0
  tmp="$(mktemp)"
  awk '
    /^# BEGIN pi-elnino-ap$/ { skip=1; next }
    /^# END pi-elnino-ap$/   { skip=0; next }
    /^# Managed by pi-elnino-ap$/ { skip_next=1; next }
    skip_next { skip_next=0; next }
    !skip { print }
  ' "${conf}" >"${tmp}"
  cp "${tmp}" "${conf}"
  rm -f "${tmp}"
}

record_initial_backup() {
  local f dst
  mkdir -p "${BACKUP_DIR}"
  : >"${BACKUP_DIR}/manifest"
  for f in /etc/nftables.conf /etc/hostapd/hostapd.conf /etc/default/hostapd \
           /etc/default/dnsmasq /etc/nginx/sites-enabled/default; do
    if [[ -e "${f}" || -L "${f}" ]]; then
      dst="${BACKUP_DIR}${f}"
      mkdir -p "$(dirname "${dst}")"
      cp -a "${f}" "${dst}"
      printf 'EXISTED %s\n' "${f}" >>"${BACKUP_DIR}/manifest"
    else
      printf 'CREATED %s\n' "${f}" >>"${BACKUP_DIR}/manifest"
    fi
  done
  touch "${BACKUP_DIR}/.done"
}

write_dnsmasq_blocklist_conf() {
  local out_file="${1:-/etc/dnsmasq.d/ps5-blocklist.conf}" dom
  local blocked_domains=(
    # PS5 Firmware & System Update Servers (apex matches all subdomains)
    update.playstation.net
    update.playstation.org.edgesuite.net
    playstation.sony.akadns.net
    ps5-system.sec.np.dl.playstation.net
    gs2.ww.prod.dl.playstation.net
    nsx.np.dl.playstation.net
    # Sony Telemetry, Analytics & Network Checks
    telemetry-console.api.playstation.com
    telemetry-web.api.playstation.com
    smetrics.aem.playstation.com
    telemetry-schema-app.rnps.dl.playstation.net
    get.net.playstation.net
    post.net.playstation.net
    ena.net.playstation.net
    # Public DoH / DoT bootstrap domains
    cloudflare-dns.com
    dns.google
    dns.quad9.net
    doh.opendns.com
    dns.nextdns.io
    dns.adguard-dns.com
  )
  # Emit BOTH local=/domain/ and address=/domain/0.0.0.0 so dnsmasq >= 2.86
  # never forwards non-A records (HTTPS/TXT/SVCB) upstream in WAN_MODE=on.
  {
    echo "# Managed by pi-elnino-ap — do NOT edit (overwritten on installer re-run)."
    echo "# Add custom rules in /etc/dnsmasq.d/ps5-user.conf instead."
    for dom in "${blocked_domains[@]}"; do
      printf 'local=/%s/\n' "${dom}"
      printf 'address=/%s/0.0.0.0\n' "${dom}"
    done
  } >"${out_file}"
}

write_dnsmasq_main_conf() {
  local include_filter_aaaa="$1"
  local out_file="${2:-/etc/dnsmasq.d/ps5.conf}"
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
local=/elnino.home.arpa/
address=/elnino.home.arpa/${AP_IP}
local=/ps5.home.arpa/
address=/ps5.home.arpa/${AP_IP}
EOF
    if [[ "${include_filter_aaaa}" == "true" ]]; then
      echo "filter-AAAA"
    fi
    if [[ "${DNS_LOG_QUERIES}" == "true" ]]; then
      echo "log-queries"
    fi
    if [[ "${ENABLE_MANUALS_SPOOF}" == "true" ]]; then
      echo "local=/manuals.playstation.net/"
      echo "address=/manuals.playstation.net/${AP_IP}"
    fi
  } >"${out_file}"
}

write_nginx_site_conf() {
  local out_file="${1:-/etc/nginx/sites-available/elnino}"
  local cert_file="${2:-/etc/nginx/certs/ps5.crt}"
  local key_file="${3:-/etc/nginx/certs/ps5.key}"
  local include_glob="${4:-${CONFIG_DIR}/nginx.d/*.conf}"
  local access_log="${5:-/var/log/nginx/elnino-access.log}"
  local error_log="${6:-/var/log/nginx/elnino-error.log}"
  {
    cat <<EOF
server {
    listen 80 default_server;
    listen 443 ssl default_server;
    server_name _;

    ssl_certificate ${cert_file};
    ssl_certificate_key ${key_file};

    root ${REPO_DIR};
    index index.html;

    access_log ${access_log};
    error_log  ${error_log} warn;

    gzip off;
    add_header Cache-Control "no-store, no-cache, must-revalidate" always;

    # Rewrite hardcoded GitHub raw & Pages URLs to local host for air-gapped elfldr
    sub_filter_types text/javascript application/javascript;
    sub_filter_once off;
EOF
    if [[ -n "${RAW_URL_PREFIX}" ]]; then
      printf "    sub_filter '%s' 'http://%s/';\n" "${RAW_URL_PREFIX}" "${AP_IP}"
    fi
    if [[ -n "${PAGES_URL_PREFIX}" ]]; then
      printf "    sub_filter '%s' '/';\n" "${PAGES_URL_PREFIX}"
    fi
    cat <<EOF

    # User-custom nginx snippets (preserved across installer re-runs)
    include ${include_glob};

    location ~ /\. {
        deny all;
    }

    location /my-payloads/ {
        alias ${PAYLOAD_DIR}/;
        autoindex on;
    }

    location ^~ /document/ {
        return 302 \$scheme://\$host/;
    }

    location / {
        try_files \$uri \$uri/ =404;
    }
}
EOF
  } >"${out_file}"
}

# --- Pre-flight validation (before mutating system state) ---------------------
CURRENT_STEP="pre-flight validation"

validate_iface_name "${AP_IFACE}" || die "Invalid AP_IFACE name: '${AP_IFACE}'"
validate_iface_name "${WAN_IFACE}" || die "Invalid WAN_IFACE name: '${WAN_IFACE}'"
[[ "${AP_IFACE}" != "${WAN_IFACE}" ]] || die "AP_IFACE and WAN_IFACE must differ"
[[ -d "/sys/class/net/${AP_IFACE}" ]] || die "AP interface '${AP_IFACE}' not found"
[[ -d "/sys/class/net/${WAN_IFACE}" ]] || die "WAN interface '${WAN_IFACE}' not found"

if [[ -n "${MGMT_IFACES}" ]]; then
  read -r -a MGMT_ARR <<< "${MGMT_IFACES}"
  for m_if in "${MGMT_ARR[@]}"; do
    validate_iface_name "${m_if}" || die "Invalid interface in MGMT_IFACES: '${m_if}'"
    [[ "${m_if}" != "${AP_IFACE}" ]] || die "AP_IFACE ('${AP_IFACE}') cannot be in MGMT_IFACES"
  done
fi

[[ "${REPO_DIR}" =~ ^/[a-zA-Z0-9._/-]+$ && "${REPO_DIR}" != "/" ]] \
  || die "Invalid REPO_DIR: '${REPO_DIR}' (must be an absolute path without spaces)"

if command -v systemd-analyze >/dev/null 2>&1; then
  systemd-analyze timespan "${SYNC_INTERVAL}" >/dev/null 2>&1 \
    || die "Invalid SYNC_INTERVAL: '${SYNC_INTERVAL}'"
else
  [[ "${SYNC_INTERVAL}" =~ ^[0-9]+[a-zA-Z]+([[:space:]]+[0-9]+[a-zA-Z]+)*$ ]] \
    || die "Invalid SYNC_INTERVAL: '${SYNC_INTERVAL}'"
fi

WAN_IP="$(ip -4 -o addr show dev "${WAN_IFACE}" scope global 2>/dev/null | awk '{print $4}' | cut -d/ -f1 | head -n1 || true)"
[[ -n "${WAN_IP}" ]] || die "WAN interface '${WAN_IFACE}' has no IPv4 address; connect and run over Ethernet (${WAN_IFACE})"

[[ -n "${SSH_PORTS}" ]] || die "SSH_PORTS cannot be empty"
read -r -a SSH_PORT_ARR <<< "${SSH_PORTS}"
for sp in "${SSH_PORT_ARR[@]}"; do
  if ! [[ "${sp}" =~ ^[0-9]+$ ]] || (( sp < 1 || sp > 65535 )); then
    die "Invalid SSH port in SSH_PORTS: '${sp}'"
  fi
done

# Anti-lockout guard: verify active SSH terminates on WAN_IFACE (or MGMT_IFACES)
if [[ -n "${SSH_CONNECTION:-}" ]]; then
  SSH_DST_IP="$(awk '{print $3}' <<< "${SSH_CONNECTION}")"
  SSH_DST_IF="$(find_iface_by_ip "${SSH_DST_IP}")"
  if [[ -n "${SSH_DST_IF}" ]] && ! iface_is_ssh_allowed "${SSH_DST_IF}"; then
    if [[ "${SSH_DST_IF}" == "${AP_IFACE}" ]]; then
      die "Active SSH session terminates on AP interface ${AP_IFACE} (${SSH_DST_IP}); reconnect via ${WAN_IFACE} (${WAN_IP}) to avoid lockout"
    else
      die "Active SSH session terminates on '${SSH_DST_IF}' (${SSH_DST_IP}), which the firewall will drop. Reconnect via ${WAN_IFACE} (${WAN_IP}) or pass MGMT_IFACES=\"${SSH_DST_IF}\""
    fi
  fi
elif command -v ss >/dev/null 2>&1; then
  # Fallback if caller used sudo without -E (which strips SSH_CONNECTION)
  SSH_HAS_ALLOWED="false"
  SSH_BLOCKED_IFS=()
  for sp in "${SSH_PORT_ARR[@]}"; do
    while IFS= read -r local_addr; do
      [[ -n "${local_addr}" ]] || continue
      owner_if="$(find_iface_by_ip "${local_addr}")"
      [[ -n "${owner_if}" ]] || continue
      if [[ "${owner_if}" == "${AP_IFACE}" ]]; then
        die "Established SSH session detected on AP interface ${AP_IFACE} (${local_addr}); reconnect via ${WAN_IFACE} (${WAN_IP}) before running"
      elif iface_is_ssh_allowed "${owner_if}"; then
        SSH_HAS_ALLOWED="true"
      else
        SSH_BLOCKED_IFS+=("${owner_if}")
      fi
    done < <(ss -tnH state established "( sport = :${sp} )" 2>/dev/null \
      | awk '{print $4}' \
      | sed -E 's/^\[?([^]]+)\]:[0-9]+$/\1/; s/%.*$//; s/^::ffff://' || true)
  done
  if [[ "${SSH_HAS_ALLOWED}" == "false" ]] && (( ${#SSH_BLOCKED_IFS[@]} > 0 )); then
    die "Established SSH session detected only on non-WAN interface(s): ${SSH_BLOCKED_IFS[*]}. Reconnect via ${WAN_IFACE} (${WAN_IP}) or pass MGMT_IFACES=\"${SSH_BLOCKED_IFS[0]}\""
  fi
fi

[[ "${COUNTRY_CODE}" =~ ^[A-Z]{2}$ ]] || die "COUNTRY_CODE must be 2 uppercase letters (got '${COUNTRY_CODE}')"
if ! [[ "${AP_CHANNEL}" =~ ^[0-9]+$ ]] || (( AP_CHANNEL < 1 || AP_CHANNEL > 13 )); then
  die "Invalid AP_CHANNEL: ${AP_CHANNEL} (must be 1-13 for 2.4 GHz 802.11g/n)"
fi
if (( AP_CHANNEL > 11 )) && [[ "${COUNTRY_CODE}" == "US" || "${COUNTRY_CODE}" == "CA" ]]; then
  die "Channel ${AP_CHANNEL} is disallowed in ${COUNTRY_CODE}; use channels 1-11"
fi
[[ "${WAN_MODE}" == "on" || "${WAN_MODE}" == "off" ]] || die "WAN_MODE must be 'on' or 'off'"
[[ "${ENABLE_MANUALS_SPOOF}" == "true" || "${ENABLE_MANUALS_SPOOF}" == "false" ]] || die "ENABLE_MANUALS_SPOOF must be true/false"
[[ "${DNS_LOG_QUERIES}" == "true" || "${DNS_LOG_QUERIES}" == "false" ]] || die "DNS_LOG_QUERIES must be true/false"
[[ "${AUTO_SYNC}" == "true" || "${AUTO_SYNC}" == "false" ]] || die "AUTO_SYNC must be true/false"
[[ "${AP_SSID}" != *$'\n'* && "${AP_SSID}" != *$'\r'* ]] || die "AP_SSID must not contain line breaks"

SSID_BYTES="$(LC_ALL=C printf '%s' "${AP_SSID}" | wc -c)"
(( SSID_BYTES >= 1 && SSID_BYTES <= 32 )) || die "AP_SSID must be 1-32 bytes (got ${SSID_BYTES})"

# Resolve WPA2 passphrase (AP_PSK_FILE > AP_PSK > saved > auto-generated)
GENERATED_PSK="false"
if [[ -n "${ENV_AP_PSK_FILE}" ]]; then
  [[ -r "${ENV_AP_PSK_FILE}" ]] || die "AP_PSK_FILE not readable: ${ENV_AP_PSK_FILE}"
  IFS= read -r AP_PSK < "${ENV_AP_PSK_FILE}" || true
  AP_PSK="${AP_PSK%$'\r'}"
elif [[ -n "${ENV_AP_PSK}" ]]; then
  AP_PSK="${ENV_AP_PSK}"
else
  AP_PSK="${AP_PSK:-}"
fi

if [[ -z "${AP_PSK}" ]]; then
  AP_PSK="$(generate_psk)"
  GENERATED_PSK="true"
fi
[[ "${AP_PSK}" != "ChangeMeStrongPass" ]] || die "Refusing public placeholder AP_PSK; set AP_PSK, AP_PSK_FILE, or leave unset to auto-generate"
[[ "${AP_PSK}" != *$'\n'* && "${AP_PSK}" != *$'\r'* ]] || die "AP_PSK must not contain line breaks"
PSK_BYTES="$(LC_ALL=C printf '%s' "${AP_PSK}" | wc -c)"
(( PSK_BYTES >= 8 && PSK_BYTES <= 63 )) || die "AP_PSK must be 8-63 bytes (got ${PSK_BYTES})"

# Subnet math, clash detection & DHCP range validation
[[ "${AP_CIDR}" =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}/([0-9]{1,2})$ ]] || die "Invalid AP_CIDR: ${AP_CIDR}"
AP_IP="${AP_CIDR%%/*}"
AP_PREFIX="${AP_CIDR##*/}"
validate_ip "${AP_IP}" || die "Invalid AP IPv4 address (no leading zeros): ${AP_IP}"
(( AP_PREFIX >= 8 && AP_PREFIX <= 30 )) || die "AP_PREFIX must be 8-30 (got /${AP_PREFIX})"

# Prevent AP_CIDR from overlapping home router LAN or any other active interface
while read -r ifc cidr; do
  [[ -n "${ifc}" && -n "${cidr}" ]] || continue
  [[ "${ifc}" == "${AP_IFACE}" || "${ifc}" == "lo" ]] && continue
  [[ -n "${SAVED_AP_IFACE}" && "${ifc}" == "${SAVED_AP_IFACE}" ]] && continue
  [[ "${cidr}" == */* ]] || cidr="${cidr}/32"
  validate_ip "${cidr%/*}" || continue
  if cidrs_overlap "${AP_CIDR}" "${cidr}"; then
    die "AP_CIDR ${AP_CIDR} overlaps interface ${ifc} (${cidr}); pick a non-overlapping subnet, e.g. AP_CIDR=10.77.0.1/24"
  fi
done < <(ip -4 -o addr show scope global 2>/dev/null | awk '{print $2, $4}')

MASK_INT=$(( (0xFFFFFFFF << (32 - AP_PREFIX)) & 0xFFFFFFFF ))
AP_MASK="$(int_to_ip "${MASK_INT}")"
AP_INT="$(ip_to_int "${AP_IP}")"
NET_INT=$(( AP_INT & MASK_INT ))
BCAST_INT=$(( NET_INT | (~MASK_INT & 0xFFFFFFFF) ))
HOST_MIN=$(( NET_INT + 1 ))
HOST_MAX=$(( BCAST_INT - 1 ))

(( AP_INT > NET_INT && AP_INT < BCAST_INT )) || die "AP_IP ${AP_IP} cannot be network or broadcast address"

if [[ -n "${DHCP_START}" && -z "${DHCP_END}" ]] || [[ -z "${DHCP_START}" && -n "${DHCP_END}" ]]; then
  die "Set both DHCP_START and DHCP_END together, or leave both unset to auto-derive from AP_CIDR"
fi

if [[ -z "${DHCP_START}" && -z "${DHCP_END}" ]]; then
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

# Warn on first install if non-dedicated services are present (nftables flushes ruleset)
if [[ "${IS_FRESH_INSTALL}" == "true" ]]; then
  for conflict_svc in docker pihole-FTL ufw fail2ban; do
    if systemctl is-active --quiet "${conflict_svc}" 2>/dev/null; then
      warn "Detected active service '${conflict_svc}'. This installer is designed for a DEDICATED Pi and flushes nftables rules."
    fi
  done
  if command -v nft >/dev/null 2>&1 && [[ -n "$(nft list ruleset 2>/dev/null || true)" ]]; then
    warn "Existing nftables rules detected; they will be backed up to ${BACKUP_DIR} and replaced."
  fi
fi

# Derive GitHub raw & Pages rewrite prefixes from REPO_URL + REPO_BRANCH
derive_github_url_prefixes() {
  local url="$1" branch="$2" clean owner repo
  RAW_URL_PREFIX=""
  PAGES_URL_PREFIX=""
  clean="${url%/}"
  clean="${clean%.git}"
  if [[ "${clean}" =~ github\.com[:/]([^/]+)/([^/]+)$ ]]; then
    owner="${BASH_REMATCH[1]}"
    repo="${BASH_REMATCH[2]}"
    RAW_URL_PREFIX="https://raw.githubusercontent.com/${owner}/${repo}/${branch}/"
    if [[ "${repo,,}" == "${owner,,}.github.io" ]]; then
      PAGES_URL_PREFIX="https://${owner,,}.github.io/"
    else
      PAGES_URL_PREFIX="https://${owner,,}.github.io/${repo}/"
    fi
    return 0
  fi
  return 1
}

if ! derive_github_url_prefixes "${REPO_URL}" "${REPO_BRANCH}"; then
  warn "REPO_URL '${REPO_URL}' is not a standard GitHub URL; automatic nginx sub_filter rewrite rules disabled."
fi

# --- Persist configuration safely (%q escaping; secrets in 0600 file) ---------
CURRENT_STEP="backup and persist config"
SYSTEM_MUTATED="true"
mkdir -p "${CONFIG_DIR}" "${CONFIG_DIR}/nginx.d" "${STATE_DIR}" "${BACKUP_DIR}"

# Record manifest & take backups only on first install
if [[ ! -e "${BACKUP_DIR}/.done" && "${IS_FRESH_INSTALL}" == "true" ]]; then
  record_initial_backup
fi

# Clear stale static PS5 lease if AP_CIDR changed and pinned IP is out of subnet
if [[ -n "${SAVED_AP_CIDR}" && "${AP_CIDR}" != "${SAVED_AP_CIDR}" && -s /etc/dnsmasq.d/ps5-hosts.conf ]]; then
  OLD_PINNED_IP="$(awk -F',' '/^dhcp-host=/{print $3; exit}' /etc/dnsmasq.d/ps5-hosts.conf 2>/dev/null || true)"
  if [[ -n "${OLD_PINNED_IP}" ]]; then
    OLD_PIN_OK="false"
    if validate_ip "${OLD_PINNED_IP}"; then
      OLD_PIN_INT="$(ip_to_int "${OLD_PINNED_IP}")"
      if (( OLD_PIN_INT > NET_INT && OLD_PIN_INT < BCAST_INT && OLD_PIN_INT != AP_INT )); then
        OLD_PIN_OK="true"
      fi
    fi
    if [[ "${OLD_PIN_OK}" != "true" ]]; then
      rm -f /etc/dnsmasq.d/ps5-hosts.conf
      warn "Removed stale PS5 static lease (${OLD_PINNED_IP}) outside new subnet ${AP_CIDR}; run 'sudo ps5-ctl lease auto' after PS5 reconnects."
    fi
  fi
fi

{
  printf 'REPO_URL=%q\n' "${REPO_URL}"
  printf 'REPO_DIR=%q\n' "${REPO_DIR}"
  printf 'REPO_BRANCH=%q\n' "${REPO_BRANCH}"
  printf 'REQUIRED_FILES=%q\n' "${REQUIRED_FILES}"
  printf 'RAW_URL_PREFIX=%q\n' "${RAW_URL_PREFIX}"
  printf 'PAGES_URL_PREFIX=%q\n' "${PAGES_URL_PREFIX}"
  printf 'PAYLOAD_DIR=%q\n' "${PAYLOAD_DIR}"
  printf 'AP_IFACE=%q\n' "${AP_IFACE}"
  printf 'WAN_IFACE=%q\n' "${WAN_IFACE}"
  printf 'MGMT_IFACES=%q\n' "${MGMT_IFACES}"
  printf 'SSH_PORTS=%q\n' "${SSH_PORTS}"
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

# --- 1. Base packages (dnsmasq installed after firewall & AP IP are staged) ---
CURRENT_STEP="install base packages"
export DEBIAN_FRONTEND=noninteractive
APT_DPKG_OPTS=(-o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold)
apt-get update
apt-get install -y --no-install-recommends "${APT_DPKG_OPTS[@]}" \
  git hostapd nftables nginx openssl ca-certificates rfkill iw dnsutils curl netcat-openbsd python3

systemctl unmask hostapd

# --- 2. Unmanage AP_IFACE in NetworkManager / wpa_supplicant / dhcpcd ---------
CURRENT_STEP="unmanage AP interface"

# Release previous AP interface if AP_IFACE changed between runs
if [[ -n "${SAVED_AP_IFACE}" && "${SAVED_AP_IFACE}" != "${AP_IFACE}" ]]; then
  ip addr flush dev "${SAVED_AP_IFACE}" 2>/dev/null || true
  if command -v nmcli >/dev/null 2>&1 && systemctl is-active --quiet NetworkManager; then
    nmcli dev set "${SAVED_AP_IFACE}" managed yes 2>/dev/null || true
  fi
fi

if [[ -d /etc/NetworkManager/conf.d ]]; then
  cat >/etc/NetworkManager/conf.d/99-unmanage-ps5-ap.conf <<EOF
[keyfile]
unmanaged-devices+=interface-name:${AP_IFACE}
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

if [[ -f /etc/dhcpcd.conf ]]; then
  strip_dhcpcd_managed_block /etc/dhcpcd.conf
  printf '\n# BEGIN pi-elnino-ap\ndenyinterfaces %s\n# END pi-elnino-ap\n' "${AP_IFACE}" >>/etc/dhcpcd.conf
  if systemctl is-active --quiet dhcpcd; then
    systemctl restart dhcpcd || true
  fi
fi

# --- 3. Atomic firewall + DNS upstream renderer (loaded BEFORE bringing AP up)
CURRENT_STEP="install and load nftables firewall"
cat >/usr/local/bin/ps5-render-nft.sh <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
CONFIG_ENV="${PS5_CONFIG_ENV:-/etc/pi-elnino-ap/config.env}"
# shellcheck source=/etc/pi-elnino-ap/config.env
source "${CONFIG_ENV}"

RENDER_ONLY="false"
OUT_NFT=""
OUT_UPSTREAM=""
if [[ "${1:-}" == "--render-only" ]]; then
  RENDER_ONLY="true"
  MODE="${2:-off}"
  OUT_NFT="${3:-}"
  OUT_UPSTREAM="${4:-}"
  [[ -n "${OUT_NFT}" && -n "${OUT_UPSTREAM}" ]] || {
    echo "Usage: ps5-render-nft.sh --render-only <on|off> <out_nft> <out_upstream>" >&2
    exit 1
  }
else
  MODE="${1:-$(cat /etc/pi-elnino-ap/wan_mode 2>/dev/null || echo off)}"
fi
[[ "${MODE}" == "on" || "${MODE}" == "off" ]] || { echo "Invalid mode: ${MODE}" >&2; exit 1; }

# Build nftables SSH port expression from SSH_PORTS (fallback SSH_PORT)
PORTS_STR="${SSH_PORTS:-${SSH_PORT:-22}}"
read -r -a PORT_ARR <<< "${PORTS_STR}"
if (( ${#PORT_ARR[@]} == 1 )); then
  NFT_SSH_PORTS="${PORT_ARR[0]}"
else
  NFT_SSH_PORTS="{ $(printf '%s, ' "${PORT_ARR[@]}" | sed 's/, $//') }"
fi

# Build input SSH rules for WAN_IFACE plus optional MGMT_IFACES
SSH_INPUT_RULES="    iifname \"${WAN_IFACE}\" tcp dport ${NFT_SSH_PORTS} accept"
if [[ -n "${MGMT_IFACES:-}" ]]; then
  read -r -a MGMT_ARR <<< "${MGMT_IFACES}"
  for m_if in "${MGMT_ARR[@]}"; do
    SSH_INPUT_RULES+=$'\n'"    iifname \"${m_if}\" tcp dport ${NFT_SSH_PORTS} accept"
  done
fi

emit_input_chain() {
  cat <<NFT
  chain input {
    type filter hook input priority 0; policy drop;
    ct state established,related accept
    iifname "lo" accept
    icmp type echo-request accept
    icmpv6 type { echo-request, nd-neighbor-solicit, nd-neighbor-advert, nd-router-advert } accept
    iifname "${WAN_IFACE}" udp sport 67 udp dport 68 accept
    iifname "${WAN_IFACE}" udp dport 5353 accept
${SSH_INPUT_RULES}
    iifname "${AP_IFACE}" udp dport { 53, 67 } accept
    iifname "${AP_IFACE}" tcp dport { 53, 80, 443 } accept
  }
NFT
}

emit_prerouting_chain() {
  cat <<NFT
  chain prerouting {
    type nat hook prerouting priority dstnat; policy accept;
    iifname "${AP_IFACE}" udp dport 53 redirect to :53
    iifname "${AP_IFACE}" tcp dport 53 redirect to :53
  }
NFT
}

render_nft_ruleset() {
  local target_file="$1"
  if [[ "${MODE}" == "on" ]]; then
    {
      cat <<NFT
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

NFT
      emit_input_chain
      cat <<NFT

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
NFT
      emit_prerouting_chain
      cat <<NFT
  chain postrouting {
    type nat hook postrouting priority srcnat; policy accept;
    oifname "${WAN_IFACE}" masquerade
  }
}
NFT
    } >"${target_file}"
  else
    {
      cat <<NFT
flush ruleset

table inet filter {
NFT
      emit_input_chain
      cat <<NFT

  chain forward {
    type filter hook forward priority 0; policy drop;
  }
}

table ip nat {
NFT
      emit_prerouting_chain
      cat <<NFT
}
NFT
    } >"${target_file}"
  fi
}

render_dns_upstream() {
  local target_file="$1"
  if [[ "${MODE}" == "on" ]]; then
    printf 'server=1.1.1.1\nserver=9.9.9.9\n' >"${target_file}"
  else
    # Sinkhole all unmatched domains immediately to 0.0.0.0 instead of returning REFUSED
    # (avoids PS5 resolver retry stalls; specific address= rules still take precedence).
    printf 'address=/#/0.0.0.0\n' >"${target_file}"
  fi
}

if [[ "${RENDER_ONLY}" == "true" ]]; then
  render_nft_ruleset "${OUT_NFT}"
  render_dns_upstream "${OUT_UPSTREAM}"
  exit 0
fi

TMP_NFT="$(mktemp /etc/nftables.conf.XXXXXX)"
UPSTREAM_FILE="/etc/dnsmasq.d/ps5-upstream.conf"
UPSTREAM_BAK="$(mktemp)"
HAD_UPSTREAM="false"
mkdir -p /etc/dnsmasq.d
if [[ -f "${UPSTREAM_FILE}" ]]; then
  cp -a "${UPSTREAM_FILE}" "${UPSTREAM_BAK}"
  HAD_UPSTREAM="true"
fi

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

render_nft_ruleset "${TMP_NFT}"
render_dns_upstream "${UPSTREAM_FILE}"
if [[ "${MODE}" == "on" ]]; then
  SYSCTL_VAL=1
else
  SYSCTL_VAL=0
fi

# Validate nftables and (if installed) dnsmasq BEFORE mutating live rules
if ! nft -c -f "${TMP_NFT}"; then
  restore_upstream
  exit 1
fi
if command -v dnsmasq >/dev/null 2>&1 && [[ -f /etc/dnsmasq.d/ps5.conf ]]; then
  if ! dnsmasq --test -7 "/etc/dnsmasq.d,.dpkg-dist,.dpkg-old,.dpkg-new"; then
    restore_upstream
    exit 1
  fi
fi

chmod 644 "${TMP_NFT}"
mv "${TMP_NFT}" /etc/nftables.conf
printf 'net.ipv4.ip_forward=%s\n' "${SYSCTL_VAL}" >/etc/sysctl.d/99-ps5-ap.conf
sysctl -q -p /etc/sysctl.d/99-ps5-ap.conf
nft -f /etc/nftables.conf

# Save mode immediately after live firewall + sysctl commit
printf '%s\n' "${MODE}" >/etc/pi-elnino-ap/wan_mode

if systemctl is-active --quiet dnsmasq 2>/dev/null; then
  systemctl restart dnsmasq
fi
EOF
chmod 755 /usr/local/bin/ps5-render-nft.sh
/usr/local/bin/ps5-render-nft.sh "${WAN_MODE}"

# --- 4. Persistent AP interface init (waits for device unit on cold boot) -----
CURRENT_STEP="configure AP interface"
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

# --- 5. Pre-seed dnsmasq defaults & configs, then install dnsmasq -------------
CURRENT_STEP="install and configure dnsmasq"
mkdir -p /etc/dnsmasq.d

# Critical on Debian/Pi OS: prevent dnsmasq postinst/systemd-helper from hijacking
# the Pi's own /etc/resolv.conf with 127.0.0.1 (which would break git clone / apt).
cat >/etc/default/dnsmasq <<'EOF'
ENABLED=1
IGNORE_RESOLVCONF=yes
DNSMASQ_EXCEPT="lo"
CONFIG_DIR=/etc/dnsmasq.d,.dpkg-dist,.dpkg-old,.dpkg-new
EOF

write_dnsmasq_blocklist_conf /etc/dnsmasq.d/ps5-blocklist.conf

# Preserve user-defined DNS rules across re-runs
if [[ ! -f /etc/dnsmasq.d/ps5-user.conf ]]; then
  cat >/etc/dnsmasq.d/ps5-user.conf <<'EOF'
# Custom user dnsmasq rules (preserved across installer re-runs).
# Example:
#   local=/example.playstation.net/
#   address=/example.playstation.net/0.0.0.0
# Apply changes with: sudo ps5-ctl blocklist-reload
EOF
fi

# Stage without filter-AAAA first so apt-get install never fails on older dnsmasq (<2.87)
write_dnsmasq_main_conf "false"
apt-get install -y --no-install-recommends "${APT_DPKG_OPTS[@]}" dnsmasq

# Enable filter-AAAA if supported by the installed dnsmasq version (Bookworm 2.89+, Trixie 2.90+)
if dnsmasq --test --conf-file=/dev/null --filter-AAAA >/dev/null 2>&1; then
  write_dnsmasq_main_conf "true"
else
  warn "Installed dnsmasq does not support filter-AAAA; IPv6 AAAA records will not be filtered"
fi

# Ordering overrides: hostapd requires nftables so AP fails closed if firewall fails
mkdir -p /etc/systemd/system/dnsmasq.service.d /etc/systemd/system/hostapd.service.d
cat >/etc/systemd/system/dnsmasq.service.d/ps5-order.conf <<'EOF'
[Unit]
After=ps5-ap-net.service
Requires=ps5-ap-net.service
EOF

cat >/etc/systemd/system/hostapd.service.d/ps5-order.conf <<EOF
[Unit]
After=ps5-ap-net.service nftables.service
Requires=ps5-ap-net.service nftables.service

[Service]
ExecStartPost=-/bin/sh -c 'iw dev ${AP_IFACE} set power_save off 2>/dev/null || true'
EOF

systemctl daemon-reload

# --- 6. hostapd AP config (umask 077 before write) ----------------------------
CURRENT_STEP="configure hostapd"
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

# --- 7. Validated git sync script + opt-in systemd timer ----------------------
CURRENT_STEP="install elnino sync script and timer"
cat >/usr/local/bin/sync-elnino.sh <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
umask 022
CONFIG_ENV="${PS5_CONFIG_ENV:-/etc/pi-elnino-ap/config.env}"
# shellcheck source=/etc/pi-elnino-ap/config.env
source "${CONFIG_ENV}"

PIN_FILE="${PS5_PIN_FILE:-/etc/pi-elnino-ap/pinned}"
PREV_FILE="${PS5_PREV_FILE:-/var/lib/pi-elnino-ap/prev_commit}"
FORCE="false"

if (( $# > 1 )); then
  echo "Usage: sync-elnino.sh [--force]" >&2
  exit 1
elif (( $# == 1 )); then
  case "$1" in
    --force) FORCE="true" ;;
    *)       echo "Unknown option: $1 (usage: sync-elnino.sh [--force])" >&2; exit 1 ;;
  esac
fi

if [[ -s "${PIN_FILE}" && "${FORCE}" != "true" ]]; then
  echo "Sync skipped: pinned to $(cat "${PIN_FILE}") (run 'ps5-ctl unpin' or 'ps5-ctl sync --force')"
  exit 0
fi

warn_unhandled_urls() {
  local f url
  for f in "${REPO_DIR}/index.html" "${REPO_DIR}/src/main.js"; do
    [[ -f "${f}" ]] || continue
    while IFS= read -r url; do
      [[ -n "${url}" ]] || continue
      if [[ -n "${RAW_URL_PREFIX:-}" && "${url}" == "${RAW_URL_PREFIX}"* ]]; then
        continue
      fi
      if [[ -n "${PAGES_URL_PREFIX:-}" && "${url}" == "${PAGES_URL_PREFIX}"* ]]; then
        continue
      fi
      echo "WARN: Unhandled GitHub URL in ${f}: ${url}" >&2
    done < <(grep -Eo 'https://(raw\.githubusercontent\.com|[a-zA-Z0-9-]+\.github\.io)/[^"'\'' <>)]+' "${f}" 2>/dev/null | sort -u || true)
  done
}

cd "${REPO_DIR}" || exit 1
if [[ -f "${REPO_DIR}/.git/shallow" ]]; then
  git fetch --unshallow origin "${REPO_BRANCH}" 2>/dev/null || true
fi
OLD_HEAD="$(git rev-parse HEAD)"
git fetch origin "${REPO_BRANCH}"
NEW_HEAD="$(git rev-parse FETCH_HEAD)"

read -r -a req_files <<< "${REQUIRED_FILES}"
for required in "${req_files[@]}"; do
  if ! git cat-file -e "${NEW_HEAD}:${required}" 2>/dev/null; then
    echo "ABORT: upstream ${NEW_HEAD:0:8} missing '${required}'; keeping ${OLD_HEAD:0:8}" >&2
    exit 1
  fi
done

# Clear pin only after fetch and REQUIRED_FILES validation succeed
if [[ "${FORCE}" == "true" && -s "${PIN_FILE}" ]]; then
  echo "Force sync: clearing pin ($(cat "${PIN_FILE}"))"
  rm -f "${PIN_FILE}"
fi

if [[ "${OLD_HEAD}" == "${NEW_HEAD}" ]]; then
  for required in "${req_files[@]}"; do
    if [[ ! -f "${REPO_DIR}/${required}" ]]; then
      git reset --hard "${NEW_HEAD}"
      chmod -R a+rX "${REPO_DIR}"
      echo "Restored missing file '${required}' at ${NEW_HEAD:0:8}"
      warn_unhandled_urls
      exit 0
    fi
  done
  echo "elnino already up to date (${OLD_HEAD:0:8})"
  warn_unhandled_urls
  exit 0
fi

printf '%s\n' "${OLD_HEAD}" >"${PREV_FILE}"
git reset --hard "${NEW_HEAD}"
chmod -R a+rX "${REPO_DIR}"
echo "elnino updated: ${OLD_HEAD:0:8} -> ${NEW_HEAD:0:8}"
warn_unhandled_urls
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

# --- 8. Atomic initial clone of BreadJS/elnino (re-runs leave checkout intact)
CURRENT_STEP="clone or verify elnino repository"
(
  umask 022
  if [[ ! -d "${REPO_DIR}/.git" ]]; then
    mkdir -p "$(dirname "${REPO_DIR}")"
    TMP_CLONE="$(mktemp -d "${REPO_DIR}.tmp.XXXXXX")"
    trap 'rm -rf "${TMP_CLONE}"' EXIT
    git clone --branch "${REPO_BRANCH}" "${REPO_URL}" "${TMP_CLONE}"
    read -r -a req_files <<< "${REQUIRED_FILES}"
    for required in "${req_files[@]}"; do
      [[ -f "${TMP_CLONE}/${required}" ]] || die "Cloned repo missing required file: ${required}"
    done
    chmod -R a+rX "${TMP_CLONE}"
    rm -rf "${REPO_DIR}"
    mv "${TMP_CLONE}" "${REPO_DIR}"
    trap - EXIT
  else
    git -C "${REPO_DIR}" remote set-url origin "${REPO_URL}"
    if [[ -n "${SAVED_REPO_URL}" && ( "${REPO_URL}" != "${SAVED_REPO_URL}" || "${REPO_BRANCH}" != "${SAVED_REPO_BRANCH}" ) ]]; then
      warn "REPO_URL or REPO_BRANCH changed (${SAVED_REPO_URL} [${SAVED_REPO_BRANCH}] -> ${REPO_URL} [${REPO_BRANCH}]); run 'sudo ps5-ctl sync --force' to switch the served files."
    fi
    read -r -a req_files <<< "${REQUIRED_FILES}"
    for required in "${req_files[@]}"; do
      if [[ ! -f "${REPO_DIR}/${required}" ]]; then
        warn "Existing clone at ${REPO_DIR} is missing '${required}'; run 'sudo ps5-ctl sync' to repair or update."
      fi
    done
    CUR_SHA="$(git -C "${REPO_DIR}" rev-parse --short HEAD 2>/dev/null || echo unknown)"
    echo "Keeping existing elnino checkout at ${CUR_SHA} (update explicitly via 'sudo ps5-ctl sync')."
  fi
)

# --- 9. Self-signed TLS cert (exact IP + 30-day expiry check) -----------------
CURRENT_STEP="generate or verify TLS certificate"
mkdir -p /etc/nginx/certs
if [[ ! -f /etc/nginx/certs/ps5.crt ]] || \
   ! openssl x509 -in /etc/nginx/certs/ps5.crt -noout -checkend 2592000 >/dev/null 2>&1 || \
   ! grep -q "does match" < <(openssl x509 -in /etc/nginx/certs/ps5.crt -noout -checkip "${AP_IP}" 2>/dev/null); then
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

# --- 10. Built-in Local Payload Repository (/opt/ps5-payloads) & nginx host ---
CURRENT_STEP="configure local payload repo and nginx"
mkdir -p "${PAYLOAD_DIR}"
chmod 755 "${PAYLOAD_DIR}"
if [[ -n "${SUDO_USER:-}" && "${SUDO_USER}" != "root" ]] && id "${SUDO_USER}" >/dev/null 2>&1; then
  chown "${SUDO_USER}:${SUDO_USER}" "${PAYLOAD_DIR}"
fi

cat >/usr/local/bin/ps5-gen-repo <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
CONFIG_ENV="${PS5_CONFIG_ENV:-/etc/pi-elnino-ap/config.env}"
# shellcheck source=/etc/pi-elnino-ap/config.env
source "${CONFIG_ENV}"

TARGET_DIR="${PAYLOAD_DIR:-/opt/ps5-payloads}"
mkdir -p "${TARGET_DIR}"

python3 - "${TARGET_DIR}" "${AP_IP}" <<'PY'
import datetime, errno, hashlib, json, os, re, stat, sys, tempfile, urllib.parse

payload_dir, ap_ip = sys.argv[1], sys.argv[2]
if os.path.islink(payload_dir) or not os.path.isdir(payload_dir):
    sys.exit(f"ERROR: Payload directory must be a real directory (not a symlink): {payload_dir}")

open_flags = os.O_RDONLY | getattr(os, "O_NOFOLLOW", 0) | getattr(os, "O_NONBLOCK", 0)
items = []
seen_ids = set()

for fname in sorted(os.listdir(payload_dir)):
    if not fname.lower().endswith((".elf", ".bin")):
        continue
    fpath = os.path.join(payload_dir, fname)
    if os.path.islink(fpath):
        print(f"Skipping symlink: {fname}")
        continue

    try:
        fd = os.open(fpath, open_flags)
    except OSError as exc:
        if exc.errno in (errno.ELOOP, errno.ENOENT, errno.EACCES, errno.ENXIO):
            print(f"Skipping unreadable, special, or symlinked entry: {fname}")
            continue
        raise

    try:
        st = os.fstat(fd)
        if not stat.S_ISREG(st.st_mode):
            print(f"Skipping non-regular file: {fname}")
            continue

        stem = os.path.splitext(fname)[0]
        slug = re.sub(r"[^a-z0-9._-]+", "-", stem.lower()).strip("-") or "payload"
        if slug == "pldmgr":
            print(f"Skipping {fname} (Payload Manager rejects self-entries in custom repos)")
            continue

        try:
            os.fchmod(fd, 0o644)
        except PermissionError:
            pass

        base_slug = slug
        i = 2
        while slug in seen_ids:
            slug = f"{base_slug}-{i}"
            i += 1
        seen_ids.add(slug)

        h = hashlib.sha256()
        with os.fdopen(fd, "rb") as f:
            fd = -1
            for chunk in iter(lambda: f.read(65536), b""):
                h.update(chunk)
    finally:
        if fd != -1:
            os.close(fd)

    mtime = datetime.datetime.fromtimestamp(st.st_mtime).strftime("%Y-%m-%d")
    size_kb = st.st_size / 1024.0

    items.append({
        "id": slug,
        "name": stem,
        "filename": fname,
        "url": f"http://{ap_ip}/my-payloads/{urllib.parse.quote(fname)}",
        "version": "1.0",
        "last_update": mtime,
        "checksum": h.hexdigest(),
        "category": "Pi Local",
        "description": f"Local Pi payload ({size_kb:.1f} KB)",
    })

catalog = {"name": "Pi Local Payloads", "payloads": items}
out_path = os.path.join(payload_dir, "catalog.json")
tmp_fd, tmp_path = tempfile.mkstemp(dir=payload_dir, prefix=".catalog.", suffix=".tmp")
try:
    os.fchmod(tmp_fd, 0o644)
    with os.fdopen(tmp_fd, "w", encoding="utf-8") as f:
        tmp_fd = -1
        json.dump(catalog, f, indent=2)
        f.write("\n")
    os.replace(tmp_path, out_path)
except Exception:
    if tmp_fd != -1:
        os.close(tmp_fd)
    try:
        os.unlink(tmp_path)
    except OSError:
        pass
    raise

print(f"Wrote {out_path} with {len(items)} payload(s).")
PY
EOF
chmod 755 /usr/local/bin/ps5-gen-repo

# Generate initial catalog.json if missing (or refresh URLs if AP_CIDR changed)
if [[ ! -f "${PAYLOAD_DIR}/catalog.json" ]] || [[ -n "${SAVED_AP_CIDR}" && "${AP_CIDR}" != "${SAVED_AP_CIDR}" ]]; then
  /usr/local/bin/ps5-gen-repo >/dev/null
  if [[ -n "${SUDO_USER:-}" && "${SUDO_USER}" != "root" ]] && id "${SUDO_USER}" >/dev/null 2>&1; then
    chown "${SUDO_USER}:${SUDO_USER}" "${PAYLOAD_DIR}/catalog.json" 2>/dev/null || true
  fi
fi

write_nginx_site_conf /etc/nginx/sites-available/elnino
rm -f /etc/nginx/sites-enabled/default
ln -sf /etc/nginx/sites-available/elnino /etc/nginx/sites-enabled/elnino
nginx -t

# --- 11. Unified management, lease & payload CLI (/usr/local/bin/ps5-ctl) -----
CURRENT_STEP="install ps5-ctl"
cat >/usr/local/bin/ps5-ctl <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
CONFIG_ENV="${PS5_CONFIG_ENV:-/etc/pi-elnino-ap/config.env}"
# shellcheck source=/etc/pi-elnino-ap/config.env
source "${CONFIG_ENV}"

PIN_FILE="${PS5_PIN_FILE:-/etc/pi-elnino-ap/pinned}"
PREV_FILE="${PS5_PREV_FILE:-/var/lib/pi-elnino-ap/prev_commit}"
MODE_FILE="${PS5_MODE_FILE:-/etc/pi-elnino-ap/wan_mode}"
HOSTS_FILE="${PS5_HOSTS_FILE:-/etc/dnsmasq.d/ps5-hosts.conf}"
BACKUP_DIR="${PS5_BACKUP_DIR:-/var/backups/pi-elnino-ap/orig}"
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
    if [[ -n "${pinned_ip}" ]] && ip_in_ap_subnet "${pinned_ip}"; then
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

strip_dhcpcd_managed_block() {
  local conf="$1" tmp
  [[ -f "${conf}" ]] || return 0
  tmp="$(mktemp)"
  awk '
    /^# BEGIN pi-elnino-ap$/ { skip=1; next }
    /^# END pi-elnino-ap$/   { skip=0; next }
    /^# Managed by pi-elnino-ap$/ { skip_next=1; next }
    skip_next { skip_next=0; next }
    !skip { print }
  ' "${conf}" >"${tmp}"
  cp "${tmp}" "${conf}"
  rm -f "${tmp}"
}

cmd_status() {
  local rc=0 saved_mode live_fwd fwd_chain live_mode wan_ip head_sha head_date pin_state
  local svc state dns_block dns_txt dns_catchall dns_manual https_code ug_code req code req_files
  local timer_state auto_sync_cfg ap_type ssh_display f url

  saved_mode="$(cat "${MODE_FILE}" 2>/dev/null || echo off)"
  auto_sync_cfg="${AUTO_SYNC:-false}"
  ssh_display="${SSH_PORTS:-${SSH_PORT:-22}}"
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
  if [[ -s "${PIN_FILE}" ]]; then
    pin_state="PINNED ($(cut -c1-8 "${PIN_FILE}"))"
  else
    pin_state="TRACKING ${REPO_BRANCH}"
  fi

  echo "=== pi-elnino-ap status ==="
  echo "Mode      : ${live_mode}"
  echo "Network   : WAN=${WAN_IFACE}(${wan_ip}, ssh:${ssh_display}) | AP=${AP_IFACE}(${AP_IP}/${AP_PREFIX}) | SSID=${AP_SSID}"
  if [[ -n "${MGMT_IFACES:-}" ]]; then
    echo "Mgmt IFs  : ${MGMT_IFACES}"
  fi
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
  if command -v iw >/dev/null 2>&1; then
    ap_type="$(iw dev "${AP_IFACE}" info 2>/dev/null | awk '$1=="type"{print $2; exit}')" || true
    ap_type="${ap_type:-UNKNOWN}"
    printf "  Wi-Fi interface mode  : %s (expected AP)\n" "${ap_type}"
    [[ "${ap_type}" == "AP" ]] || rc=1
  fi

  dns_block="$(dig +time=2 +tries=1 @"${AP_IP}" update.playstation.net A +short 2>/dev/null | head -n1)" || true
  dns_block="${dns_block:-FAIL}"
  printf "  DNS sinkhole (A)      : %s (expected 0.0.0.0)\n" "${dns_block}"
  [[ "${dns_block}" == "0.0.0.0" ]] || rc=1

  dns_txt="$(dig +time=2 +tries=1 @"${AP_IP}" update.playstation.net TXT +short 2>/dev/null | head -n1)" || true
  printf "  DNS sinkhole (TXT)    : %s (expected empty)\n" "${dns_txt:-empty}"
  [[ -z "${dns_txt}" ]] || rc=1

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

  # Non-fatal advisory if upstream introduces un-rewritten GitHub URLs
  for f in "${REPO_DIR}/index.html" "${REPO_DIR}/src/main.js"; do
    [[ -r "${f}" ]] || continue
    while IFS= read -r url; do
      [[ -n "${url}" ]] || continue
      if [[ -n "${RAW_URL_PREFIX:-}" && "${url}" == "${RAW_URL_PREFIX}"* ]]; then
        continue
      fi
      if [[ -n "${PAGES_URL_PREFIX:-}" && "${url}" == "${PAGES_URL_PREFIX}"* ]]; then
        continue
      fi
      echo "  WARN unhandled URL    : ${url} (in ${f})"
    done < <(grep -Eo 'https://(raw\.githubusercontent\.com|[a-zA-Z0-9-]+\.github\.io)/[^"'\'' <>)]+' "${f}" 2>/dev/null | sort -u || true)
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
    cp /etc/pi-elnino-ap/config.env "${tmp}"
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
  git fetch -q origin "${REPO_BRANCH}"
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
    git fetch -q origin "${REPO_BRANCH}" 2>/dev/null || true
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
      echo "Note: if the PS5 is already connected on a different IP, toggle Wi-Fi off/on on the PS5 to pick up ${ip}."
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
  if ! [[ "${port}" =~ ^[0-9]+$ ]] || (( port < 1 || port > 65535 )); then
    echo "Invalid port: ${port}" >&2
    exit 1
  fi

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
  echo "Sent $(basename "${payload}") (${size} bytes) to ${target_ip}:${port}."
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
  require_root "uninstall ${1:-}"
  local assume_yes="false" reply kind f custom_archive="" saved_custom="false"
  if [[ "${1:-}" == "--yes" || "${1:-}" == "-y" ]]; then
    assume_yes="true"
  elif [[ -n "${1:-}" ]]; then
    echo "Usage: ps5-ctl uninstall [--yes]" >&2
    exit 1
  fi

  if [[ "${assume_yes}" != "true" ]]; then
    if [[ ! -t 0 ]]; then
      echo "Refusing non-interactive uninstall without --yes." >&2
      exit 1
    fi
    read -r -p "Uninstall pi-elnino-ap, stop the PS5 AP, archive custom DNS/nginx files, and restore backups? [y/N] " reply
    [[ "${reply}" =~ ^[Yy]$ ]] || { echo "Aborted."; exit 0; }
  fi

  # Archive user customizations before removing active config directories
  custom_archive="/var/backups/pi-elnino-ap/user-customizations-$(date +%Y%m%d-%H%M%S)"
  if [[ -f /etc/dnsmasq.d/ps5-user.conf ]]; then
    mkdir -p "${custom_archive}"
    cp -a /etc/dnsmasq.d/ps5-user.conf "${custom_archive}/ps5-user.conf"
    saved_custom="true"
  fi
  if [[ -d /etc/pi-elnino-ap/nginx.d ]] && [[ -n "$(find /etc/pi-elnino-ap/nginx.d -mindepth 1 -maxdepth 1 2>/dev/null)" ]]; then
    mkdir -p "${custom_archive}/nginx.d"
    cp -a /etc/pi-elnino-ap/nginx.d/. "${custom_archive}/nginx.d/"
    saved_custom="true"
  fi

  systemctl disable --now sync-elnino.timer ps5-ap-net.service hostapd.service dnsmasq.service 2>/dev/null || true
  rm -f /etc/systemd/system/sync-elnino.service /etc/systemd/system/sync-elnino.timer \
        /etc/systemd/system/ps5-ap-net.service \
        /etc/systemd/system/hostapd.service.d/ps5-order.conf \
        /etc/systemd/system/dnsmasq.service.d/ps5-order.conf \
        /etc/dnsmasq.d/ps5.conf /etc/dnsmasq.d/ps5-blocklist.conf \
        /etc/dnsmasq.d/ps5-upstream.conf /etc/dnsmasq.d/ps5-hosts.conf \
        /etc/dnsmasq.d/ps5-user.conf \
        /etc/nginx/sites-enabled/elnino /etc/nginx/sites-available/elnino \
        /etc/nginx/certs/ps5.crt /etc/nginx/certs/ps5.key \
        /etc/NetworkManager/conf.d/99-unmanage-ps5-ap.conf \
        /etc/sysctl.d/99-ps5-ap.conf
  rmdir --ignore-fail-on-non-empty /etc/nginx/certs 2>/dev/null || true
  rm -rf /etc/pi-elnino-ap /var/lib/pi-elnino-ap

  # Remove only our managed block from dhcpcd.conf (preserves later user edits)
  strip_dhcpcd_managed_block /etc/dhcpcd.conf

  # Restore pre-existing system configs and remove files we created (including hostapd.conf PSK)
  if [[ -f "${BACKUP_DIR}/manifest" ]]; then
    while read -r kind f; do
      [[ -n "${kind}" && -n "${f}" ]] || continue
      if [[ "${kind}" == "EXISTED" && ( -e "${BACKUP_DIR}${f}" || -L "${BACKUP_DIR}${f}" ) ]]; then
        cp -a "${BACKUP_DIR}${f}" "${f}"
      elif [[ "${kind}" == "CREATED" ]]; then
        rm -f "${f}"
      fi
    done < "${BACKUP_DIR}/manifest"
  else
    # Legacy fallback for v3 installs without manifest
    for f in /etc/nftables.conf /etc/hostapd/hostapd.conf /etc/default/hostapd \
             /etc/default/dnsmasq /etc/nginx/sites-enabled/default; do
      if [[ -e "${BACKUP_DIR}${f}" || -L "${BACKUP_DIR}${f}" ]]; then
        cp -a "${BACKUP_DIR}${f}" "${f}"
      elif [[ "${f}" == "/etc/hostapd/hostapd.conf" ]]; then
        rm -f "${f}"
      fi
    done
  fi

  # Release AP interface back to host networking stack
  ip addr flush dev "${AP_IFACE}" 2>/dev/null || true
  if systemctl is-active --quiet NetworkManager 2>/dev/null; then
    systemctl reload NetworkManager 2>/dev/null || true
    if command -v nmcli >/dev/null 2>&1; then
      nmcli dev set "${AP_IFACE}" managed yes 2>/dev/null || true
    fi
  fi
  if systemctl is-active --quiet dhcpcd 2>/dev/null; then
    systemctl restart dhcpcd 2>/dev/null || true
  fi

  sysctl -w net.ipv4.ip_forward=0 >/dev/null 2>&1 || true
  if [[ -e "${BACKUP_DIR}/etc/nftables.conf" ]]; then
    if ! nft -f /etc/nftables.conf; then
      echo "WARN: Failed to reload restored /etc/nftables.conf; flushing ruleset." >&2
      nft flush ruleset 2>/dev/null || true
    fi
  else
    systemctl disable --now nftables 2>/dev/null || true
    rm -f /etc/nftables.conf
    nft flush ruleset 2>/dev/null || true
    echo "No original firewall config found: nftables stopped and ruleset flushed."
  fi

  rm -rf "${BACKUP_DIR}"
  systemctl daemon-reload
  if nginx -t 2>/dev/null; then
    systemctl restart nginx || true
  fi
  rm -f /usr/local/bin/ps5-ap-net.sh /usr/local/bin/ps5-render-nft.sh \
        /usr/local/bin/sync-elnino.sh /usr/local/bin/ps5-gen-repo /usr/local/bin/ps5-ctl
  echo "Uninstalled pi-elnino-ap."
  if [[ "${saved_custom}" == "true" ]]; then
    echo "Archived custom DNS/nginx rules to: ${custom_archive}"
  fi
  echo "Retained user data: ${REPO_DIR} and ${PAYLOAD_DIR:-/opt/ps5-payloads} (remove manually if desired)."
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
  sync)             require_root "sync"; /usr/local/bin/sync-elnino.sh "${@:2}" ;;
  pin)              cmd_pin "${2:-current}" ;;
  unpin)            cmd_unpin ;;
  rollback)         cmd_rollback ;;
  lease)            cmd_lease "${2:-show}" "${3:-}" "${4:-}" ;;
  send)             cmd_send "${2:-}" "${3:-}" "${4:-}" ;;
  gen-repo)         /usr/local/bin/ps5-gen-repo ;;
  blocklist-reload) cmd_blocklist_reload ;;
  show-psk)         cmd_show_psk ;;
  uninstall)        cmd_uninstall "${2:-}" ;;
  logs)             cmd_logs "${2:-dns}" ;;
  *)
    cat <<USAGE
Usage: ps5-ctl <command>
  status                                Show live firewall mode, services, repo, probes, leases
  wan <on|off>                          Toggle filtered WAN NAT vs strict air-gap mode
  autosync <on|off>                     Enable or disable periodic elnino git sync timer
  check                                 Dry-run check for upstream elnino commits
  sync [--force]                        Fetch & validate elnino (--force clears pin)
  pin [current|<sha|tag>]               Lock current or upstream commit/tag (pauses sync)
  unpin                                 Unlock branch tracking for sync
  rollback                              Revert to prior commit and auto-pin
  lease <show|auto [IP]|set M I|clear>  Manage static DHCP lease for the PS5
  send <file.elf> [ip] [port=9021]      Send ELF/BIN payload from Pi to PS5 elfldr
  gen-repo                              Rebuild /opt/ps5-payloads/catalog.json for Payload Manager
  blocklist-reload                      Validate /etc/dnsmasq.d and restart dnsmasq
  show-psk                              Print configured SSID and WPA2 passphrase
  logs <dns|ap|sync|web>                View live or recent logs
  uninstall [--yes]                     Remove managed configs/units and restore backups
USAGE
    exit 1
    ;;
esac
EOF
chmod 755 /usr/local/bin/ps5-ctl

# --- 12. Enable, start & verify services (with readiness wait) ----------------
CURRENT_STEP="enable and start services"
dnsmasq --test -7 "/etc/dnsmasq.d,.dpkg-dist,.dpkg-old,.dpkg-new"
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
echo "Allowed inbound SSH port(s) on ${WAN_IFACE}${MGMT_IFACES:+ (+ ${MGMT_IFACES})}: ${SSH_PORTS}"
echo "Local payload repo URL: http://${AP_IP}/my-payloads/catalog.json (drop .elf/.bin in ${PAYLOAD_DIR} and run 'ps5-gen-repo')"
echo ""

# Allow hostapd/dnsmasq/nginx up to 15s to settle before final status exit code
CURRENT_STEP="final status verification"
for _ in 1 2 3 4 5; do
  if /usr/local/bin/ps5-ctl status >/dev/null 2>&1; then
    break
  fi
  sleep 3
done
/usr/local/bin/ps5-ctl status
}

main "$@"
