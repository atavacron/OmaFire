# Checkpoint — 2026-10-15 (shareable image: Stage 1 done)

Fire Max 11 "sunstone" → Linux/Omarchy port. Resume entry point. This session was **host-side
only** — building the reproducible shareable-image rootfs pipeline. **Nothing was flashed; the
tablet is untouched** and still on v2-AQ. Sensors and fingerprint remain tabled (roadmap rows).

## One-line state

**Shareable-image Stage 1 complete:** the p26 rootfs now builds declaratively from a stock Arch
Linux ARM base (not snapshotted from the hand-grown p26) and boots to a login prompt under QEMU.
Tablet p20 = **v2-AQ** (`1914797476daa267`, kernel #29); boots to Omarchy (~20-40 s). Fingerprint
plumbing done but paused; sensor complement complete (accel + ALS only — no gyro/compass/GPS/baro).

## What this session produced (all committed + pushed to Gitea origin/main)

The shareable image = **p20 boot image (ours, small) + a rebuilt p26 rootfs + Fire OS left
restorable**. Design/plan: `docs/IMAGE.md`. Reproducible definition: `image/`.

- **Stage 0 (reproducible definition):** `image/packages.txt` (171 repo packages, from
  `pacman -Qqe` minus custom), `packages-custom.txt` (built from `packaging/`),
  `packages-device-provided.txt` (NOT bundled for licensing: `fireos-optee-tas` = Amazon
  proprietary; lessac Piper voice = non-commercial), `omarchy.pin` (omarchy-arm @ `202389d4`;
  Omarchy is cloned into `/usr/share/omarchy`, not a package).
- **Stage 1 (builds + boots):**
  - `image/build-rootfs.sh` — declarative builder (phases base/prep/sync/pkgs/custom/omarchy/
    overlay/finish; idempotent, resumable).
  - `image/build-rootfs-docker.sh` — runs it in a privileged `debian:trixie` container, so no host
    sudo; the host's `qemu-aarch64` binfmt **F-flag** runs aarch64 transparently in the chroot.
  - `image/build-one-pkg.sh` — builds each custom package (deps installed as root since the chroot
    is nosuid; removes conflicts like stock squeekboard; skips already-installed = cheap resume).
  - `image/check-manifest.sh` — verifies the manifest resolves on live mirrors (all 171 pass).
  - `image/qemu-boot-test.sh` — ext4 image via `mkfs.ext4 -d` (no mount) + a regenerated
    virtio-capable initramfs, boots headless under QEMU `virt`.
  - Output: **`build/sunstone-rootfs.tar.zst` ≈ 3.5 GB** (1026 packages, 12 GB tree, sha256
    `eea99455…` as built on 2026-10-15; **the tarball was rebuilt on 2026-10-19 and again on
    2026-10-21 — current sha256 `d68a486d…`**, see `docs/CHECKPOINT-20261021-suspend-groundwork.md`).
    `build/` is gitignored.
  - **Boot-tested:** reaches System Init → Basic System → Local File Systems → Network →
    SSH Access → `alarm login:`. Validates userland/systemd, not the tablet kernel (QEMU virt
    does not model the hardware).

Commits this session (origin/main): `6682213` (Stage 0 + IMAGE.md), `ed90685` (Stage 1 scripts +
manifest check), `eb70946` (Docker wrapper + /build gitignore), `145e04c` (builds end-to-end),
`44e4d64` (kernel modules folded in), `cd4654a` (boot-tested, Stage 1 complete). Plus roadmap:
`e4af958` (fingerprint tabled), `e566962` (sensor complement complete), `5807988` (2026-10-14
pause checkpoint).

## How to rebuild the rootfs (host, x86_64 Omarchy, Docker + qemu-aarch64 binfmt)

1. Kernel modules (once per kernel): on the host,
   `cd build/mkpkg-linux29 && _build=29 CARCH=aarch64 PKGDEST=../prebuilt-pkgs makepkg --nodeps -f`
   from `packaging/linux-sunstone-modules/PKGBUILD` + the module tar **next to it**,
   `modules-7.2.3-sunstone29-dirty.tar` (**pkgrel 2, sha `f9f6e1f5…`** — the 2026-10-15 pkgrel 1
   tar `f9f2bd00…` is kept as `modules-7.2.3-sunstone29-dirty.tar.pkgrel1`; `linux/_k20/` no
   longer exists).
2. `bash image/build-rootfs-docker.sh`  → `build/sunstone-rootfs.tar.zst`.
3. `TMPDIR=$PWD/build bash image/qemu-boot-test.sh all`  → boots to `alarm login:` (PASS).

## Env gotchas (baked into the scripts — do not re-discover)

ALARM's dangling `/etc/resolv.conf` (cp --remove-destination); pacman `DisableSandbox` +
`CheckSpace` off (Landlock/statvfs unavailable in the bind-mounted chroot); pass the package list
inline (in_chroot mounts tmpfs over /tmp); install custom-package deps as root (chroot is nosuid so
makepkg's sudo can't escalate); remove conflicts before `pacman -U`; Omarchy copied from the local
`tools/omarchy-arm` pin (no Gitea credentials); the rootfs's own mkinitcpio initramfs is
autodetect-built and lacks virtio-blk, so the QEMU test regenerates one.

## Next steps

- **Stage 2 — on-device installer:** lay the rootfs on p26 from a recovery/initramfs environment,
  flash the p20 boot image, refuse to touch p25/vendor_boot/lk/tee; reuse the proven flash recipe
  (hash-check, `conv=fsync`, drop_caches, sha256 readback).
- **Stage 3 — first-boot setup:** install the device-provided packages (extract `fireos-optee-tas`
  from the owner's Fire OS; download the Piper voice), join WiFi, set the `alarm` user.
- **Stage 4 — release bundle + owner INSTALL doc** (with Fire OS backup/restore up front).
- Parked (unchanged): fingerprint (row 12), USB-C host mode (row 5), suspend/resume (row 7),
  p26 extent conversion, battery stages 3-4, mics/AFE (row 2).

## Guardrails (carried forward)

SSH `sunstone` / `sunstone-root`. Pushes → local Gitea (token in remote URLs — don't print it;
keep push commands plain). Boot (p20)/recovery writes need operator approval each time. Never
`pkill -f` a pattern matching the SSH command line; never `pacman -Sdd`; never read
`/sys/kernel/debug/regmap/10024000.pwrap/registers`; never static-DT the ATF/OP-TEE/SSPM regions.
Fire OS TAs are proprietary (not in git). Build packages in tmpfs; kernel-module packages
`_build=N makepkg`. Fire OS lives on p25 (restorable via `docs/lab/undo-kit/`).
