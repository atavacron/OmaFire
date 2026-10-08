# CHECKPOINT — 2026-09-18 — labwc desktop on glass (pixman), CMA 64 MiB, six columns remain

**Resume here.** Supersedes `CHECKPOINT-20260918-touch-channel.md` for *desktop/display*. Touch notes in that file still stand.

## 0. State in one line

Sunstone on 7.2.3-dirty, ACM `0525:a4a7`. **labwc 0.20.2 + foot** on DSI (`card2-DSI-1` this boot), `WLR_RENDERER=pixman`, `WLR_NO_HARDWARE_CURSORS=1`. Panel `drm=1 seq=1 vdo_mode=6 clock=179333`. **p20 cmdline has `cma=64M` (LK kept it):** `cma: Reserved 64 MiB at 0xfc000000`, `CmaTotal` 260 MiB. Glass: windowed terminal, **six vertical columns (5 black + 1 white) on every transport tried**. Do **not** `reboot`/`poweroff` from the shell.

## 1. Proven this session

1. **Software Hyprland cannot paint.** Aquamarine: `Can't create renderer, no matching devices found` on mediatek `card0` (`kms_swrast` and `vgem`+`swrast` both failed). Hyprland ≠ wlroots pixman. `hyprctl` DSI-1 ≠ picture.

2. **pixman + wlroots does paint.** `cage -- foot` then **labwc -s foot**. User confirmed glass (command line, then windowed terminal).

3. **labwc dumb ENOMEM was the 32 MiB default CMA** at `0xfe000000`. Cage used one 1200×2000 XR24 (~9.2 MiB) at `0xff600000`. Global `CmaFree` ~199 MiB was the other pools (80+116), unused by DRM dumb. labwc’s swapchain needed a 4th buffer.

4. **`cma=64M` on p20 works.** Packed `linux/boot-A-cma64.img` (hybrid kernel+ramdisk, 8 cmdline bytes only, sha256 `90cec765…`). Fastboot was not up; **patched the live p20 header in place** (readback `… sunstone cma=64M`). After power-cycle: `cma: Reserved 64 MiB at 0xfc000000`. labwc then scanout OK (`dma_addr=0xfd900000`). Rollback: `linux/boot-A-hybrid.img` (`b225e7a0…`).

5. **g_serial is builtin and owns the UDC.** Configfs ECM steal (`unbind gadget.0` then bind `g1`) **USB-darked**. Power-cycle restores ACM. Do not retry ECM/f4. Mass-storage is the same UDC steal. Small pkgs went ACM (`cage`, `fcft`, `libutf8proc`, `labwc`, `libsfdo`).

6. **Hardware cursor was a 512×512 overlay (plane-3)** at +97+99. Disabled (`WLR_NO_HARDWARE_CURSORS=1`). **Did not remove the six columns.**

7. **Six columns are not DSI video flags and not a 6% PLL bump.** `vdo_mode` 0/1/2/3/6 all identical. Vendor `ext_tg_inx_params.pll_clk=538` (kd_hsd 533); DSC leading fields zero. `clock=179333` (538×2 Mbps) same as table 168432. INX DCS blob (339 writes) was already the vendor table.

8. **Panel reload re-enumerates the DRM card** (`card0` → `card1`/`card2`). Kill labwc+seatd before `rmmod panel_pwr_nt36523b`. Zombie labwc + stale seatd → `Broken pipe` on bind.

9. **Panfrost bind is already attempted.** `sunstone_mali_fix` reaches `pm-domain core0: -110`. Fire G57 is **2-core**; mainline mt8188 data wants **3** PDs. Skip-MFG4 USB-darked. GLES is already Mesa `panfrost_dri.so`. Not kbase.

## 2. Do not

- `reboot` or `poweroff` from the shell (hangs shutdown; gadget up, no boot).
- Flash p3/p4/p5. Skip-MFG4. `drm=1` from a boot unit. ECM/UDC steal.
- Unbind touch `0-0001`. `dd bs=1` a debugfs file.

## 3. Live knobs (this boot)

| item | value |
|---|---|
| kernel | 7.2.3-dirty |
| cmdline | `cma=64M` present (LK append) |
| CMA | 64 MiB @ `fc000000` + 80 + 116 |
| compositor | labwc 1872 + foot 1881 (plus old defunct 1069/1267) |
| panel | drm=1 seq=1 vdo_mode=6 clock=179333 |
| drm | `card2-DSI-1` |
| extra pkgs | cage, labwc, fcft, libutf8proc, libsfdo (p26, persist) |
| `clock=` | new module_param in `panel_pwr_nt36523b` (ko sha `283cd6c4…`) |

## 4. Resume order

1. ACM: wait ~2 min after gadget for getty.
2. Runtime display (boot is drm=0): `gpio_shared_proxy` (already loaded) → `modprobe sunstone_drm_gate` → `modprobe panel_pwr_nt36523b drm=1 seq=1 vdo_mode=6` (`clock=0` unless retrying PLL).
3. `seatd`; `WLR_RENDERER=pixman WLR_BACKENDS=drm WLR_NO_HARDWARE_CURSORS=1 labwc -s foot`.
4. Scripts: `docs/lab/labwc-try.sh`, `docs/lab/cage-try.sh`.

## 5. Open

- Six vertical columns (DSC/init vs something else — PHY flags and PLL bump are **out**).
- Hyprland/Aquamarine GLES (needs panfrost SPM, not packages).
- Touch still no sense (channel proven; FW/init).
- `wlan0` needs CFG80211 rebuild + p20 flash (not this path).
