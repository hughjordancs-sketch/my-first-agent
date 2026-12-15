#!/usr/bin/env bash
# Adds monitoring on top of the router:
#   * ntopng web dashboard (per-device traffic, apps, hosts contacted)
#   * hourly local analyzer of DNS logs (new devices, spikes, suspicious domains)
# Run with: sudo ./02-monitoring.sh   (after 01-router.sh)
set -euo pipefail
cd "$(dirname "$0")"
[ "$(id -u)" -eq 0 ] || { echo "Run with sudo."; exit 1; }
source /etc/pi-router/config.env 2>/dev/null || { echo "Run 01-router.sh first."; exit 1; }

echo "[1/3] Installing ntopng..."
apt-get update -qq
DEBIAN_FRONTEND=noninteractive apt-get install -y -qq ntopng redis-server python3

mkdir -p /etc/ntopng
[ -f /etc/ntopng/ntopng.conf ] && [ ! -f /etc/ntopng/ntopng.conf.pi-router-bak ] \
  && cp /etc/ntopng/ntopng.conf /etc/ntopng/ntopng.conf.pi-router-bak
cat > /etc/ntopng/ntopng.conf <<EOF
# Managed by pi-router
-i=$AP_IF
-w=$NTOPNG_PORT
-m=${AP_ADDR%.*}.0/$AP_PREFIX
-d=/var/lib/ntopng
EOF
systemctl enable --now redis-server
systemctl enable ntopng
systemctl restart ntopng

echo "[2/3] Installing the log analyzer..."
install -d /opt/pi-router/analyzer
install -m 755 analyzer/analyze.py /opt/pi-router/analyzer/analyze.py
[ -f /etc/pi-router/blocklist.txt ] || install -m 644 analyzer/blocklist.txt /etc/pi-router/blocklist.txt

cat > /etc/systemd/system/pi-router-analyze.service <<'EOF'
[Unit]
Description=pi-router: analyze DNS logs and write a report

[Service]
Type=oneshot
ExecStart=/usr/bin/python3 /opt/pi-router/analyzer/analyze.py
EOF
cat > /etc/systemd/system/pi-router-analyze.timer <<'EOF'
[Unit]
Description=pi-router: run the log analyzer hourly

[Timer]
OnBootSec=10min
OnUnitActiveSec=1h
Persistent=true

[Install]
WantedBy=timers.target
EOF
systemctl daemon-reload
systemctl enable --now pi-router-analyze.timer

echo "[3/3] Checking..."
sleep 3
printf '  %-22s %s\n' ntopng "$(systemctl is-active ntopng)"
printf '  %-22s %s\n' pi-router-analyze.timer "$(systemctl is-active pi-router-analyze.timer)"
wan_ip=$(ip -4 -o addr show "$WAN_IF" | awk '{print $4}' | cut -d/ -f1 | head -1)
cat <<EOF

Done.
  Dashboard:     http://${wan_ip:-<pi-ip>}:$NTOPNG_PORT   (first login admin/admin; you'll be asked to change it)
                 also reachable from the new network at http://$AP_ADDR:$NTOPNG_PORT
  Live lookups:  sudo tail -f /var/log/pi-router/dnsmasq.log
  Run analysis:  sudo python3 /opt/pi-router/analyzer/analyze.py
  Reports:       /var/log/pi-router/reports/
EOF
