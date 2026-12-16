#!/usr/bin/env bash
# Camera testing lab (no jailbreak needed). Installs the tools and a helper
# command, 'camera-lab', for watching a device's traffic while it passes
# through the Pi. Run on the Pi, AFTER 01-router.sh. Run with: sudo ./03-camera-lab.sh
#
# ONLY test devices, accounts and networks you own or have permission to test.
set -euo pipefail
cd "$(dirname "$0")"
[ "$(id -u)" -eq 0 ] || { echo "Run with sudo."; exit 1; }
source /etc/pi-router/config.env 2>/dev/null || { echo "Run 01-router.sh first."; exit 1; }

echo "[1/2] Installing tcpdump, nmap, mitmproxy..."
apt-get update -qq
DEBIAN_FRONTEND=noninteractive apt-get install -y -qq tcpdump nmap mitmproxy
mkdir -p /var/log/pi-router/camera

echo "[2/2] Installing the 'camera-lab' helper..."
cat > /usr/local/bin/camera-lab <<'HELPER'
#!/usr/bin/env bash
# camera-lab: small wrapper around tcpdump / nmap / mitmproxy for the Pi router.
set -euo pipefail
source /etc/pi-router/config.env
OUT=/var/log/pi-router/camera

usage() {
  cat <<USAGE
camera-lab — watch one device's traffic through the Pi

  camera-lab devices            List devices on the new network (name, IP, MAC)
  camera-lab capture <ip>       Record that device's packets to a rotating .pcap
  camera-lab scan <ip>          Port-scan the device (open doors, services)
  camera-lab mitm               Start mitmproxy so you can read an app's HTTPS
  camera-lab watch <ip>         Live one-line view of what a device is contacting

Files are saved under $OUT
Only test devices and accounts you own or have permission to test.
USAGE
}

need_ip() { [ -n "${1:-}" ] || { echo "Give the device IP (see: camera-lab devices)"; exit 1; }; }

case "${1:-}" in
  devices)
    printf '%-18s %-16s %s\n' NAME IP MAC
    while read -r _ mac ip host _; do
      printf '%-18s %-16s %s\n' "${host:-?}" "$ip" "$mac"
    done < /var/lib/misc/dnsmasq.leases 2>/dev/null
    echo; echo "Connected right now:"; iw dev "$AP_IF" station dump 2>/dev/null | awk '/Station/{print "  "$2}'
    ;;
  capture)
    need_ip "${2:-}"; ts=$(date +%Y%m%d-%H%M%S)
    echo "Recording host $2 on $AP_IF -> $OUT/cap-$2-$ts-NN.pcap  (Ctrl-C to stop)"
    echo "Open the .pcap later in Wireshark, or: camera-lab-read <file>"
    exec tcpdump -i "$AP_IF" -n host "$2" -w "$OUT/cap-$2-$ts-%02d.pcap" -C 50 -W 20
    ;;
  scan)
    need_ip "${2:-}"; ts=$(date +%Y%m%d-%H%M%S)
    echo "Scanning $2 (services, versions, common camera ports)..."
    exec nmap -sV -O --script "default,rtsp-*,onvif-*" \
      -p- "$2" -oN "$OUT/scan-$2-$ts.txt"
    ;;
  mitm)
    echo "Starting mitmproxy on $AP_ADDR:8080 (web UI on this Pi at :8081)."
    echo
    echo "On the iPhone, ONE TIME, to read the app's HTTPS:"
    echo "  1. Settings > Wi-Fi > (i) next to '$SSID' > Configure Proxy > Manual"
    echo "       Server $AP_ADDR   Port 8080"
    echo "  2. In Safari open  http://mitm.it  and install the iOS certificate"
    echo "  3. Settings > General > About > Certificate Trust Settings > turn it ON"
    echo "  4. Use the camera app. Requests appear below / in the web UI."
    echo "  5. UNDO step 1 (set Proxy back to Off) when you are done."
    echo
    mkdir -p "$OUT"
    exec mitmweb --listen-host "$AP_ADDR" --listen-port 8080 --web-host "$AP_ADDR" \
      --web-port 8081 --set confdir=/root/.mitmproxy \
      --save-stream-file "$OUT/mitm-$(date +%Y%m%d-%H%M%S).flows"
    ;;
  watch)
    need_ip "${2:-}"
    echo "Live view of $2 (Ctrl-C to stop):"
    exec tcpdump -i "$AP_IF" -nq -l host "$2"
    ;;
  *) usage ;;
esac
HELPER
chmod 755 /usr/local/bin/camera-lab

cat > /usr/local/bin/camera-lab-read <<'READER'
#!/usr/bin/env bash
# Summarise a captured .pcap: who the device talked to, and any plain-text HTTP.
[ -n "${1:-}" ] || { echo "Usage: camera-lab-read <file.pcap>"; exit 1; }
echo "=== Hosts contacted ==="; tcpdump -nr "$1" 2>/dev/null | awk '{print $3,$5}' | \
  grep -oE '([0-9]{1,3}\.){3}[0-9]{1,3}' | sort | uniq -c | sort -rn | head -30
echo; echo "=== Any clear-text HTTP (unencrypted!) ==="
tcpdump -nr "$1" -A 'tcp port 80' 2>/dev/null | grep -iE 'GET |POST |Host: |password|user' | head -40 || echo "  none seen"
READER
chmod 755 /usr/local/bin/camera-lab-read

cat <<EOF

Done. The camera lab is ready. Typical session:
  camera-lab devices           # find the camera's IP after it joins "$SSID"
  camera-lab scan 192.168.50.x # what's open on the camera
  camera-lab capture 192.168.50.x   # record while you use the app, Ctrl-C to stop
  camera-lab mitm              # read the app's HTTPS (needs the one-time phone setup it prints)

Reminder: test only your own devices, accounts and network.
EOF
