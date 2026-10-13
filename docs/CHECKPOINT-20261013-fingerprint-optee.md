# Checkpoint — 2026-10-13 (rotation lock, OP-TEE up, fingerprint groundwork, p26 ext4 bug)

Resume card. No flash today: p20 is still **v2-AK** (`e2308c92…`, kernel #25), see
`docs/CHECKPOINT-20261012-video-day.md` for the image state and guardrails.

## State of the tablet

* Running since the 2026-10-12 boot (uptime ~1 day). **`sunstone_optee_live` is loaded** (lab,
  gone after a reboot): `/dev/tee0`, `/dev/teepriv0`, OP-TEE's RNG PTA enumerated.
* Rotation lock **on** (`~/.config/sunstone/rotation-lock` exists); the new bar button turns it off.
* `optee-client-3.14.0-1-aarch64.pkg.tar.xz` built and verified in `~alarm/build/optee-client/`,
  **not installed**.
* Fire OS fingerprint files extracted to `work-super/fp/` (gitignored): `ta/optee_armtz/*.ta`,
  `lib64/{fingerprint.goodix,libgf_hal,libgf_ca,libteec,...}.so`, `bin/`, `etc/*.rc`, plus the
  optee_client 3.14.0 source tree.

## Done today

1. **Rotation lock button** in the bar (after the keyboard button, both orientation profiles):
   QML module `linux/sunstone-rootfs/home/alarm/.config/omarchy/bar/modules/sunstone-rotation.qml`
   (screen-rotation icon / highlighted lock icon; command modules only refresh on their
   interval, so QML). `sunstone-autorotate` records the last orientation in
   `~/.config/sunstone/rotation-seen` and turns to it on unlock. README in sunstone-rootfs updated.
   Tap on the glass not yet tried by the operator.
2. **The secure world is OP-TEE 3.14** (build `8463ba07`), not Kinibi:
   `sunstone_optee_probe` (read-only fast calls) returns the OP-TEE calls UID
   `<uuid>`, capabilities 0x14 (dynamic SHM, no reserved SHM).
   `sunstone_optee_live` adds `/firmware/optee` (`linaro,optee-tz`, `method = "smc"`) at runtime;
   the built-in mainline driver (CONFIG_OPTEE=y) probes: "revision 3.14, dynamic shared memory
   is enabled, initialized driver". (Gotcha: the OF reconfig notifier creates the device itself;
   check `of_find_device_by_node` before `of_platform_device_create`.)
3. **Fingerprint stack mapped.** Vendor DT `mediatek,goodix-fp`: IRQ GPIO 9 (eint 9), power GPIO
   113, reset GPIO 117, no SPI child (every SPI controller is disabled in the REE DT: the TA owns
   the bus; which controller is still unknown). Fire OS chain: fingerprint@2.1 service →
   `fingerprint.goodix.so` → `libgf_hal.so` (GF_CMD_* names, `/dev/goodix_fp`,
   `/data/vendor/gf_data`) → `libgf_ca.so` (thin TEEC wrapper) → TA
   **`8aaaf200-2450-11e4-abe2-0002a5d5c51b.ta`** (4.9 MB, encrypted; OP-TEE's hello_world UUID,
   reused by Goodix). TEE storage on Fire OS: `/data/vendor/tee`.
4. **`packaging/optee-client`** (optee_client 3.14.0): Arch paths, TAs from
   `/usr/lib/optee_armtz`, storage `/var/lib/tee`, udev starts `tee-supplicant.service` on
   `teepriv0`, `/dev/tee0` → group `teeclnt` (sysusers). Needs `CROSS_COMPILE=` (upstream
   defaults to arm-linux-gnueabihf-). Build: `BUILDDIR=/tmp/mkpkg makepkg` (see 5).
5. **p26 data-corruption bug found.** p26 is ext4 **without the `extent` feature**. On 7.2.3,
   ext4's indirect-block path reports delayed-allocation data behind a hole as a hole
   (SEEK_DATA) until writeback (~30 s), so `cp` (coreutils 9.12), bsdtar, rsync write zeros there
   for freshly written sparse files. The first optee-client package had corrupted binaries this
   way (strip: "corrupt string table index"). Proof on loop-mounted scratch filesystems:
   no-extent → bug, extent → ok, no-extent + `nodelalloc` → ok; host 7.2.5 (extents) ok. No
   sunstone patch touches fs/mm/block. Repro script: `/tmp/holes.py` on the tablet (writes 4 KiB,
   seeks to 64 KiB, writes 6000 B, walks SEEK_DATA/SEEK_HOLE before and after fsync).

## Open / next

* **Decide the p26 fix (operator):** `nodelalloc` root mount option now (one reboot, small
  write-speed cost); later convert p26 to extents offline from the p21 rescue shell
  (`tune2fs -O extent` + `e2fsck -E bmap2extent`, backup first); kernel patch for the indirect
  hole length + upstream report. Rebuild or verify packages built on p26 earlier
  (squeekboard-sunstone, gst-v4l2codecs plugin) — they may carry zeroed ranges.
* **Fingerprint, in order:**
  1. `pacman -U` optee-client (approval), copy the TA to `/usr/lib/optee_armtz/`, open a session
     to `8aaaf200-…` with a small libteec test (expect TEEC_SUCCESS or a TA-specific error, not
     ITEM_NOT_FOUND / signature failure).
  2. Kernel side of `/dev/goodix_fp`: power/reset/IRQ; read Amazon's kernel source `gf_spi_tee`
     for SPI clock handling (the TA drives the SPI bus; REE may have to clock it).
  3. Reverse the HAL→TA command buffers in `libgf_hal.so` (GF_CMD_INIT, ENROLL, AUTHENTICATE…);
     matching stays in the TA.
  4. libfprint driver → fprintd → Omarchy's `omarchy-setup-security-fingerprint` (PAM).
  5. Durable: `firmware { optee { compatible = "linaro,optee-tz"; method = "smc"; }; }` in
     `mt8188-amazon-sunstone.dts` (flash approval). Only that node: never static nodes for the
     OP-TEE/ATF memory regions.
* Accelerometer sensitivity: optional debounce in `sunstone-autorotate` (orientation held ~1 s).
* Carried over from 2026-10-12: microphones (parked), Bluetooth pairing, video items.

## Guardrails (unchanged)

As in `docs/CHECKPOINT-20261012-video-day.md`. Plus: until p26 is fixed, build packages in tmpfs
and verify outputs before installing.
