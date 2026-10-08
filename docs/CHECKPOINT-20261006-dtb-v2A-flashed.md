# CHECKPOINT — 2026-10-06 — own-DTB work: v2-A in p20, awaiting power-cycle

Design and plan: `docs/DTB-PORT.md`. This file records the device state.

## Device state

| part | content | sha256 | note |
|---|---|---|---|
| p20 boot | `linux/dtb-out/boot-v2A-stockdtb-p20.img` | `51be3fa466f4884a…` | **boot header v2**: kernel #19, ramdisk and cmdline of the old p20, plus the **stock** vendor DTB inside. Readback-verified. Not booted yet. |
| p22 vendor_boot | pristine | `01b3daa945e75e3d…` | readback-verified, untouched |
| p10 dtbo | `p10-touch3` | `414dbdebc3453236…` | readback-verified, untouched |
| p26 rootfs | + `05-vendor-dt-only.conf` drop-ins on 10 units | conf `52e10b1b…` | `ConditionFirmware=!device-tree-compatible(amazon,sunstone)`; condition checked live (passes under the vendor DT, and `mediatek,MT8188` matches) |

How v2-A was built on the device, without a 16 MB console push: a 4 KiB header was
pushed, the kernel and ramdisk were copied from p20 (3822 pages after the header page,
byte-identical, verified on the host), and the DTB from p22 at 0x3dd040 (190180 B), then
zero-padded. The result matched the host build exactly before it was written to p20.

## Rollback (if v2-A does not boot)

* Previous p20 = kernel #19 v3, `linux/boot-dispcompat-p20.img` (`7c029843…`). A device
  copy is at `/root/lab/p20-k19-7c029843.img`.
* Path: Recovery (TWRP, p21, uses the untouched p22) -> "reboot to bootloader", then
  `PART=boot IMG=$PWD/linux/boot-dispcompat-p20.img bash docs/lab/flash-A-hybrid.sh`.

## What to check after the power-cycle

1. The console answers (gadget `0525:a4a7`, `/dev/ttyACM2`).
2. `/proc/cmdline` has no `buildvariant=user` (that came from p22's cmdline; v2 ignores
   p22), still has `bootopt=` and `clk_ignore_unused pd_ignore_unused` (dtbo
   bootargs_ext), and `lcm=`.
3. Desktop on the glass, touch working, WiFi `wlan0`, as with #19 on v3.
4. Then step 2: v2-B (`linux/dtb-out/boot-v2B-stage2-p20.img`, `2d2022ce…`), our own DTB.

## RESULT 2026-10-06 22:12: v2-A boots, identical to #19 on v3

