# Sunstone UART map — 2026-09-06

Host-only. No flash. Do not probe random pads. Do not put **3.3V** on these balls.

SoC UART0 is known. **Board test points are not.**

## What Fire OS already does

`docs/lab/dmesg-2026-09-05.txt`:

```
11001100.serial: ttyS0 at MMIO 0x11001100 (irq = 63, base_baud = 1625000) is a ST16650V2
printk: console [ttyS0] enabled
```

Cmdline on stock: `console=ttyS0,115200n8`. Compatible `mediatek,mt6577-uart`. dtbo3 turns the node on (`fragment@85`).

## Pinmux (SoC GPIO, not the tablet silk)

dtbo3 `uart0_pin` / `uart0_pins`:

```
pinmux = <0x1F01 0x2001>;
bias-pull-up;
```

MT8188 encoding is `MTK_PIN_NO(n) | func` = `(n << 8) | func`:

| Cell | GPIO | Func | Mainline name | Role |
|---|---|---|---|---|
| `0x1F01` | **31** | 1 | `PINMUX_GPIO31__FUNC_O_UTXD0` | UART0 **TX** |
| `0x2001` | **32** | 1 | `PINMUX_GPIO32__FUNC_I1_URXD0` | UART0 **RX** |

Same pairing as `mt8188-evb.dts` and `mt8188-geralt.dtsi`. Voltage class for MTK AP UART is **1.8V**.

## What this does *not* give

- Package ball / PCB test point / TP next to the Type-C or volume keys
- Confirmation that those GPIOs are brought out on Fire Max 11 (they are muxed; they may be buried)

Do not guess. A 1.8V USB-UART on GPIO 31/32 is only valid after a **board** photo or continuity to a marked pad.

## Isolation kernels

Slim Image cmdline has been `console=tty0` from DTB plus extras; Fire OS uses `ttyS0`. UART as a 7.2.3 console still needs pads. USB gadget (`0525:`) is still the no-solder path. §82–§84 did not enumerate it.

## Sources

| What | Path |
|---|---|
| Vendor UART node | `docs/lab/sunstone-extract/vendor-base.dts` `serial@11001100` |
| Overlay enable + pinmux | `docs/lab/sunstone-extract/overlays/dtbo-dtbo3-id00000003.dtb.dts` |
| Pin names | `linux/upstream/include/dt-bindings/pinctrl/mediatek,mt8188-pinfunc.h` |
| Fire OS console | `docs/lab/dmesg-2026-09-05.txt` |
| Earlier audit | `docs/lab/probe-audit-2026-09-06.md` |
