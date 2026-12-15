#!/usr/bin/env bash
# Turns the Pi into a Wi-Fi -> Wi-Fi router:
#   WAN_IF (joined to home Wi-Fi)  <--NAT--  AP_IF (new network, DHCP + DNS from the Pi)
# Installs hostapd, dnsmasq, nftables. Undo with: sudo ./99-rollback.sh
# Run with: sudo ./01-router.sh
set -euo pipefail
cd "$(dirname "$0")"
[ "$(id -u)" -eq 0 ] || { echo "Run with sudo."; exit 1; }
# shellcheck source=config.env
source ./config.env

die() { echo "ERROR: $*" >&2; exit 1; }
[ -n "${PASSPHRASE:-}" ] && [ ${#PASSPHRASE} -ge 8 ] || die "Set PASSPHRASE (8+ chars) in config.env"
[[ "${COUNTRY:-}" =~ ^[A-Z]{2}$ ]] || die "Set COUNTRY (two capital letters, e.g. US) in config.env"
[ "$WAN_IF" != "$AP_IF" ] || die "WAN_IF and AP_IF must differ"
[ -e "/sys/class/net/$AP_IF" ] || die "AP interface $AP_IF not found (run 00-diagnose.sh)"
[ -e "/sys/class/net/$WAN_IF" ] || die "WAN interface $WAN_IF not found (run 00-diagnose.sh)"
phy=$(basename "$(readlink -f "/sys/class/net/$AP_IF/phy80211")")
iw phy "$phy" info | sed -n '/Supported interface modes/,/^\s*[A-Z]/p' | grep -q '\* AP$' \
  || die "$AP_IF does not support AP mode. See 00-diagnose.sh for how to swap roles."

echo "[1/7] Installing packages..."
apt-get update -qq
DEBIAN_FRONTEND=noninteractive apt-get install -y -qq hostapd dnsmasq nftables iw
mkdir -p /etc/pi-router /var/log/pi-router /var/lib/pi-router
touch /var/log/pi-router/dnsmasq.log
chown dnsmasq:adm /var/log/pi-router/dnsmasq.log 2>/dev/null || true
cp ./config.env /etc/pi-router/config.env
chmod 600 /etc/pi-router/config.env

echo "[2/7] Telling NetworkManager to leave $AP_IF alone..."
ap_mac=$(cat "/sys/class/net/$AP_IF/address")
cat > /etc/NetworkManager/conf.d/90-pi-router.conf <<EOF
# Managed by pi-router: the AP interface is run by hostapd instead.
[keyfile]
unmanaged-devices=mac:$ap_mac
EOF
systemctl reload NetworkManager 2>/dev/null || true
sleep 2

echo "[3/7] Enabling IPv4 forwarding..."
echo "net.ipv4.ip_forward=1" > /etc/sysctl.d/90-pi-router.conf
sysctl -q -p /etc/sysctl.d/90-pi-router.conf

echo "[4/7] Static address $AP_ADDR/$AP_PREFIX on $AP_IF..."
cat > /etc/systemd/system/pi-router-ip.service <<EOF
[Unit]
Description=pi-router: static address on the access-point interface
After=sys-subsystem-net-devices-$AP_IF.device
Wants=sys-subsystem-net-devices-$AP_IF.device
Before=hostapd.service dnsmasq.service

[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=/usr/sbin/ip addr replace $AP_ADDR/$AP_PREFIX dev $AP_IF
ExecStart=/usr/sbin/ip link set $AP_IF up
ExecStop=/usr/sbin/ip addr flush dev $AP_IF

[Install]
WantedBy=multi-user.target
EOF

echo "[5/7] Access point (hostapd): SSID '$SSID' on channel $CHANNEL..."
[ -f /etc/hostapd/hostapd.conf ] && [ ! -f /etc/hostapd/hostapd.conf.pi-router-bak ] \
  && cp /etc/hostapd/hostapd.conf /etc/hostapd/hostapd.conf.pi-router-bak
ht=""; [ "$HW_MODE" = "a" ] && ht="ieee80211ac=1"
cat > /etc/hostapd/hostapd.conf <<EOF
# Managed by pi-router
interface=$AP_IF
driver=nl80211
ssid=$SSID
country_code=$COUNTRY
ieee80211d=1
hw_mode=$HW_MODE
channel=$CHANNEL
ieee80211n=1
$ht
wmm_enabled=1
auth_algs=1
ignore_broadcast_ssid=0
wpa=2
wpa_key_mgmt=WPA-PSK
rsn_pairwise=CCMP
wpa_passphrase=$PASSPHRASE
EOF
chmod 600 /etc/hostapd/hostapd.conf
sed -i 's|^#\?DAEMON_CONF=.*|DAEMON_CONF="/etc/hostapd/hostapd.conf"|' /etc/default/hostapd 2>/dev/null || true

echo "[6/7] DHCP + DNS with per-device query logging (dnsmasq)..."
{
  echo "# Managed by pi-router"
  echo "interface=$AP_IF"
  echo "listen-address=$AP_ADDR"
  echo "bind-interfaces"
  echo "domain-needed"
  echo "bogus-priv"
  echo "no-resolv"
  for s in $UPSTREAM_DNS; do echo "server=$s"; done
  echo "dhcp-range=$DHCP_START,$DHCP_END,$DHCP_LEASE"
  echo "dhcp-option=option:router,$AP_ADDR"
  echo "dhcp-option=option:dns-server,$AP_ADDR"
  echo "dhcp-authoritative"
  echo "log-queries"
  echo "log-dhcp"
  echo "log-facility=/var/log/pi-router/dnsmasq.log"
} > /etc/dnsmasq.d/pi-router.conf
# Debian's dnsmasq reads /etc/dnsmasq.d/*; make sure that line is active.
grep -q '^conf-dir=/etc/dnsmasq.d' /etc/dnsmasq.conf 2>/dev/null \
  || echo 'conf-dir=/etc/dnsmasq.d/,*.conf' >> /etc/dnsmasq.conf
cat > /etc/logrotate.d/pi-router <<'EOF'
/var/log/pi-router/*.log {
    daily
    rotate 14
    compress
    delaycompress
    missingok
    notifempty
    create 0640 dnsmasq adm
    postrotate
        systemctl kill -s USR2 dnsmasq.service 2>/dev/null || true
    endscript
}
EOF

echo "[7/7] Firewall + NAT (nftables)..."
cat > /etc/pi-router/router.nft <<EOF
# Managed by pi-router. Only adds its own tables; your other rules stay.
table inet pirouter
delete table inet pirouter
table inet pirouter {
  chain forward {
    type filter hook forward priority 0; policy accept;
    ct state established,related accept
    iifname "$AP_IF" oifname "$WAN_IF" accept
    iifname "$WAN_IF" oifname "$AP_IF" drop   # nothing from outside opens connections in
    iifname "$AP_IF" drop                     # AP clients may only go out via WAN
  }
}
table ip pirouter_nat
delete table ip pirouter_nat
table ip pirouter_nat {
  chain prerouting {
    type nat hook prerouting priority dstnat;
    # Force every device's DNS through the Pi so lookups are logged,
    # even if the device has a hard-coded DNS server.
    iifname "$AP_IF" udp dport 53 redirect to :53
    iifname "$AP_IF" tcp dport 53 redirect to :53
  }
  chain postrouting {
    type nat hook postrouting priority srcnat;
    oifname "$WAN_IF" masquerade
  }
}
EOF
cat > /etc/systemd/system/pi-router-nat.service <<EOF
[Unit]
Description=pi-router: firewall and NAT rules
After=network-pre.target pi-router-ip.service
Before=hostapd.service

[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=/usr/sbin/nft -f /etc/pi-router/router.nft
ExecStop=-/usr/sbin/nft delete table inet pirouter
ExecStop=-/usr/sbin/nft delete table ip pirouter_nat

[Install]
WantedBy=multi-user.target
EOF

systemctl daemon-reload
systemctl unmask hostapd >/dev/null 2>&1 || true
systemctl enable --now pi-router-ip.service pi-router-nat.service
systemctl enable hostapd dnsmasq
systemctl restart hostapd
systemctl restart dnsmasq

echo
echo "Status:"
for s in pi-router-ip pi-router-nat hostapd dnsmasq; do
  printf '  %-16s %s\n' "$s" "$(systemctl is-active $s)"
done
if systemctl is-active -q hostapd && systemctl is-active -q dnsmasq; then
  echo
  echo "Done. Join Wi-Fi '$SSID' from a phone; it should get a 192.168.50.x address."
  echo "Watch lookups live:  sudo tail -f /var/log/pi-router/dnsmasq.log"
  echo "Next: sudo ./02-monitoring.sh"
else
  echo
  echo "Something failed. Check:  sudo journalctl -u hostapd -u dnsmasq -n 50 --no-pager"
  exit 1
fi
