# Checkpoint — 2026-12-19 18:41 UTC: software shutdown hangs / "reboots" instead of powering off

**Status: fixed in the overlay (4 drop-ins), installed and verified on the device; the USB-in wake
is a separate PMIC behaviour, still open.** Nothing flashed; the fix is rootfs config only.

## Symptom (owner report)

`shutdown` from the menu, or the power button's menu, "reboots" instead of powering off. On
battery the *software* shutdown hung instead (screen off, no power-off) until a long-press.

## What it actually was — two different things

### 1. USB attached: it powers off, then the PMIC turns it back on (`bootreason=usb`)

| evidence | |
|---|---|
| journal, boot -2 of 2026-12-19 (12:28:50) | `Finished System Power Off` → `systemd-shutdown` → clean handoff to the kernel |
| journal, boot -1 | `Booting Linux on physical CPU 0x0` at **the same second** |
| preloader's record, `androidboot.bootreason=` | the boot after every poweroff = **`usb`**; the boots after `reboot` = `reboot` |
| LK strings (`docs/lab/sunstone-extract/lk-strings/lk.strings`) | `mt_power_off new` → `pmic_charger_auto_on %d` → `upmu_is_chr_det`; then `< Kernel Power Off Charging Detection Ok>` → `POWEROFF CHARGING` |
| kernel | no PMIC power-off hook exists for MT6359 in mainline (`drivers/mfd/mt6397-core.c` has none); `poweroff` = PSCI `SYSTEM_OFF` → the firmware. The watchdog was correctly stopped (`watchdog_stop_on_reboot`); `watchdog did not stop!` in one boot was from a *reboot* boot and a red herring. |

So: the device **does** power off; MTK's power-off path reads a PMIC "charger auto power-on"
flag and, with a charger present, powers on again into LK's power-off-charging mode. Fire OS
shows the battery animation there; this image has no charging UI, so LK falls through to a
normal boot. Plugging the cable into the off tablet boots it too — same flag.

**Switch:** kaeru exposes it: `fastboot oem off-mode-charge` (its strings: `off-mode-charge`,
`set off-mode-charge failed`). Read/write needs a power-cycle into kaeru (`tools/boot-fastboot.sh`);
not done yet. The kernel alternative is a tiny `register_sys_off_handler` module clearing the
charger power-on bit before `SYSTEM_OFF`; its register address is not in the repo (MT6359 TRM).

### 2. On battery: `poweroff` hung inside PID 1 (race)

| evidence | |
|---|---|
| journal, boot `49d28173…` (2026-12-19 12:30→13:04, 33 min, full Hyprland session) | PID 1's **last line at 1989.50 s** (`Stopped Getty on tty1`); it had *enqueued* `Stopping Bluetooth`, `colord`, `IIO Sensor Proxy`, `polkit`, `upower`, `udisks2` at 1989.45–.46. The **user manager (PID 600)** kept logging until 2016 s: finished its own teardown at 2000.1 s, then `Failed to abandon session scope: Connection timed out` / `Failed to retrieve unit state: Connection timed out` — i.e. **PID 1 stopped answering D-Bus for 14+ s**. |
| journald | never logged `Journal stopped` for that boot (it does on every clean shutdown); the system journal's final segment for that boot is missing; `user-1000@…journal~` is a torn file |
| pstore (ramoops 0x5ec10000, 896 KiB, console enabled) | **empty** → no kernel panic |
| kernel config | `DETECT_HUNG_TASK`, `SOFTLOCKUP_DETECTOR`, `WQ_WATCHDOG` all **off** → a blocked PID 1 prints nothing, anywhere |
| user@1000.service | `Before=shutdown.target`, `TimeoutStopSec=5s` (Omarchy `10-faster-shutdown.conf`); PID 1 went silent *before* 5 s could elapse → it was not waiting on the user manager |
| bluetoothd A2DP teardown | **not** the cause: the clean shutdown of boot -2 also unregistered 21 endpoints |
| `iio-sensor-proxy.service` | `Type=dbus` (stop completes only when the bus name is released) with two live `monitor-sensor` clients (`sunstone-autorotate`, `sunstone-autobrightness`, transient user units) being killed by the **user manager at 1989.47**, while PID 1 was stopping the proxy at 1989.45 and `dbus-broker` was next |
| a second full-session shutdown over SSH (13:05→13:14) | **clean**, same path — so a race, not "session up = hang" (1 of 2 before the fix) |

