# CHECKPOINT — 2026-09-15 22:00 — Fire Max 11 (MT8188 / sunstone), kernel 7.2.3-dirty

**Resume entry point.** Supersedes `CHECKPOINT-20260915-card-alive.md` (its §10 has the raw
backlight evidence; this file is the whole picture). Older files are history, not state.

## 1. Where the machine actually is

Device is up and untouched since the last work (no reboot — load average 1.00, `up 2:44`):

| thing | state | how to re-check |
|---|---|---|
| DRM card | `card0`, `card0-DSI-1` (1200x2000, connected, enabled) | `ls /sys/class/drm/` |
| modules loaded | 5 (`sunstone_drm_gate`, `sunstone_oops_clear`, `sunstone_bl_pwm`, `sunstone_bl_i2c`, `panel_pwr_nt36523b`) | `lsmod \| grep -cE "sunstone\|panel_pwr"` |
| DSI transport | `lanes=4 fmt=0 vdo_mode=1 flags=0x3` (burst + continuous clock) | `dmesg \| grep transport:` |
| backlight | LP8556 configured from a work item at load (`6 wrote, 0 failed`) | `dmesg \| grep "backlight:"` |
| LED enable | `gpio-144 out hi`, `gpio-25 out hi` | `grep -E "gpio-(144\|25) " /sys/kernel/debug/gpio` |
| console blank | `blank=0` | `cat /sys/class/graphics/fb0/blank` |
| modeset held | **no** — `modetest` window (600 s) expired again | `pgrep -c modetest` |

**First thing to do on resume** (the pipe does not survive losing its master, and an unheld
CRTC is what left the screen dark before):

```bash
cd ~/AI/Fire-Tablet-Omarchy
python3 docs/lab/acm.py send 'echo 0 > /sys/class/graphics/fb0/blank; \
  setsid timeout 900 modetest -M mediatek -s 36:1200x2000 -P 37@61:1200x2000@AR24 \
  >/tmp/mt.log 2>&1 & sleep 9; pgrep -c modetest; \
  grep -A3 "crtc\[61\]" /sys/kernel/debug/dri/0/state | head -4' 55
```

## 2. Proven vs unproven (do not blur these)

**Proven end to end:** panel power → LP8556 (I2C on/off + current) → `disp_pwm0` duty (dimming,
100%) → DSI link → CRTC 61 + plane 37 → framebuffer delivery. `modetest`'s own test pattern has
been seen **on the glass** (green/teal bars, user-confirmed photo).

**Proven today, with a controlled comparison:** the LP8556 loses its registers when the panel
rail cycles, and the vendor on-settings cannot be replayed from `panel_prepare()` — the DRM commit
path is atomic and the I2C transfers there fail:

```
9150.449911 disp_dsi0.0: backlight: lp8556 0 wrote, 6 failed   <- direct call, from prepare
9540.775611 disp_dsi0.2: backlight: work ran (pw_bl=1)         <- work item (process context)
9540.778622 disp_dsi0.2: backlight: lp8556 6 wrote, 0 failed   <- same writes, same chip
```

**Unproven / open (be honest with the user about these):**
1. **Picture quality.** The stream is still mismatched: greenish, streaky, uneven brightness
   instead of clean bars. The vendor's real transport values are decoded (`pll_clk = 533`,
   bursty) and `vdo_mode=1` is loaded, but **nobody has judged it on glass yet** — this is the
   cheapest open item, see §3.1.
2. **The prepare-time schedule does not fire.** Backlight replay works from `probe()` (that is
   what produced the 6/0 above); the `schedule_delayed_work()` I also added to `panel_prepare()`
   did not run in that test. So a blank/enable cycle mid-boot may still leave the backlight off
   until the module is reloaded. Cause unknown.
3. **Desktop.** Blocked on userland, not the GPU: `hyprland 0.56.1-3` needs
   `libaquamarine.so.13`; installed `aquamarine 0.15.0` provides `so=14`; symlinking it makes
   Hyprland load but it aborts in `CBackend::create()` (ABI-unsafe probe ⇒ inconclusive).
   `sddm` cannot run at all (`libQt6DBus.so.6` missing, `qt6-base` not installed).
4. **Touch.** 41× `i2c_hid_get_input: incomplete report (79/768)`; both raw captures came back
   `EV_SIZE=0`.
5. **Bias chip** (`lcm_bias@0x3e`): its writes fail in *both* contexts (they failed in probe too,
   at 2661 s), so that is a genuine chip/address problem, **not** the atomic-context artefact.
6. The ad-hoc verifiers are **not** a suite: `hermes-verify-{drm-gate,panel-leden,bl-i2c,oops-clear,transport-sweep}.sh`
   pass individually (41/0, 14/0, 17/0, 15/0, 24/0) but none of them can prove light or pixels.

