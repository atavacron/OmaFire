# Shareable image — design and build

Goal (roadmap headline): a flashable artifact another Fire Max 11 ("sunstone") owner can apply to
turn a stock device into Omarchy, booting unattended from power-off. This document is the design
and the staged plan. The reproducible rootfs definition lives in `image/`.

## What "the image" actually is

A sunstone install is three independent pieces, and the shareable image is their sum:

1. **Boot slot (p20)** — our boot-header-v2 image: mainline kernel 7.2.3 + our device tree +
   `initramfs-25` (mounts p26 `nodelalloc`). Currently **v2-AQ** (`1914797476daa267`, kernel #29).
   Small (~32 MB), fully ours, trivially redistributable. Built by `tools/mk-boot-v2.py` from the
   kernel Image, `tools/build-sunstone-dtb.sh` output, and the initramfs.
2. **Root filesystem (p26)** — ~18 GB used of a 53.6 GB ext4 partition. This is the hard part:
   too large to ship as a raw `dd` image, and historically hand-grown. The `image/` manifests
   pin it so it rebuilds from a stock Arch Linux ARM base plus this repo.
3. **Everything left stock** — LK/preloader/TEE/vendor_boot/recovery/super are untouched, so
   Fire OS stays restorable from `docs/lab/undo-kit/`. The image never writes them.

Delivery is therefore **not** a monolithic disk image. It is: a p20 boot image (ship as-is) + a
rootfs the installer *builds on the device* from the manifests (or lays down as a compressed
tarball), run once from a recovery/initramfs environment.

## Constraints that shape the design

- **p26 is also the only large partition**, and installing overwrites Fire OS user data. The
  installer must make that explicit and irreversible-with-warning, exactly as this port did.
- **No raw 53 GB image.** Ship a compressed rootfs tarball (~5-7 GB zstd of the 18 GB tree) or,
  better, a declarative build that pacstraps the manifest on-device. Tarball is faster for the
  owner; declarative is smaller to host and stays current with the mirror. Plan below does the
  tarball first (reproducible from a reference device) and the declarative build second.
- **Licensing.** `image/packages-device-provided.txt`: `fireos-optee-tas` (Amazon proprietary TAs)
  and the lessac Piper voice (non-commercial research) are **never bundled**. The device boots and
  works fully without them; only the fingerprint reader (paused, roadmap row 12) needs the TAs,
  and the owner extracts those from their own Fire OS vendor partition.
- **Kernel/modules must match.** The p20 boot image is kernel #29; the rootfs must carry
  `linux-sunstone29-modules` built from the same tree. The manifest pins #29. `linux-aarch64`
  (stock ALARM kernel) is present only as a dependency anchor and is never booted.
- **Reproducibility over snapshotting.** The running p26 has cruft (old `-dd` dependency gaps, a
  stale sync db, packages dropped from the mirror — see `linux/sunstone-rootfs/README.md`). The
  image must be built from the clean manifest, not dd'd from this unit, or we ship the cruft.

## Components, and where each already exists

| Piece | State | Where |
|-------|-------|-------|
| p20 boot image builder | done | `tools/mk-boot-v2.py`, `tools/build-sunstone-dtb.sh`, `tools/build-initramfs.sh` |
| initramfs (nodelalloc root) | done | `initramfs-25.cpio.gz` |
| Repo package manifest | **done (this change)** | `image/packages.txt` (171 pkgs) |
| Custom packages | built, PKGBUILDs in repo | `packaging/*`, listed in `image/packages-custom.txt` |
| Omarchy pin | **done (this change)** | `image/omarchy.pin` (omarchy-arm @ 202389d4) |
| Port overlay (units/scripts/configs) | done | `linux/sunstone-rootfs/` |
| Console rootfs builder (host, Docker) | done but console-only | `linux/mkrootfs.sh` |
| **Full GUI rootfs builder** | **MISSING** | — the main gap |
| **On-device installer** | **MISSING** | — lays rootfs on p26 from recovery/initramfs |
| First-boot setup (device-provided pkgs, wifi, user) | **MISSING** | — |

## Staged plan

**Stage 0 — reproducible definition (this change).** `image/` manifests + this doc. The rootfs is
now *described*; nothing is built yet.

**Stage 1 — rootfs build script (host or on-device).** Extend the idea of `mkrootfs.sh` past the
console tree: from a stock ALARM aarch64 base, enable core/extra/alarm/aur, `pacman -S` the
manifest, clone omarchy-arm at the pinned commit into `/usr/share/omarchy`, build+install the
`packaging/` packages, lay down `linux/sunstone-rootfs/` with the documented `install`/`cp -P`
rules, and run the omarchy-arm install steps. Output: a `zstd` rootfs tarball + its sha256.
Verify by booting it in QEMU `virt` (as the roadmap test-rig stage 1 proposes) before any device.

**Stage 2 — on-device installer.** A script that runs from a recovery/initramfs environment (the
existing initramfs, or TWRP): confirm the target, format p26 ext4 (no-extent to match, or convert
to extents — see the p26 extent-conversion open item), unpack the rootfs tarball, flash the p20
boot image, and reboot. Must refuse to touch p25/vendor_boot/lk/tee. Reuse the proven flash
recipe (hash-check, `conv=fsync`, drop_caches, sha256 readback).

**Stage 3 — first-boot setup.** On first boot: offer to install the device-provided packages
(extract `fireos-optee-tas` from the owner's Fire OS, download the Piper voice), join WiFi, set
the `alarm` user/password, and expand/trim as needed. Idempotent; re-runnable from the menu.

**Stage 4 — packaging and docs for owners.** A release bundle (boot image + rootfs tarball +
installer + checksums) and an owner-facing INSTALL doc: unlock, back up Fire OS, flash, install,
first boot. Ship Fire OS restore instructions prominently.

## Acceptance

A second Fire Max 11, starting from stock Fire OS, reaches the Omarchy desktop unattended by
following the owner INSTALL doc, with Fire OS restorable throughout from the backup the doc tells
the owner to take. Everything on the rootfs traces to `image/` + `packaging/` +
`linux/sunstone-rootfs/` + the omarchy-arm pin — nothing hand-placed.

## Open questions

- p26 filesystem: keep no-extent ext4 + `nodelalloc`, or convert to extents during install and
  drop the mount flag? (See the p26 extent-conversion open item; converting at install is clean.)
- Rootfs delivery: tarball (fast for the owner, must be rebuilt per release) vs. on-device
  pacstrap (smaller to host, slower install, needs network). Stage 1 does tarball; revisit.
- The `[aur]` repo on the device includes the ALARM mirrorlist — confirm whether any manifest
  package actually comes from it, or whether it is vestigial, before relying on it in a clean build.
