# Checkpoint — 2026-10-23 (image runs Omarchy's setup; installer plan)

Fire Max 11 "sunstone" → Linux/Omarchy port. Resume entry point; follows
`docs/CHECKPOINT-20261022-battery-clock-osk.md` (battery `BAT0`, NIST clock, on-screen keyboard
everywhere, hyprgrass gestures, bar layout edit mode). **Nothing was flashed** — still p20 = v2-AQ,
kernel #29, the hand-grown p26 rootfs.

## One-line state

The shareable image now builds a complete Omarchy system (QEMU boot PASS) and no longer depends on
the `tools/omarchy-arm` checkout's branch; the recovery slot turned out to hold our rescue image,
not TWRP; the post-unlock installer is designed (fastboot, sparse image, one-command undo,
touch-only first boot, optionally a WebUSB page) and its steps 1-2 are built on the host
(`55ae41b`: sparse `userdata.img` + `install.sh`, QEMU grow test PASS), not yet run on hardware.

## Done

1. **Image runs Omarchy's install steps** (`7d03051`; full detail in the 10-22 checkpoint, item
   8). The image used to copy the Omarchy tree only: no Omarchy `/etc` drop-ins, environment.d,
   session file, user units, `/usr/bin/omarchy-*` links, `/etc/skel`, and no config in `alarm`'s
   home, so it booted to a login, not the desktop (the QEMU test only checks for a login).
   `image/omarchy-install.sh` replays the fork's `install.sh` post-package steps for `alarm`
   (settings.sh, seed-home, apply-system, LAN-only SSH rule, provision-user) in the chroot.
   Chroot fixes: legacy iptables while ufw writes rule files, ufw marked off around rule writes
   (and before apply-system, for re-runs), sddm disabled again (getty autologin, as the tablet).
   - The `omarchy` phase fetches the pinned commit at depth 1 from `tools/omarchy-arm`'s object
     store (throwaway `GIT_CONFIG_GLOBAL` for `safe.directory` + `allowAnySHA1InWant`). The
     `integrate/quattro-20261021` checkout no longer blocks image builds and is not touched.
   - `build-one-pkg.sh` resumes per version; the custom phase refreshes PKGBUILDs every run.
   - Tarball `build/sunstone-rootfs.tar.zst` sha256 **`e7ce0606ae56831034a9c67fa284f24a6e12acda67c84908a65b314da0063bb7`**
     (10.0 GiB → 2.72 GiB). Enabled units match the tablet's except the image's
     `sunstone-pacman-init` and the tablet's own lab units. **QEMU boot PASS**
     (`build/qemu-boot-test-20261022.log`).
2. Tablet: Omarchy's four `/etc/sudoers.d/omarchy-*` drop-ins restored (`visudo -c` clean).
3. `CLAUDE.md` (canary: every reply starts with "user"; handoff rule), `de98ace`. `HANDOFF.md`
   written (untracked).

4. **Installer steps 1-2 built (host only, nothing flashed)** — `docs/IMAGE.md` Stage 2.
   `image/make-release.sh` → `build/release/` (boot.img `19147974…` = v2-AQ, userdata.img sparse
   `65e84a64…`, 14 GiB ext4 from a 10.5 GiB tree, e2fsck clean), `installer/install.sh`
   (+ `README.md`, `tests/run.sh`: 12/12 against a fake fastboot). The rootfs gained the
   initramfs marker `etc/sunstone-rootfs` (it had none: a flashed image would have dropped to the
   rescue shell) and `sunstone-grow-root.service`. Tarball now `9397426…`.
   **`image/qemu-boot-test.sh release` PASS**: the release ext4 grew 14 → 20 GiB online on first
   boot, no failed units (`build/qemu-release-test-20261023.log`).
   Not yet proven on hardware: kaeru with a multi-chunk sparse `flash userdata`, `fetch boot`,
   `erase userdata`; Fire OS after an erased userdata. First real run replaces the tablet's p26
   (full userdata dump + operator go-ahead first).

## Found: recovery (p21) is not TWRP

Read-only, nothing rebooted or written. `sha256(/dev/mmcblk0p21)` = `943054ec…` — the same as the
2026-09-23 record (`CHECKPOINT-20260922-gpu-up.md`): **our rescue image** (Android boot header,
cmdline `root=/dev/block/mmcblk0p24`, busybox rescue shell over ACM), not TWRP (`bf83f32f…`,
`docs/lab/undo-kit/recovery-twrp.img`). The 10-06 checkpoint had already flagged this. **That p21
image has no copy on the host** — dump it before anything overwrites p21. Partition labels:
`boot` = p20, `recovery` = p21, `vendor_boot` = p22, `cache` = p24, `userdata` = p26.

