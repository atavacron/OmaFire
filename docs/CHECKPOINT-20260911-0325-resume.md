# CHECKPOINT — 2026-09-11 03:25 (resume point: touch + GPU)

**Resume from this file.** Supersedes `CHECKPOINT-20260911-0250-gpu-touch.md` as the starting
point (that file still holds the full GPU/touch analysis and is worth reading for detail).

## FIRST ACTION ON RESUME

A revert is armed but **has not landed**. Do this before anything else:

```bash
cd .
# confirm the watcher is still alive
pgrep -af "flash-A-hybrid.sh$"
# then either wait for the user's reboot, or re-arm if it died:
PART=vendor_boot IMG=$PWD/docs/lab/undo-kit/vendor_boot.img WAIT_SECS=900 \
  bash docs/lab/flash-A-hybrid.sh    # run in background, notify_on_complete
```

The tablet is currently booted on a **bad p22** and its rootfs is hung (gadget up, no shell).
Once the revert lands it returns to the last-good state: kernel A-patched in p20, stock DT in
p22, Arch+Omarchy on p26.

## DEVICE STATE RIGHT NOW

| item | state |
|---|---|
| p20 (boot) | `linux/boot-A-patched.img` sha `51c4314667ff79dc` — **good, leave it** |
| p22 (vendor_boot) | **BAD** — `docs/lab/dtb/work/p22-gpu-fixed.img` sha `418f6086…` (hangs rootfs) |
| p22 target after revert | `docs/lab/undo-kit/vendor_boot.img` sha `01b3daa9…` (verified pristine) |
| p26 | Arch Linux ARM + Omarchy, healthy |
| p10 (dtbo) | stock; backed up + verified (`fa904a75…`) |
| p25 / p3 / p4 / p5 | untouched |
| console | `/dev/ttyACM0` over ttyGS0; gadget `0525:a4a7` |
| watcher armed | `proc_57b628e26430` (pid 1929086), pristine p22, 900s window, opened 03:23:28 |

## WHAT WAS ACHIEVED THIS SESSION

### 1. i2c — FIXED AND VERIFIED ON HARDWARE (the real win)

Every i2c bus had been dead: `i2c-mt65xx …: cannot get main clock`. Cause is the session's
recurring defect — **vendor `compatible` strings mainline driver tables don't contain** —
specifically hyphens vs underscores in the IIC-wrap clock provider:

```
driver (clk-mt8188-imp_iic_wrap.c): "mediatek,mt8188-imp-iic-wrap-c"   <- hyphens
Amazon DT (syscon@11283000):        "mediatek,mt8188-imp_iic_wrap_c"   <- underscores
```

Same length (30/30/31), one occurrence each, 3 differing bytes per site = 9 bytes. Fixed by
retargeting three driver-table entries in kernel A. After the flash:

```
/dev/i2c-0 … /dev/i2c-6                      all 7 buses
0-0001  0-0038  0-0041                       touch SKUs instantiated on i2c-0
11283000.syscon -> clk-mt8188-imp_iic_wrap   clock gate bound
(no "cannot get main clock" anywhere)
```

This unblocks every i2c client on the device, not just touch.

Builder: `linux/mkboot-A-patched.sh` (a general table-driven builder that supersedes
`mkboot-A-dsiphy.sh` / `-dtcompat.sh` / `-drm.sh`; those are no longer needed).

### 2. GPU — built, verified, and it WORKS ON HOST BUT HANGS ON DEVICE

panfrost does support this part (`panfrost_gpu.c` has an explicit MT8188 Mali-G57 MC3 case;
`panfrost_drv.c:1173` has `"arm,mali-valhall-jm"`). It had never probed because the vendor
node is vendor-shaped. The edit (`docs/lab/mk-p22-gpu-dt.sh`, image `418f6086…`) changed:

