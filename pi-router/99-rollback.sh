#!/usr/bin/env bash
# Undoes 01-router.sh and 02-monitoring.sh: stops the access point, NAT,
# DHCP/DNS and monitoring, and hands the AP interface back to NetworkManager.
# Packages stay installed; logs and reports in /var/log/pi-router are kept.
# Run with: sudo ./99-rollback.sh
set -uo pipefail
[ "$(id -u)" -eq 0 ] || { echo "Run with sudo."; exit 1; }

systemctl disable --now pi-router-analyze.timer 2>/dev/null
for s in ntopng hostapd dnsmasq pi-router-nat pi-router-ip; do
  systemctl disable --now "$s" 2>/dev/null
done
nft delete table inet pirouter 2>/dev/null
nft delete table ip pirouter_nat 2>/dev/null

rm -f /etc/systemd/system/pi-router-{ip,nat,analyze}.service \
      /etc/systemd/system/pi-router-analyze.timer \
      /etc/NetworkManager/conf.d/90-pi-router.conf \
      /etc/sysctl.d/90-pi-router.conf \
      /etc/dnsmasq.d/pi-router.conf \
      /etc/logrotate.d/pi-router
for f in /etc/hostapd/hostapd.conf /etc/ntopng/ntopng.conf; do
  if [ -f "$f.pi-router-bak" ]; then mv "$f.pi-router-bak" "$f"; else rm -f "$f"; fi
done
rm -rf /opt/pi-router

sysctl -q -w net.ipv4.ip_forward=0
systemctl daemon-reload
systemctl reload NetworkManager 2>/dev/null
echo "Rolled back. /etc/pi-router (config, blocklist) and /var/log/pi-router were kept; delete them by hand if wanted."
