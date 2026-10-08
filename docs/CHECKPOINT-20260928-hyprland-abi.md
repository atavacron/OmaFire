# CHECKPOINT — 2026-09-28 09:30 — freeze and pointer offset were a Hyprland/aquamarine ABI mismatch

**Resume here.** The Omarchy session runs as `alarm` on kernel #19 (unchanged), with the top bar,
a live display and the pointer under the finger. The installed unit now starts `alarm`, but that
has **not yet been tested on a cold boot**.

## 1. Root cause

`hyprland 0.56.1-3` (built Aug 1) links `libaquamarine.so.13`. The Sep 5 install used `pacman -Sdd`
and put in `aquamarine 0.15.0-2`, which is `libaquamarine.so.14`. A hand-made symlink
`/usr/lib/libaquamarine.so.13 -> libaquamarine.so.14` (dated Jul 29, owned by no package) let the
old Hyprland load the new library. Upstream commit `cf056dc` ("output: add timing and cursor plane
utils") had added virtual methods to `IOutput`, so the vtable layout no longer matched.

The proof, from gdb on the live compositor: `Monitor::CMonitor::scheduleFrame` passes all its
guards (aquamarine session active, `m_sessionActive`, `m_enabled` all 1), then tail-calls vtable
slot 11. That slot resolves to `Aquamarine::CDRMOutput::cursorPlaneSize()`, not `scheduleFrame`.

Effects:
* **Freeze.** Damage never schedules a frame. Frames came only from aquamarine's own paths:
  page-flip chaining, and `moveCursor` on touch. That is the "updates for a short burst after a
  touch, then stops" pattern. `WAYLAND_DEBUG` on a clock foot showed the compositor releasing each
  buffer and never sending the `wl_callback.done`.
* **Pointer offset / 582x630 cursor buffer.** Other shifted virtual calls; gone after the fix.

## 2. Fix (applied)

`pacman -S hyprland aquamarine hyprtoolkit hyprland-guiutils iniparser`. That is exactly 5 packages,
48.6 MiB, no core libraries, previewed with `--print` first and approved by the operator:
hyprland 0.56.2-3, aquamarine 0.15.1-1, hyprtoolkit 0.6.0-1, hyprland-guiutils 0.2.2-4, iniparser 4.3.0-1.
Then `rm /usr/lib/libaquamarine.so.13`. `ldd` shows Hyprland and hyprtoolkit on `.so.14`, with nothing
missing. The old packages are still in `/var/cache/pacman/pkg` for rollback (the rollback would also
need the symlink back).

Verified untouched for 25 s, root and `alarm` sessions alike: 5 commits/s from the clock, every frame
callback answered, 60-61 vblank IRQs/s. The operator confirmed the clock ticks, the pointer sits under
the finger, and the bar is visible.

## 3. Retracted (the driver was not at fault)

* **The cmdq lost-flip theory.** This board's `syscon@1c01d000` has no `mboxes` and `disp_mutex`
  has no `mediatek,gce-events`, so `cmdq_client.chan` is NULL. The driver writes registers from
  the CPU in the OVL vblank IRQ, and `mt8188/mt8195` have no `shadow_register`. An instrumentation
  patch to `mtk_crtc.c` was written, then reverted unbuilt; the tree matches
  `_wifi-scratch/pre-0050-backup/`.
* **`mtk_plane_atomic_async_check`.** It still uses the old state, a real upstream bug, but it is
  unreachable here. aquamarine uses full atomic commits (`supportsAsyncCommit: false`), never
  `legacy_cursor_update`.
* **"plane-0 stuck on one fb" as a freeze signal.** It was wrong: in the broken build a live
  session also sat on fb 64 while rendering into it. `docs/lab/frozen.sh` is unreliable; do not use it.
* **`OVL INTEN=0` while idle** is correct DRM behaviour. The vblank IRQ turns off 5 s
  (`vblankoffdelay`) after the last flip.

## 4. Changes

* `linux/rootfs/etc/systemd/system/sunstone-session.service`: `SUNSTONE_SESSION_USER=alarm`, and the
  `--i-am-really-stupid` line dropped. Installed and `daemon-reload`ed.
* `sunstone-session.sh`: new `SESSION_ENV` (VAR=value words for the compositor, e.g. `AQ_TRACE=1`;
  `su -l` drops the unit's environment).
* alarm `monitors.lua`: removed the `cursor.invisible` workaround.

Lab tools in `docs/lab/`:
* `wlclock.sh <uid> [s]`: a clock foot under `WAYLAND_DEBUG`, with per-second commits,
  frame-dones and vblank IRQs. This is the freeze test to use now.
* `wlwatch.sh <log> [s]`: the same counts for a running clock client.
* `aqtrace.sh [s] [script]` with `aqtrace.gdb`, `hltrace.gdb`, `schedflags.gdb` and
  `schedtarget.gdb`: attach gdb to Hyprland with dprintf breakpoints, kick one frame, detach.
* `ovlregs.py`: reads OVL EN/INTEN/INTSTA via `/dev/mem`.
* `pfgap.sh`: commits without page-flip events in an `AQ_TRACE` log. Hyprland's log writer stopped
  about 8 min into the traced session, so the tail of that log is not trustworthy.

## 5. Dark-but-backlit screen: panel driver hang on display re-enable (fixed)

* Chain: no touch input reached Hyprland, so Omarchy's idle ran screensaver (150 s), lock (300 s),
  then display off (`dpmsStatus: 0`). The next display power-up hung forever.
* Cause: `panel_pwr_probe` took the not-our-SKU `goto attach` **before**
  `INIT_DELAYED_WORK(&p->bl_work)`, but drm can bind that node (`1c008000.disp_dsi0.0`) and its
  `panel_prepare` calls `mod_delayed_work` on the zeroed work. At boot: WARNs at
  `workqueue.c:2557/2559`. On re-enable: `try_to_grab_pending` spins at 100 % sys in the commit
  ioctl, so Hyprland survives `kill -9` and only a power-cycle clears it (SysRq `l` trace).
* Fix: init the work and its cancel action before the SKU check. Module sha `dd8167a6d592064c`
  in `/usr/lib/modules/7.2.3-dirty/extra/`, old one kept as `panel_pwr_nt36523b.ko.a4f6d6f5`.
  Cold boot confirmed: 0 workqueue WARNs, desktop up.
* Also set Omarchy stay-awake (`~alarm/.local/state/omarchy/indicators/stay-awake`, mirrored in
  `linux/rootfs`): with no keyboard the lock screen cannot be dismissed.
* A display off/on cycle on the fixed module has not been tested yet (DPMS-off guardrail).

## 6. After the hang: touch dead on warm boots, dark panel on cold boots

* "Touch died at 440 s" was wrong: `sunstone_mt_fix`'s `note()` stops after `debug_limit`, so the
  `down 1 N` lines end at N=9. Touch worked until the display hang (~10:17).
* Boots after the hang (classified by `Failed to enable vdd: -EPERM` / `Enable pp1800 fail`):

  | boot | rails at boot | display | touch |
  |---|---|---|---|
  | 05:33, 05:55, 09:39 | warm (on) | ok | ok |
  | 10:26, 10:48 | warm (on) | ok | 0 CTP IRQs, rebind gives "incorrect report" |
  | 11:01, 11:18 | cold (off) | dark + backlit, DSI IRQs ~60/s, 341/0 init | `bind 0-0001` ENXIO |

* The old module (`a4f6d6f5`, source-identical except the fix, `srcversion 021A579B…`) is back in
  place for the A/B; the fixed build is `/root/lab/panel_pwr_nt36523b.ko.585797ba`.
* Boot changes made (all in `linux/rootfs`, installed): `sunstone-mt-fix.service`
  `After=sunstone-display-up.service`; `sunstone-display-up.sh` step 4b re-probes the CTP after the
  drm=1 reload; `panel-pwr-rebind.service.d/10-pwr-fix.conf` loads `sunstone_pwr_fix` first
  (cold boot: pp1800 no longer fails, verified 11:18 boot).
* `sunstone_mt_fix` `rmmod` hits `refcount_t: underflow; use-after-free` in `mt_fix_exit`.
* Holding power makes the tablet reboot on its own; whether LK then brings the panel up (logo)
  decides warm vs cold. Live `docs/lab/redisplay.sh` (full warm-style bring-up with rails on) did
  **not** bring the picture back on the cold boot.

**Recovered (12:06 boot).** Booted the busybox recovery ramdisk: `VRF18=enabled` there
(`/sys/class/regulator/*/{name,state}`). Then `sync; reboot -f` from that shell (plain `reboot` is
ignored by its init; one-time operator-approved exception to the no-reboot rule) gave a warm Linux
boot: 0 vdd/pp1800 failures, all four units active, desktop visible, touch confirmed by the operator
(197 CTP IRQs / 7416 `sunstone-pen` bytes in 12 s, `docs/lab/ctpraw.sh`). **Cold-state recovery
recipe: recovery ramdisk, then a software reboot. Do not leave the tablet powered off.**

* The installed panel module is still the old `a4f6d6f5` (the copy of `585797ba` never landed; the
  console hung during it on the cold boot). Safe only while stay-awake prevents display off.

## 6b. Cold boot: VRF18 was never actually written

The PMIC is an **MT6359P** (`HWCID 0x5930`, lab-log 09-07; the upstream driver switches tables at
`>= 0x5930`). On the P revision VRF18 is `CON0 0x1bac` / `MON 0x1bb0`, and VRF12 is `0x1bbe`. The
16 Sep "write protection" test wrote `0x1ba8` and used `0x1bb8` as its control, which are MT6359
(non-P) addresses, so both writes hit other registers. The conclusion "the kernel cannot turn
VRF18 on" is unproven.

New module `linux/sunstone-mods/sunstone_vrf18_on/` (sha `caaa52f9`): checks HWCID, logs
CON0/MON, sets `0x1bac` bit 0 and polls MON bit 0. `enable=0` = report only. Not yet run.

**Hazard:** `grep` of `/sys/kernel/debug/regmap/10024000.pwrap/registers` (reads the whole map
over pwrap) hung the tablet at 12:2x on the warm 12:06 boot. Never read that file.

**Result (cold boot 12:35):** `enable=0` reported `CON0 0x0001 MON 0x0003` - VRF18 was already
**on**. Rails are not the cold-boot problem; the module is not needed (kept as a diagnostic).

### The actual cold-boot failures

1. **Panel black, backlight lit.** The boot-time init logged `init: write 0 (cmd 0xff, 2 bytes)
   failed: -62` and then "0 failed" (the counter resets on success). Write 0 is the `0xff` page
   select, so the other 340 writes went to the wrong page. A later re-init (no failure) lit the
   panel. Fix: `panel_send_init` retries each failed write 3x with 20 ms between attempts; the
   summary now reports `N retried`. Module sha `82d6c43f` (also carries the §5 `bl_work` fix),
   **installed** in `extra/`; the old one is `extra/panel_pwr_nt36523b.ko.a4f6d6f5`.
2. **Touch probe reads a garbage report descriptor** (`hid-generic ... unknown main item tag 0x0`,
   no input device) when re-probed ~1-3 s after the panel reload, so `sunstone-mt-fix` times out.
   Fix: `sunstone-display-up.sh` step 4b retries unbind/bind (2 s + 2 s) up to 5x until an input
   named `hid-over-i2c 0603:6E0C` exists. sha `780b6905`, **installed**; old copy
   `/root/lab/sunstone-display-up.sh.de44`.
3. **Ordering:** touch only scans after a panel init that *follows* the CTP bind. Re-binding the
   CTP after the panel is up gives zero CTP IRQs on touch. Boot order (display-up -> mt-fix ->
   session -> first commit = panel prepare) already satisfies this.

Verified by hand on the 12:35 cold boot: redisplay (panel reload, CTP retry, mt-fix, session)
gave desktop + touch.

**Unattended cold boots with both fixes:**
- 13:06 boot: stalled in userspace (plymouth-quit and cups timeouts, the console never answered,
  and the panel was never prepared). Its kernel log has the usual early oops. Cause not yet known.
- 13:25 boot: desktop up unattended (`init ... 0 failed, 1 retried`, so the retry fired). Touch
  showed 0 IRQs at first, then worked by itself a few minutes later, with nothing changed.

### Touch in Omarchy: mode 0 works now

Hyprland 0.56.1 `onTabletTip` sends only `PROTO::tablet->down/up`, with no click emulation, so
mode 4 moved the cursor but taps did nothing. Mode 0 (protocol-B, `sunstone-touchscreen`),
retested on the current stack: Hyprland lists it under `Touch`, and **taps work in the bar**.
The 09-27 "mode 0 is ignored" result was on the old stack. `sunstone-mt-fix.sh` now defaults
to `SUNSTONE_MT_MODE=0` (sha `c0094efb`, installed; the old copy is
`/root/lab/sunstone-mt-fix.sh.87ba`).

## 7. Open

1. The fixed panel module is installed (`82d6c43f`, §6b). Still to do: test one display off/on
   cycle deliberately, then drop stay-awake.
2. **udevadm oops at ~18 s every boot**: NULL deref in `kobject_uevent_env` from `uevent_store`
   (a driver's `uevent` attribute). Taints the kernel `D`. Likely one of the out-of-tree modules.
3. **p26 ext4 errors** (block bitmap / bg descriptor inconsistent): needs an offline `fsck`.
4. ~~Tapping the top bar does nothing.~~ Fixed with mode 0 (§6b). Continued in
   `CHECKPOINT-20260928-1000-coldboot-touch-grok.md`.
5. The console is `ACM_DEV=/dev/ttyACM2` on this host now (the QinHeng dongle is ttyACM0).

Guardrails unchanged. The package rule is now: only a previewed, matched set with operator approval.
Never use `-Sdd` for Hyprland-stack packages again.
