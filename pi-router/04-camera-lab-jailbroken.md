# Jailbroken camera-testing tier (iPhone 11, iOS 27.2.1)

This is the deep tier: jailbreak a **dedicated, wipe-able** iPhone 11 with
**Liter8**, then use root + SSH to defeat certificate pinning, read the app's
files, and pull the app itself. It stacks on top of the network tests in
`03-camera-lab.sh`.

> **Only test your own devices and accounts.** A jailbreak loses cellular,
> iCloud, push and passcode and **erases the phone** — use a spare handset, and
> a throwaway Apple ID and camera account, not your real ones.

## What you need
- The **spare iPhone 11** (dedicated to this — it gets wiped).
- The **spare MacBook** — macOS 14+. Liter8 is macOS-only and must stay attached:
  the phone is **tethered** and only boots from pwn DFU via the Mac.
- The **RP2350 / Pi Pico 2** board — triggers "pwn DFU".
- A matching iOS **27.2.1 (build 24B156) IPSW**, and that build must **still be
  signed by Apple** when you restore (check before you start).

## Verification status — read this
Two halves, different confidence:

1. **The Liter8 Mac-side commands below are taken verbatim from its README**
   (github.com/Xplo8E/Liter8) and the repo lists iPhone 11 / iOS 27.2.1 as
   tested ("run"). Trustworthy, but confirm against the live README in case it
   changed.
2. **The pwn-DFU / Pico-2 half is NOT verified here.** The `usbliter8-fun`
   README is empty, and the how-to guides online conflict and are mostly
   unofficial. **Get the authoritative board firmware and wiring from the
   official exploit repo — reportedly `github.com/prdgmshift/usbliter8` — and
   follow that, not a random blog.** Do not trust a pin mapping you can't
   confirm: a swapped D+/D- line can damage hardware.

## Step 1 — Program the RP2350 (per the OFFICIAL repo)
Flash the UF2 firmware that matches **your exact board** (a plain Pico 2 vs a
Waveshare RP2350-USB-A are wired differently). A USB-A style RP2350 board
generally needs no cable surgery; a bare Pico 2 needs the four USB lines
(VBUS, GND, D+, D-) connected to a cut Lightning cable or a USB breakout.
**Take the pinout from the official README.** Confirm D+ and D- are not swapped.

## Step 2 — Enter pwn DFU (general flow; confirm with the official docs)
1. Put the iPhone into **normal DFU** while connected to the Mac (standard
   iPhone 11 DFU button sequence).
2. **Unplug from the Mac and immediately plug the Lightning cable into the
   RP2350 board.**
3. Success shows as a `PWN:[usbliter8]` line in the Mac's **System Information
   → USB**. The phone is now in pwn DFU.

## Step 3 — Liter8 on the Mac (commands verbatim from its README)
Install:
```bash
git clone --recurse-submodules https://github.com/Xplo8E/liter8.git
cd liter8
make setup
make release
export WORK_DIR="$PWD/.liter8"
```
Run, in order (phone in pwn DFU where noted):
```bash
.build/release/liter8 fw prepare --file /path/to/iPhone11_27.2.1_24B156.ipsw
.build/release/liter8 fw make-cfw
.build/release/liter8 fw restore-cfw     # ERASES THE PHONE — no undo
.build/release/liter8 fw get-rd
.build/release/liter8 fw boot-rd          # phone back in pwn DFU first
.build/release/liter8 fw bootstrap --check
.build/release/liter8 fw bootstrap
.build/release/liter8 fw prepare-rootfs
.build/release/liter8 fw provision --check
.build/release/liter8 fw provision
.build/release/liter8 fw unmount-rootfs
.build/release/liter8 fw get-boot
.build/release/liter8 fw boot             # phone back in pwn DFU first
# after the phone boots and you can SSH in:
.build/release/liter8 fw finalize --check
.build/release/liter8 fw finalize
.build/release/liter8 fw finalize --check
```
Notes from the README: **remove the SIM** before the first Setup (no cellular,
Setup can hang). Every reboot = pwn DFU + `fw boot` again. Optional
`fw setup-debugger` installs debugserver + TrollStore Lite (phone needs
internet). Gives: root SSH, Sileo/apt, TrollStore, ElleKit, optional tfp0.

## Step 4 — Connect to the phone
The README's example uses a forwarded port:
```bash
ssh -p 2222 root@localhost     # default root password on jailbreaks is 'alpine' — change it: passwd
```
Or SSH over the Pi network once it's on `PiMonitor`:
`ssh root@192.168.50.x` (find it with `camera-lab devices`).

## Step 5 — The tests the jailbreak unlocks
With root + SSH, on top of the Pi captures:

**a) Defeat certificate pinning** (so mitmproxy sees the pinned screens):
- *SSL Kill Switch 2* — add its repo in Sileo, install, respring. Blanket
  disables pinning. Easiest.
- *Frida + objection* — add the Frida repo in Sileo and install, then from the
  Mac:
  ```bash
  pip install frida-tools objection
  frida-ps -Uai                 # list installed apps, find the camera app id
  objection -g <app.bundle.id> explore
  # then at the objection prompt:
  ios sslpinning disable
  ```
  Now point the phone at `camera-lab mitm` on the Pi and the pinned HTTPS
  becomes readable.

**b) Read the app's stored files** (tokens, keys, cached video often sit here):
```bash
# on the phone over SSH:
find /var/mobile/Containers/Data/Application -iname '*.plist' -o -iname '*.sqlite' -o -iname '*.db' 2>/dev/null
# app bundle (code, embedded config):
ls /var/containers/Bundle/Application/*/*.app
```
Pull anything interesting back to the Mac with `scp` and inspect it.

**c) Pull the decrypted app** to inspect its code / hunt hardcoded secrets:
```bash
pip install frida-ios-dump      # follow its README; dumps a decrypted .ipa over USB
```

**d) Full, unredacted logs** while you drive the app:
```bash
idevicesyslog | tee camera-app-full.log      # from the Mac or the Ubuntu PC
```

## Suggested order for a first session
1. `03-camera-lab.sh` network tests first (no jailbreak) — catches most issues.
2. Jailbreak the spare phone (Steps 1–4).
3. Disable pinning (5a) and re-run `camera-lab mitm` to read the rest of the API.
4. Read the app's files (5b) and pull the app (5c) for anything hardcoded.
5. Write up findings: who it talks to, what's unencrypted, weak API calls,
   secrets in files or logs.