TWRP 3.7.1 (from the saved image's ramdisk): toybox 0.8.4 `tar` (no zstd/xz; xattrs unlikely),
no `zstd`/`xz`; has `mke2fs`, `e2fsck`, `resize2fs`, `tune2fs`, **`simg2img`**, `sgdisk`,
`sha256sum`, `dd`, `unzip`, `e2fsdroid`. So unpacking our tarball in TWRP is a poor fit; writing a
prebuilt sparse ext4 image fits.

## Installer plan (Stage 2-4, post-unlock; the unlock itself is out of scope)

Operator's goal: make it easy for an owner whose tablet is already unlocked (kaeru fastboot).

1. **Sparse image as a build output**: the rootfs as ext4 (`mkfs.ext4 -d`, as the QEMU test does;
   keeps permissions and xattrs), converted to an Android sparse image, sized to the real
   `userdata` partition (check owners' GPT is the same).
2. **One-command installer** (`install` + `install.bat`; needs only Google's `fastboot`): check
   the device is in fastboot, is `sunstone` and unlocked, else stop; verify `SHA256SUMS`; back up
   the stock `boot` partition to the PC; write **only** `boot` and `userdata` (refuse anything
   else); verify; reboot. `--dry-run`. TWRP + `simg2img` only as a fallback.
3. **One-command undo** `--restore-fireos`: flash the saved stock boot, format `userdata`; Fire OS
   (its system partitions untouched, project rule) starts as after a factory reset.
4. **Touch-only first boot** (Stage 3): welcome, set the user's password (replaces the shipped
   `alarm/alarm`), WiFi, time zone, optional extras (fingerprint TAs copied from the tablet's own
   untouched Fire OS partitions; the Piper voice), then the desktop; runs once.
5. **Updates** without reflashing: pacman, Omarchy's updater (fork), later a boot-image package.
6. **Owner guide**: one page, what is erased, how to undo, the single command.
7. **Web installer (later)**: Chromium's WebUSB with `fastboot.js` (as the GrapheneOS web
   installer) runs the same steps from a page, no PC tools. Unknowns: kaeru fastboot with
   fastboot.js (getvar, max-download-size, sparse flash), Windows driver for `1949:06b0`, Linux
   udev rule, streaming a ~2.7 GB image. Build the CLI first; the page runs the same steps.

First real install test replaces the tablet's hand-grown p26: needs a full `userdata` dump and the
operator's go-ahead.

## Test state left on the tablet

- Sleep lock stopped (operator: keep off for testing); idle back on (stay-awake turned off
  2026-10-23 02:47 at the operator's request). Undo the lock: `systemctl --user start omarchy-sleep-lock`.
- Tablet at **<lan-ip>** (DHCP moved it); `~/.ssh/config` says `.102`. Use
  `ssh -o HostName=<lan-ip> -o HostKeyAlias=<lan-ip> sunstone[-root]`.

## Open

1. Installer: first real run (needs a p26 dump + go-ahead); Windows `install.bat`; Stage 3 first boot.
2. SSH config: DHCP reservation or `sunstone.local`?
3. Side bars are cramped on the 600 px screen: limit the tablet to top/bottom?
4. RTC alarm wakes ~18 s early (timed wakes only).
5. `integrate/quattro-20261021`: finish or park — operator's call, no longer blocking.
6. The 4 `/etc/*.omarchy-arm.bak` files in the image (stock files settings.sh replaced): harmless.
7. Stage 3 work in progress, untracked: `usr/local/bin/sunstone-setup`,
   `usr/local/sbin/sunstone-setup-apply`, `etc/sudoers.d/20-sunstone-setup` (rootfs overlay).
   Not wired up yet (no `omarchy.tablet-setup` plugin, no session hook).
   *2026-10-30:* the takeover risk is closed both ways: the tablet already has
   `/var/lib/sunstone/setup-done` (10-23 02:59), and `password` now also refuses unless the
   user's shadow hash still matches the shipped default `alarm` (perl `crypt`; perl ships in the
   image). Tablet copy synced (sha256 `7ab3e608…`). Note: a 10-23 test of the helper on the
   tablet set **root's password to `alarm`** (was `root`); `alarm` is unchanged.
8. ~~Dump p21~~ Done 2026-10-30: `backup/p21-rescue-20261030/p21-recovery.img` (48 MiB,
   sha256 `943054ec…`, matches the device and the 09-23 record).
9. 2026-10-30: the tablet had been suspended ~35 h (the 10-29 "no route to host"); on resume
   journald's 3 min watchdog fired and it dumped core (restarted fine). Harmless, but a
   resume-time journald watchdog abort is worth a look if it repeats.
10. `packaging/hyprgrass-sunstone` re-pinned for Hyprland 0.57.0 (pkgrel 2, hyprgrass
    `6ce5ea46`); the tablet already runs `hyprland 0.57.0-1` + `hyprgrass-sunstone 0.8.2-2`.

## Guardrails (carried forward)

As in the previous checkpoints: boot (p20) and recovery (p21) writes need operator approval each
time; never write a rootfs to p25; do not flash lk/preloader/tee/vendor_boot; never `pacman -Sdd`;
never `pkill -f` a pattern matching the SSH command line; omarchy-arm tests only with
`WAYLAND_DISPLAY`/`HYPRLAND_INSTANCE_SIGNATURE`/`XDG_RUNTIME_DIR` unset; pushes go to the local
Gitea.
