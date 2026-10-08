# CHECKPOINT — 2026-09-15 (CARD ALIVE — vdosys0-only DRM card + first panel modeset)

Supersedes `CHECKPOINT-20260915-drm-card-unlock.md` §1–§2 as the resume point.
That file still holds the full gate analysis and the module's design/incident log.

## 0. State in one line

Fresh boot 05:44 (`fastboot reboot` from the fastboot the operator left the unit in), gate module
loaded, panel module `drm=1` → **`/dev/dri/card0` + `/sys/class/drm/card0-DSI-1`
(connected, enabled, 1200x2000) + `/dev/fb0`** — the project's first DRM card. Panel `prepare`
ran the kd_hsd DCS init for the first time. **Picture not proven** (one DSI cmd-mode IRQ timeout),
**touch still unusable** (HID reports malformed), **no GPU** (no render node).

## 1. What made the card appear (runtime only — no flash)

1. `insmod /tmp/sunstone_drm_gate.ko` (sha `73659b6c…`, built from
   `linux/sunstone-mods/sunstone_drm_gate/`): `.3.auto` → `data=ffffa7f6618457c0 at priv+2528`
   (the header-derived offset), 1 semantic probe site, `mmsys_dev_num 2 -> 1`, **read back = 1**;
   `.5.auto` correctly refused ("not the vdosys0 master"). The swap is verifiable and reversible
   (reboot restores stock).
2. `rmmod panel_pwr_nt36523b; insmod …/panel_pwr_nt36523b.ko drm=1` → `mtk_dsi_host_attach` →
   `component_add(dsi0)` → master bind → `mtk_drm_kms_init` → card. Boot still loads it `drm=0`.
3. `modetest -M mediatek -s 36:1200x2000 -P 37@61:1200x2000@AR24 -d` → connector `enabled`.
   (IDs on this unit: connector **36** DSI-1, encoder 35, CRTC **61**, plane **37**;
   `/dev/dri/card0` is char 226:0.)

Offline verification before loading: `/tmp/hermes-verify-drm-gate.sh` → **41 passed, 0 failed**
(rebuild clean, vermagic == kernel A, all 8 constants re-derived from the kernel headers,
`OFF_DATA_EXPECTED 2528 == 48 + 8*62 + 32*62`, then the acceptance rule run on the real 80 bytes
from `boot-A-patched.img` with positive / vdosys1 / mt8192 / 9 mutation / non-vacuousness
controls). Runtime read-back matched the offline prediction.

## 2. Picture: one failure logged, scanout unproven

```
492.143  panel_pwr_nt36523b 1c008000.disp_dsi0.0: prepare: drm, seq=kd_hsd
492.659  mediatek-drm mediatek-drm.3.auto: [drm] Wait DSI IRQ(0x00000008) Timeout
492.662  mediatek-drm mediatek-drm.3.auto: [drm] *ERROR* failed to switch cmd mode
492.664  panel_pwr_nt36523b …:   init: write 0 (cmd 0xff, 2 bytes) failed: -62
498.497  panel_pwr_nt36523b …:   init kd_hsd: 349 writes (1047 bytes), 0 failed
498.500  panel_pwr_nt36523b …: enable (display already on from the init tail)
```

* **Do not read `0 failed` as "all 349 ok":** the module's counter resets on every success
  (`panel_pwr_nt36523b.c:339`), so it reports only the trailing streak. Exactly one failure is
  logged, at entry 0 — the switch to command mode timed out once, then the sequence proceeded.