```
-  compatible = "mediatek,mali", "arm,mali-valhall";
+  compatible = "mediatek,mt8188-mali", "arm,mali-valhall-jm";
-  interrupt-names = "GPU", "MMU", "JOB", "EVENT", "PWR";
+  interrupt-names = "gpu", "mmu", "job", "event", "pwr";
+  clocks = <0xc8 0x00>;                              mfgcfg, CLK_MFGCFG_BG3D = 0
+  power-domains = <0x44 0x02 0x44 0x03 0x44 0x04>;  MFG2/3/4
+  power-domain-names = "core0", "core1", "core2";
+  mali-supply = <0xf5>;                              mt6359 buck_vgpu11
```

Verification was strong (33/0, decompiled-tree diff showed the GPU node as the ONLY change in
a 7,125-line tree, `__symbols__` preserved, node count unchanged).

**But on hardware it hangs the rootfs:**

* kernel boots, gadget at t=27s, initramfs finds p26 and prints the handoff → **the DT is
  structurally valid and the DT-table size fixups were correct**;
* after `switch_root` the console is silent for the full 300s (`DONE rc=4`), where the same
  p20 image answered in ~80s the previous boot.

Only p22 differed, so the GPU node caused it. Likely mechanism: panfrost probes, attaches the
three MFG power domains with `DL_FLAG_RPM_ACTIVE` and enables BG3D, and the SoC wedges on a
multimedia clock/power access the vendor kernel sequences differently (usually via SMI/LARB).
The OPP + `mali-supply` devfreq path is a secondary suspect. Not narrowed — the console was
dead, so there is no dmesg from the hung boot.

### 3. Learned: where the DT actually lives in p22 (reusable)

```
page 0        VNDROOT header v3
0x1000        vendor ramdisk (gzip, consumes 4,043,039 B, ends 0x3dc11f)
0x3dd000      Android DT table — magic 0xd7b7ab1e, 1 entry (header 32 + entry 32)
0x3dd040      the FDT itself
```

`total_size (190,244) = 32 + 32 + 190,180`, FDT at `dtb_offset = 64`, and the vendor_boot
header mirrors the table total_size at **offset 0x834**. ~12.5 MB of zero padding follows the
DTB, so growth is free. This is how the DTB was edited and re-inserted without touching the
vendor ramdisk.

## KERNEL TREE STATE — read before any rebuild

`linux/upstream` is NOT clean, and some of the drift is **misleading**:

```
 M drivers/base/dd.c
 M drivers/firmware/Makefile
 M drivers/gpu/drm/panfrost/panfrost_device.c      <- only a kmsg-dump DEBUG probe
 M drivers/usb/gadget/legacy/serial.c
 M drivers/usb/mtu3/mtu3.h
 M include/linux/device/driver.h
?? arch/arm64/boot/dts/mediatek/mt8188-amazon-sunstone.dts   (251 lines, NO Makefile entry, never built)
?? drivers/firmware/sunstone-{kmsg-cache,led,splash}.c
?? drivers/firmware/Makefile.bak
?? drivers/gpu/drm/panfrost/panfrost_{device,drv}.c.{orig,rej}   <- REJECTED sunstone GPU patch
?? drivers/usb/gadget/function/u_serial.c.{bak-0049-revert,rej}
?? drivers/usb/gadget/legacy/serial.c.orig
```

Two consequences:

1. **`panfrost_device.c` carries only a debug probe** — the sunstone GPU support is NOT
   applied; only the kmsg-dump instrumentation is. See section B: the real support lives in
   the `.rej` files and was rejected.
2. **A rebuild from this tree will not reproduce kernel A byte-for-byte.** Kernel A is
   preserved as `linux/boot-ourkern-min.img` (sha `c620376ae6cac80a`) precisely for that
   reason, and all current work patches THAT binary. Any move to a source build must first
   reconcile this drift (and the corrupt sunstone patch series).

Other `*.rej`/`*.orig`/`*.bak*` files exist for the USB gadget too; the running kernel works,
so treat them as un-reconciled history rather than as pending work.

