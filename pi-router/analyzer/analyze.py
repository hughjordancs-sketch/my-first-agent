#!/usr/bin/env python3
"""pi-router local log analyzer (no network, standard library only).

Reads the new lines of dnsmasq's query log since the last run, maps client
IPs to devices through the DHCP leases, and reports:
  * devices seen for the first time
  * per-device lookup counts and top domains
  * lookups of domains on the blocklist (and their subdomains)
  * random-looking domain names (possible malware / DNS tunnelling)
  * devices whose lookup volume spikes far above their own average

Writes a text report to /var/log/pi-router/reports/ and prints it.
"""
import argparse
import datetime as dt
import json
import math
import os
import re
import sys
from collections import Counter, defaultdict

QUERY_RE = re.compile(r"query\[(?P<qtype>[A-Za-z0-9]+)\] (?P<domain>\S+) from (?P<ip>[0-9a-fA-F.:]+)")
HISTORY_RUNS = 48          # how many past runs to average for spike detection
SPIKE_FACTOR = 3.0         # flag when this run > factor x the device's average
SPIKE_MIN_QUERIES = 200    # ...and at least this many lookups (ignore tiny numbers)
ENTROPY_MIN_LEN = 20       # only judge labels at least this long
ENTROPY_THRESHOLD = 3.8    # bits per char; English-like names are usually below ~3.5


def parse_queries(lines):
    """Yield (ip, domain, qtype) for each query line."""
    for line in lines:
        m = QUERY_RE.search(line)
        if m:
            yield m["ip"], m["domain"].rstrip(".").lower(), m["qtype"]


def load_leases(path):
    """dnsmasq.leases lines: <expiry> <mac> <ip> <hostname> <client-id>. Returns ip -> (mac, hostname)."""
    leases = {}
    try:
        with open(path) as f:
            for line in f:
                parts = line.split()
                if len(parts) >= 4:
                    leases[parts[2]] = (parts[1].lower(), "" if parts[3] == "*" else parts[3])
    except FileNotFoundError:
        pass
    return leases


def load_blocklist(path):
    domains = set()
    try:
        with open(path) as f:
            for line in f:
                line = line.split("#", 1)[0].strip().lower()
                if line:
                    # accept plain domains or hosts-file lines ("0.0.0.0 bad.com")
                    domains.add(line.split()[-1].rstrip("."))
    except FileNotFoundError:
        pass
    return domains


def on_blocklist(domain, blocklist):
    parts = domain.split(".")
    return any(".".join(parts[i:]) in blocklist for i in range(len(parts) - 1))


def shannon_entropy(s):
    if not s:
        return 0.0
    counts = Counter(s)
    return -sum(c / len(s) * math.log2(c / len(s)) for c in counts.values())


def looks_random(domain):
    """True if the longest label is long and high-entropy (e.g. DGA or tunnelling)."""
    label = max(domain.split("."), key=len)
    return len(label) >= ENTROPY_MIN_LEN and shannon_entropy(label) >= ENTROPY_THRESHOLD


def read_new_lines(log_path, state):
    """Return lines appended since last run; handles log rotation via inode/size."""
    try:
        st = os.stat(log_path)
    except FileNotFoundError:
        return []
    pos = state.get("log_pos", {})
    offset = pos.get("offset", 0)
    if pos.get("inode") != st.st_ino or st.st_size < offset:
        offset = 0  # rotated or truncated: start over on the new file
    with open(log_path, errors="replace") as f:
        f.seek(offset)
        lines = f.readlines()
        state["log_pos"] = {"inode": st.st_ino, "offset": f.tell()}
    return lines