* `modetest` **hung** (had to be SIGTERM'd at 60 s) — page-flip/vblank completion is unproven,
  which is consistent with one missing DSI IRQ.
* Bias IC still NACKs (`bias reg 0x02 <- 0x82: FAILED`, `0x03 <- 0x5b: FAILED`) — unchanged,
  only matters if the picture looks wrong.
* `fbcon_init: detected unhandled fb_set_par error, error code -16` at 238.374 (before the
  modeset succeeded).

## 3. Touch: the CTP now talks, but malformed — new, concrete lead

`i2c_hid_get_input: incomplete report (79/768)` × 41 in dmesg (plus the long-standing
`failed to fetch feature 3/10`). So the controller **is** producing reports after the panel
init; the HID layer rejects them as short (79 bytes vs 768 expected). That is a better lead than
"no events at all" and it is the likely reason a physical touch does nothing.
Raw-capture check (`cat /dev/input/event0-2` for 170 s and 300 s) returned 0 bytes both times —
but no swipe occurred inside either window, so those runs are **inconclusive, not evidence**.

## 4. The desktop is still two gates away

`/dev/dri` has **no render node** (`renderD128`) and `panfrost` has no bound device → there is no
GL at all, so Hyprland/sddm cannot start (`sddm` is `failed`, `start-limit-hit` from the
cardless era; `systemctl reset-failed sddm` before any retry). A compositor needs either panfrost
(separate parked thread, patches 0010/0011/0022–0032) or a software path that this stack does not
currently provide.

## 5. Resume order

1. Ask the operator what the panel shows **now** (console text / test pattern / dark). Nothing in
   the logs answers this.
2. Lit → touch is the remaining half: work §3 (79/768). Dark → work §2: the DSI cmd-mode IRQ
   timeout on the first DCS write (retry path / IRQ mask in `mtk_dsi.c`), then re-run the modeset.
3. Only then consider durability: (a) gate module into `/etc/modules-load.d/` **before**
   `panel_pwr` (ordering matters — the swap must precede the attach), which also means deciding
   whether `panel_pwr` may load `drm=1` at boot (the old `drm=1` boot-safety question), or
   (b) the one-byte kernel-image patch + p20 flash (rollback `boot-A-patched.img`).
4. Nothing about the card is persistent yet: a plain reboot returns to `drm=0`, no card.

## 6. Guardrails unchanged

Never `reboot` from the shell (shutdown hang) — power-cycle or TWRP `adb reboot`. Console via
`docs/lab/acm.py send …` only, bounded, one reader. Never write p3/p4/p5/lk/preloader. Do NOT
flash `401a42fa…`. The gate module is runtime-only and safe to `rmmod` (its copy is leaked by
design so the swapped pointer can never dangle).

## 7. UPDATE — 2026-09-15 ~06:10 — "show the desktop": four gates, one of them new

Re-established after the operator's reboot (`fastboot reboot` → gate module → `panel drm=1`):
card0 + DSI-1 enabled again, panel init ran again (identical single `-62` on write 0, then
through), `modetest` hung again (SIGTERM). No card at boot; the runtime module path is
deterministic (same `priv+2528`, read-back 1, `.5.auto` refused).

**Gate A — the desktop userland is broken, and it is not the GPU.**

* `hyprland 0.56.1-3` requires `libaquamarine.so=13-64`; installed `aquamarine 0.15.0-2`
  provides `so.14`. A soname audit over Hyprland's full `Depends On` list found **exactly one**
  missing soname: `libaquamarine.so.13`.
* Reversible probe: `ln -sf libaquamarine.so.14 /usr/lib/libaquamarine.so.13` → Hyprland loads
  and runs, then aborts with `terminate called … CBackend::create() failed!` (RC 134). The probe
  is ABI-unsafe by construction (a `so` bump means the API changed), so **do not read that
  failure as "no backend possible"** — it is inconclusive.
* `sddm` cannot run at all: `libQt6DBus.so.6` missing, i.e. `qt6-base` is not installed →
  `pacman -Qi qt6-base` = not found. The display-manager route is dead until packages are fixed.
* ALARM `extra` has the matching pair (`hyprland 0.56.2-3` wants `so.14`, `aquamarine 0.15.0-2`)
  but hyprland's package is **47.6 MiB compressed** → ~4.5 h at the console's ~3 KB/s. No older
  aquamarine exists in the repo. **A fast channel is required**: kernel A already has
  `CONFIG_USB_F_ECM/NCM/RNDIS=y` + `CONFIG_USB_CONFIGFS_ECM/NCM/RNDIS=y` and the host has
  `nmcli`, so a USB-network function on `g1` is the way (accept that it may drop the ACM console;
  a power cycle restores it).
* `MESA_LOADER_DRIVER_OVERRIDE=kms_swrast LIBGL_ALWAYS_SOFTWARE=1 AQ_DRM_DEVICES=/dev/dri/card0`
  changed nothing (same abort) — but see the caveat above.

**Gate B — the panel has no backlight path, so even a correct picture is invisible.**

The DT's backlight is a PWM LED:

```
pwmleds                    compatible = "mediatek,pwm-leds", status = okay
pwmleds/backlight          label = lcd-backlight, pwm-names = lcd-backlight,
                           pwms = <&disp_pwm0 …>, default-state = on, max-brightness
```

* `/sys/class/backlight` **does not exist**; `/sys/class/pwm` is empty; `/sys/class/leds` is
  empty. Nothing drives it.
* Mainline `leds-pwm` (`CONFIG_LEDS_PWM=y`) matches `"pwm-leds"`, the DT says
  `"mediatek,pwm-leds"` — different lengths, so **no same-length byte swap is possible** (unlike
  the display blocks). A `dtbo` overlay could add the mainline string.
* The provider is `disp_pwm0@1100e000` (`mediatek,mt8188-disp-pwm`), but `pwm-mtk-disp`'s table
  has no mt8188 entry — only mt2701/mt6595/mt8173/mt8183. `mediatek,mt8183-disp-pwm` →
  `mediatek,mt8188-disp-pwm` **is** the same length (27), so the kernel-image swap trick can make
  it bind — but `mt8183_pwm_data` must be the right register set for mt8188, which is unchecked.
* The panel module only drives the `leden` gpio (`pw_leden`, default 1, `owns_power` SKUs) — it
  logs `no backlight node (-19) -- leden is driven directly`.

**Gate C (known): no GL.** No `renderD*`, panfrost unbound. A compositor needs software GL
(`kms_swrast_dri.so`, `swrast_dri.so`, `zink_dri.so` are all installed) or panfrost.

**Gate D (new lead): touch reports are malformed** — `i2c_hid_get_input: incomplete report
(79/768)` ×41. The CTP answers but the HID layer rejects every report.

**Order that buys the most per hour:** (1) backlight — a small out-of-tree module registering
`lcd-backlight` and driving `disp_pwm0` directly (ioremap + clock + duty) needs no flash and no
network and is the only piece that makes the panel show anything; (2) USB-net for the userland
fix; (3) panfrost; (4) touch.

## 8. UPDATE — 2026-09-15 ~07:15 — the PWM was a red herring; the backlight is an I2C chip

Done and verified (all runtime, `/tmp/hermes-verify-panel-leden.sh` 14/0, plus live device reads):

* `sunstone_bl_pwm.ko` + OF overlay makes mainline `pwm-mtk-disp` bind `disp_pwm0@1100e000`
  (the vendor declares `mediatek,mt8188/mt8195-disp-pwm`; mainline knows only mt8183, and the
  names differ in length so no byte swap is possible — a runtime overlay adding
  `mediatek,mt8183-disp-pwm` is the way). `/sys/class/pwm/pwmchip0` appears.
* The PWM is **provably running**: `/sys/kernel/debug/pinctrl/*/pinmux-pins` shows
  `pin 29 (GPIO29): 1100e000.disp_pwm0 … function func1 group GPIO29`, and
  `/sys/kernel/debug/pwm` shows `requested configuration: enabled, 150000/500000 ns` /
  `actual configuration: enabled, 150000/499847 ns, normal polarity` — the vendor's own values
  (`pwms = <0xd0 (=disp_pwm0) 0 0x7a120>` = 500 µs, `default-state = on`, max-brightness 255).
* `leden` = **gpio-144**, and it was LOW because the DRM connector attaches to the FIRST panel
  device that attached to the DSI host — measured `1c008000.disp_dsi0.0`, a SKU node whose DT
  entry has **no leden line at all** (`leden --skip (absent)`) — so its `prepare` could never
  raise it. Fixed in `panel_pwr_nt36523b.c`: the LED drive is no longer gated on `owns_power`
  and is now also driven from `probe()` for nodes that declare the line. `gpio-144` reads
  `out hi`; power gating on `panel_pwr_run()` is unchanged (both sites still gated).
* Everything else on the panel is up: VRF18/pp1800 on (consumer `1c008000.disp_dsi0.2-pp1800`),
  gpio-25 enable hi, gpio-5 (ctp-rst) released, gpio-129/130 (avdd/avee) hi, connector enabled.

**Still black.** So the LED string is not powered by this PWM on this unit. The panel's I2C bus
`i2c@11282000` declares **`lp8556@2c` (compatible `lp8556`, TI LED backlight controller),
`mp3314@28` (`mp3314`, MPS LED boost)** and `sy7758@2e`, alongside `bias_ic@3e` (`lcm_bias`,
whose writes NACK). The vendor's `backlight_i2c.ko` matches **all three** (`alias=of:N*T*Clp8556`,
`…mp3314`, `…sy7758`) and carries per-chip power-on tables named `lp8556_bled_on_settings` and
`mp3314_bled_on_settings`; `leds-mtk-pwm.ko` (strings: `mediatek,pwm-leds`) is the PWM path that
we reproduced, and `leds-mtk.ko` names `lcd-backlight`. So the DT covers several LED variants —
the PWM one and the I2C one(s) — and this unit needs the I2C chip enabled.

