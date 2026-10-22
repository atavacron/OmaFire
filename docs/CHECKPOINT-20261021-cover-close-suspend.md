# Checkpoint — 2026-10-21 (sleep on cover close works)

Fire Max 11 "sunstone" → Linux/Omarchy port. Resume entry point. Covers the afternoon of
**2026-10-21**, after `docs/CHECKPOINT-20261021-suspend-groundwork.md`. **Nothing was flashed** —
the tablet is still on **p20 = v2-AQ, kernel #29** with the old hand-grown p26 rootfs. The
overlay changes below were deployed to p26 by hand and committed in `f159d66`.

## One-line state

**Closing the cover suspends the tablet, opening it (or the power key) wakes it** — on the
charger, with the USB cable to the PC: asleep 2.3 s after close, kernel resume and the USB console
back within 25 ms of open, WiFi associated 4.8 s after. Roadmap "tablet experience" #1 is done
except idle suspend.

## What was blocking it, and the fixes (`linux/sunstone-rootfs/`, commit `f159d66`)

1. **mtu3 refuses to suspend while a host has the gadget configured.** With the cable to a PC
   every suspend failed in under a second: `mtu3 112b1000.usb: PM: failed to suspend async: error
   -16` (`ssusb_gadget_suspend()` returns -EBUSY while `mtu->connected`,
   `drivers/usb/mtu3/mtu3_core.c:1040`). The 10-19 suspend only worked because it was on battery.
   The gadget is legacy `g_serial` (configfs `g1` has no UDC), so the lever is
   `/sys/class/udc/112b1000.usb/soft_connect`.
   *Fix:* `usr/lib/systemd/system-sleep/sunstone-usb-gadget` — `disconnect` before sleep,
   `connect` after. VBUS stays, so charging continues; the ttyGS0 console is gone while asleep.
2. **The lock screen cannot be unlocked by touch.** Omarchy's `omarchy-sleep-lock` locks before
   every suspend, and the Quickshell lock has no on-screen keyboard. Unlocked over SSH with
   `wtype` (XDG_RUNTIME_DIR=/run/user/1000, WAYLAND_DISPLAY=wayland-1); `alarm`'s password is the
   ALARM default.
   *Fix (temporary):* `home/alarm/.config/systemd/user/omarchy-sleep-lock.service` → `/dev/null`.
   Idle lock was already `"lock": "never"` on this tablet; the screensaver runs at 120 s.
