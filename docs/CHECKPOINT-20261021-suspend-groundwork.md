# Checkpoint — 2026-10-21 (suspend groundwork: the tablet slept and came back)

Fire Max 11 "sunstone" → Linux/Omarchy port. Resume entry point. Covers the work of **2026-10-19**
(tablet suspend + three fixes + roadmap re-prioritisation) and the **2026-10-21** image rebuild
that folded it into the shareable rootfs. **Nothing was flashed on 2026-10-19 or 2026-10-21** —
the tablet is still on **p20 = v2-AQ, kernel #29** with the old hand-grown p26 rootfs.

> **Previous: `docs/CHECKPOINT-20261015-shareable-image-stage1.md`** (shareable-image Stage 1
> done: the rootfs builds declaratively and boots to a login prompt under QEMU). Two of its
> numbers are stale — the rootfs sha256 and the kernel-module tar sha256 — see "Corrections to
> the previous checkpoint" below.

## One-line state

**The tablet suspended and resumed for the first time** (upower, low battery, 2026-10-19 00:02
UTC, asleep ~1 h 45 m). Three defects showed up in that suspend/resume and are now fixed in the
image overlay: the firmware refuses deep sleep (s2idle only now), mt7921s cannot resume (unloaded
and reloaded across sleep), and the battery poll fired with i2c-1 suspended (cancelled on
suspend). The shareable rootfs was rebuilt on 2026-10-21 with all of it and boot-tested under
QEMU.

## The suspend event (2026-10-19 00:02 UTC, kernel #29)

upower suspended the tablet on low battery. It slept ~1 h 45 m and came back — the first real
suspend/resume on this port, and the reason the rest of this session exists. What it exposed:

1. **The firmware refuses deep sleep.** PSCI `SYSTEM_SUSPEND` fails right after the CPUs go
   down. systemd then walks its fallback list (`mem` → `freeze` → `s2idle`), and the `mem` and
   `freeze` attempts each spent ~4 s offlining and re-onlining every CPU before the machine
   finally reached s2idle.
   *Fix:* `etc/systemd/sleep.conf.d/10-sunstone-s2idle.conf` → `MemorySleepMode=s2idle`, so
   systemd asks for s2idle directly. The comment in the file says to drop it once deep works.
2. **mt7921s cannot resume.** `driver own failed` (-5 from `pm_generic_resume`), then a mac
   reset that trips a `kthread_park` WARN. The SDIO host keeps the card powered
   (`keep-power-in-suspend`); the handshake is what fails — the same root as the runtime stall
   on the roadmap. A fresh probe after the suspend works.
   *Fix:* `usr/lib/systemd/system-sleep/sunstone-wifi` — unload `mt7921s` before sleep, load it
   after (install 0755). NetworkManager reconnects on its own. Bluetooth is a separate SDIO
   function (`btmtksdio`) and resumes fine, so it is left alone.
3. **The battery poll fired with i2c-1 suspended** ("Transfer while suspended"): the charger
   lives on i2c-1, which suspends with the system.
   *Fix:* `sunstone_battery` gets PM ops — the delayed work is cancelled on suspend and
   re-polled at once on resume (the charger state and VBAT moved while asleep).

## Also in this session

- **`sunstone-autorotate`: one follower per session, one rotation at a time.** Nothing stopped a
  second follower (a session restart, a manual launch), and the bar's toggle/unlock and "set"
  rotate from their own processes while the follower may be mid-rotation — two `bar_profile`
  runs at once, each saving and rewriting `shell.json`'s bar. The follower now holds
  `follow.lock` (not passed to `monitor-sensor`) and every rotation takes `rotate.lock`.
  Deployed and checked on the tablet: a second launch exits "already following".
- **`linux-sunstone29-modules` 7.2.3-2.** `extra/goodix_fp_tee.ko` and `extra/sunstone_battery.ko`
  rebuilt from `3fb2231`, so the fixes are owned by the package instead of being hand-copied
  modules (a reinstall of -1 would have reverted them) and reach the image through
  `build/prebuilt-pkgs`. The two fixes: the fingerprint driver survives an unbind while the
  device is open (`gf` was devm-allocated, so the HAL was reading freed memory), and the battery
  capacity reaches 0/100% (`DIV_ROUND_CLOSEST(±1, 4)` is 0, so the smoothed capacity never
  closed the last 1%). Module tar sha `f9f6e1f5888c…`; the -1 tar is kept as
  `modules-7.2.3-sunstone29-dirty.tar.pkgrel1`. Installed on the tablet (`pacman -Qkk`: 0
  altered) and in `build/prebuilt-pkgs/`.
- **ROADMAP: a new "Tablet experience" section** (8 goals, in priority order) — Omarchy is a
  keyboard-first laptop desktop; this is what would make it feel built for a tablet. #1 is
  **sleep on cover close**, which the s2idle suspend above unblocks.

## Image state (host-side, 2026-10-21)

Rebuilt from the current tree: `bash image/build-rootfs-docker.sh prep,custom,overlay,finish`.