Mechanism (best-supported, not single-step-proven): PID 1's shutdown transaction and the user
manager's ran concurrently; the session's D-Bus clients were being torn down at the same instant
PID 1 stopped the D-Bus-activated daemons and the broker they release their names through.
PID 1 blocked; the kernel was alive; nothing could time it out because the shutdown watchdog was
at the 10-minute default and the stall detectors are compiled out.

## Fix (overlay only; `linux/sunstone-rootfs/etc/systemd/`)

| file | effect |
|---|---|
| `system/iio-sensor-proxy.service.d/20-stop-after-session.conf` | `[Unit] After=user@1000.service` — at shutdown the session stops **first**, the proxy after |
| `system/bluetooth.service.d/20-stop-after-session.conf` | same for `bluetooth.service` |
| `system/iio-sensor-proxy.service.d/30-type-simple.conf` | `[Service] Type=simple` — SIGTERM + exit is the whole stop; no bus-name-release handshake |
| `system.conf.d/20-sunstone-shutdown-watchdog.conf` | `[Manager] ShutdownWatchdogSec=30s` — if PID 1 ever stalls again, the hardware watchdog resets the tablet in 30 s instead of 10 min (manager-level: applies from the next boot) |

`dbus-broker` deliberately **not** ordered: `user@1000.service` is already `After=dbus-broker.service`,
so `After=user@1000` on the broker would be a cycle (checked live, and by the negative control
below). Omarchy's `DefaultTimeoutStopSec=5s` is kept. Nothing in `build-rootfs.sh` changes: the
overlay phase installs every file at any depth (`find -type f → install -D -m0644`).

## Verified

* Drop-ins as systemd parses them on the tablet (root-free `systemd-analyze --root`, staged with
  the 533 system units + the overlay): merged units load, no syntax error, **no ordering cycle**;
  negative control: a cyclic drop-in in the same root *is* reported (`Found ordering cycle:
  dbus-broker → user@1000 …`). `/tmp/hermes-verify-shutdown-fix.py` → 13/13.
* Installed on the device 2026-12-19 13:3x (owner typed the sudo password; `alarm` has no
  NOPASSWD): running manager shows `iio Type=simple`, both `After=` include `user@1000.service`,
  `dbus-broker` untouched, `systemctl is-system-running` = running.
* **Device test (boot `ac762cb1…`, 26 min, full session, USB attached):**

  ```
  1586.71  Stopping Bluetooth service…           (enqueued)
  1586.71  Stopping IIO Sensor Proxy service…    (enqueued; waits on After=user@1000)
  1587.84  Stopped Session 1 of User alarm       (session teardown finishes FIRST)
  1588.00  user@1000.service: Deactivated
  1588.53  dbus-broker.service: Deactivated
  1588.72  Shutting down. → Syncing filesystems → Journal stopped
  ```
  then `bootreason=usb` (charger attached — item 1). No hung-task lines. **One clean run of a race:
  strong evidence, not proof; the watchdog is the backstop.**

## Open

* `oem off-mode-charge` in kaeru: read, then set off (power-cycle into kaeru).
* Optional hardening for the next kernel build: `DETECT_HUNG_TASK=y`, `SOFTLOCKUP_DETECTOR=y`,
  `WQ_WATCHDOG=y` so a future PID 1 stall names the function instead of silence.
* Longer term: a kernel `SYS_OFF_MODE_POWER_OFF` handler for the MT6359 charger power-on bit.