3. **The waking power-key press opens Omarchy's system menu** (`XF86PowerOff → omarchy-menu
   toggle system`), and the screensaver kept running under it (the lock is what normally ends it).
   *Fix:* `usr/lib/systemd/system-sleep/sunstone-session` (ends the screensaver before sleep;
   `/run/sunstone-sleep` = `asleep`, then the wake time) and `usr/local/bin/sunstone-power-key`,
   bound in `sunstone-tablet.lua` after `hl.unbind("XF86PowerOff")` (Hyprland's Lua API has
   `hl.unbind(key)`, see `/usr/share/hypr/stubs/hl.meta.lua`); it drops a press within 2 s of
   wake and opens the menu otherwise.
4. `etc/systemd/logind.conf.d/15-sunstone-lid.conf`: `HandleLidSwitch=suspend`, on external
   power too. The cover switch (gpio-keys) already had the `power-switch` tag and wakeup enabled.
5. `sunstone-wifi` now logs the unload/load and warns if mt7921s is still loaded.

## Verified (journal, 2026-10-21)

- `systemctl suspend`, cable in: 07:04:49 → 07:20:04 asleep, power key woke it, Hyprland
  session intact, WiFi back in 5 s, gadget `configured` again, battery `Charging`.
- Cover: closed 07:26:12.6 → s2idle 07:26:14.9; opened 07:27:13.0 → resumed, gadget + WiFi
  driver back by 07:27:13.0, `wlan0: associated` 07:27:17.7.
- **Not yet confirmed by eye:** that the cover-open wake shows the desktop with no screensaver or
  menu, and touch works. The power-key menu fix was deployed between the two tests.
- **Charging across sleep:** the RT9467 charges autonomously. After three suspends its registers
  were unchanged: IAICR `0x03=0xea` (3000 mA, set once at boot), CHG_STAT `0x42=0x60`
  (charging), HZ clear (`0x01=0x10`), CHG_CTRL13 `0x0d=0x52` (watchdog enable bit 7 clear, per
  the datasheet layout as I read it). Not yet measured: the charge rate *during* sleep (plug in
  at ~30 %, cover closed 30 min, compare against cover open).

## Mistake, recorded so it is not repeated

To check the mtu3 fix without sleeping I wrote a script that set `/sys/power/pm_test=devices`
and then wrote `/sys/power/state`. **Kernel #29 has no CONFIG_PM_DEBUG**: the `pm_test` write
failed ("Permission denied"), the script did not check it, and the tablet went into a real
s2idle outside systemd for 32 minutes. On wake, logind's watchdog (3 min) had expired → SIGABRT
→ the session went down, and the operator rebooted. **Test suspend only with
`systemd-run --on-active=10 systemctl suspend` or the cover**; the sleep hooks also only run
under systemd-sleep.

## Open

1. ~~Lock screen touch input~~ and ~~idle suspend~~ **done the same day** — see "Lock screen keypad" below. Still to
   test by hand: cover close → wake to the lock screen → unlock on the keypad (the sleep lock was
   re-enabled after the keypad tests).
2. ~~Idle suspend~~ done (below).
3. ~~Battery poll fires during suspend~~ **fixed 2026-10-22** (below). The claim here that the
   installed 7.2.3-2 module had the PM ops was wrong: it was built from 3fb2231, before them.
4. ~~Omarchy battery status is blind~~ **fixed 2026-10-22**: the supply is `BAT0` (below).
   Separately, Omarchy's notification history persists across reboots — the "down to 10 %"
   notice seen after a reboot was the stored 2026-10-18 22:26 one.
5. The ~6 s at boot before `sunstone-usb-power` raises IAICR draws ~1.3 A from the cell.
6. Carried: Stage 2 installer (p26 fs decision, initramfs vs. TWRP), cups/ufw boot errors.

## Lock screen keypad (later on 2026-10-21, omarchy-arm `9acac7f8`, pin bumped)

`shell/plugins/lock/TouchKeyboard.qml` (QWERTY, one-shot shift, `?123` page, backspace, enter)
and `LockView.qml`: a touch-only `TapHandler` (passive grab) wakes the blanked panel — the lock
blanks it with DPMS 5 s after the last input, and a finger has no hover to wake it — and shows
the keypad; a hardware key hides it; the field moves above the keypad. Verified with injected
uinput touches (`tools/tablet-test/sunstone-touch.py`, copied to `/root/sunstone-touch.py`):
keypad appears, DPMS false → true on a tap, wrong password → "Authentication failed", `alarm` →
unlocked; then by the operator's finger (08:03:31). The sleep-lock mask is removed from the
overlay and the tablet. Deployed by hand to `/usr/share/omarchy/shell/plugins/lock/` (original
`LockView.qml` in `/root/lab/lock-backup-20261021/`).

**Gotcha: the Omarchy shell does not hot-reload.** Changed QML under `/usr/share/omarchy/shell`
only takes effect after `omarchy-restart-shell` (export `OMARCHY_PATH`, `PATH`,
`HYPRLAND_INSTANCE_SIGNATURE` over SSH). The first keypad "test" ran against the old lock view
for this reason. Quickshell's own log: `/run/user/1000/quickshell/by-pid/<pid>/log.log`.

The stray "screensaver over the desktop with the bar" the operator saw came after an SSH unlock
(`omarchy-shell lock lock` from SSH skips `omarchy-system-lock`, which is what kills the
screensaver); not seen after the keypad unlock.

## Later the same day: sudo, idle suspend, roadmap cleanup

- **sudo had never worked for `alarm`** — stock `/etc/sudoers` leaves `%wheel` commented out and
  Omarchy's drop-ins assume an installer enabled it; the tablet's p26 had also lost
  `/etc/sudoers` (`pacman -Qkk sudo`). Restored it from the package cache, and added
  `etc/sudoers.d/10-sunstone-wheel` (`%wheel ALL=(ALL:ALL) ALL`) to the overlay;
  `image/build-rootfs.sh` installs `etc/sudoers.d/*` 0440. `visudo -c` clean; `sudo` asks for the
  password.
- **Idle suspend** (omarchy-arm `56929feb`, pin bumped): an Omarchy idle `suspend` step
  (`omarchy-idle-set suspend N`, Setup > Screen timeouts > Suspend), off unless configured; activity
  after an idle lock cancels a pending suspend. The tablet is set to screensaver 120 s, display off
  300 s, suspend 600 s (`~/.config/omarchy/shell.json`, not in the image — Stage 3). Tested at 60 s:
  08:22:53 cycle → `systemctl suspend` → sleep lock up → s2idle 08:22:56; power key 08:24:20; keypad
  unlock 08:24:30. A screensaver timer frozen by sleep fires on resume but skips while locked.
- **Roadmap:** ufw and cups were already fine on kernel #29; DPMS/stay-awake done; row 7 done.

## 2026-10-22: battery as BAT0, poll paused across suspend (`linux-sunstone29-modules` 7.2.3-3)

- **The suspend fix had never shipped.** 7.2.3-2 was built from 3fb2231; the PM ops came later
  (257e56a) and were only ever a hand-copied module, which a package reinstall replaced
  (`strings` on the installed `.ko`: no `sunstone_bat_pm`; `pacman -Qkk`: 0 altered). The
  warning's trace (boot of 10-21, `[469.64]`, after "Suspending console(s)") is `poll_work →
  poll → i2c_smbus_read_byte_data` from `kworker` while the system was going down: the 5 s poll
  landing in the suspend window. It hit 1 of 4 suspends that boot.
- **`sunstone_battery`: supply renamed `battery` → `BAT0`** (and the USB supply's `supplied_to`).
  Omarchy (`omarchy-battery-present`, `omarchy-battery-status`'s `upower -e | grep BAT`) and
  upower (`battery_BAT0`) now find it: `Battery 100% · 0W / 28Wh`. Nothing in the overlay used
  the old name.
- 7.2.3-3 = -2 with only `extra/sunstone_battery.ko` changed (`linux/kernel-29/README.md`).
  Installed on the tablet (`pacman -Qkk`: 0 altered), module reloaded, `sunstone-usb-power`
  re-run (3 A). The package (`.pkg.tar.xz`, the tablet's PKGEXT) replaces -2 in
  `build/prebuilt-pkgs/` (-2 moved to `prebuilt-pkgs.old/`).
- **Verified:** two RTC-woken suspends (`echo +45/+60 > /sys/class/rtc/rtc0/wakealarm`, then
  `systemd-run --on-active=10 systemctl suspend`): no "Transfer while suspended".
- **Seen, not chased:** both RTC-armed sleeps ended 17-19 s *before* the alarm (journal times;
  the RTC runs 4 s behind system time), and `mt6359-rtc` was the only wakeup source that moved.
  Either the MT6359 alarm fires early or the s2idle timing is off. Nothing in normal use arms
  the RTC; it matters only for RTC-based tests or a future "wake to check the battery" timer.
- **The tablet's WiFi address changed** from `.102` to `.123` after a sleep (new DHCP lease).
  `~/.ssh/config` still says `.102`; `sunstone.local` (avahi) resolves. Pin a DHCP reservation on
  the router, or switch the SSH config to `sunstone.local`.

## Test-method traps found today (not product bugs)

- **Restarting the Omarchy shell while the screensaver is up leaves the bar drawn over it.** Hyprland
  fades Top-layer surfaces only on a fullscreen state change, so a bar re-created under an
  already-fullscreen screensaver stays at alpha 1 (`hyprctl layers -j`). Both "bar over the
  screensaver" sightings followed `omarchy-restart-shell` during a screensaver; a fresh launch, the
  power menu and a DPMS cycle all hide it correctly. Close the screensaver before restarting the shell.
- **omarchy-arm's test suite drives a reachable compositor.** Run on the host it found the PC's own
  Hyprland and ran runtime checks on the operator's desktop (no persistent change). Run only
  targeted files, with `WAYLAND_DISPLAY`/`HYPRLAND_INSTANCE_SIGNATURE`/`XDG_RUNTIME_DIR` unset.
  Pre-existing failures there: `bin-style` (`command -v` in omarchy-screensaver and
  omarchy-launch-screensaver, from `a1ec0348`) and three that need an omarchy-pkgs checkout.
- `journalctl --since HH:MM` on this tablet can return lines from other days (the corrupted
  journal file); use `-b --since "YYYY-MM-DD HH:MM:SS"` in watchers.

## Image

Rebuilt with `bash image/build-rootfs-docker.sh prep,custom,overlay,finish` (log
`build/rebuild-20261021b.log`) after `f159d66`: `build/sunstone-rootfs.tar.zst` sha256
**`b4e24e1261f3a7c134f41265e0a827d659759d6a79ba66a9488feb23be19c139`** (10.0 GiB tree → 2.84
GiB). QEMU boot test (`TMPDIR=build/tmp image/qemu-boot-test.sh all`, log
`build/qemu-boot-test-20261021b.log`): **PASS** (running, no failed units, keyring stamp).
**This tarball predates the lock keypad and still has the sleep-lock mask**; the next build needs
the `omarchy` phase for the new pin (see the omarchy-arm hazard below), so it is not yet rebuilt.

**Hazard: `tools/omarchy-arm` is not at the pin.** It is checked out on
`integrate/quattro-20261021` with ~4 200 staged changes (an upstream integration in progress,
index written 2026-10-21 03:46). The image's `omarchy` phase copies that working tree as-is and
only prints a NOTE when HEAD differs from the pin — a full build now would ship the half-done
integration. Finish or park that integration, check out `9acac7f8` there, then build with the
`omarchy` phase. (The keypad was built in a separate worktree on `sunstone-touch-notifications`
so the integration checkout was not touched.)

## Guardrails (carried forward)

As in `docs/CHECKPOINT-20261021-suspend-groundwork.md`. Plus: i2c-1 0x5b (RT9467) register
*reads* with `i2cget -f` are fine; no writes beyond IAICR without a charge-policy go-ahead.
