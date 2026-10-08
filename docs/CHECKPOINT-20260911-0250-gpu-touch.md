# CHECKPOINT — 2026-09-11 02:50 (GPU + touch survey)

Follows `CHECKPOINT-20260911-0100-graphics.md`. That one ends with: the panel driver is the
gate for the DRM card AND the picture. This one is about the other two devices the user
asked for — the GPU and the touchscreen — and finds both are the *same* defect class, but
this time the fix is **DT surgery, not a kernel rebuild**.

## i2c — FIXED (kernel-side byte swap), flash armed

**VERIFIED ON HARDWARE (2026-09-11 02:53, image `51c43146…`).** Before/after:

```
BEFORE                                  AFTER
(i2c-mt65xx …: cannot get main clock)   /dev/i2c-0 … /dev/i2c-6            all 7 buses
(no adapters)                           /sys/bus/i2c/devices/: 0-0001 0-0038 0-0041 …
                                       11283000.syscon -> clk-mt8188-imp_iic_wrap
                                       (no "cannot get main clock" anywhere)
```

The touch SKUs (`nt36523n@1`, `ilitek@41`, `focaltech_Touch@38`) now instantiate on the bus.
This unblocks far more than touch — every i2c client on the device (sensors, charger, etc.).

Every i2c bus was failing:

```
i2c-mt65xx 11e01000.i2c: cannot get main clock     (and 11ec0000, 11ec1000)
platform 11280000.i2c: deferred probe pending      (i2c0 = the touch bus, +6 siblings)
```

Cause — **hyphens vs underscores**, exactly like everything else on this device. The tree's
clock driver (`drivers/clk/mediatek/clk-mt8188-imp_iic_wrap.c`) declares:

```
{ .compatible = "mediatek,mt8188-imp-iic-wrap-c", ... }    <- hyphens
```

while Amazon's DT says:

```
syscon@11283000 { compatible = "mediatek,mt8188-imp_iic_wrap_c"; ... }   <- underscores
```

So the IIC-wrap clock gate never bound, i2c's `devm_clk_get(dev, "main")` could not resolve,
and every bus died. `CONFIG_COMMON_CLK_MT8188_IMP_IIC_WRAP=y`, so the driver is present —
only the name is wrong.

Fix: rename the three driver-table entries to the underscore form. All three pairs are the
**same length** (30/30/31), one occurrence each, 3 differing bytes per site = 9 bytes.
Verified: exactly 1 occurrence per string, target not already present, 9 bytes changed.

## GPU — panfrost DOES support this GPU, but the node needs DT surgery

Good news, verified in-tree: `drivers/gpu/drm/panfrost/panfrost_gpu.c:242` has an explicit
**`/* MediaTek MT8188 Mali-G57 MC3 */`** case, and panfrost's table contains
`"mediatek,mt8188-mali"`. `CONFIG_DRM_PANFROST=y`. And panfrost has **never probed**
(`dmesg | grep -icE "panfrost|mali"` = **0**), because Amazon's node says:

```
mali@13000000 {
    compatible = "mediatek,mali", "arm,mali-valhall";
    reg = <0x0 0x13000000 0x0 0x4000>;
    interrupts = <...5 entries...>;
    interrupt-names = "GPU", "MMU", "JOB", "EVENT", "PWR";
    operating-points-v2 = <0x5D>;
    ged-supply = <0x5E>;
}
```

`"mediatek,mali"` matches nothing, and panfrost has no `arm,mali-valhall` entry (mainline
uses `arm,mali-valhall-jm` on top of the mediatek name). So the compatible is wrong.

**But it is not only the compatible.** panfrost *requires* a clock:

```
drivers/gpu/drm/panfrost/panfrost_device.c:45
        pfdev->clock = devm_clk_get(pfdev->base.dev, NULL);     <- not _optional
```

Amazon's node has **no `clocks` and no `power-domains` at all**. So even with the right
compatible, probe fails at clock acquisition. Also panfrost looks up IRQs by name and wants
lowercase `job`/`mmu`/`gpu`, while the vendor node has uppercase `GPU`/`MMU`/`JOB`.