**Prefer the boot.img over p22 for staging GPU work.** `boot.img` and `vendor_boot.img` are
both untied images (no AVB footer, no vbmeta), so either can be flashed directly — and p20
boot.img is the smaller, faster, already-iterated-on path (15 MB vs 16 MB), while keeping the
stock DT in p22 untouched. Flashing `PART=boot IMG=…` is lower-risk than editing vendor_boot.

## TOOLING BUILT THIS SESSION

| file | purpose | verify harness |
|---|---|---|
| `linux/mkboot-A-patched.sh` | kernel A + table of same-length compat retargets (incl. i2c) | `docs/lab/harness/hermes-verify-patched.sh` (27/0) |
| `docs/lab/mk-p22-gpu-dt.sh` | rebuild p22 with the GPU DT node | `docs/lab/harness/hermes-verify-p22-gpu.sh` (33/0) |
| `docs/lab/flash-A-hybrid.sh` | now has **`PART=`** override (default `boot`) for vendor_boot/dtbo flashes | `docs/lab/harness/hermes-verify-handoff.sh` (16/0) |
| `docs/lab/dtb/work/p22-gpu-fixed.{dts,dtb,img}` | the GPU DT artifacts (img = the one that hangs) | — |

Harnesses are **persisted in the repo** (`docs/lab/harness/`) rather than left in `/tmp`, so
the evidence survives a reboot. All four were re-run from that path and pass. Note
`hermes-verify-drm.sh` covers the superseded one-byte `mmsys_dev_num` build and is kept only
as historical evidence — the conclusion there is that the patch was inert.

The flash script's three historical false-failure bugs are all fixed: wrong partition
(p24 vs p26), a vacuous grep over the accumulated capture, and a too-short wait for the rootfs
getty (which appears ~2–3 min after handoff; budget is now `HANDSHAKE_WAIT`, default 300s).
**`rc=4` now means something real** — verified 16/0 plus a mutation control.

## NEXT STEPS, IN RECOMMENDED ORDER

### A. Touch (recommended next — cheaper, no boot risk if staged)

The transport is now proven, so this is the natural follow-on. The touch controller is
HID-over-I2C on i2c0. Two DT changes are needed, both in **p10 (dtbo entries 2 and 3)**:

1. `compatible = "i2c-hid-of-nvt-ts"` → **`"hid-over-i2c"`**. The generic driver
   (`i2c-hid-of.c`, the only entry in that file) reads `hid-descr-addr`, which this node
   already has. The vendor-specific entries in `i2c-hid-of-elan.c` (`elan,ekth6a12nay`,
   `focaltech,ft8112`, `ilitek,ili2901`) all hardcode `hid_descriptor_address = 0x0001` and
   `main_supply_name = "vcc33"`, so they are NOT valid rename targets. (The tree's
   `novatek-nvt-ts.c` is a different protocol and is not enabled.)
2. Add **`interrupts-extended = <&pio 6 IRQ_TYPE_LEVEL_LOW>`** (derived from the node's
   `irq-gpios = <&pio 6 0>`). `i2c_hid_probe` calls `i2c_hid_init_irq()` unconditionally
   (`i2c-hid-core.c:1297`) and `request_threaded_irq(client->irq, …)` fails when irq is 0.

**Open unknown:** the chip's reset is GPIO 5 and is referenced by BOTH the touch node
(`novatek,reset-gpio`) and the panel node (`ctp-rst-gpios`), so it is normally released by the
panel driver — which does not exist. Expect to need a manual GPIO release, and accept that
touch may not come up until the panel driver does.

Prereq already done: **p10 is dumped and verified** (`/root/backup/dtbo-p10-orig.img` on p26,
sha `fa904a75…`, identical to `docs/lab/undo-kit/dtbo.img`).

### B. GPU retry — the cause of the hang is now KNOWN (found after the fact)

**Read the `.rej` files before designing anything here.** A previous session had already
worked the GPU problem out, and its patch hunks were rejected, leaving the design intent
behind as leftover files in the tree:

```
linux/upstream/drivers/gpu/drm/panfrost/panfrost_device.c.rej
linux/upstream/drivers/gpu/drm/panfrost/panfrost_drv.c.rej
```