**Next step:** probe `0x2c` and `0x28` for an ACK (our module already has the
`bias_client_get`/I2C-client pattern at `0x3e`), identify which chip this unit populates, then
replay that chip's `*_bled_on_settings` table (mine it out of `backlight_i2c.ko` by objdump, the
same way the LCM/bias sequences were extracted). Only then is the panel visible at all.

## 9. UPDATE — 2026-09-15 ~08:20 — PANEL DISPLAYS; console does not paint

**Backlight solved.** `sunstone_bl_i2c.ko` (17/0 ad-hoc) probes the three candidate LED chips by
reading their first vendor register: **`lp8556@0x2c` ACKs** (reg 0x01 → 0, then 0x80 after our
write), `mp3314@0x28` and `sy7758@0x2e` return -6 (ENXIO) — so this unit populates the TI LP8556,
not the PWM variant. Replaying the vendor's 6 `bled_on_settings` (reg,val pairs extracted
byte-for-byte from `backlight_i2c.ko` .data @0x150; mp3314's 9 pairs @0x15c kept for the other
SKUs) turned the backlight on. Verified by the user: "screen backlit now".

**Display proven, then lost again — because of DRM master semantics.** With a modeset held open
(`setsid timeout 900 modetest -M mediatek -s 36:1200x2000 -P 37@61:1200x2000@AR24`, i.e. *not*
killed by our own `timeout`), `crtc[61] enable=1 active=1 plane_mask=1 connector_mask=1` with
`connector[36] crtc=crtc-0` and mode `1200x2000": 166604 1200 1238 1242 1280 2000 2030 2034 2176
0x48`, and the user photographed modetest's colour-bar pattern on the panel. When that client is
killed, DRM restores the pre-master state and the CRTC goes back to `enable=0` — that is why the
panel read as "lit but dark" for so long. **Always hold the DRM client open when testing.**