Mainline's own `mt8188.dtsi` supplies exactly the missing pieces, so the DT edit is
mechanical — copy these onto the vendor node:

```
compatible = "mediatek,mt8188-mali", "arm,mali-valhall-jm";
clocks = <&mfgcfg CLK_MFGCFG_BG3D>;
interrupts = <GIC_SPI 383 ...>, <GIC_SPI 382 ...>, <GIC_SPI 381 ...>;
interrupt-names = "job", "mmu", "gpu";
power-domains = <&spm MT8188_POWER_DOMAIN_MFG2>, <...MFG3>, <...MFG4>;
power-domain-names = "core0", "core1", "core2";
nvmem-cells = <&gpu_speedbin>; nvmem-cell-names = "speed-bin";
```

The vendor DT already has an `mfgcfg` node (`/syscon@13fbf000`) and the SPM/power-controller
(`10006000.syscon/power-controller`), so both phandles are available. The GPU node lives in
the **base DT = p22 (vendor_boot)**.

### BUILT AND VERIFIED — `docs/lab/dtb/work/p22-gpu-fixed.img`, sha `418f6086…`

**Correction to an earlier claim in this file:** panfrost DOES have `"arm,mali-valhall-jm"`
(`panfrost_drv.c:1173`) — a first-pass regex missed the hyphenated suffix. So the compatible
swap is a pure DT edit, no driver work.

The builder is `docs/lab/mk-p22-gpu-dt.sh`. Where the DT actually lives in p22 (measured):

```
page 0        VNDRBOOT header v3
0x1000        vendor ramdisk (gzip, consumes 4,043,039 B, ends 0x3dc11f)
0x3dd000      Android DT table — magic 0xd7b7ab1e, 1 entry
0x3dd040      the FDT itself
```

The table is the key that unlocked this: `total_size (190,244) = header 32 + entry 32 +
dtb 190,180`, and the FDT sits at entry `dtb_offset = 64`. The vendor_boot header mirrors the
table's total_size at **offset 0x834**. Growing the DTB therefore means fixing up exactly
three u32s; there is ~12.5 MB of zero padding after the DTB, so growth is free.

Result: FDT 190,180 → 190,327 (+147 B); table total_size and the 0x834 mirror → 190,391.

`__symbols__` is deliberately **preserved** — the p10 overlays resolve their targets through
`__fixups__` against the base tree's `__symbols__`, so removing it would break overlay
application.

### The decisive proof: decompiled-tree diff

Verification decompiled both DTBs and diffed them. The **only** difference in a 7,125-line
tree is the GPU node:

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

Node count unchanged (1332). The three requirements that made this non-trivial, all read out
of the driver:

* `panfrost_device.c:45  devm_clk_get(dev, NULL)` — **not** `_optional`, so `clocks` is mandatory.
* `mediatek_mt8188_data.num_pm_domains = 3` → `panfrost_pm_domain_init` requires **exactly 3**
  (`-EINVAL` otherwise) and attaches them **by name** from
  `mediatek_pm_domains[] = {"core0","core1","core2",...}`.
* `panfrost_regulator_init` gets a supply named **"mali"**; every upstream board sets
  `mali-supply`. Supplied even though panfrost skips regulator init when an OPP table is
  added ("OPP will handle regulators"), so either path is covered.

Also verified: the genpd provider and all five MFG domains are live on the device
(`/sys/kernel/debug/pm_genpd/` lists mfg0–mfg4), mfgcfg is bound, and `buck_vgpu11` is a
registered mt6359 regulator — so no dependency of this edit is missing.

Ad-hoc harness `/tmp/hermes-verify-p22-gpu.sh`: **33/0**, including three mutation controls
(non-pristine source, corrupt table magic, wrong dtb_offset — all refused, no image written),
a byte-level assertion that nothing outside the DT region changed, that the vendor ramdisk
region is byte-identical, and that `__symbols__` survives.