## 3. Ranked next steps

### 3.1 Judge the DSI stream (no transfer needed, ~1 min per test)
The module carries a runtime sweep — `lanes`, `fmt`, `vdo_mode` (0..6) — so no rebuild per try:

```bash
# reload with a different transport, then hold a modeset and look
python3 docs/lab/acm.py send 'pkill -f "modetest -M mediatek"; rmmod panel_pwr_nt36523b; \
  sleep 1; insmod /tmp/panel_pwr_nt36523b.ko drm=1 vdo_mode=<N>; sleep 3; \
  echo 0 > /sys/class/graphics/fb0/blank; \
  setsid timeout 600 modetest -M mediatek -s 36:1200x2000 -P 37@61:1200x2000@AR24 \
  >/tmp/mt.log 2>&1 & sleep 12; dmesg | grep -E "transport:|backlight:" | tail -2' 100
```
If no `vdo_mode` cleans it, the next suspects are, in order: the **other kd_hsd init blob**
(the vendor ships two, `ext_kd_hsd_params` and `ext_nt36523n_kd_hsd_params` — we may be sending
the wrong SKU's) and the **lane count**.

### 3.2 Desktop packages (needs a transfer channel first)
`hyprland-0.56.2-3-aarch64` = 47.57 MiB, `qt6-base` = 14.11 MiB, neither in the device's pacman
cache (1132 packages there). At the console's ~3 KB/s that is ~4.4 h for hyprland alone, so the
**USB gadget** is the prerequisite: kernel A has ECM/NCM/RNDIS + mass_storage built in, one UDC
`112b1000.usb`, and this is already worked out in `docs/CHECKPOINT-20260915-resume.md`.
`aquamarine/hyprutils/hyprlang/hyprgraphics` ≈ 0.8 MiB are already satisfied on the device.

### 3.3 Touch, and making the card durable
Touch: chase the `incomplete report (79/768)` on `i2c_hid 0603:6E0C`. Durability: either
`modules-load.d` ordering or the one-byte p20 flash now that fastboot is known-good.

## 4. Module inventory (build on the host, never in Docker — see memory)

| module | sha256 (first 12) | what it does |
|---|---|---|
| `panel_pwr_nt36523b` | `418cd74df26c` | panel power, DCS init, transport sweep, backlight replay |
| `sunstone_drm_gate` | `73659b6cc34c` | forces `mmsys_dev_num` 2→1 at `priv+2528` so the card is created |
| `sunstone_bl_i2c` | `152cce7f857c` | probes 0x2c/0x28/0x2e, replays vendor `*_bled_on_settings` |
| `sunstone_bl_pwm` | `e45f4b0f8d55` | OF overlay so `pwm-mtk-disp` binds → `pwmchip0` |
| `sunstone_oops_clear` | `b89022aef0db` | reads/clears a stuck `oops_in_progress` |

```bash
# build (host, gcc 16.1.0)
cd linux/sunstone-mods/<mod> && make -C ../../build M=$PWD ARCH=arm64 \
  CROSS_COMPILE=aarch64-linux-gnu- modules
# ship + insmod on the device
cd ~/AI/Fire-Tablet-Omarchy && bash docs/lab/deploy-module.sh linux/sunstone-mods/<mod>/<mod>.ko
```

## 5. Non-negotiables

- **Never `reboot` from a shell on the device** — it hangs shutdown. Power-cycle physically, or
  `./tools/platform-tools/fastboot reboot` from the host.
- Partitions: `/`=p26, p20=our boot, p21=TWRP, p10=dtbo. **Never flash p3/p4/p5.**
  Vol-Dn+Power → Recovery (not fastboot).
- Console is the USB gadget `ttyGS0` → host `/dev/ttyACM0` via `docs/lab/acm.py send '<cmd>' <timeout>`:
  **one reader at a time, bounded reads only**, ~90 s from power-on. A read can come back empty
  when the gadget re-enumerates (module reloads do it) — just retry.
- Prefer runtime, reversible changes; a plain reboot reverts them (which is also the escape hatch).
- The device clock runs ~13 h behind the host (device `08:46` vs host `21:5x`).

## 6. Read these next

- `docs/CHECKPOINT-20260915-card-alive.md` §10 — raw backlight/atomic-context evidence.
- `docs/CHECKPOINT-20260915-drm-card-unlock.md` — why the card did not exist at all.
- `references/mtk-drm-card-gate-mmsys-dev-num.md` (in the `embedded-linux-bringup` skill) —
  gate + the `virt_addr_valid()` pitfall.
- `work-super/panel.ko` — vendor LCM: mode struct at `.rodata:0x45a06` (byte-identical to ours),
  four `mtk_panel_params` blobs (59344 B each), `pll_clk = 533`.
