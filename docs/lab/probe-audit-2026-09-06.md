# Host probe audit — 2026-09-06

No device flash. Failsafes unchanged: recovery-only isolation, TWRP restore, never `lk` / `preloader` / `tee*` / `vendor_boot` / untested `boot`, never `oem mem read/write`.

Why §66–§68 saw **no `mmcblk0` and no UDC** even though `late_initcall` ran and a sync deferred-probe flush **returned**.

## Nodes exist; base tree has them off

Vendor `vendor_boot` FDT (`docs/lab/sunstone-extract/dtb/vendor_boot-fdt0-off3dd040.dtb.dts`):

| Node | Compatible | Base `status` |
|---|---|---|
| `mmc@11230000` (alias `mmc0`) | `mediatek,mt8195-mmc` | **disabled** |
| `usb@112b1000` (alias `ssusb`) | `mediatek,mt8188-mtu3`, `mediatek,mtu3` | **disabled** |
| `usb-phy0@11e30000` (`u3phy0`) | `mediatek,mt8188-tphy`, `mediatek,generic-tphy-v2` | **disabled** |
| `serial@11001100` (`uart0`) | `mediatek,mt6577-uart` | (overlay enables) |

dtbo3 **does** turn them on (this unit `ro.boot.dtbo_idx=3`, recovery uses the same overlay):

- `fragment@45` → `mmc0`: `status = "okay"`, `vmmc`/`vqmmc` = mt6359 VEMC/VUFS, pinctrl default/uhs, HS400.
- `fragment@75` → `ssusb`: `status = "okay"`, `dr_mode = "otg"`, `usb-role-switch`, `vusb33` = mt6359 VUSB.
- `fragment@83` → `u3phy0`.
- `fragment@85` → `uart0`: `status = "okay"`, pinctrl `uart0_pin`.

So Linux should instantiate the devices. An empty deferred list is **not** “the nodes are missing.” They either never match, defer then fail the retry, or probe and fail without leaving a disk/UDC.

## Our Image vs that DTB

Binds are present: `0004` `mediatek,mt8195-mmc`; `0003` `mediatek,mt8188-tphy` as v2; mtu3 fallback `mediatek,mtu3`. `CONFIG_PINCTRL_MT8188=y`, `CONFIG_COMMON_CLK_MT8188=y`, `CONFIG_MMC_MTK=y`, `CONFIG_USB_MTU3=y`.

**No MT6359 / pwrap / SPMI in `linux/sunstone.config`.** Overlay still names those regulators. `0004` already treats `mmc_regulator_get_supply` failure as non-fatal (including `-EPROBE_DEFER`). `0001` drops `vusb33` on `IS_ERR` and forces ssusb0 `dr_mode` peripheral so it skips the OTG `vbus` / role-switch get.

What **still returns `-EPROBE_DEFER`** (retry needs a workqueue we do not have, unless §68’s sync flush runs it):

| Path | File |
|---|---|
| MMC `devm_clk_bulk_get_optional` | `0004` still `return -EPROBE_DEFER` |
| MMC `devm_pinctrl_get` | `0004` still `return -EPROBE_DEFER` |
| mtu3 `devm_of_phy_get_by_index` | `0001` still `return -EPROBE_DEFER` |

§68 flush returned in ~0 extra seconds (kaeru still 95s) and cache/gadget still missing. That fits: **retry ran and the get() still deferred** (provider never bound), or **the pending list was empty** (probe never started). USB-time N-count would tell those apart. It does not need another WDT theory.

tphy `ref` clock in Amazon DT is topckgen index **0xD6 (214)**; mainline `CLK_TOP_NR_CLK` is 205. `0003` already warns and continues on that clk get.

## UART (console gate, not a flash)

Fire OS dmesg: `11001100.serial: ttyS0` at 115200, `mediatek,mt6577-uart`. dtbo3 `uart0_pin` pinmux `<0x1F01 0x2001>` (SoC GPIO 31/32, function 1). **Board pads are not in this tree.** Do not put 3.3V on those balls. Typical MTK AP UART is 1.8V. No `stdout-path` on the vendor chosen; our slim cmdline is `console=tty0` from DTB, not `ttyS0`.

## Failsafes (unchanged)

- Isolation is still **`fastboot flash recovery` only**, then TWRP restore.
- Do not flash `lk`, `preloader`, `tee*`, `boot0`, `vendor_boot`, untested `boot`.
- Do not `oem mem read/write`, `ultraflash`, `relock`.
- Do not treat a black screen as kernel proof.
- Do not enable UART by guessing pads.

## If we flash again (recovery only)

One variable, still TWRP restore: either (a) USB-time **pending-list length**, or (b) stop returning `-EPROBE_DEFER` from the three paths above (warn + continue, same as vmmc). Not both in one Image. Not a new SMP token. Not `vendor_boot`.
