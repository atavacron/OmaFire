# Amazon USB clock map — 2026-09-06

Host-only. No flash. Failsafes unchanged: recovery-only isolation, TWRP restore, never `lk` / `preloader` / `tee*` / `vendor_boot` / untested `boot`, never `oem mem write`.

Why 7.2.3 `clk_bulk_get` on `usb@112b1000` fails the **whole** set (including good `pericfg_ao` clocks), while Amazon 5.10 on the same `vendor_boot` FDT binds `mtu3` + `mtk-tphy` and pulls D+ (§80).

## Sources

| What | Path |
|---|---|
| Working 5.10 dmesg | `docs/lab/dmesg-amazon510-twrprd-2026-09-06.txt` |
| Vendor FDT (decompiled) | `docs/lab/sunstone-extract/vendor-base.dts` |
| Mainline names | `linux/upstream/include/dt-bindings/clock/mediatek,mt8188-clk.h` |
| Mainline ssusb0 | `linux/upstream/arch/arm64/boot/dts/mediatek/mt8188.dtsi` (`usb@112b1000`) |
| Mainline TOP1 gates | `linux/upstream/drivers/clk/mediatek/clk-mt8188-topckgen.c` `GATE_TOP1` |
| Amazon clk names | `clk-mt8188.ko` strings (`ssusb_p2_ref`, `ssusb_phy_p2_ref`, …) — same names, different indices |

Phandles in the decompile: `0x17` = `topckgen`, `0x31` = `pericfg_ao`, `0x46` = `apmixedsys`.

## Working 5.10 (same DT)

Ring starts ~10s (probe already done). No `failed to get` / `clocks missing`. At **13.3–13.67s**:

- `mtu3 112b1000.usb`
- `mtk-tphy usb-phy0@11e30000`
- `gadget (high-speed) pullup D+`

Amazon’s 5.10 `clk-mt8188` provider **accepts** vendor indices `0xD5` / `0xD6`. Mainline 7.2.3 `CLK_TOP_NR_CLK` is **205** (valid 0–204), so those indices are `-EINVAL` and `devm_clk_bulk_get_optional` fails the bulk.

## Type-C (`ssusb` / `usb@112b1000` / `usb-phy0`) — the isolation port

Vendor clocks:

```
clocks = <pericfg_ao 5>, <topckgen 0xD5>, <pericfg_ao 6>, <topckgen 0x81>;
clock-names = "sys_ck", "ref_ck", "mcu_ck", "dma_ck";
assigned-clocks = <topckgen 0x2B>;          /* 43 */
assigned-clock-parents = <topckgen 0x79>;   /* 121 */
```

tphy `usb2-phy0@11e30000`:

```
clocks = <topckgen 0xD6>, <apmixedsys 0xF>;
clock-names = "ref", "da_ref";
```

| Consumer | Amazon cell | Amazon idx | Mainline ID | Mainline name | Verdict |
|---|---|---|---|---|---|
| mtu3 `sys_ck` | pericfg_ao 5 | 5 | 5 | `CLK_PERI_AO_SSUSB_2P_BUS` | **same** |
| mtu3 `ref_ck` | topckgen `0xD5` | **213** | **201** | `CLK_TOP_SSUSB_TOP_P2_REF` (`ssusb_p2_ref`) | remap **213→201** |
| mtu3 `mcu_ck` | pericfg_ao 6 | 6 | 6 | `CLK_PERI_AO_SSUSB_2P_XHCI` | **same** |
| mtu3 `dma_ck` | topckgen `0x81` | 129 | 129 | `CLK_TOP_UNIVPLL_192M_D16` | Amazon extra; **not** a USB gate. Skip. Do not remap. |
| tphy `ref` | topckgen `0xD6` | **214** | **202** | `CLK_TOP_SSUSB_PHY_P2_REF` (`ssusb_phy_p2_ref`) | remap **214→202** |
| tphy `da_ref` | apmixedsys `0xF` | 15 | 15 | `CLK_APMIXED_PLL_SSUSB26M_EN` | **same** |

Mainline `ssusb0` has no `dma_ck`. Patch `0001` already swallows a failed bulk get and then NULLs **all** clocks, so the two good pericfg clocks never stay.

