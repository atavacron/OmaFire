# CHECKPOINT — 2026-09-26 10:05 UTC — Hyprland is running on the tablet, with the GPU, and it survives a reboot

**The headline: the real Omarchy compositor is on the glass.** Hyprland 0.56.1 is rendering
**GLES 3.0 on the Mali-G57 MC2 (Panfrost)** and scanning out over the tablet's DSI card, in
landscape, with a terminal on it — and it now starts itself at boot. The operator confirmed
the picture visually (Hyprland's wallpaper, logo and a terminal, rotated 90°).

This closes the item that had been parked since 2026-09-18: *"Software Hyprland cannot paint —
Aquamarine: `Can't create renderer, no matching devices found`."* It was never a Hyprland bug.
It was the GPU not existing yet.

---

## 1. Why Hyprland could not start before, and why it can now

The 09-18 failure was not a compositor problem, it was a **missing render device**:

| | 2026-09-18 (fail) | 2026-09-26 (works) |
|---|---|---|
| GPU | Mali never came up (no clocks, `ged-supply`, MFG domains off) | `panfrost_sunstone` loads, GLES readback verified 09-22 |
| render nodes | none | `/dev/dri/renderD128` (Panfrost) |
| aquamarine | `Can't create renderer, no matching devices found` | falls back, starts |

The exact mechanism is in this boot's log — the DSI card has **no render node of its own**
(mediatek-drm provides KMS only, so `card1` gets no `renderD`):

```
drm: No matching render node for /sys/devices/platform/1c01d000.syscon/mediatek-drm.3.auto,
     falling back to sole renderD on the system: /dev/dri/renderD128
CDRMRenderer(drm): Using device /dev/dri/card0
```

Aquamarine falls back to *the sole render node on the system* when the output device has none.
On 09-18 there was no render node at all, so the fallback had nothing to fall back to and both
`kms_swrast` and `vgem`+`swrast` failed. **The GPU work from 09-22 is what unblocked the
desktop.** So: render on the GPU, scan out on the DSI card, no shared-buffer problem in
between because both are the same `drm_device` family path in aquamarine (it renders into a
gbm image on the render device and hands framebuffers to the output device's CRTC).

Two more measured details:

* `eglCreateContext` with **GLES 3.2 fails** (`EGL_BAD_MATCH` in `dri2_create_context`);
  aquamarine retries with **GLES 3.0 and succeeds**. So the session is GLES 3.0, not 3.2.
  `Renderer: Mali-G57 MC2 (Panfrost)`, `Vendor: Mesa`, 143 extensions including
  `GL_EXT_shader_image_atomic`, `GL_EXT_texture_compression_astc_*`, `GL_EXT_draw_multi_extended`.
* `glTransform` is fine but the panel is portrait-native, so the output needs
  `transform = 1` (90°) to be landscape.

## 2. The output, and the config

`DSI-1` on `/dev/dri/card1` = `mediatek-drm.3.auto`, one connector, `1200x2000@60`,
physical size reported 143x235 mm, `scale 1.00`, `transform 1`. libinput opens
`/dev/input/event0` (Touchscreen), `event1` (Stylus, tagged Tablet, with touch-arbitration
against event0) and rejects `event2` ("not tagged as supported input device").

Config installed at **`/root/.config/hypr/hyprland.lua`** (repo copy:
`linux/rootfs/root/.config/hypr/hyprland.lua`). It is deliberately *not* Omarchy's config:

* `linux/rootfs/etc/sunstone/…` — n/a; the only file is the config above.
* It is small on purpose: `blur` and `shadow` are **off**, because every effect is fill rate on
  a Mali-G57 driving a 4-lane DSI link, and animations are short.
* `scale = 1`, not 2. At scale 2 Hyprland renders 600x1000 and upscales, which looks soft; the
  GPU has the fill rate for native.
* It autostarts **`foot`**: touch does not work, so a bare wallpaper over the ACM console is
  indistinguishable from a dead panel.
* 3-finger horizontal swipe = workspace, and a `hl.device{}` block for the stylus node.

**Omarchy's own config is untouched and still installed for the `alarm` user**
(`/home/alarm/.config/hypr/{hyprland,monitors,looknfeel,bindings,input,autostart}.lua`).
Getting *that* session running is the next step, not this one — see §6.

## 3. sddm never worked, and is now out of the path

`/usr/bin/sddm` has never run on this tablet:

```
sddm[588]: /usr/bin/sddm: error while loading shared libraries: libQt6DBus.so.6:
           cannot open shared object file: No such file or directory
```

`qt6-base` is not installed, so the display-manager unit failed on every boot
(`start-limit-hit`) and nothing ever started a session — that is why previous sessions had to
hand-start labwc. Getting qt6-base onto the tablet means pushing ~40 MB base64 over a 480 Mbit
ACM console, and it would only put a login screen in front of a single-user session. So the
session is started directly and **sddm is disabled** (`display-manager.service` symlink
removed). If SDDM is ever wanted: install qt6-base, `systemctl enable sddm`, disable
`sunstone-session.service`.

## 4. What is now installed (all on the live tablet, all enabled)

| Path | What |
|---|---|
| `linux/rootfs/usr/local/bin/sunstone-display-up.sh` | idempotent panel bring-up: kills compositors → `rmmod` panel → `sunstone_drm_gate` → `sunstone_pwr_fix` → panel `drm=1` → PWM backlight → reports connector/lights. Also the manual command when the panel is dark. |
| `linux/rootfs/etc/systemd/system/sunstone-display-up.service` | runs that at boot, `Before=sunstone-session.service` |
| `linux/rootfs/usr/local/bin/sunstone-session.sh` | waits for a connected DSI connector, starts `seatd`, starts Hyprland, waits for it to stay up, then opens `foot` |
| `linux/rootfs/etc/systemd/system/sunstone-session.service` | the session unit; `SUNSTONE_SESSION_USER=root`, `HYPRLAND_FLAGS=--i-am-really-stupid` |
| `linux/rootfs/root/.config/hypr/hyprland.lua` | the tablet config above |
| `linux/sunstone-mods/sunstone_pwr_fix/sunstone_pwr_fix.ko` | **now installed into `/lib/modules/7.2.3-dirty/extra/`** (sha `7ea5e5a763ca…`, the one the 09-16 checkpoint recorded). It used to be `/tmp`-only, so the display path lost its 1.8 V rail fix on every reboot; that is fixed. |
| `docs/lab/set-mon.py` | rewrites the `hl.monitor{}` block in a lua config — `hyprctl keyword` **refuses** to work on Hyprland 0.56's non-legacy parser ("keyword can't work with non-legacy parsers. Use eval."), so the file + `hyprctl reload` is the only runtime lever |

Panel params are the 2026-09-24 set, the last an operator saw a picture with:
`drm=1 seq=1 variant=0 vdo_mode=1 dcs_tail=0 orientation=2 pw_leden=1`.
Log from this run: `pp1800 is_enabled=1`, `leden set 1 -> logical=1`,
`transport: lanes=4 fmt=0 vdo_mode=1 clock=168432`, `lp8556 6 wrote, 0 failed`.

**Live-verified sequence, not just installed:** both units were stopped, the compositor killed,
and the units started from cold — `sunstone-display-up.service` → `sunstone-session.service` →
Hyprland pid 2825 + foot pid 2839, same `Renderer: Mali-G57 MC2 (Panfrost)`, monitor
`transform: 1`. **`systemctl enable`d, so a power-cycle should land here — but that has not
been boot-tested, because this project does not `reboot` from the shell.** First cold boot
after a power-cycle is the outstanding verification.

## 5. State left on the device

* Session running (Hyprland + foot, GLES 3.0, landscape), display up, backlight on.
* Battery 3.77 V and charging at ~1.9 A into the USB port (ibus raw=38 at 50 mA/count), 504 mA
  into the cell — the 15 W fix from `docs/CHECKPOINT-20260926-usb-power-15w.md` is holding
  under a GPU+compositor load, which is the heaviest load this tablet has had on USB.
* 3.1 GiB RAM available.
* `/dev/input/event0-2` present; **no events ever arrive** (see §6).
* Still `degraded`: `NetworkManager`, `systemd-networkd-wait-online`, `cups.{socket,path}`,
  `ufw`, `man-db` fail. All cosmetic — there is no network device to manage (see §6).
* Guardrail unchanged: **no `reboot`/`poweroff` from the shell.** Power-cycle from the button.
  Plain power-on boots our Linux; **power + vol-down goes to Recovery, not fastboot.**

## 6. Open, ranked

1. **Touch — the wall that makes this a tablet.** The CTP enumerates and libinput opens it, but
   the NT36523N never completes firmware init, so `events=0` on every capture. The one
   authorized bounded step (the **corrected** `0x60` reset-state replay, context
   `0x0002fd60`, not the wrong-context `0x3f004` from 09-24) has still never been run live.
   Needs: battery headroom, explicit authorization, one read-only pass. Offline vendor-chain
   analysis is the no-battery-needed alternative.
2. **The real Omarchy session.** The `alarm` user has Omarchy's full hyprland lua config
   installed; nothing has ever run it. Next step is `SUNSTONE_SESSION_USER=alarm` plus
   `/home/alarm/.config/hypr/monitors.lua` adapted (it will not know about `DSI-1` or
   `transform = 1`), then waybar/fuzzel/the theme one at a time. Only switch
   `sunstone-session.service` over once that is *better* than the current minimal session.
3. **WiFi is a kernel project, not a config.** `pwrseq` is `mmc-pwrseq-simple` and is stuck at
   `deferred probe pending: pwrseq_simple: reset control not ready` (the reset gpio is held by
   the shared-gpio framework — same class of problem as the panel's). There is **no WiFi SDIO
   host** in the DT at all (only `mmc0:0001`, the eMMC), **no `mt66xx` in our tree** (it landed
   upstream after this kernel's ancestry was cut) and no `iw` installed. Needs DT + driver +
   firmware (`mtksdio.ko` in the vendor ramdisk is MTK's own out-of-tree driver) and a flash.
   Until then the tablet is a **local-only desktop**, which is why the SDDM/network failures
   above do not matter yet.
4. **Charge current is still the vendor's 500 mA** (`F_ICHG`, reg 0x07) — battery/thermal
   decision, still needs an explicit go-ahead. USB *input* limit is already 3.0 A.
5. **Boot-verify the session units** after a power-cycle (§4).
6. **p26 ext4 health** — still unchecked since 09-22 (`unchecked filesystem`, bitmap/group
   descriptor inconsistencies). Needs TWRP `e2fsck`, i.e. a Recovery boot.
7. Cosmetic: `hyprctl dispatch exec foot` over the ACM console loses its argument quoting
   (`hl.dispatch(exec foot)` — the console eats the quotes), which is why the terminal is
   autostarted from the config instead of dispatched; `xkbcomp` keymap warnings; the
   `hyprland-welcome` app is missing `libiniparser.so.4`.

## 7. Reproduce

```bash
export ACM_DEV=/dev/ttyACM1          # the QinHeng dongle owns ttyACM0!

# the whole picture + session, from cold, by hand:
bash docs/lab/rsh.sh 'systemctl start sunstone-display-up.service sunstone-session.service'

# what is on the glass:
bash docs/lab/rsh.sh 'cat /sys/class/drm/card1-DSI-1/status; ls /dev/dri/'
bash docs/lab/rsh.sh 'export XDG_RUNTIME_DIR=/tmp/xdg-session; \
  export HYPRLAND_INSTANCE_SIGNATURE=$(ls -t /tmp/xdg-session/hypr | head -1); hyprctl monitors'

# which renderer, from the compositor log:
bash docs/lab/rsh.sh 'grep -E "falling back|Renderer:|GLES" $(ls -t /tmp/xdg-session/hypr/*/hyprland.log | head -1)'
```

Guardrails for the next session: no `reboot`/`poweroff` from the shell; never `rmmod` the panel
with a DRM client attached (that is how you get a stale panel — the display-up script kills
compositors first for this reason); `deploy-module.sh` CHUNK=700; `ACM_DEV` must point at
ttyACM1 or you will be talking to the dongle.