- `linux-sunstone29-modules` upgraded **7.2.3-1 → 7.2.3-2** inside the rootfs.
- The overlay re-laid: `etc/systemd/sleep.conf.d/10-sunstone-s2idle.conf` (0644),
  `usr/lib/systemd/system-sleep/sunstone-wifi` (0755 — the overlay rule now covers
  `*/system-sleep/*`), and the locked `sunstone-autorotate`.
- New rootfs: `build/sunstone-rootfs.tar.zst`, sha256
  **`d68a486d1f8dc4e0df07e3ab1fdcc44e9cb4a448f7354102fe63da0c77e6a41e`** (11 GB tree).
- QEMU boot test (`image/qemu-boot-test.sh all`): **PASS** — boots to `alarm login:`, logs in, and
  checks the system state (`running`), the failed units (`none`) and the pacman keyring stamp
  (`yes`). Log: `build/qemu-boot-test-20261021.log`.

## Corrections to the previous checkpoint (2026-10-15)

Two numbers in `docs/CHECKPOINT-20261015-shareable-image-stage1.md` no longer hold, because the
rootfs and the module package were rebuilt on 2026-10-19:

- The rootfs sha256 is **`d68a486d…`**, not `eea99455…`.
- The kernel-module tar is **pkgrel 2**, sha **`f9f6e1f5…`**, not pkgrel 1 / `f9f2bd00…`. The
  tar lives next to the PKGBUILD in `build/mkpkg-linux29/`, not in `linux/_k20/` (that path no
  longer exists). The rebuild recipe in that file is otherwise unchanged.

## Next steps

1. **Sleep on cover close (roadmap #1, unblocked by the s2idle suspend).** The cover is already
   SW_LID (GPIO1) and the session turns the panel off on close (`sunstone-tablet.lua`), but
   logind ignores the lid (`etc/systemd/logind.conf.d/15-sunstone-lid.conf`:
   `HandleLidSwitch=ignore`) because there was no resume path. Now there is one: drop that
   ignore and make the two switch binds suspend/resume instead of just blanking the panel.
   Then power-key resume, then the "<1 s to a live panel" target, then idle suspend.
2. **Rebuild the image after every overlay change** — the tarball lags the overlay by one build,
   and a passing QEMU test only proves the tarball that was tested (see the env gotchas).
3. **Stage 2 — the on-device installer** (shareable image): lay the rootfs on p26 from a
   recovery/initramfs environment, flash the p20 boot image, refuse to touch
   p25/vendor_boot/lk/tee; reuse the proven flash recipe (hash-check, `conv=fsync`, drop_caches,
   sha256 readback).
4. **Fingerprint (roadmap #5, hardware row 12):** the driver fixes are packaged; the capture
   path is still open — AUTHENTICATE arms the sensor without a HAT (enroll needs one), and there
   is still no libfprint driver. Reference: `docs/FINGERPRINT.md`.
5. **Battery (roadmap #2):** coulomb counting (FGADC CAR) instead of the voltage estimate, the
   battery-ID cell selection, and charge policy (stage 4, needs an explicit go-ahead).
6. **Decide the priority between the two tracks** — the shareable-image stages (2–4 above) and
   the tablet-experience list in `docs/ROADMAP.md` are different work; the October 15
   checkpoint listed only the former, the October 19 roadmap only the latter.

## Env gotchas (do not re-discover)

- The image phases are resumable but **not** independent: `finish` deletes the pacman keyring,
  so a later `custom`/`sync`/`pkgs` needs `prep` first. (`image/build-rootfs-docker.sh
  prep,custom,overlay,finish` is the cheap "pick up the new overlay + module package" run;
  `base` re-extracts everything and `sync`/`pkgs` re-touch the mirrors.)
- The module package is **not** built in the chroot: it comes from `build/prebuilt-pkgs/`, and
  the tar in `build/mkpkg-linux29/` must match the sha256 in `packaging/linux-sunstone-modules/PKGBUILD`.
- The QEMU test regenerates a virtio-capable initramfs (the rootfs's own mkinitcpio image is
  autodetect-built and lacks virtio-blk) and needs `TMPDIR` on a filesystem with room for a
  15 GB image.

## Guardrails (carried forward)

Boot (p20)/recovery writes need operator approval each time. Pushes → local Gitea (token in the
remote URL — don't print it; keep push commands plain). Never `pkill -f` a pattern matching the
SSH command line; never `pacman -Sdd`; never read
`/sys/kernel/debug/regmap/10024000.pwrap/registers`; never static-DT the ATF/OP-TEE/SSPM
regions. Fire OS TAs are proprietary (not in git). Build packages in tmpfs; kernel-module
packages `_build=N makepkg`. Fire OS lives on p25 (restorable via `docs/lab/undo-kit/`).
The systemd-sleep hook ends in `exit 0`, so a failed `modprobe -r` is silent — if the mt7921s
resume bug comes back, check that the module was really unloaded (or add logging) before
re-diagnosing the driver.
