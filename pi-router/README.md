# Pi 5 monitoring router (Wi-Fi in → Wi-Fi out)

Turns a Raspberry Pi 5 into a Wi-Fi router whose traffic you can watch.

```
 Home router ))) wlan0 (built-in) [ Pi 5: NAT + firewall + DHCP + DNS log + ntopng ] wlan1 (USB) ((( your devices
                 joins home Wi-Fi                                                  broadcasts "PiMonitor"
```

| Piece | Job |
|---|---|
| hostapd | Broadcasts the new Wi-Fi network from the USB adapter |
| dnsmasq | Hands out 192.168.50.x addresses; answers DNS and **logs every lookup per device** |
| nftables | NAT out through the home Wi-Fi; forces all DNS through the Pi; blocks inbound |
| ntopng | Web dashboard: traffic per device, protocols, hosts contacted, over time |
| analyzer | Hourly local report: new devices, blocklisted domains, random-looking names, traffic spikes |

Tested for Raspberry Pi OS Bookworm (64-bit), which uses NetworkManager.

## Steps (on the Pi)

```bash
git clone <this repo> && cd my-first-agent/pi-router
chmod +x *.sh
sudo ./00-diagnose.sh        # read-only: which interface is which, does the adapter support AP mode?
nano config.env              # set PASSPHRASE, COUNTRY, and WAN_IF/AP_IF from the diagnose output
sudo ./01-router.sh          # router: join "PiMonitor" from a phone to test
sudo ./02-monitoring.sh      # dashboard + hourly analyzer
```

Before step 1 make sure the Pi is already connected to your home Wi-Fi on the
built-in interface (Pi OS setup, or `sudo nmcli dev wifi connect "<SSID>" password "<pw>" ifname wlan0`).
The scripts never touch that interface, so an SSH session over it survives.

## Watching traffic

* **Live DNS lookups:** `sudo tail -f /var/log/pi-router/dnsmasq.log`
* **Dashboard:** `http://<pi-ip>:3000` (first login admin/admin, then change it)
* **Reports:** `/var/log/pi-router/reports/` (hourly), or run now with `sudo python3 /opt/pi-router/analyzer/analyze.py`
* **Blocklist:** add domains to `/etc/pi-router/blocklist.txt`
* **Connected devices:** `cat /var/lib/misc/dnsmasq.leases`, `iw dev wlan1 station dump`

## What you can and cannot see

You see which device talked to which domain/IP, when, and how much. You do
**not** see the content of HTTPS traffic (most of the web). Devices using
encrypted DNS (DoH, e.g. some browsers' "secure DNS") bypass the DNS log, though
their connections still show up in ntopng. Only monitor devices you own or
whose users have agreed.

## Troubleshooting

* `sudo journalctl -u hostapd -u dnsmasq -n 50 --no-pager`
* hostapd fails with "could not configure driver mode": the AP interface is
  still managed by NetworkManager or doesn't support AP. Re-run `00-diagnose.sh`.
* Phone connects but no internet: check `sysctl net.ipv4.ip_forward` is 1 and
  `sudo nft list ruleset` shows the `pirouter` tables; check the Pi itself has internet.
* 5 GHz: set `HW_MODE=a`, `CHANNEL=36` only if the diagnose output lists 5GHz for the USB adapter.

## Undo

`sudo ./99-rollback.sh` removes everything the scripts set up (packages and logs stay).

## Tests

`cd analyzer && python3 -m unittest discover -s tests`
