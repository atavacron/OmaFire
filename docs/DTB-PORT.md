# Our own DTB — design notes and plan

Started 2026-10-06. Goal: boot sunstone on a device tree built from mainline
`mt8188.dtsi` plus a board file, instead of Amazon's vendor DT. That turns most of the
port's compatible-string patches, runtime-overlay modules and boot-ordering scripts into
ordinary DT nodes bound by mainline drivers.

Sources: read-only analysis of `docs/lab/undo-kit/lk-kaeru.img` (LK is 32-bit Thumb-2,
loaded at 0x56000000; addresses below are in that image), the vendor DTs in `docs/lab/dtb/`,
the Fire OS `/proc/device-tree` dump in `docs/lab/dtb/live/base/`, and 42 mainline boot logs
in `docs/lab/cache-kmsg-*`. Nothing was flashed.

## 1. How LK builds the kernel DT

1. **Base FDT, header v3: vendor_boot (p22).** (Header v2 carries its own; see 1b.) LK takes the
   blob at `0x1000 + align4K(vendor_ramdisk_size)`. A DT table (`0xd7b7ab1e`) or a raw FDT
   (`0xd00dfeed`) both work. For a table, the FDT is the one right after the entry array;
   id/rev are ignored and there is no board-id matching. `[vb+0x834]` (dtb_size) must be
   non-zero. Header v4 panics ("invalid boot image version"). Header v2 with a `dtb`
   section is supported in code but untested.
2. **dtbo (p10): the entry with `id == 3` is applied**. Id 3 comes from the IDME board_id,
   which maps to "dvt"; without a match, LK falls back to entry 0. LK uses AOSP libufdt
   (`ufdt_apply_overlay`) and applies the same entry twice:
   * to its own copy of the vendor DT (`lk_main_dtb`, inside the signed `lk` partition and
     byte-identical to the stock vendor_boot FDT), for LK's panel, keypad and charger
     drivers. A failure there is **non-fatal**: LK falls back to the un-overlaid copy.
   * to our base, for the kernel. A failure there is **fatal**: `prepare_kernel_dtb`
     (0x5602c470) returns -2, the caller ignores it, then `bootargs_init` ASSERTs on the
     missing `/chosen/bootargs` and LK spins with interrupts off before handoff. (This is
     **not** what happened with `p10-disp.img 401a42fa` on 2026-09-15: that overlay
     applies cleanly under libufdt, the gadget enumerated at t=27 s, and the freeze was in
     the kernel's display init, `CHECKPOINT-20260915-disp-dtbo.md` §5. No LK-side dtbo
     hang has been observed on this unit yet.)
   * **The dtbo cannot be skipped.** Zero size, zero entries or a bad magic all end in
     that same hang. No cmdline, environment or kaeru option was found.
3. **LK fixups after the merge.** The tree is copied to 0x54000000 with
   `totalsize = 0x80000`, then:
   * `/chosen` **must exist** (every setprop there is ASSERTed). It needs `bootargs`
     (an empty string is enough). LK reads it, appends `bootargs_ext`, then appends its own
     tail, which includes `root=/dev/ram` *after* our `root=` and
     `console=ttyS0,921600n1`. `kaslr-seed` is optional, but if present it must be exactly
     8 bytes.
   * `/memory`: created if missing. `reg` is rewritten as one bank (2+2 cells): 4 GiB at
     0x40000000.
   * `/reserved-memory` **must exist** with 2+2 cells, or LK spins (`while(1)` at
     0x5603ce22). **Any static child whose `reg` overlaps an LK/preloader reservation also
     makes LK spin** (0x5603ce12). LK then adds `mblock-<n>-<name>` nodes itself, and
     ASSERTs if a node with that name already exists.
   * Root: LK adds `/bootprof` and ASSERTs if it already exists. It overwrites `model`
     with the SoC string (`MT8188JV/A`). It adds `/firmware/android`, `/idme/*` and
     `md_attr_node` if they are missing; those three are non-fatal.
   * Merge size limit: base + dtbo entry ≤ 512 KiB, and the result ≤ 512 KiB.
4. **kaeru** adds fastboot `flash`/`erase`/`reboot`/`fetch`/`getvar` and oem commands. It
   has **no `boot` command** (no RAM boot). `flash vendor_boot` and `flash dtbo` work.
   Booting unsigned images comes from LK's orange (unlocked) state, not from kaeru.

### Reservations LK/preloader make (do NOT duplicate them statically)