def analyze(lines, leases, blocklist, state, now=None):
    now = now or dt.datetime.now()
    devices = state.setdefault("devices", {})
    history = state.setdefault("history", {})

    per_device = defaultdict(Counter)
    blocked = defaultdict(Counter)
    random_names = defaultdict(set)
    for ip, domain, _ in parse_queries(lines):
        mac, host = leases.get(ip, (None, ""))
        key = mac or f"ip:{ip}"
        per_device[key][domain] += 1
        d = devices.get(key)
        if d is None:
            d = devices[key] = {"first_seen": now.isoformat(timespec="seconds"), "new": True, "hostname": ""}
        if host:
            d["hostname"] = host
        d["ip"] = ip
        d["last_seen"] = now.isoformat(timespec="seconds")
        if on_blocklist(domain, blocklist):
            blocked[key][domain] += 1
        if looks_random(domain):
            random_names[key].add(domain)

    findings = []
    new_devices = [k for k, d in devices.items() if d.pop("new", False)]
    for k in new_devices:
        findings.append(f"NEW DEVICE   {label(k, devices)} first seen")
    for k, c in blocked.items():
        for domain, n in c.most_common():
            findings.append(f"BLOCKLIST    {label(k, devices)} looked up {domain} ({n}x)")
    for k, names in random_names.items():
        sample = ", ".join(sorted(names)[:3])
        findings.append(f"RANDOM-NAME  {label(k, devices)} {len(names)} random-looking name(s): {sample}")
    for k, c in per_device.items():
        total = sum(c.values())
        past = history.get(k, [])
        if past:
            avg = sum(past) / len(past)
            if total >= SPIKE_MIN_QUERIES and total > SPIKE_FACTOR * max(avg, 1):
                findings.append(f"SPIKE        {label(k, devices)} {total} lookups vs usual ~{avg:.0f}")
        history[k] = (past + [total])[-HISTORY_RUNS:]

    return findings, per_device


def label(key, devices):
    d = devices.get(key, {})
    name = d.get("hostname") or "unknown-host"
    return f"{name} [{key} {d.get('ip', '')}]".replace(" ]", "]")


def render(findings, per_device, devices, now):
    out = [f"pi-router report  {now:%Y-%m-%d %H:%M}", "=" * 40, ""]
    out.append(f"Findings ({len(findings)}):")
    out += [f"  {f}" for f in findings] or ["  none"]
    out += ["", "Lookups per device since last report:"]
    if not per_device:
        out.append("  no lookups")
    for k, c in sorted(per_device.items(), key=lambda kv: -sum(kv[1].values())):
        out.append(f"  {label(k, devices)}: {sum(c.values())} lookups, {len(c)} domains")
        for domain, n in c.most_common(8):
            out.append(f"      {n:6d}  {domain}")
    return "\n".join(out) + "\n"


def main(argv=None):
    p = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    p.add_argument("--log", default="/var/log/pi-router/dnsmasq.log")
    p.add_argument("--leases", default="/var/lib/misc/dnsmasq.leases")
    p.add_argument("--blocklist", default="/etc/pi-router/blocklist.txt")
    p.add_argument("--state", default="/var/lib/pi-router/analyzer-state.json")
    p.add_argument("--reports", default="/var/log/pi-router/reports")
    p.add_argument("--quiet", action="store_true", help="don't print the report")
    a = p.parse_args(argv)

    try:
        with open(a.state) as f:
            state = json.load(f)
    except (FileNotFoundError, json.JSONDecodeError):
        state = {}

    now = dt.datetime.now()
    lines = read_new_lines(a.log, state)
    findings, per_device = analyze(lines, load_leases(a.leases), load_blocklist(a.blocklist), state, now)
    report = render(findings, per_device, state.get("devices", {}), now)

    os.makedirs(a.reports, exist_ok=True)
    with open(os.path.join(a.reports, f"report-{now:%Y%m%d-%H%M%S}.txt"), "w") as f:
        f.write(report)
    os.makedirs(os.path.dirname(a.state) or ".", exist_ok=True)
    tmp = a.state + ".tmp"
    with open(tmp, "w") as f:
        json.dump(state, f, indent=1)
    os.replace(tmp, a.state)
    if not a.quiet:
        sys.stdout.write(report)
    return 0


if __name__ == "__main__":
    sys.exit(main())
