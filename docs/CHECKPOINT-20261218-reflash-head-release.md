# Checkpoint — 2026-12-18/19: first flash took the stale Nov-1 release; rootfs rebuilt at HEAD; reflashed and verified

> **Standalone note (done 2026-12-19):** the first flash took the stale **Nov-1** release
> (`72cb2d2`); the rootfs was rebuilt at HEAD and the tablet reflashed with `da3c34a`
> (`build/release`, omarchy `b3e6a138`, `home-wifi` WiFi baked in). Verified live: wifi connected
> at **<lan-ip>**, `DSI-1` transform 1 (landscape), `require("hypr.sunstone-tablet")` at
> `hyprland.lua:22`, squeekboard/autorotate/hyprgrass running, `serial-getty@ttyGS0` works.
> See §3 for the two image fixes this needed; §5 for the final state.

## 1. What the first flash did (and the mistake)

The first real flash (`build/release` as of 2026-11-01) worked mechanically:
`install.sh` exit 0 — the 82-chunk sparse `fastboot flash userdata` (~5 min at ~4 s/chunk),
boot written and read back (`boot matches`), reboot. **The installer is proven.**
What was wrong: the release had been built from commit **`72cb2d2` (Nov 1)**, 53 commits
behind; it does not contain the microphone work, omarchy pin `b3e6a138` (it had `97a2d430`),
voxtype-bin, rquickshare-sunstone, the pen udev rule, zswap tmpfiles, pipewire-alsa.
The flash **wiped p26** (the hand-grown Omarchy rootfs), so the tablet lost everything
since Nov 1.

Also discovered on the flashed system (expected, not a bug):
- **autologin** is by design — the overlay installs `getty@tty1.service.d/autologin.conf`.
- **no WiFi**: the connection profile (`/etc/NetworkManager/system-connections/…`) is
  device state that lives on p26, not in the declarative image; the image ships none.
- **no serial getty** on `ttyGS0` (tty1 only) → the USB gadget's `/dev/ttyACM0` is silent
  after boot → `tools/boot-fastboot.sh`'s rebuild step cannot reach the running system;
  the only channel is the panel.
- p26-pre-fsck.img.gz (Sep 14) and the Sep-28 rootfs tar both lack a WiFi profile.

**Rule from now on:** never flash `build/release` without `BUILD-INFO` naming today's HEAD.

## 2. The HEAD rebuild (done)

- `image/build-rootfs-docker.sh` (base→prep→sync→pkgs→custom→omarchy→overlay→finish) with
  Docker (user is in group docker; no sudo): base/prep/sync/pkgs completed (1,033 packages).
  The first wrapper died on a `/tmp` write error (`/tmp` is tmpfs 16G and a 57 GB decompress
  of the undo-kit p26 image had filled it) and the orphaned `--rm` container was lost
  during `custom` at 10:56 with its log. **Lesson:** run the container named, without
  `--rm`, and log to disk (`build/rootfs-head*.log`).
- Resumed with `custom,omarchy,overlay,finish`. Two squeekboard failures fixed in
  `packaging/squeekboard-sunstone/PKGBUILD` (`dccbb7b`, `f55b597`):
  1. `gitlab.gnome.org` answers **406** to git/curl (all URLs) → source now the Debian orig
     tarball `https://deb.debian.org/debian/pool/main/s/squeekboard/squeekboard_1.43.1.orig.tar.bz2`
     (b2sum `4ed770e3…`); it extracts to `squeekboard-v1.43.1`; `prepare()` `git init/add/commit`s
     it so the six existing patches still apply with `git apply -3` (all six verified).
  2. cargo offline failed: `pin-project-lite ^0.2` → **0.2.15 is yanked**; meson writes a build
     `Cargo.toml` but no lock → `build()` now copies `$_pkgname-v$pkgver/Cargo.lock` into
     `build/Cargo.lock`.
- Full custom phase passed under qemu: squeekboard 1.43.1-6.4, hyprgrass-sunstone 0.8.2-3,
  ttfx 0.5.0-1, rquickshare-sunstone 0.1.0-4, voxtype-bin 1.1.1-1 (optee-client 3.14.0-1 and
  piper-tts-sunstone 2023.11.14.2-6 from the earlier run), then omarchy @ **b3e6a138**,
  overlay, finish → exit 0; `build/sunstone-rootfs.tar.zst` 3.1 GB (written before the
  WiFi profile was added, so the shareable tar stays clean).
- **WiFi profile**: read the host's NM connection `home-wifi` (SSID+PSK via `nmcli -s -g`,
  not printed) → `/tmp/home-wifi.nmconnection` → installed into
  `build/rootfs/etc/NetworkManager/system-connections/home-wifi.nmconnection`
  (root:root 0600; the dir is 0700 root — done with a one-shot `docker run` because the
  host user cannot chmod it). Local build dir only, never committed.