**Flash armed** as `PART=vendor_boot IMG=…/p22-gpu-fixed.img` (`proc_c457e05f50f7`, 03:10).
Flashing p22 does **not** require re-flashing p20 — the i2c/display kernel fixes stay in p20.

### Caveat

Expect panfrost to *probe and bind*, and a render node to appear. Do not expect anything on
screen: there is still no panel driver, so there is no display pipe and no card for the
display side. GPU and display are now separate problems.

### RESULT ON HARDWARE: the GPU DT edit HANGS THE BOOT — reverted

Flashed `PART=vendor_boot IMG=docs/lab/dtb/work/p22-gpu-fixed.img` (sha `418f6086…`) at
03:13:10, flash rc=0. Outcome:

* the kernel **did** boot and **did** parse our edited DT — the gadget came up at t=27s, the
  initramfs found p26 and printed the handoff banner. eMMC works, so the DT is structurally
  valid and the DT-table size fixups were correct;
* but after `switch_root` the **rootfs never came up**. The console stayed silent for the
  full 300s budget (`DONE rc=4`), where the previous boot with the SAME p20 image answered
  in ~80s.

The only delta between those two boots was p22, so the GPU node change caused it.

**CAUSE FOUND AFTER THE FACT (and it was already on disk).** The tree contains rejected hunks
from an earlier attempt at sunstone GPU support —
`linux/upstream/drivers/gpu/drm/panfrost/panfrost_{device,drv}.c.rej` — and they carry the
diagnosis this hung boot could not:

* Fire OS gpuinfo says **"Mali-G57 2 cores r0p0 0x9093"** → a **2-core** SKU;
* the vendor's gpufreq lists **three** domains (MFG2/3/4), and **`MFG4 get_sync` times out
  (`-110`)**.

My edit attached MFG2+MFG3+MFG4, so panfrost's probe waited on a power domain that never comes
up and the boot wedged. The rejects also show the intended shape: `num_supplies = 0` (no
`mali-supply`), `num_pm_domains = 2`, `clk_from_mfgcfg = true`, `pm_from_gpufreq = true`, plus a
helper copying gpufreq's power-domains onto the mali node and truncating the property to 2
entries. So the GPU needs a DT edit **and** a kernel patch, not DT alone — and the retry plan is
in `CHECKPOINT-20260911-0325-resume.md`, section B.

Older speculation kept for the record: I had guessed an SMI/LARB sequencing wedge or the OPP +
`mali-supply` devfreq path. The `mali-supply` part was wrong (`num_supplies = 0` on this SKU) —
another reason to read the rejects first.

**Reverted** by flashing the pristine p22 (`docs/lab/undo-kit/vendor_boot.img`,
sha `01b3daa9…`) — the same image verified against the undo-kit record, watcher
`proc_57b628e26430`, armed 03:23:28.

Lesson for any retry: the GPU cannot be enabled by "adding the properties mainline has" in one
shot. It needs a staged approach with a way to see the hang (console or kmsg dump), and the
CONSERVATIVE variant to try first is `compatible` + `clocks` + `power-domains` only —
omitting `operating-points-v2`/`nvmem-cells`/`mali-supply` so no devfreq/regulator path runs.
It is also worth checking whether the SMI/LARB nodes need enabling alongside the GPU.

## Touch — the i2c blocker is fixed, but two DT changes remain

The touch controller is on i2c0 and is a **HID-over-I2C** device. Live DT
(`/proc/device-tree/i2c@11280000/nt36523n@1`):

```
compatible = "i2c-hid-of-nvt-ts"      <- Novatek vendor name, matches no driver
hid-descr-addr = <0x0>
irq-gpios = <&pio 6 0>                <- vendor property, NOT `interrupts`
novatek,reset-gpio = <&pio 5 0>
post-power-on-delay-ms = <0x32>
```
(and the parent bus `/proc/device-tree/i2c@11280000`: `status = "okay"`, `interrupts`
present, plus two other touch SKUs — `ilitek@41`, `focaltech_Touch@38` — as siblings)