**The console still does not paint.** After stopping modetest and rebinding the fbcon
(`echo 0 > /sys/class/vtconsole/vtcon1/bind; echo 1 > ...`), the plane correctly carries the
console's own framebuffer — `plane[37]: crtc=crtc-0 fb=62 (allocated by = [fbcon]) 1200x2000 XR24`
— yet the screen stays dark. Reason: **every** `fbcon_init` has failed with
`unhandled fb_set_par error, error code -16` (-EBUSY), at boot and after the rebind, so the fbcon
never completed a mode set and never paints. A normal DRM master is unaffected (modetest modeset
fine), so this is a fbdev-path problem, not a pipe problem. Not yet diagnosed — the next reader
should get `mtk_drm`/`drm_fb_helper` to say which check returns -EBUSY (or simply paint from a
master, which is what a compositor does anyway).

## 10. UPDATE — 2026-09-15 ~09:00 — backlight off after a blank cycle; the fix is *context*

Symptom: screen went from "backlit but dark" to **dark with no backlight at all**, while
`gpio-25` (enable) and `gpio-144` (leden) both read `out hi` and the connector was `enabled`.

Cause: the **LP8556 loses its registers when the panel rail cycles**. It was configured once, at
module load; the later console-blank/disable cycle reset it, so the LED enable was high and the
chip was off. Measured: its reg 0x01 read `0` on the next probe, where it had read `0x80` right
after the first write.

Fix (panel_pwr_nt36523b, param `pw_bl`): replay the vendor `bled_on_settings` on every load,
**from a work item**, because the same I2C transfers fail inside `panel_prepare()`:

    9150.449911 disp_dsi0.0: backlight: lp8556 0 wrote, 6 failed   <- direct, from prepare
    9540.775611 disp_dsi0.2: backlight: work ran (pw_bl=1)         <- work item (process ctx)
    9540.778622 disp_dsi0.2: backlight: lp8556 6 wrote, 0 failed   <- same writes, same chip

`panel_prepare()` runs in the atomic DRM commit path, where an I2C transfer (which may sleep)
fails; a work item runs in process context. **Do not issue I2C from a drm_panel callback.**

Two honest limits:
1. The schedule from `prepare()` did **not** fire in the test above; the run that worked came
   from `probe()`. So a blank/enable cycle mid-boot may still leave the backlight off until the
   module is reloaded. Unverified whether the prepare-time schedule can be made to fire.
2. This does **not** explain the bias chip (`lcm_bias@0x3e`): its writes fail in *both* contexts
   (they failed in probe too, at 2661 s), so that one is a genuine chip/address problem, not a
   context artefact.

Still open on the display: whether `vdo_mode=1` (burst + continuous clock) changed the picture --
the module's transport sweep (`lanes`, `fmt`, `vdo_mode` 0..6) is in place and unjudged on glass.




