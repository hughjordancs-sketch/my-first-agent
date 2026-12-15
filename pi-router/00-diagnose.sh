#!/usr/bin/env bash
# Read-only check: lists Wi-Fi interfaces, which is built-in vs USB,
# whether each can act as an access point, and what is connected now.
# Changes nothing. Run with: sudo ./00-diagnose.sh
set -uo pipefail

if ! command -v iw >/dev/null; then
  echo "Installing 'iw' (needed to query the Wi-Fi hardware)..."
  apt-get update -qq && apt-get install -y -qq iw
fi

echo "=== USB devices ==="
lsusb
echo

echo "=== Wi-Fi interfaces ==="
found=0
for dev in /sys/class/net/*; do
  name=$(basename "$dev")
  [ -d "$dev/wireless" ] || [ -e "$dev/phy80211" ] || continue
  found=1
  driver=$(basename "$(readlink -f "$dev/device/driver" 2>/dev/null)" 2>/dev/null)
  phy=$(basename "$(readlink -f "$dev/phy80211" 2>/dev/null)" 2>/dev/null)
  mac=$(cat "$dev/address")
  bus=$(readlink -f "$dev/device" | grep -q usb && echo "USB adapter" || echo "built-in")
  modes=$(iw phy "$phy" info 2>/dev/null | sed -n '/Supported interface modes/,/^\s*[A-Z]/p' | grep -oE '\* [A-Za-z/-]+' | tr -d '* ' | paste -sd, -)
  ap=$(echo ",$modes," | grep -q ',AP,' && echo YES || echo NO)
  bands=$(iw phy "$phy" info 2>/dev/null | grep -oE 'Band [0-9]+' | sort -u | sed 's/Band 1/2.4GHz/;s/Band 2/5GHz/;s/Band 4/6GHz/' | paste -sd' ' -)
  state=$(nmcli -t -f DEVICE,STATE,CONNECTION dev 2>/dev/null | grep "^$name:" | cut -d: -f2-)
  printf '%-8s %-12s driver=%-12s mac=%s\n' "$name" "$bus" "${driver:-?}" "$mac"
  printf '         AP mode supported: %s   bands: %s\n' "$ap" "${bands:-?}"
  printf '         modes: %s\n' "${modes:-?}"
  printf '         NetworkManager: %s\n\n' "${state:-unknown}"
done
[ $found -eq 1 ] || echo "No Wi-Fi interfaces found. Is the adapter's driver loaded? See dmesg below."

echo "=== Recent kernel messages about USB / Wi-Fi / firmware ==="
dmesg 2>/dev/null | grep -iE 'wlan|firmware|usb [0-9-]+: (new|Product)|cfg80211|brcmf|mt7|rtl|rtw' | tail -25

cat <<'EOF'

=== What to do with this ===
* WAN_IF = the interface currently CONNECTED to your home Wi-Fi (usually wlan0, built-in).
* AP_IF  = the other one, and it must show "AP mode supported: YES".
* If the USB adapter shows AP=NO but the built-in shows YES, swap roles:
  connect the USB adapter to your home Wi-Fi with
      sudo nmcli dev wifi connect "<home SSID>" password "<pw>" ifname wlan1
  then set WAN_IF=wlan1 and AP_IF=wlan0 in config.env.
* If the USB adapter does not appear at all, its driver is missing: send the
  lsusb line (the ID xxxx:yyyy) and the dmesg output above.
EOF
