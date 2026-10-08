# CHECKPOINT — 2026-09-19 — MADCTL sweep + j606f porch port (continued from columns-rotation)

**Resume here.** Supersedes prior for transport timing and MADCTL probe state.

## State after this session
- MADCTL sweep complete: values 0x00, 0x20, 0x40, 0x60, 0x80, 0xa0, 0xc0 all sent via dcs_tail=1 and accepted (0 writes) on tg_inx seq=1.
- j606f porch ported (2-line edit + comment): tg_inx_mode now uses 58/2/60 h + 26/2/93 v, clock=167983.
- Module rebuilt (make ... modules), sha 833fafa1..., deployed to /tmp (verified), insmod'ed.
- Verified active: modetest -c now lists 
  1200 1258 1260 1320  2000 2026 2028 2121 167983 (was 1240/1248/1276 ... 2200 168432)
- modetest -s 36:1200x2000 exercised (set on crtc, fb0 created in dmesg).
- Current load: seq=1 (tg_inx), dcs_tail=1, madctl=0x00, vdo_mode=6, new timings.
- Card/connector: 36 DSI-2 (or varies on reload), fb active.
- Touch: still no /dev/input/events (no gpio_shared_proxy / i2c-hid stack loaded this boot).
- Fastboot/TWRP still blocked.

## Evidence
- dmesg confirms prepare seq=tg_inx, dcs_tail writes including MADCTL.
- modetest output post-reload confirms new mode timings from driver get_modes.
- All reloads clean (no oops).

## Next (cost order, per prior)
1. Visual on glass with current (new porch + madctl=0x00): report if rotation fixed (titlebar upright?), columns reduced, or still 6 vertical + rotated.
2. Retry promising MADCTL (e.g. 0x60 MV+MX?) with new timing if 0x00 not it.
3. Vendor ext_*_params deeper parse (host): pll_clk confirmed 538 (tg)/533 (kd) at struct offset 0; full struct 59kB — lanes/rate/format fields not obvious in first 512B (mostly zero after pll). May need struct definition from vendor headers or more decompile.
4. Touch bring-up: load gpio_shared_proxy + i2c-hid-of + hid-multitouch (see 20260917 §7.2 recipe).
5. Parked: wlan (CFG80211), GPU PD count, persistent units.

## Resume order (this boot, no power cycle)
rmmod panel... ; insmod /tmp/... drm=1 seq=1 dcs_tail=1 madctl=0xXX vdo_mode=6
(then modetest via chroot or compositor if needed for visual)

Do not reboot from shell.