Power-cycled by the operator. The gadget came back at 22:12:46, and the boot took the
usual ~3 min to reach the desktop.
* `/proc/cmdline` no longer has `buildvariant=user` (p22's cmdline). `bootopt=`, LK's
  tail, `clk_ignore_unused pd_ignore_unused` (dtbo3 bootargs_ext) and
  `androidboot.dtbo_idx=3` are all present. **LK takes the DTB and cmdline from a v2
  boot.img and ignores p22.** LK also reported `lcm=1-nt36523b…` this boot.
* `sunstone-session`, display-up, mt-fix, panel-pwr-rebind and usb-power are active (the
  drop-in condition passes under the vendor DT). Hyprland is running, `card1-DSI-1` and
  `renderD128` exist, the touch inputs are present (`hid-over-i2c 0603:6E0C`,
  `sunstone-touchscreen`), and `wlan0` is UP.
* Failed units: cups.path, cups.socket, ufw.service. They are unrelated to the boot
  image; cups timeouts were already noted on 09-28.

## v2-B staged (not flashed)

`/root/lab/boot-v2B.img` sha256 `2d2022ceacd6ddfd…` = `linux/dtb-out/boot-v2B-stage2-p20.img`,
assembled on the device from: a pushed header page (`ce4e9bfe…`), the kernel and
ramdisk pages from p20 (the same bytes in v2-A), and the pushed padded DTB
`/root/lab/v2b.dtbpad` (`8eb68c40…`, 81920 B). Flashing it is one `dd` plus a readback.
Rollback to v2-A: `/root/lab/boot-v2A.img` (`51be3fa4…`) or the #19 v3 copy, both on the
device and the host.

## v2-B FLASHED (operator approved) — awaiting power-cycle

p20 = `boot-v2B-stage2-p20.img`, readback `2d2022ceacd6ddfd…`. First boot on our own DTB.
If the console does not return: Recovery -> bootloader, flash
`linux/dtb-out/boot-v2A-stockdtb-p20.img` (or `linux/boot-dispcompat-p20.img`), then read
pstore/ramoops from the restored boot.

## RESULT 22:22: v2-B BOOT-LOOPS; rolled back to v2-A

* Host USB log: the preloader (`0e8d:2000`) re-enumerates every ~19 s (22:22:38, 22:22:57,
  22:23:15, ...), and the kernel gadget `0525:a4a7` **never** appears. The operator saw
  the Amazon logo, then a dark screen, repeating. On the good v2-A boot the gadget
  appeared 22 s after the preloader, so each cycle resets before the point where the
  kernel console normally shows up. That fits an LK-armed hardware watchdog firing
  ~16 s after the preloader, with either LK spinning or the kernel hanging before the
  watchdog driver and the gadget start. Not yet distinguished.
* Power+Vol-Down did **not** reach TWRP/fastboot: it booted the p21 rescue image (our
  kernel #19, busybox initramfs, v3 + p22 vendor DT, `buildvariant=user`), and the
  gadget appeared at 22:26:07. The operator read the screen as fastboot. **This rescue
  shell is the quickest rollback path**: it mounted p26 read-only and `dd`'d
  `/root/lab/boot-v2A.img` to p20 (readback `51be3fa4…`).
* No log of the failed boots was recovered:
  * The rescue kernel has no ramoops parameters, so pstore is empty, and `/dev/mem` on
    the nomap pstore region returns "Bad address".
  * `sunstone-kmsg-cache` only writes when the panfrost debug hooks call
    `sunstone_kmsg_dump_now()`, and the GPU is off in our DT.
* `fastboot oem dmesg` was not run: the device was never in fastboot.

State: p20 = v2-A (`51be3fa4…`, verified), p22/p10 untouched, p26 clean-unmounted from
the rescue shell. Waiting for the operator's power-cycle back to the desktop.

## 22:35: back on the v2-A desktop

The operator power-cycled. p20 reads back `51be3fa4…`, sunstone-session is active,
Hyprland is running and wlan0 is UP. `tune2fs` on p26 reports "not clean with errors",
FS error count 393. That is the known open p26 ext4 issue (ROADMAP: offline fsck); the
count before tonight was not recorded. During the v2-B loop p26 was only mounted
read-only (rescue shell), so the loop probably did not add to it.

Next proposed: v2-C = stock vendor DTB + v2-B's cmdline, to separate the cmdline from the
DT, and then kernel #20 (+ CONFIG_DRM_SIMPLEDRM) with a /chosen simple-framebuffer on LK's
framebuffer at 0x796c0000, so a failed boot shows its log on the glass.

## v2-C FLASHED (operator approved) — awaiting power-cycle

p20 = `linux/dtb-out/boot-v2C-stockdtb-v2Bcmd-p20.img` (`095b6fea…`): v2-A's body (stock DTB)
with v2-B's cmdline (adds `regulator_ignore_unused` and ramoops at 0x5ec10000). Built on
the device from a pushed header page plus p20's own pages. Rollback: rescue shell
(Power+Vol-Down) -> `dd /root/lab/boot-v2A.img` to p20.

## v2-C RESULT: boots to the desktop -> the cmdline is innocent, our DT caused the v2-B loop

ramoops works under v2-C ("using 0xe0000@0x5ec10000"), but it registers only at 14.06 s.
Kernel #19's built-in `sunstone-led` disarms LK's TOPRGU watchdog at 0.019 s, busy-waits
about 14 s, and pulls LCM enable GPIO 25 low (that is the logo going dark, so not a
reset). A ~19 s loop with the watchdog still armed therefore points to a kernel death
**before 0.019 s**, during memblock/DT/paging setup. Our DT lacked all of the vendor's
own reserved-memory nodes: sspm_share (no-map, top of RAM, where memblock's first
top-down allocations go), the secure SVP/WFD pools, wifi, and aee_debug_kinfo.

## v2-D FLASHED (operator approved) — awaiting power-cycle

`linux/dtb-out/boot-v2D-stage2resv-p20.img` (`07f114e1…`): our DT plus the vendor
reservations, copied exactly, with v2-C's cmdline. Rollback: rescue shell ->
`dd /root/lab/boot-v2C.img` (`095b6fea…`; ramoops then shows any record of the failed
boot) or `/root/lab/boot-v2A.img`.

## v2-D RESULT 23:00: same ~19 s preloader loop; rolled back to v2-C

The vendor reservations were not the (only) cause. From the rescue shell, p20 was
restored to v2-C (`095b6fea…`, readback-verified) and p26 was cleanly unmounted (it was
mounted read-only). Next: after the power-cycle, read `/sys/fs/pstore` under v2-C for any
record of the v2-D boot.

## 23:10: back on the v2-C desktop; pstore empty

`/sys/fs/pstore` is empty, including the v2-C boot before it, which ran ramoops for
about 10 minutes. The operator's long-press power-cycle loses the pstore region (likely
a cold reset). **ramoops cannot capture this loop.** Next idea: kernel #20 with a console
on LK's live framebuffer (0x796c0000), so a failed boot shows its log on the glass.

## QEMU differential (tools/qemu-dt-diff.py): our DT passes all DT-only early boot

Kernel #19 under QEMU virt (RAM at 0x40000000 as on sunstone), with LK's fixups applied
by hand and identical QEMU-only GIC/systimer patches. The vendor and our merged trees give
**the same reserved-memory layout line for line**, and ours runs through the 14 s
busy-wait and every initcall up to init. So the loop is not a DT-parsing or memory-layout
failure. It is real-hardware behaviour or LK.

Timing argument: #19 pets the watchdog for 14 s of busy-wait, so a kernel that started
could not reset in under ~21 s after the preloader appears. The loop is 19 s, which
suggests the kernel never starts.

## v2-F FLASHED (operator approved) — awaiting power-cycle

`linux/dtb-out/boot-v2F-memtest-p20.img` (`5ae8dbaa…`) = v2-D + `memtest=17`. memtest runs
in early boot after memblock and before the first initcall. If the loop period grows past
19 s, the kernel starts; if it stays at 19 s, it never reaches memory setup (LK or
earlier). Rollback: rescue shell -> `/root/lab/boot-v2C.img`.

## v2-F RESULT 23:39-23:44: period unchanged -> the kernel never reaches memtest

Preloader-to-preloader intervals: 18.6, 25.2, 27.3, then a steady 18.65-18.7 s (13 cycles),
the same as v2-B and v2-D. `memtest=17` (4 GiB) adds nothing, so the kernel never reaches
`bootmem_init`. With QEMU booting our DT cleanly, **LK most likely fails on our DT**
through a path `tools/lk-dt-check.py` does not model (an ASSERT/panic reached via a hook,
or a check on DT content). Rolled back to v2-C from the rescue shell (`095b6fea…`
verified, p26 clean-unmounted).