- `image/make-release.sh` exit 0 → `build/release/`: `BUILD-INFO` "built 2026-12-18T16:54Z
  from f55b597", boot.img = `boot-v2-AQ-clkgroups-k29-p20.img` (sha `1914797476daa267…`,
  same as on the tablet's boot partition), omarchy pin `b3e6a138`, `userdata.img`
  11,122,633,932 B sha `0f52fe13ca6027c1ec2bcbeebfce21e5386d6f5577aad96b0794cc0fc96d4c55`;
  `sha256sum -c SHA256SUMS` OK. Only boot.img, userdata.img, install.sh, README.md,
  SHA256SUMS, BUILD-INFO (no userdata.raw).

Evidence on disk: `/tmp/hermes-verify-3rb1MT.py` (PKGBUILD fix, 17/17),
`/tmp/hermes-verify-Jl2gFp.py` (boot-fastboot -e fix, 19/19).

## 3. How the reflash was done (done 2026-12-19)

**Outcome:** reflashed 2026-12-19 (preloader caught 23:55:02 → kaeru 23:55:06; 85 sparse chunks;
boot matches; release `da3c34a`, `userdata.img` sha `ebde0dee…`). Verified over the new serial
getty + SSH: `home-wifi` wifi connected at **<lan-ip>** (host key alias `.102`; the fresh
rootfs carries new host keys, so `known_hosts` must accept them, and the host's
`sunstone_ed25519` key was added to `alarm` over the serial session; `.105` was the tablet all
along — earlier `.122/.102/.123` probes missed it), `DSI-1` transform 1 + scale 2,
`sunstone-autorotate`/`sunstone-osk`/`squeekboard` running, `voxtype-bin` `rquickshare-sunstone`
`squeekboard-sunstone` `hyprgrass-sunstone` `ttfx` installed, pen udev rule + zswap tmpfiles
present. The user confirmed orientation and the desktop are right.

Two **image fixes** were needed on the way (`da3c34a`):
- `image/omarchy-install.sh` now inserts `require("hypr.sunstone-tablet")` into the user's
  `~/.config/hypr/hyprland.lua` after `require("hypr.bindings")`. The declarative image had
  never carried it (it was hand-added on the tablet), so the first HEAD image came up in
  native portrait with no on-screen keyboard, no gestures, no power-key binds.
- `image/build-rootfs.sh` finish now enables `serial-getty@ttyGS0` (the kernel console) so the
  USB gadget gives a login — it is how the tablet was diagnosed and the SSH key added.
  The built tree (`build/rootfs`) was patched identically and only `make-release.sh` was
  re-run — no rootfs rebuild was needed (on a tablet with a shell both fixes are two
  on-device commands; the tablet had no channel at all, and fastboot can only write
  `userdata`).

Procedure used (if ever needed again):

1. Arm + catch the preloader (the image's serial console is silent, so the **tablet must
   be restarted from its desktop** — power menu → Restart, or a terminal `sudo reboot` —
   while the host listens; window is 180 s per arm, loop until it hits):
   ```
   cd .
   while true; do tools/boot-fastboot.sh --no-reboot >> /tmp/arm-loop.log 2>&1 && break; done &
   ```
   Wait for `[ok] kaeru fastboot (1949:06b0)`; then `tools/platform-tools/fastboot devices`
   shows `SUNSTONE-SERIAL fastboot`.
2. Flash the new release (it will say "boot already holds this Omarchy boot image (a
   reinstall)"; the boot backup is Omarchy, not Fire OS):
   ```
   cd build/release
   printf 'erase\n' | ./install.sh --fastboot ../../tools/platform-tools/fastboot
   ```
   (~82 sparse chunks, ~5 min; then boot written/"boot matches", reboot.)
3. Verify: gadget `0525:a4a7`; WiFi `home-wifi` should come up → ping `.102/.122/.123`,
   `ssh -o HostName=<ip> -o HostKeyAlias=<lan-ip> sunstone`; check
   `git -C /usr/share/omarchy rev-parse --short HEAD` = `b3e6a138`, `pacman -Qq voxtype-bin
   rquickshare-sunstone squeekboard-sunstone hyprgrass-sunstone ttfx` and the pen udev rule,
   zswap tmpfiles, mic/pipewire-alsa. Then the tablet is back on the current HEAD.
4. After that: private repo push is the user's call (26+ ahead of Gitea origin); OmaFire
   public is at `f87a3e1` and has none of `8aefd2b`/`dccbb7b`/`f55b597` — rerun
   `~/AI/Fire-Tablet-Public/run-rewrite.sh` and force-with-lease when asked.

## 4. State

- private repo HEAD `f55b597`; commits since the previous checkpoint: `8aefd2b`
  (boot-fastboot -e), `dccbb7b` + `f55b597` (squeekboard PKGBUILD), this checkpoint.
- `git status` clean; 26 commits ahead of the private Gitea origin.
- Scratch to clean: /tmp/sqtest /tmp/sqseq /tmp/sq.tar.bz2 /tmp/home-wifi.nmconnection (PSK)
  /tmp/arm*.log /tmp/rootfs-head*.log.
