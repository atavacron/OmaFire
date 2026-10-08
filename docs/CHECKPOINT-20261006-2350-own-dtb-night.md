# CHECKPOINT — 2026-10-06 23:50 — own DTB: delivery proven, our DT loops before the kernel runs

**Resume here.** Design notes and plan: `docs/DTB-PORT.md`. Tonight's step-by-step log, with
every image and result: `docs/CHECKPOINT-20261006-dtb-v2A-flashed.md`.

## 1. Device state at stop

| part | content | sha256 | note |
|---|---|---|---|
| p20 boot | **v2-C** `linux/dtb-out/boot-v2C-stockdtb-v2Bcmd-p20.img` | `095b6fea9afe721f…` | boot header v2: kernel #19, stock vendor DTB inside, cmdline + `regulator_ignore_unused` + ramoops. **Boots to the desktop.** Readback-verified. |
| p22 vendor_boot | pristine | `01b3daa945e75e3d…` | never written tonight |
| p10 dtbo | `p10-touch3` | `414dbdebc3453236…` | never written tonight |
| p26 rootfs | + `05-vendor-dt-only.conf` drop-ins on 10 units | conf `52e10b1b…` | `ConditionFirmware=!device-tree-compatible(amazon,sunstone)`; no-ops under the vendor DT. ext4 "not clean with errors", count 393 (open ROADMAP item; the count before tonight was not recorded) |
| p21 recovery | not checked | — | Power+Vol-Down boots **our kernel #19 + busybox initramfs** (vendor DT, v3), not TWRP. Re-verify what p21 holds before relying on "TWRP" anywhere. |

At stop the tablet was **in the p21 rescue shell** (after the v2-F loop). The operator
power-cycles to get back to the v2-C desktop.

Device files in `/root/lab`: `boot-v2A.img` (`51be3fa4…`), `boot-v2B.img`, `boot-v2C.img`
(`095b6fea…`), `boot-v2D.img`, `boot-v2F.img`, `p20-k19-7c029843.img` (the old v3 #19),
`v2b/v2d.dtbpad`, `05-vendor-dt-only.conf`.

## 2. What was established

1. **Delivery: our DTB rides in a boot header v2 image in p20; p22 stays stock.** LK's v2
   path ignores vendor_boot (`decap` 0x560415f4: only the v3 case reads p22). v2-A
   (stock DTB inside v2) boots identically to #19 on v3, and `buildvariant=user` (p22's
   cmdline) disappears from `/proc/cmdline`. TWRP/recovery keeps using p22.
2. **Host tooling, all tested:**
   * `tools/lk-dt-check.py`: LK's dtbo apply (AOSP libufdt) plus fixup rules; 12/12
     controls.
   * `tools/mk-boot-v2.py` and `tools/build-sunstone-dtb.sh`: packers, gated by the
     check.
   * `tools/add-dtbo-sink.py`: makes the vendor dtbo resolve into a disabled sink.
   * `tools/qemu-dt-diff.py`: runs kernel #19 under QEMU with two trees.
3. **The cmdline is innocent:** v2-C (stock DTB with v2-B's full cmdline) boots.
4. **Our DT is the trigger:** v2-B (stage-2 DT) and v2-D (plus the vendor reservations)
   loop with a preloader period of ~18.7 s.
5. **Our DT is fine for the kernel's DT-only early boot:** under QEMU the same #19 Image
   with our DT runs through the 14 s busy-wait and every initcall to init, with a
   reserved-memory layout identical to the vendor tree.
6. **On hardware the kernel never reaches memory setup:** v2-F (v2-D + `memtest=17`, which
   would add many seconds in `bootmem_init`, `arch/arm64/mm/init.c:307`) loops with the
   same 18.65 s period. Either **LK fails on our DT** through a path not yet modelled, or
   the kernel dies in its first instructions (head.S, before `setup_arch` memory setup).
7. Ruled out by reading LK: missing `/firmware` (LK creates it, 0x56012e2a), absent
   `kaslr-seed` (skipped, 0x5602830c), empty `bootargs` (only NULL asserts, 0x5602bede).
   The CPU, PSCI, GIC, arch-timer, systimer and watchdog nodes are equivalent to the
   vendor tree.
8. Facts about kernel #19 that matter for any loop diagnosis:
   * `sunstone-led` (built in) disarms TOPRGU at 0.019 s, busy-waits ~14 s with pets,
     and pulls LCM enable GPIO 25 low. The screen going dark is that, not a reset.
   * pstore/ramoops does not survive the operator's long-press power-cycle.
   * `expdb` (p18) only holds preloader `[PART]` logs.

## 3. Next steps (in order)

1. **Read LK's own log of the failed boot.** Build a small read-only module for #19 that
   memremaps LK `log_store` (0x13ffc0000, 256 KiB) and the pstore region (0x5ec10000,
   0xe0000) and dumps both. Flash a looping image, let it loop, enter the rescue shell
   with Power+Vol-Down (warm path, so RAM may survive), insmod from p26 (mounted
   read-only), dump, then restore v2-C. Grep for `ASSERT at`, `dtb_overlay fail`, `panic`.
   Not certain LK keeps the previous boot's log there.
2. If there is no log: **hybrid bisection.** Start from the vendor merged tree (which
   boots) and swap in parts of ours (root props + `/chosen`; `/memory` + `/reserved-memory`;
   `/cpus`; `/soc`), one boot each, until it loops.
3. Re-verify what p21 holds, and record the real rescue/fastboot paths in `docs/DTB-PORT.md`.
4. Housekeeping:
   * Kernel #19's build (`~/AI/_wifi-build2`, source `_wifi-scratch/verify`) is
     not reproducible as-is. The `sunstone-{led,splash,kmsg-cache}.c` sources are missing
     from `verify`; the copies are in `linux/upstream/drivers/firmware/`.
   * Long term, the debug `sunstone-led` busy-wait accounts for ~14 s of every boot.

## 4. Working notes

* Console: `ACM_DEV=/dev/ttyACM2` (the gadget `0525:a4a7`; ttyACM0 is the QinHeng dongle).
  `docs/lab/rsh.sh` runs commands; `docs/lab/push-fast.sh` pushes files (~80 KB in 2 sends).
* Fast p20 builds without a 16 MB push: push only the 4 KiB v2 header (two base64 lines of
  1110 chars + truncate) and assemble on the device from p20's own kernel/ramdisk pages
  (`dd bs=4096 skip=1 count=3822`) plus the DTB. Verify the sha256 before `dd` to p20.
* Loop detection: `journalctl -k -o short-precise | grep 'usb 3-1: New USB device found'`.
  A preloader (`0e8d:2000`) every ~18.7 s with no gadget means a loop. On a good boot the
  gadget appears ~22 s after the preloader.
* The auto-mode permission classifier blocked one remote-shell write. Each tablet write
  was operator-approved step by step.

Guardrails unchanged. p22 and p10 were never written tonight.