| region | base | size |
|---|---|---|
| APU | 0x52200000 | 0xd90000 |
| SPM | 0x52ff0000 | 0x10000 |
| me_cmdq | 0x5ebea000 | 0x10000 |
| atf-log | 0x5ebfa000 | 0x15000 |
| dramc-rk0 | 0x5ec0f000 | 0x1000 |
| pstore | 0x5ec10000 | 0xe0000 |
| minirdump | 0x5ecf0000 | 0x10000 |
| apu coredump (Fire OS only) | 0x5fa20000 | 0x280000 |
| **ATF / BL31** | 0x5fcc0000 | 0x200000 |
| MCUPM | 0x5fec0000 | 0x100000 |
| SSPM | 0x5ffc0000 | 0x100000 |
| **OP-TEE** | 0x600c0000 | 0xe000000 |
| LK framebuffer | 0x796c0000 | 0x1c10000 |
| log_store | 0x13ffc0000 | 0x40000 |

The kernel is protected because LK *injects* these into whatever base we give it. Our DT
must not declare them itself: a static overlap hangs LK. Do not copy the geralt or evb
carve-outs either: geralt's 0x60000000 region overlaps OP-TEE, and evb's SCP region
overlaps APU. Use ramoops through the cmdline (`ramoops.mem_address=0x5ec10000`), not a DT
node.

### 1b. Boot header v2: our DTB inside boot.img, p22 untouched

`decap` (0x560415f4) loads both `boot` and `vendor_boot`, but only the v3 case
(0x5604165e) reads vendor_boot's fields (tags_addr at +0x81c, cmdline, ramdisk, the DTB).
The v2 case (0x560416d2) falls through to the v1/v0 field copies and takes everything
from boot.img:
* `tags_addr` (+0x20) is where the merged DTB is copied (`dtb_addr` is ignored). Use
  0x54000000. `page_size` is at +0x24.
* The cmdline at +0x40 is cut at 511 bytes (LK writes a NUL at +0x23f), and the extra
  cmdline is not read. It must contain `bootopt=64S3,32N2,64N2`, which LK parses at
  0x56041e20; without it the kernel is booted as 32-bit. vendor_boot's cmdline is not
  appended.
* DTB (0x560418b2): at `page + align(kernel) + align(ramdisk) + align(second) +
  align(recovery_dtbo)`. The raw-or-DT-table rule is the same as v3. `dtb_size` (+0x670)
  must be non-zero, else LK prints "can't find v2 dtb".
* Then the same dtbo apply, fixups and 512 KiB limits as v3. Per the LK research agent
  (not re-verified): a non-zero `recovery_dtbo_offset` makes LK take the kernel's dtbo
  from boot.img instead of p10, while LK's own DT keeps p10. That is a possible later
  replacement for the sink.
* AVB still loads p22, but nothing from it is used.
* Recovery (p21, TWRP) is a v3 image and takes its DT from p22 whatever p20 holds.

**This decides the delivery: our DTB goes into a v2 boot.img in p20, and p22 stays
pristine.** Putting our DTB in p22 instead would also hand it to TWRP's Amazon 5.10
kernel ("TWRP needs matching vendor_boot", lab-log section 71). That would break the
proven rollback path, Recovery -> "reboot to bootloader" -> fastboot; neither LK nor
kaeru maps a key to fastboot. With v2, every test is a p20 flash, as before.

## 2. Requirements for our base DTB

1. Pack it into a v2 boot.img for p20 (`tools/mk-boot-v2.py`). Kernel at 0x40080000,
   ramdisk at 0x55000000, tags/DTB at 0x54000000, page 4096, `bootopt=` in the cmdline,
   cmdline ≤ 511 bytes.
2. Root 2+2 cells. `/chosen { bootargs = ""; }` present. `/reserved-memory` present with
   2+2 cells and no child overlapping the table above. No `/bootprof` and no `mblock-*`
   nodes.
3. The p10 entry with id 3 must apply cleanly with libufdt to our base (and to
   `lk_main_dtb`, which is unchanged as long as p10 is). The stock dtbo3 has 156 fragments
   with phandle targets and references 123 labels through `__fixups__`.
4. Cmdline: `clk_ignore_unused pd_ignore_unused` still arrive through dtbo3's
   `bootargs_ext`. Add `regulator_ignore_unused` until the PMIC is described.
5. Size: base + dtbo entry ≤ 512 KiB.
6. Board-file corrections against `mt8188.dtsi` defaults: no CPU idle states (vendor PSCI
   parameters differ), watchdog without `disable-extrst`, LVTS efuse cell at 0x1bc (the
   dtsi says 0x1ac), and a 2-domain GPU (MFG4 times out).

## 3. Decisions (operator, 2026-10-06)