They contain the diagnosis the hung boot could not give us:

* **Fire OS gpuinfo reports "Mali-G57 2 cores r0p0 0x9093"** — this is a **2-core** SKU,
  but the vendor's gpufreq lists **three** domains (MFG2/3/4).
* **`MFG4 get_sync` times out (`-110`).** So attaching the third domain hangs.

That is exactly what my DT edit did: I attached MFG2+MFG3+MFG4. panfrost's probe waits for
the third domain to come up, it never does, and the boot wedges. `devm_clk_get(dev,NULL)` plus
`DL_FLAG_RPM_ACTIVE` on the domains then compounded it.

The rejected design also shows the correct shape, which is **not** DT-only:

```
static const struct panfrost_compatible amazon_sunstone_mali_data = {
        .num_supplies = 0,            // no regulator at all on sunstone
        .supply_names = NULL,
        .num_pm_domains = 2,          // TWO, not three
        .pm_domain_names = mediatek_pm_domains,
        .clk_from_mfgcfg = true,      // clock comes from mfgcfg (matches the DT clock)
        .pm_from_gpufreq = true,      // power delegated to the vendor gpufreq path
};
```

plus a `sunstone_add_pd_names()` helper that copies gpufreq's power-domains onto the mali node,
and a truncation of the node's `power-domains` property to 2 entries
(`keep_bytes = 2 * 2 * sizeof(__be32)`).

So GPU needs **a DT edit AND a kernel patch** (the `clk_from_mfgcfg` / `pm_from_gpufreq` flags
must be added to `struct panfrost_compatible` and honoured in the driver). That means the
kernel build path — the same prerequisite as the panel driver.

Revised retry plan:

1. DT: `power-domains = <MFG2, MFG3>` only (2 entries), `power-domain-names = "core0","core1"`,
   and **no** `mali-supply` (`num_supplies = 0`).
2. Kernel: add the two flags + `amazon_sunstone_mali_data` + the pd-names helper, per the
   rejects above — i.e. re-apply that patch properly this time.
3. Keep the console observable; the hang gave no dmesg, and only the rejects explained it.

**Process lesson (the expensive one):** before designing a fix in this tree, check for
`*.rej` / `*.orig` / `*.bak*` leftovers — prior attempts already encode hard-won facts
(the 2-core SKU, the -110 on MFG4). I designed the GPU fix from scratch and walked into a
trap that was already documented on disk.

### C. Panel driver — the gate for BOTH the DRM card and the picture

Unchanged from `CHECKPOINT-20260911-0100-graphics.md`. The decisive finding there stands and
is worth re-reading: `component_add` for the DSI host lives in `mtk_dsi_host_attach`
(`mtk_dsi.c:1012`), which a **panel driver** calls — so no panel driver means no DSI
component, no component aggregate, no `mtk_drm_bind`, and therefore **no DRM card at all, for
any value of `mmsys_dev_num` and for any display-block compatible fix**. Both the card and the
picture hang on this one piece of source work, and it needs the kernel build path (the
corrupt sunstone patch series has to be regenerated against v7.2.3 first).

## GUARDRAILS (unchanged, still binding)

* Never write p3/p4 (TEE), p5 (metadata), or lk/preloader.
* `dd` to raw block devices is blocked by policy — device writes go through fastboot/TWRP.
* Fire OS restore order if ever needed: raw p26 first (TWRP), then `boot.img`.
* Console hygiene: read BOUNDED (unbounded output wedges the shell into `>`), one reader on
  ttyGS0 at a time, reboot via `sync; echo b > /proc/sysrq-trigger`.
* Builders must fail loudly — verified: a missing/wrong-length patch target refuses to build
  rather than shipping a half-patched kernel.
* Recoverability holds throughout: `undo-kit/{vendor_boot,dtbo,boot,…}.img` are all verified
  pristine copies, and fastboot lives in LK/preloader, so a bad vendor_boot or dtbo cannot cost
  the bootloader.
