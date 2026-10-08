# CHECKPOINT — 2026-09-27 23:20 — desktop back on the glass, with WiFi in the same kernel

**Resume here.** Kernel **#19** (`linux/boot-dispcompat-p20.img`) is in p20 and boots to
Hyprland on the DSI panel, landscape, GLES on Panfrost, touch as a pointer, **and** `wlan0`.
The operator confirmed the desktop and touch on the glass after a power-cycle.

## 1. The dark panel was a lost kernel rename, not a DDP-chain gap

`docs/CHECKPOINT-20260926-1630-display-ddp-chain.md` was on the wrong path. Its §2-§4
(and patches 0040-0043) wired `mdp_ovl0@14009000` / `mdp_rdma0@14001000` into the display
CRTC. Those are **MDP (video processor) blocks**, not the display pipeline. The real
display nodes were always in the DT:

```
disp_ovl@1c000000   mediatek,mt8188-disp-ovl      disp_rdma@1c002000  mediatek,mt8188-disp-rdma
disp_color@1c003000 mediatek,mt8188-disp-color    disp_ccorr@1c004000 mediatek,mt8188-disp-ccorr
disp_aal@1c005000   mediatek,mt8188-disp-aal      disp_gamma@1c006000 mediatek,mt8188-disp-gamma
disp_dither@1c007000 mediatek,mt8188-disp-dither  disp_postmask0      mediatek,mt8188-disp-postmask
disp_vpp_merge0/5   mediatek,mt8188-disp-merge    syscon@11283000 etc mediatek,mt8188-imp_iic_wrap_{c,w,en}
```