Two blockers, both DT:

1. **compatible.** `i2c-hid-of.c` here has exactly one generic entry,
   `{ .compatible = "hid-over-i2c" }`, which reads `hid-descr-addr` from DT — the right
   driver for this part. The vendor-specific entries live in `i2c-hid-of-elan.c`
   (`elan,ekth6a12nay`, `focaltech,ft8112`, `ilitek,ili2901`) and are **not** usable as a
   rename target: all three carry chip data hardcoding `hid_descriptor_address = 0x0001`
   and `main_supply_name = "vcc33"`, whereas this panel's DT says `hid-descr-addr = <0x0>`.
   So the DT's compatible must become `hid-over-i2c` — a DT change, not a kernel swap.
   (Also checked: the tree's `novatek-nvt-ts.c` is a *different protocol* — its compatibles
   are `novatek,nt11205-ts` / `novatek,nt36672a-ts` — and
   `CONFIG_TOUCHSCREEN_NOVATEK_NVT_TS` is not set anyway.)

2. **IRQ.** The node has no `interrupts`, only the vendor `irq-gpios`. `i2c_hid_probe`
   calls `i2c_hid_init_irq(client)` **unconditionally**
   (`i2c-hid-core.c:1297`), and that calls
   `request_threaded_irq(client->irq, ...)` — with `client->irq == 0` this fails, so probe
   would fail even with the right compatible. The DT needs
   `interrupts-extended = <&pio 6 IRQ_TYPE_LEVEL_LOW>` (derived from `irq-gpios = <&pio 6 0>`).

The touch nodes live in the **dtbo = p10**.

## The important structural conclusion: no kernel rebuild needed for GPU or touch

Unlike the panel (which needs a new driver, hence a source build), the GPU and touch fixes
are **device-tree only**. And that path exists without the kernel build path, because:

* `dtc` is installed on the host (`/usr/bin/dtc`);
* the vendor DT is already decompiled on the host
  (`docs/lab/dtb/vendor_boot-fdt0-off3dd040.dtb.dts`, and the dtbo overlays), and a
  decompiled `.dts` is a complete flattened tree — it recompiles standalone, no `#include`s;
* a DTB rebuilt with `dtc` gets a freshly generated string table, so string **lengths may
  change freely** — the same-length constraint only applies to in-place kernel patching;
* `fastboot flash vendor_boot <img>` is available on the sanctioned fastboot channel, and
  p22 has a **verified pristine backup** (`/root/backup/vendor_boot-p22-orig.img` on p26,
  sha256 `01b3daa9…`, matching the undo-kit record), so a bad vendor_boot is recoverable.

### Risk notes for that route

* **p22 (vendor_boot)** — restorable: pristine copy verified, and fastboot lives in
  LK/preloader, independent of vendor_boot, so a non-booting DTB does not cost us fastboot.
* **p10 (dtbo)** — **NOT backed up yet.** It must be dumped first (it is where the touch
  nodes and the panel nodes live). Reading it was fine; writing it should not happen before
  a dump exists.
* The GPU edit also touches which power domains get attached; with `pd_ignore_unused` and
  `clk_ignore_unused` on the cmdline, a partially-configured GPU is more likely to hang than
  to fail cleanly, so it is the riskier of the two edits.

## Where things stand

| target | blocker | fix type | status |
|---|---|---|---|
| i2c (all 7 buses) | imp_iic_wrap hyphens vs underscores | kernel byte swap | built + verified, flash armed |
| GPU (panfrost) | compatible + missing clocks/power-domains/IRQ names | **DT (p22)** | properties known from mainline mt8188.dtsi |
| touch | compatible → `hid-over-i2c` + add `interrupts` | **DT (p10)** | both changes identified |
| panel / DRM card | no panel driver exists | source build | unchanged; needs the build path |

So: the i2c fix is in flight; GPU and touch are both reachable **without** a kernel rebuild,
via a DT rebuild + `fastboot flash` — but that is DT surgery on vendor partitions, and p10
must be dumped before anything writes to it.