## Why +12

Trailing `GATE_TOP0` + `GATE_TOP1` in mainline are IDs 185–204. Amazon’s vendor FDT uses those same gates at **mainline + 12**. Mux/factor IDs 0–184 (USB muxes 41–46, `UNIVPLL_192M_D16` = 129) still match.

Corroboration (not Type-C, do not enable for isolation):

| Node | Amazon topckgen | Amazon idx | Mainline + 0 | Name |
|---|---|---|---|---|
| `usb1@11201000` `ref_ck` (pogo) | `0xD1` | 209 | 197 | `CLK_TOP_SSUSB_TOP_REF` |
| `usb2-phy1` `ref` (pogo) | `0xD2` | 210 | 198 | `CLK_TOP_SSUSB_PHY_REF` |
| `usb@112b1000` `ref_ck` (Type-C) | `0xD5` | 213 | 201 | `CLK_TOP_SSUSB_TOP_P2_REF` |
| `usb2-phy0` `ref` (Type-C) | `0xD6` | 214 | 202 | `CLK_TOP_SSUSB_PHY_P2_REF` |
| `usb2@112a1000` `ref_ck` | `0xD7` | 215 | 203 | `CLK_TOP_SSUSB_TOP_P3_REF` |
| `usb2-phy2` `ref` | `0xD8` | 216 | 204 | `CLK_TOP_SSUSB_PHY_P3_REF` |
| `pcie-phy` `ref` | `0xD0` | 208 | 196 | `CLK_TOP_CFGREG_F_PCIE_PHY_REF` |

Amazon `clk-mt8188.ko` has the same `ssusb_*_ref` strings as mainline `GATE_TOP1`. The provider is wider; the names did not change.

## assigned-clocks (muxes, unshifted)

| Node | Amazon assigned | Amazon parent | Mainline DTS assigned | Mainline DTS parent |
|---|---|---|---|---|
| Type-C mtu3 | 43 `CLK_TOP_USB_TOP_2P` | 121 `CLK_TOP_UNIVPLL_D6_D2` | 44 `CLK_TOP_SSUSB_XHCI_2P` | 118 `CLK_TOP_UNIVPLL_D5_D4` |
| Type-C xhci | 44 `CLK_TOP_SSUSB_XHCI_2P` | 121 | 43 `CLK_TOP_USB_TOP_2P` | 118 |

Amazon puts `USB_TOP_*` on the mtu3 node and `SSUSB_XHCI_*` on the xhci child; mainline DTS swaps that pairing. 5.10 works with Amazon’s pairing. Do **not** flash `vendor_boot` to rewrite it.

## What §78 / §79 actually skipped

`0001` `devm_clk_bulk_get_optional` warn+continue NULLs `sys_ck` **and** `mcu_ck` because one bad index (`ref_ck` 213) fails the bulk. `0003` already skips tphy clk 214 the same way. Swallowing the error does not enable the two clocks that **are** in range. `keep_bl_phy` then skipped `clk_bulk_prepare_enable` on an already-empty set.

## Next isolation (one variable, recovery-only, when asked)

Do **not** flash `vendor_boot`. Remap in the **mainline clock provider** so vendor indices resolve:

- `topckgen` 213 → `CLK_TOP_SSUSB_TOP_P2_REF` (201)
- `topckgen` 214 → `CLK_TOP_SSUSB_PHY_P2_REF` (202)

Optional same-class aliases (pogo / port3 / PCIe phy): 208→196, 209→197, 210→198, 215→203, 216→204.

Fallback if the provider is left alone: get mtu3 clocks **per name** so `sys_ck` / `mcu_ck` survive a missing `ref_ck`; skip `dma_ck`. That is a second variable — do not combine with the alias on the first try.

Do not stack another 7.2.3 swallow. Do not treat a black screen as proof. Success is still `0525:` / `1d6b:0104` or `SUNSTONE-KMSG`.

§82 flashed that alias (packed `0121333e…`). USB-dark then Fire OS bounce **336s**. No gadget, no cache kmsg. `keep_bl_phy` still skips enable.
