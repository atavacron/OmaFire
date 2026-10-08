# Sunstone DT extract — 2026-09-05

Pulled from stock dumps with `tools/extract-dtbs.py` (Python `fdt`, no `dtc` on PATH). Live kernel used `ro.boot.dtbo_idx=3`.

| Source | What |
|---|---|
| `boot.img` | No embedded FDT (Android v3/v4: DTB lives in vendor_boot) |
| `vendor_boot.img` | Base SoC tree `model = "MT8188"` |
| `dtbo.img` | 4 overlays (id 0–3). **Use dtbo3** for this unit |

## Memory

Vendor `memory` node: `reg = <0x0 0x40000000 0x0 0x3E605000>` (~998 MiB at 1 GiB). That is **not** the full 4 GB SKU. Fire OS `MemTotal` was 3809832 kB (~3.63 GiB). LK/mblock fills the rest. Do not size the mainline DTS from this node alone.

`reserved-memory` (must not map in Linux):

| Node | Notes |
|---|---|
| `aee_debug_kinfo-reserve` | `no-map` at `0x5FCA0000` size 64 KiB |
| `wifi-reserved-memory` | reusable 5 MiB, alloc in `0x1_30000000+` |
| `reserve-memory-sspm_share` | `no-map` 1.06 MiB |
| `secure-wfd-reserved-memory` | 80 MiB at `0xC0000000` |
| `secure-svp-reserved-memory` | 116 MiB at `0x1_38800000` |

Also present: `mediatek,mtee`, `linaro,optee-tz` (compat string only — still Amazon M-TEE). Leave TEE unused.

## Display (WUXGA, three possible panels)

All four DTBOs list three MIPI-DSI video-mode WUXGA panels (SKU stuffing). GPIOs shared (enable, LED, AVDD/AVEE, CTP reset):

- `panel,ft8205_wuxga_dsi_vdo`
- `panel,nt36523b_wuxga_dsi_vdo`
- `panel,ili9882t_wuxga_dsi_vdo`

Controller: `mediatek,mt8188-dsi` (`disp_dsi0@1c008000`). Base `chosen` still has a leftover LCM name `nt35595_fhd_dsi_cmd_truly_nt50358_drv` and simple-fb at `0x7E020000` — **do not trust that as the Amazon panel**. Need `dmesg` on Fire OS to see which of the three actually bound.

## Touch (I2C HID, also SKU-stuffed)

On dtbo2 and **dtbo3** (this unit):

| Node | Compatible | Addr |
|---|---|---|
| `ilitek@41` | `ilitek_hid-over-i2c` | 0x41 |
| `focaltech_Touch@38` | `focal_hid-over-i2c` | 0x38 |
| `nt36523n@1` | `i2c-hid-of-nvt-ts` (pen-support) | 0x1 |

IRQ GPIO 6, reset GPIO 5 (same as panel CTP reset). Mainline will want `hid-over-i2c` / `i2c-hid-of` once the right chip ACKs.

## Other board bits

- Wi-Fi: `mediatek,mediatek_wifi_ctrl` + `mediatek,connsys_pwr_ctrl` + `wifi-pwrseq`. Firmware path in bootargs: `/vendor/firmware`.
- UART: `serial@11001100` … `@11001400` (`mediatek,mt6577-uart`). aliases `uart0`–`uart3`. No `stdout-path`.
- Type-C: Richtek TCPC VID `0x29CF` / HUSB311 `0x2E99`. Dual-role is vendor `ssusb` = `usb@112b1000` (mainline `ssusb0` + `u3phy0` USB2-only). `ssusb1` is pogo. Mainline first pass: `ssusb0` `dr_mode = "peripheral"` (no TCPC).
- Hall: `will,hall-wh2509f` (screen + keyboard).
- Fingerprint: `mediatek,goodix-fp` (expect dead on mainline; TEE).
- Voice DSP: `dspg,dbmd4-spi`, firmware `dsp_sunstone.bin`.
- Bootargs: `console=tty0` `androidboot.hardware=mt8188` `firmware_class.path=/vendor/firmware` `maxcpus=8`.

## Live bind (dmesg 2026-09-05, this unit)

- Panel: **`nt36523b_wuxga_dsi_vdo` / `nt36523n tg inx`** (Innolux). `ft8205` and `ili9882t` drivers saw vendor id 0 and exited.
- Touch: **Novatek I2C-HID** `i2c-hid-of-nvt-ts` `0603:6E0C` at `i2c-0` `0-0001`, FW `novatek_ts_fw_hid_inx.bin`.
- Wi-Fi: **MT7902** on `mmc2`.

Firmware tree: `docs/lab/firmware/` (not for redistribution).

## Next for the port

1. `adb shell dmesg` on Fire OS: which panel/touch actually probed.
2. Pull `/vendor/firmware` (Wi-Fi/BT/conn).
3. Skeleton `mt8188-amazon-sunstone.dts` `#include` SoC dtsi, copy reserved-memory, pick one panel after dmesg.