* **p10 stays as it is.** Our DTB is compiled without `-@`, and `tools/add-dtbo-sink.py`
  adds `/sunstone-dtbo-sink` (status disabled, neutral node names `s0`..`s121`, explicit
  phandles) plus a generated `__symbols__`. All 123 vendor labels resolve into the sink,
  except `chosen`, which maps to the real `/chosen`. Its two fragments carry only
  `bootargs_ext` and `version = "dvt"`, and the tool refuses anything else. Every sink
  compatible that matches kernel code is in a driver match table. Those bind only to
  populated devices, and nothing under the disabled sink is populated. The out-of-tree
  sunstone modules do search the tree by compatible; the rootfs gating below keeps them
  from loading.
* **Kernel: #19 unchanged for stage 2.** Its vendor-DT changes are inert or wanted on our
  DT:
  * 0007 only remaps clock indices 213/214, and mainline numbering ends at 205.
  * The mtu3, mtk-sd and 0021 changes only act when something fails.
  * 0036 skips waiting on suppliers that have no compatible; the regulator core still
    defers by itself.
  * `keep_bl_phy` is keyed on the MAC at 0x112b1000, which is the same in mainline, so
    the proven gadget-console path carries over.
  The dual-DT gating work moves to the stage where those patches are dropped. #19's
  source is `~/AI/_wifi-scratch/verify` (v7.2.3 plus 39 changed files), and its
  build is `~/AI/_wifi-build2` (`.version` 19).

## 4. Plan

**Status 2026-10-06 23:50:** steps 0 and 1 done (v2 delivery proven). Step 2 (v2-B) loops
before the kernel reaches memory setup; see `docs/CHECKPOINT-20261006-2350-own-dtb-night.md`
for the bisection so far and the next diagnostic.


0. **Done: host-side LK emulator.** `tools/lk-dt-check.py` uses AOSP libufdt, built from
   `tools/libufdt` at 131ee2db into `tools/ufdt-build/ufdt_apply`, and reads vendor_boot
   v3 or boot v2 images. `tools/test-lk-dt-check.py` passes 12/12:
   * The stock DTB repacks to the pristine p22 (`01b3daa9…`) byte for byte.
   * Each hang condition is refused: no /chosen, no bootargs, bad kaslr-seed, no
     /reserved-memory, wrong cells, static optee and atf overlaps, an mblock-* name,
     /bootprof, and no `__symbols__`.
   * Calibration: stock dtbo, `p10-touch3` and `p10-disp 401a42fa` all pass. That is
     consistent with the hardware, because 401a42fa froze in the kernel, after handoff.
1. **v2-A, proof of delivery (p20).** `linux/dtb-out/boot-v2A-stockdtb-p20.img`
   (sha256 `51be3fa4…`): kernel #19, the ramdisk and cmdline of the current p20, and the
   **stock** vendor DTB, packed as v2. Expected: identical to today, without Amazon's
   vendor ramdisk, which our init does not use. Success: the console answers, desktop and
   touch work as now, and `/proc/cmdline` has no `buildvariant=user` (it came from p22).
   Rollback: `linux/boot-dispcompat-p20.img` (`7c029843…`) through Recovery -> fastboot.
2. **v2-B, stage 2 (p20).** `linux/dtb-out/boot-v2B-stage2-p20.img` (sha256
   `2d2022ce…`): the same image with our DTB (`tools/build-sunstone-dtb.sh` builds it)
   and `regulator_ignore_unused` plus ramoops on the cmdline. The board file enables only
   eMMC (vendor pin settings), the USB gadget, the watchdog, the pin controller and the
   SoC clock controllers. It leaves out the PMIC, SPMI, cpufreq-hw, LVTS and all
   multimedia blocks (about 120 disables, each to be removed by its own stage).
   * Before the flash, install the rootfs drop-ins
     (`etc/systemd/system/<unit>.service.d/05-vendor-dt-only.conf` on 10 units, with
     `ConditionFirmware=!device-tree-compatible(amazon,sunstone)`). They are no-ops under
     the vendor DT.
   * Success: ACM console answers, p26 mounted as root, `/proc/device-tree/compatible`
     starts with `amazon,sunstone`.
   * On failure: ramoops in LK's pstore region, then the same rollback as step 1.
3. One subsystem per boot after that: PMIC + regulators, then thermal (LVTS with the
   efuse fix), WiFi (mmc2 + pwrseq), display (vdosys0/1, DSI, D-PHY, nt36523 panel desc,
   tps65132, lp8556), touch (hid-over-i2c with panel follower + HID fixup), GPU
   (2-domain panfrost), charger (rt9467), CPU idle and DVFS.
4. Retire, as each stage lands: the compatible-rename patches, the runtime-overlay
   modules, `drm_gate`, and the vendor-DT-only units.

Old skeleton DTS (2026-09-05, pre-bring-up) archived in `docs/archive/dts-skeleton-20260905/`.