The kernel that ran the working desktop was **byte-patched after the build** by
`linux/mkboot-A-dtcompat.sh` / `mkboot-A-patched.sh`, which rename the driver match-table
strings to these Amazon names. Every WiFi-era kernel (#8-#18) was compiled fresh from source
and repacked on `boot-A-cma64.img`, so the renames were gone. That also explains why the
"object hashes identical to the donor" check passed: the difference is in the post-build
Image, not in any `.o`. Proof, from decompressing each image (`docs/lab/kstrings.py`):

| image | `mt8188-disp-ovl` hits | `mt8195-disp-ovl` hits |
|---|---|---|
| `boot-A-dtcompat.img`, `boot-A-patched.img` | 2 | 0 |
| `boot-A-cma64.img`, `boot-crtcfix`, `boot-rdmafix` | 0 | 2 |

The journal backs it up: #7 boots −22/−20/−17 log `Adding component match for
/disp_ovl@1c000000 … /disp_gamma@1c006000` and build the card. Every boot from −16 on sees
only `disp_dsi0` (and, from #17, the MDP nodes).

The missing `imp_iic_wrap` rename also kept the I2C controllers deferred
(`11282000.i2c`, `11e00000.i2c`, … in `devices_deferred`), which is why the LP8556
backlight had "no i2c client".

## 2. The fix (in `linux/patches/`, registered in `build-sunstone.sh`)

* **0048** `drm-mtk-amazon-mt8188-disp-compatibles` adds each Amazon `mt8188-*` name as an
  extra entry with the same `.data` as its donor (the `mkboot-A-patched.sh` pairs). That covers
  the `mtk_drm_drv.c` classifier plus the ovl/rdma/color/ccorr/aal/gamma/merge/ovl_adaptor
  driver tables. It is the source form of the byte-rename, equivalent to mainline's fallback
  compatible.
* **0049** `clk-mt8188-amazon-imp-iic-wrap-compatibles`: the underscore names for the
  three I2C-wrap clock controllers.
* **0040-0043 are retired** to `linux/patches/superseded/` and dropped from the build script
  and the build tree (backups of the pre-revert files: `_wifi-scratch/pre-0048-backup/`).
  0037-0039 stay.

Result on #19: `[drm] Initialized mediatek 1.0.0 for mediatek-drm.3.auto on minor 1`,
`card1-DSI-1 connected`, `lp8556 6 wrote, 0 failed`, `wlan0` present.

p20 = `linux/boot-dispcompat-p20.img`, 15,659,008 B, sha256
`7c029843232873c475dc9bc335696badc32e8e51382851fa619bfdeaa25c6dee` (readback-verified).
Rollback: `boot-rdmafix-p20.img` (#18, WiFi, dark panel). If a p20 image ever fails to boot,
waking the tablet by **plugging USB in while off** boots LK's `bootreason=usb` path, a
RAM initramfs (`grok-init`) with a root shell on the ACM console that can `dd` p20.

## 3. Session fix: seatd socket path

`sunstone-session.sh` waited for `$XDG_RUNTIME_DIR/seatd.sock`. seatd always listens on
**`/run/seatd.sock`** (libseat's default too), so the script timed out and killed a
healthy seatd. That was the `FATAL: seatd did not create …` in the DDP checkpoint's §9; logind
was not the cause. The script now waits on `${SEATD_SOCK:-/run/seatd.sock}` and runs
`seatd -u $USER` as root, so the same script works once the session user becomes `alarm`.
Installed on the device, sha `0ffc7225abe4b720`.

## 4. State left on the device

Hyprland pid 7430 + foot on DSI-1, 1200x2000, `transform 1`, Mali-G57 via the renderD128
fallback. `sunstone-mt-fix` active, touch as a relative pointer (the acceleration offset from
`CHECKPOINT-20260927-touch-slot-wall.md` §6 is still there). `wlan0` up, **not associated**.
The session was started by `systemctl restart` after the script fix, **not yet on a cold boot
with the new script**. The next power-cycle is that test.

## 5. Follow-up (same day): items 1-3 done

* **Cold boot**: session, WiFi and touch all come up unattended.
* **WiFi**: `wpa_supplicant@wlan0` (hashed PSK in
  `/etc/wpa_supplicant/wpa_supplicant-wlan0.conf`, mode 600) + systemd-networkd
  (`/etc/systemd/network/25-wlan0.network`, DHCP) + resolved. NetworkManager is disabled.
  Associates to `home-wifi`, <lan-ip>. These files are on the device only, not in `linux/rootfs`.
* **Touch = finger as a tablet pen (mode 4, now the default in `sunstone-mt-fix.sh`)**. A
  tap lands under the finger and clicks. It needed three things in `sunstone_mt_fix.c`:
  1. Screen-frame absolute coordinates (`abs_screen_x/y`, rot 3 → 2000x1200).
  2. `resolution = 9` units/mm on ABS_X/Y. libinput rejects a tablet with zero resolution.
  3. **A minimal device**: ABS_X, ABS_Y, BTN_TOOL_PEN, BTN_TOUCH (tip), BTN_STYLUS. Nothing
     else. The earlier shape also declared ABS_PRESSURE, ABS_Z/RX/RY/RZ/THROTTLE/WHEEL and
     the MT axes, and never sent them. libinput takes the tip from ABS_PRESSURE whenever it
     exists and ignores BTN_TOUCH. The result was proximity events at 0,0 with no tip.
  Module sha `21d1630e2e38dcf3`. Reload with `rmmod` + `insmod … mode=4`; do **not** use the
  script's `unload`, whose i2c-hid rebind can leave the CTP without IRQs until a power-cycle.

## 6. Omarchy session as `alarm`: runs, but the screen freezes

> **Superseded by `CHECKPOINT-20260928-hyprland-abi.md`.** The freeze and the pointer offset were
> a Hyprland/aquamarine ABI mismatch, not the mediatek driver. The analysis below is kept for history.

Trial via a transient unit (the installed unit is still root):
`systemd-run --unit=alarm-trialN -p Type=oneshot -p RemainAfterExit=yes -E SUNSTONE_SESSION_USER=alarm -E HYPRLAND_FLAGS= --no-block /usr/local/bin/sunstone-session.sh`

Done so far:
* `sunstone-session.sh` changes:
  * Runtime dir defaults to `/run/user/<uid>`.
  * Hyprland runs as `su -l … dbus-run-session -- Hyprland`, because there is no user
    manager and so no session bus, and quickshell needs one.
  * `AQ_NO_HARDWARE_CURSORS=1` is exported into the compositor's own environment.
    `hl.env` only reaches child processes.
  * The terminal launch uses the Lua dispatch form. It is opt-in via `SESSION_TERM`.
  * The instance lookup uses `ls -t`.
* quickshell had been installed without its dependencies. Installed: cpptrace, jemalloc,
  qt6-base, qt6-declarative, qt6-svg, qt6-wayland (+8 deps, 35 MiB, no core upgrades).
* `/home/alarm` was owned by root, 2408 entries in all. Fixed with `chown -R alarm:alarm`.
* `monitors.lua`: DSI-1 1200x2000, transform 1, scale 1.25 (the user finds it a good size),
  `cursor.no_hardware_cursors = 1`, GDK_SCALE 1.

Result (corrected by later tests):
* The bar, background and notifications layers come up.
* **The displayed frame freezes intermittently. The trigger is not the config.**
  * plane-0 stays on one fb and nothing new reaches the glass, while Hyprland keeps
    running and `hyprctl cursorpos` still tracks touch.
  * It hit the full Omarchy config every time it was tried (with and without autostart,
    blur/shadows, catch-all monitor rule, software cursor).
  * It also hit root's plain config run as `alarm`, which had been live in two earlier
    runs, and the root session once after a restart with a software cursor.
  * The first session after a power-cycle has always been live.
  * No kernel messages: no flip_done timeouts, no DRM or panfrost errors.
    `drm: Cannot commit when a page-flip is awaiting` appears in live sessions too.
  * `grim` never works on this GPU path (it times out in live sessions as well), so it
    is not a freeze test. `docs/lab/frozen.sh <uid>` samples plane-0's fb id while a
    clock terminal repaints, but it reported FROZEN on a session with no visible clock
    window, so treat it as unverified.
* **Pointer arrow is drawn offset from the real cursor.** Input is exact: an edge swipe
  covers X 0-1984 and Y 31-1199, and a centre tap lands at (1025, 651).
  * A 10-band test card (`docs/lab/mkgrid.py`, `docs/lab/bands.sh`) shows the panel
    image is linear and centred.
  * The arrow is drawn off horizontally: cursor x 1000 is drawn near 770, x 1900 near
    1500, independent of y. The direction changes between sessions.
  * Hyprland programs the cursor plane (plane-3) correctly: a 600x1000 buffer at
    `crtc_x = y - 1`, `crtc_y = 2000 - x - 597`, negative near the right edge.
  * So the misplacement is in the mediatek plane path. `mtk_plane_atomic_async_check()`
    runs `drm_atomic_helper_check_plane_state()` on the *old* `plane->state`, so async
    cursor moves use stale clipped src/dst rectangles.
  * Workaround in `monitors.lua`: `cursor.invisible = true`. Touch needs no arrow.
    Do not use `no_hardware_cursors`: it only applies from startup, and it was active in
    every frozen root session.

**Hazards found:**
* `hyprctl dispatch dpms off` hung the DRM commit.
* **Any read of `/sys/kernel/debug/dri/*/state` then blocks in D-state** and takes the ACM
  console shell with it. This happened twice, and each time only a power-cycle recovered it.
* Do not read debugfs DRM state while a session may be wedged, and do not DPMS the panel.

## 7. Next

1. The intermittent freeze is a display-driver problem: it needs instrumentation of the
   mediatek CRTC's vblank and flip-event path (count events per commit, log a commit whose
   event never arrives).
2. Fix `mtk_plane_atomic_async_check()` to check the new plane state, then drop
   `cursor.invisible`.
3. Only then switch the installed unit to `alarm`.

Guardrails unchanged: no `reboot`/`poweroff` from the shell; `ACM_DEV=/dev/ttyACM1` (the
QinHeng dongle is ttyACM0 on this host now); never touch the console during a push.
