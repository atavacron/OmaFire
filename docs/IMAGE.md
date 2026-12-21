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
   Fire OS stays restorable from the boot backup the installer saves. The image never writes them.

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
  works fully without them; only the fingerprint reader (in progress, roadmap row 12) needs the TAs,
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
| Repo package manifest | **done (this change)** | `image/packages.txt` (173 pkgs) |
| Custom packages | built, PKGBUILDs in repo | `packaging/*`, listed in `image/packages-custom.txt` |
| Omarchy pin | **done (this change)** | `image/omarchy.pin` (vendored `vendor/omarchy-arm`, upstream commit `b3e6a138`) |
| Port overlay (units/scripts/configs) | done | `linux/sunstone-rootfs/` |
| Console rootfs builder (host, Docker) | done but console-only | `linux/mkrootfs.sh` |
| Full GUI rootfs builder | **done (Stage 1): builds + boot-tested** | `image/build-rootfs.sh` + `build-rootfs-docker.sh` + `build-one-pkg.sh`; 3.5 GB zstd tarball; `image/qemu-boot-test.sh` boots it to login in QEMU |
| **On-device installer** | **MISSING** | — lays rootfs on p26 from recovery/initramfs |
| First-boot setup (device-provided pkgs, wifi, user) | **MISSING** | — |

## Staged plan

**Stage 0 — reproducible definition (this change).** `image/` manifests + this doc. The rootfs is
now *described*; nothing is built yet.

**Stage 1 — rootfs build script.** `image/build-rootfs.sh` (done, declarative): from a stock
ALARM aarch64 base it sets the mirror and keyring, `pacman -Syu`, installs the `image/packages.txt`
manifest, builds+installs the `packaging/` packages, copies the vendored `vendor/omarchy-arm`
snapshot (at the pinned upstream commit) into `/usr/share/omarchy`, lays down `linux/sunstone-rootfs/` with the documented `install`/`cp -P`
rules, and emits a `zstd` tarball + sha256. It runs under an aarch64 chroot (x86_64 host via the
qemu-aarch64 binfmt F-flag, or native aarch64) and needs root; it never touches the tablet or a
block device. `image/check-manifest.sh` validates the manifest against live mirrors first —
**verified 2026-10-14: all 171 packages resolve** against core/extra/alarm/aur.
Ran end-to-end 2026-10-15: from the ALARM base through `-Syu`, the 171-package manifest (1026
packages installed, 12 GB), the four custom packages (squeekboard-sunstone replacing stock
squeekboard via conflict removal), the Omarchy tree (copied from the vendored `vendor/omarchy-arm`
snapshot), the `linux/sunstone-rootfs/` overlay, and a `zstd -19` tarball
(`build/sunstone-rootfs.tar.zst`, 3.5 GB, sha256 `753f6fe3…`). Environment fixes the run needed,
now in the script: dangling `/etc/resolv.conf`, pacman `DisableSandbox` + `CheckSpace` off
(Landlock/statvfs unavailable under the emulated chroot), inline package list (tmpfs shadows
/tmp), deps installed as root before `makepkg` (chroot is nosuid), and conflict removal before
`pacman -U`. `linux-sunstone29-modules` can't build in the chroot from packaging/ alone (it needs the kernel build tree + `_build=29`); `tools/build-kernel.sh` produces its modules tar, which the `custom` phase now packages and installs in the aarch64 chroot automatically (or you can drop a prebuilt package into `build/prebuilt-pkgs/`, which takes precedence). The per-package helper skips any
already-installed package, so re-running is cheap). Rootfs now carries
`/usr/lib/modules/7.2.3-sunstone29-dirty`; final tarball sha256 `eea99455…`.
**Boot-tested 2026-10-15 (`image/qemu-boot-test.sh`):** the rootfs boots to a login prompt
under QEMU `virt` (aarch64, TCG) — stock ALARM `linux-aarch64` kernel + a regenerated
virtio-capable initramfs + the rootfs as an ext4 image (`mkfs.ext4 -d`, no mount needed), reaching
System Initialization → Basic System → Local File Systems → Network → SSH Access → `alarm login:`.
This exercises the userland/systemd, not the tablet kernel (QEMU virt does not model the device).
**Stage 1 is complete.**

**Stage 1 addendum (2026-10-22, updated 2026-12-21).** The `omarchy` phase runs Omarchy's own
install steps for `alarm` (`image/omarchy-install.sh`: settings.sh, seed-home, apply-system,
provision-user). The Omarchy tree is the vendored `vendor/omarchy-arm` snapshot (upstream commit
`b3e6a138`), installed as a git checkout on the `sunstone-touch-notifications` branch; it is
frozen, so it has no upstream remote to pull updates from. Before the overlay and Omarchy phases
were added, the image booted to a login rather than the desktop.

**Stage 2 — fastboot installer (built 2026-10-23, not yet run on a tablet).** Replaces the
on-device (TWRP/initramfs) design: the owner's tablet is already unlocked into kaeru fastboot,
which has `flash`, `erase`, `fetch` and `getvar` (lab-log section 14; no `boot`), so the PC does
everything with Google's `fastboot` alone.
- `image/make-release.sh` → `build/release/`: `boot.img` (current p20 image, checked to be a boot
  image ≤ 32 MiB whose kernel has its modules in the rootfs), `userdata.img` (the rootfs as ext4
  by `mkfs.ext4 -d`, sized to its contents + headroom, `img2simg` sparse; fastboot splits it to
  kaeru's 128 MiB download size), `install.sh`, `README.md`, `BUILD-INFO`, `SHA256SUMS`.
- The ext4 is grown to the partition on first boot by `sunstone-grow-root.service` (64 GB and
  128 GB models differ). The rootfs now carries the initramfs marker `etc/sunstone-rootfs`
  itself (the tablet's was placed by hand; without it the initramfs drops to the rescue shell).
  The ext4 has extents; the initramfs still mounts `nodelalloc` (harmless).
- `installer/install.sh`: one device in fastboot, `product` = `sunstone`, `unlocked` = `yes`,
  checksums, both images fit (`partition-size:`), saves the tablet's own boot partition with
  `fastboot fetch` to `backup/` (stops if it cannot), asks for `erase`, flashes `userdata` then
  `boot`, reads boot back, reboots. `--dry-run`, `--yes`, `--restore-fireos [FILE]` (stock boot
  back, `erase userdata`). Writes only `boot` and `userdata`. Tests: `installer/tests/run.sh`
  (fake fastboot, 12 cases). `image/qemu-boot-test.sh release` boots the release's own ext4 on a
  larger disk and checks it grew.
- Unknowns until the first real run: kaeru's handling of a multi-chunk sparse `flash userdata`
  and of `fetch boot`, `erase userdata` timing, and whether Fire OS formats an erased userdata by
  itself (metadata encryption) or asks for a factory reset. Windows (`install.bat`, driver) later.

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
