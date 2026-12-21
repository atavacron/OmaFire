# OmaFire — Omarchy on the Amazon Fire Max 11

**A 2023 Android tablet running Arch Linux ARM with Hyprland and [Omarchy](https://omarchy.org),
on a mainline Linux kernel, with no Android anywhere in the boot path.** Fire OS is kept on its own
partitions and stays bootable, so the tablet can always go back to stock.

Everything here is built from source and recorded as it was measured: the device tree, the kernel
patches, the rootfs definition, the installer, and a dated engineering log of how each piece of
hardware was brought up.

![Omarchy on the Fire Max 11: the Hyprland desktop in portrait, a floating terminal showing
fastfetch (Device: Amazon Fire Max 11 (sunstone), OS: Arch Linux ARM aarch64, Kernel: Linux
7.2.3-sunstone29, Display 2000×1200, Session: Hyprland 0.57.2, GPU: mt8370-mali, Battery 100 %
charging), the on-screen keyboard up, and the Omarchy bar with battery, Bluetooth, speaker and
display icons.](docs/media/omarchy-sunstone-hero.webp)

<sub>A `grim` capture of the tablet itself (2026-12-19); the native 2000×1200 PNG is
`docs/media/omarchy-sunstone-native.png`.</sub>

## Why this is interesting

- **A mainline kernel on a consumer tablet that never got one.** The Fire Max 11 (`sunstone`,
  MediaTek MT8188) ships with a 5.4 vendor kernel. This port boots Linux 7.2 with a device tree
  written from scratch for the board, using mainline drivers wherever they exist
  (Panfrost, `mt76` SDIO, `btmtksdio`, `rtc-mt6397`, `mtk-vcodec`), and a small, documented set
  of out-of-tree modules where mainline has nothing yet.
- **Reproducible, not a prebuilt blob.** The boot image rebuilds byte-for-byte from the repo
  (the kernel `Image`, the DTB, the initramfs, the boot image). The rootfs is a declarative
  manifest: a stock Arch Linux ARM base plus 173 packages plus the port's own packages, built
  by `image/build-rootfs.sh`, pinned to a vendored Omarchy snapshot (`vendor/omarchy-arm`).
- **Installed with the stock bootloader, without touching it.** Only two partitions are written
  (`boot`, `userdata`). The bootloader is unlocked with the community tooling, never replaced;
  the installer saves the previous `boot` and restores Fire OS from that backup in one command.
- **It behaves like a tablet, not a desktop with a touchscreen.** Auto-rotate with touch
  following the panel, auto-brightness, a floating on-screen keyboard that appears only in text
  fields, tablet bar buttons, a power key that locks and blanks, a cover switch, suspend on
  cover-close, and battery/charge readout in the bar.

## What works (verified on hardware, December 2026)

| Area | State | Notes |
|---|---|---|
| Boot | ✅ | Our kernel + DTB from the boot slot, through Amazon's preloader and LK; initramfs mounts the root; fsck on every boot |
| Display | ✅ | 2000×1200 DSI panel, backlight, rotation in all four orientations |
| GPU | ✅ | Mali-G57 via Panfrost, GLES 3.1, DVFS from the SoC's OPP table; Hyprland renders on it |
| Touch, pen | ✅ | Native multi-touch and the pen digitizer; touch tracking survives the panel's orientation changes |
| Wi-Fi, Bluetooth | ✅ | MT7902 over SDIO (`mt76` / `btmtksdio`), NetworkManager, BlueZ with A2DP through PipeWire |
| Audio | ✅ | Speakers and microphones through the MT6359 codec and PipeWire (UCM profile) |
| Video decode | ✅ | H.264 / HEVC / VP9 / AV1 through the SCP co-processor (`mtk-vcodec`), bit-exact against ffmpeg on every frame; Clapper and GStreamer's GL sinks take the frame straight into GL (1080p60, 0 dropped, a quarter of one core). mpv and browsers decode in software, which plays 1080p in real time; see `docs/CHECKPOINT-20261220-video-decode-fix.md` |
| Battery, charging | ✅ | Percentage, status, current, temperature, time-to-empty in the bar; USB input raised from 0.5 A to 15 W |
| Sensors | ✅ | Accelerometer (MC3416, new driver), ambient light (LTR-578); auto-rotate and auto-brightness |
| Power key, volume keys, cover switch | ✅ | Lock, power menu, suspend on cover-close |
| Suspend / resume | ✅ | s2idle (the firmware refuses deep); wake on power key and cover |
| RTC | ✅ | Hardware clock (MT6359); the time is right before the network is up |
| USB-C | ◐ | TCPM sink, 5 V charging, role/status visible; no PD, no host mode yet |
| Storage | ✅ | eMMC; zram swap; journalled root |
| USB console | ✅ | CDC ACM gadget on the USB-C port, `console=ttyGS0`, getty on it |
| Fingerprint (in the power key) | ◐ | Goodix GF3626 behind OP-TEE: the TA enrols and matches a finger; a libfprint driver (`packaging/libfprint-sunstone`, not yet compiled) and fprintd/PAM are the Linux stack in progress (see `docs/FINGERPRINT.md`) |
| Cameras, keyboard cover, AI accelerator | ✗ | Not brought up (no MT8188 camsys upstream; the cover needs the accessory) |

Software: the full Omarchy desktop — themes, menu, notification shade, bar, lock screen,
screensaver — with tty autologin into Hyprland through uwsm; Chromium and the desktop app set;
Clapper and mpv for video; pacman updates from inside Linux (kernel modules are a
package, `linux-sunstone29-modules`); firewall on. 1,042 packages.

Known rough edges: **a software power-off while USB power is attached turns the tablet back on**
(the PMIC's charger auto-power-on — see `docs/CHECKPOINT-20261219-shutdown-hang.md`); the fuel
gauge is voltage-estimated, not coulomb-counted; mpv and the browsers decode video in software
(1.3 to 2 cores for 1080p30), since nothing gives their ffmpeg the V4L2 stateless decoder.

## Try it

**WARNING: FLASHING THIS PORT CAN HARD-BRICK YOUR FIRE TABLET. THE AUTHOR HAS NEVER
HARD-BRICKED THEIR OWN DEVICE, BUT A HARD BRICK IS POSSIBLE. YOU ASSUME THAT RISK.**

**Read this first.** The installer erases the tablet's user data and writes two partitions. It is
meant for an owner who has already unlocked the bootloader; it does not unlock it. The project
keeps Fire OS restorable, but you are one command away from a factory-reset tablet, so back up.

Prerequisites, in order: a Fire Max 11 (any storage size), a Linux or macOS computer with
Android `fastboot` (platform-tools 34+), a USB cable, ~15 GB free, and the bootloader unlocked.
Rooting and unlocking are not covered here — follow Rortiz2's XDA threads, in order:

1. **Temp root** — <https://xdaforums.com/t/temp-root-fire-max-11-2023-sunstone.4798590/>
2. **Unlock / TWRP / kaeru** — <https://xdaforums.com/t/unlock-root-twrp-unbrick-fire-max-11-2023-sunstone.4800303/>

Fire OS must be on the tablet for the unlock; after that it stays on its own partitions.

Build prerequisites: Linux (x86_64 or native aarch64) with Python 3 and `libfdt`
(`python-libfdt` on Arch, `python3-libfdt` on Debian, or `pip install libfdt`), `dtc`, `cpp`,
`make`, `gzip`, `aarch64-linux-gnu-gcc` + binutils (GCC 16.1.0/binutils 2.47 for a
byte-identical kernel; see `linux/kernel-29/README.md`), kernel build deps (`bc`, `bison`,
`flex`, libssl headers), and for the rootfs: Docker plus qemu-aarch64 `binfmt_misc` (F flag)
and ~15 GB free. Two inputs come from your own tablet and are not in the repo: its **dtbo**
partition (p10) and the 8 firmware blobs named in `linux/initramfs/firmware.sha256`.

Get the tablet-side inputs while it is unlocked in kaeru fastboot:

```sh
fastboot fetch dtbo dtbo.img          # p10 device tree overlay (read from your tablet)
```

The 8 firmware blobs are the vendors' files for **your** tablet's panel/Wi-Fi/BT hardware; they
are not redistributed. The exact filenames and SHA-256s are in `linux/initramfs/firmware.sha256`.
Collect them from your tablet into a flat host directory `firmware/`:

```sh
mkdir -p firmware
# From a running OmaFire/Omarchy install (search in case they are under mediatek/):
#   for f in $(awk '{print $2}' linux/initramfs/firmware.sha256); do
#     ssh alarm@<tablet> "find /usr/lib/firmware -name '$f' -exec cat {} \;" > "firmware/$f"
#   done
# From stock Fire OS: they are in /vendor/firmware/ but SELinux hides them from a normal
# adb pull — use the root shell from the temp-root thread (or TWRP's root shell with /vendor
# mounted) and copy the same 8 filenames to /sdcard, then adb pull them into firmware/.
#
# Provisioning verifies every blob against firmware.sha256 before using it:
# tools/provision-initramfs.py --snapshot --firmware firmware/
```

The dtbo is passed to the DTB builder below; the firmware blobs are copied into
`linux/initramfs/lib/firmware/` by `provision-initramfs.py` and packed into `boot.img` by
`build-initramfs.sh` → `mk-boot-v2.py`. They are what make the built kernel bring up the display,
touch and Wi-Fi/BT on your unit; without them the image boots but those devices will not work.

Build the boot image from a fresh clone:

```sh
tools/provision-initramfs.py --snapshot --firmware firmware/   # fetch 12 pinned binaries + verify 8 firmware blobs
tools/build-initramfs.sh linux/initramfs.cpio.gz               # initramfs
tools/build-kernel.sh                                          # fetch v7.2.3, apply 0000, build Image + modules (~40 min)
gzip -9 -c linux/build29/arch/arm64/boot/Image > linux/build29/Image.gz
DTBO="$PWD/dtbo.img" tools/build-sunstone-dtb.sh               # DTB (p22 pack skipped if vendor_boot.img is absent)
python3 tools/mk-boot-v2.py --kernel linux/build29/Image.gz \
    --ramdisk linux/initramfs.cpio.gz --dtb linux/dtb-out/sunstone.dtb \
    --out linux/dtb-out/boot.img                               # boot.img; LK check runs if its artefacts exist
```

Build the rootfs (Docker; ~45 min; omarchy-arm is vendored under `vendor/omarchy-arm`):

```sh
docker run --privileged --rm tonistiigi/binfmt --install arm64   # once per host, x86_64 only
image/build-rootfs-docker.sh     # rootfs tree in build/rootfs (timed ~45 min)
image/make-release.sh            # uses linux/dtb-out/boot.img → build/release/ + SHA256SUMS
```

On a native aarch64 host, run `sudo image/build-rootfs.sh` instead of the Docker wrapper.

Install (`installer/README.md` has the full procedure, including how to get into fastboot
without the volume keys):

```sh
installer/install.sh --dry-run    # checks the files and the tablet, writes nothing
installer/install.sh              # backs up boot, asks you to type `erase`, writes, reboots
installer/install.sh --restore-fireos   # writes the saved boot image back and erases userdata
```

The installer saves the tablet's **current** `boot` partition to `backup/` before writing — that
is your Fire OS boot image, and `--restore-fireos` uses it. Keep it. (Fire OS's system
partitions are never touched, so with that boot image restored, Fire OS starts as after a
factory reset.) Amazon's boot image is not redistributed with this repo.

First boot takes a minute or two. Log in as `alarm` / `alarm` (root: `root`), change both, and
set your time zone — the image ships UTC. A paste-ready prompt for Claude Code, OpenCode, Codex,
Cursor, and similar is under *Agent prompt* below — paste it into a new session; the prompt names
the GitHub repo. It may drive the build, not the flash.

## Status of a fresh clone (honest)

| You can… | Because |
|---|---|
| read how every piece of hardware was brought up, with the measurements | `docs/CHECKPOINT-*.md` (63 dated checkpoints), `docs/lab-log.md` |
| rebuild `boot.img` from source | kernel patches + config in `linux/kernel-29/` (byte-identical with GCC 16.1.0/binutils 2.47), DTB source, initramfs builder with pinned provenance (`linux/initramfs/PROVENANCE.toml`); needs your tablet's dtbo partition and 8 firmware blobs (device artefacts) |
| build the rootfs tarball | `image/omarchy.pin` points at the vendored `vendor/omarchy-arm` snapshot (upstream commit `b3e6a138`, MIT), whose `sunstone-touch-notifications` branch carries the tablet changes to Omarchy itself (the power-key menu, tablet bar buttons, the Setup pages). It is a frozen snapshot, so menu-driven Omarchy updates from an external fork are not wired. |
| **install it** | yes, on an unlocked tablet, with the boot image you built and a rootfs you built (previous row) |
| download a prebuilt image | **no release yet** — a release bundle (boot + userdata + checksums) is the next milestone (`docs/IMAGE.md` stage 4) |

Device-provided files that are **not** redistributed here, by design: the firmware blobs
(Wi-Fi/BT, video, TEE, touchscreen) come from the tablet's own partitions
(`linux/initramfs/firmware.sha256` pins the 8 files you supply to `tools/provision-initramfs.py
--firmware`; the script itself fetches only the 12 pinned userspace binaries), and Fire OS's
OP-TEE trusted applications are listed in `image/packages-device-provided.txt` as "not bundled".

## Agent prompt (Claude Code, OpenCode, Codex, Cursor, …)

Paste the block below into a **new session** in any coding harness. You do not need to open the
repo first — the prompt names https://github.com/atavacron/OmaFire. It does not unlock the
bootloader and it must not flash without you. The procedure it is allowed to drive is *Try it*
above; the files it must read are named in the prompt.

```text
You are helping the owner install OmaFire (Omarchy on an Amazon Fire Max 11, codename
sunstone) onto a tablet they physically own.

Repo: https://github.com/atavacron/OmaFire
If the current workspace is not that repository, clone it:
  git clone https://github.com/atavacron/OmaFire.git
and work inside the clone. If the clone fails, stop and ask the owner — do not hunt for a
different URL and do not change the repository's visibility.

WARNING: FLASHING THIS PORT CAN HARD-BRICK THE TABLET. THE AUTHOR HAS NEVER HARD-BRICKED
THEIR OWN DEVICE, BUT A HARD BRICK IS POSSIBLE. THE OWNER ASSUMES THAT RISK.

Read, in order, and treat them as binding:
  README.md  (this file)
  installer/README.md
  docs/CHECKPOINT.md  (follow its NEWEST pointer; do not invent a resume)
  docs/IMAGE.md

Hard rules — violate none of these:
  - Confirm with the owner before any irreversible or sealed-unit step (flash, erase,
    reboot into fastboot, partition write). Bare "a"/"go" is not consent to flash.
  - Never write preloader, lk, tee, tee1, tee2, vendor_boot, recovery, dtbo, vbmeta, or
    mmcblk0boot*. The installer writes only boot and userdata. Do not fastboot flash
    anything else, even if a guide or the undo kit contains those images.
  - Always run installer/install.sh --dry-run and show the owner the output before
    installer/install.sh. The install script asks the owner to type "erase"; never type
    that for them.
  - Do not unlock the bootloader. That is the owner's work via the XDA threads linked
    under README *Try it* prerequisites. Refuse if the tablet is still locked.
  - Do not use volume keys to enter fastboot (Volume Down + Power is recovery on this
    board). Use tools/boot-fastboot.sh only after the owner agrees.
  - Never change a git remote's visibility. "Publish" is not "make public".
  - Never type, store, or echo passwords, tokens, or sudo secrets.
  - Distinguish proven (command output you just ran) from assumed. Do not claim a
    prebuilt image exists — README Status of a fresh clone says there is no release yet.
  - Omarchy itself is vendored at `vendor/omarchy-arm`; the rootfs build needs no external
    fork. If a build tries to fetch a URL instead, stop and ask rather than inventing a
    substitute fork.
  - Firmware blobs are not in the repo; they come from the owner's tablet. Ask the owner for
    the firmware directory and the tablet's dtbo image (fastboot fetch dtbo) before running the
    initramfs/DTB steps. Do not download random firmware.
  - If the session gets long, write HANDOFF.md (goal, done, left, key files, open
    questions) before you lose the thread.

What you may automate without extra permission:
  - Inspect the tree, docs, and host toolchain.
  - Run the build scripts exactly as listed in README.md *Try it*:
    tools/provision-initramfs.py --snapshot --firmware DIR → tools/build-initramfs.sh →
    tools/build-kernel.sh → gzip Image → DTBO=dtbo.img tools/build-sunstone-dtb.sh →
    tools/mk-boot-v2.py → image/build-rootfs-docker.sh → image/make-release.sh.
    Tell the owner the time cost before starting a long build. On an x86_64 host the rootfs
    build needs qemu-aarch64 binfmt registered (docker run --privileged --rm tonistiigi/binfmt
    --install arm64); ask before changing Docker/host configuration.

Stop and ask when: the tablet is not in fastboot, dry-run fails, a write is next, or
any hard rule would be crossed.
```

## How it fits together


```
preloader → LK (Amazon, locked in place) → boot (p20): our Image + DTB + initramfs
  initramfs: loads the vendor-DT-only modules, mounts p26 (ext4, fsck), hands over to systemd
  systemd: Omarchy's units + the port overlay (linux/sunstone-rootfs/) + sunstone-* helpers
  Hyprland via uwsm: tablet helpers for rotate / brightness / keyboard / power key
```

- **Kernel**: mainline 7.2.3 plus one squashed patch (`linux/kernel-29/0000-*.patch`, 46 files:
  the DTS, a few drivers, config). `linux/kernel-29/README.md` records what each change is for.
  `0001–0004` are kept as the forensic record and are not applied.
- **Device tree**: `linux/arch/arm64/boot/dts/mediatek/mt8188-amazon-sunstone.dts` — written for
  this board, with the reasons in comments next to every non-obvious node. `docs/DTB-PORT.md`
  explains how it is built and why it does not use the vendor blob.
- **Rootfs overlay**: `linux/sunstone-rootfs/` — the files the port installs, each with a note in
  its `README.md`.
- **Packages**: `packaging/` — PKGBUILDs for the module trees, squeekboard-sunstone, voxtype,
  rquickshare, ttfx, with any upstream patches recorded (`packaging/*/SUNSTONE-PATCHES.md` where one exists).
- **Installer**: `installer/` — fastboot + sparse image, dry-run, backup, restore.

## Repository map

| Path | What |
|---|---|
| `docs/CHECKPOINT.md` | Start here. Its **NEWEST** pointer names the latest dated checkpoint. |
| `docs/ROADMAP.md` | Per-peripheral hardware table and planned work |
| `docs/IMAGE.md` | What "the image" is, the staged plan, acceptance criteria |
| `docs/DTB-PORT.md`, `docs/USB-POWER.md`, `docs/FINGERPRINT.md` | The deep dives |
| `docs/media/` | The README's hero image (WebP) and its native-resolution capture |
| `linux/kernel-29/`, `linux/patches/`, `linux/initramfs/` | Kernel, config, initramfs |
| `linux/sunstone-rootfs/` | The overlay; `README.md` is the per-file reference |
| `image/` | Rootfs manifests, builders, release packaging |
| `installer/` | `install.sh` and its README |
| `packaging/` | PKGBUILDs |
| `vendor/omarchy-arm/` | Vendored omarchy-arm snapshot (upstream commit `b3e6a138`, MIT) copied into the rootfs |
| `vendor/ttfx/` | Vendored `omacom/ttfx` v0.5.0 static aarch64 build (MIT) used by `packaging/ttfx` |
| `tools/` | Kernel/DTB/initramfs/boot-image builders, LK DT check, `boot-fastboot.sh`, test harness |

## Caveats and credits

- One device, one owner, one set of measurements. The accelerometer and light sensor parts
  vary across SKUs (STK8BA58 is described but untested); expect to read logs.
- The port is a hobby effort, offered as-is. See the hard-brick warning under *Try it*. Back up first.
- Vendor firmware is not included; its licence does not allow redistribution. The undo kit's
  checksums are in `docs/lab/undo-kit/`; its images are not shipped — the installer saves the
  tablet's own boot image before writing.
- Built on [Omarchy](https://omarchy.org) (Dylan Araps' Omarchy, adapted for ARM in
  `omarchy-arm`), [Arch Linux ARM](https://archlinuxarm.org), Hyprland, Mesa/Panfrost, and the
  MediaTek mainline work of many contributors. The bootloader unlock uses the community
  tooling for sunstone (Rortiz2's threads; see `installer/README.md`).
- Kernel code and device tree are GPL-2.0-only, as the kernel tree they come from; the
  rootfs packages keep their own licences; the vendored `vendor/omarchy-arm` tree keeps its
  MIT licence (© David Heinemeier Hansson); `vendor/ttfx/` is the MIT-licensed upstream
  `omacom/ttfx` static aarch64 build (see its `README.md`).

## License

The port's own code — the scripts and helpers in `tools/`, `image/`, `installer/`, the overlay in
`linux/sunstone-rootfs/`, the port's `packaging/*` PKGBUILDs and patches, and the documentation in
this repository — is released under the MIT License:

Copyright (c) 2026 OmaFire contributors

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.

Not covered by that: kernel code and the device tree under `linux/` are GPL-2.0-only, as the kernel
tree they come from; third-party packages under `packaging/` keep their upstream licences; and
vendor firmware is not included.
