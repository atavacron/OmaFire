# Checkpoint — 2026-10-30 (touch lock screen, power key, Qt 6.12 shell fix)

Fire Max 11 "sunstone" → Linux/Omarchy port. Follows `docs/CHECKPOINT-20261023-image-installer-plan.md`.
**Nothing was flashed** — still p20 = v2-AQ, kernel #29, the hand-grown p26 rootfs. All changes
below are deployed to the tablet by hand and are in `linux/sunstone-rootfs/` and the omarchy-arm
worktree.

## One-line state

Lock-before-sleep is back on: the lock screen is typed on with squeekboard (drawn above the lock),
the power key works like a tablet's, and the shell's colours survive Qt 6.12 (upstream fix
cherry-picked). Ideas list from omarchy-mobile below.

## Done

1. **p21 dumped**: `backup/p21-rescue-20261030/p21-recovery.img` (sha256 `943054ec…`, = device).
2. **Stage 3 helper hardened**: `sunstone-setup-apply password` also refuses unless the user's
   shadow hash still matches the shipped `alarm` (perl `crypt`). Tablet note: a 10-23 helper test
   set **root's password to `alarm`**.
3. **Squeekboard over the lock** (`sunstone-tablet.lua`): `hl.layer_rule({ match = { namespace =
   "^osk$" }, above_lock = 2 })` (from omarchy-mobile's `phone.lua`). `omarchy-sleep-lock` started
   again (it was stopped, not masked).
4. **Lock keypad steps aside** (omarchy-arm, uncommitted in the worktree): the fork's own
   `TouchKeyboard.qml` (`9acac7f8`, 10-21) showed under squeekboard on a tap. LockView reads
   `~/.local/state/omarchy/toggles/lock-system-osk` (shipped in the overlay): keypad hidden, a tap
   calls squeekboard up (`sm.puri.OSK0 SetVisible true`); Service hides it 0.5 s after unlock.
5. **Power key** (`sunstone-power-key down|up`, press + release binds, after omarchy-mobile's
   `omamobile-keys`): short = lock and blank / light the screen; held 0.6 s = system menu; the
   wake-from-sleep press only lights the screen; `misc.key_press_enables_dpms = false`. Bugs found
   on the device and fixed: judging at release (Omarchy's idle wake had lit the screen →
   turned off again; now judged at key-down); `omarchy-shell lock isLocked` prints Qt's locale
   warning to stdout under `LANG=C`, so "locked" was never seen (now
   `omarchy-hyprland-session-locked`). Logs: `journalctl -t sunstone-power-key`.
6. **Keyboard watcher** (`sunstone-osk watch`): no hiding while locked (the lock takes window
   focus too), auto-show back on there (a lock taken from the screensaver had it off); flock, one
   per session. (Two `sh` processes are the pipe's subshell, not two watchers.)
7. **Qt 6.12 broke every shell colour** after a shell restart (bar/menu icons black, lock field
   white): Qt 6.12 (tablet upgraded 10-29) adds a QtQuick `Color` that shadows `qs.Commons`
   Color. The shell had run since 10-23 on the old Qt in memory, so a reboot would have shown it
   too. Fix: upstream omarchy-arm `93961ce8` + test `63cb437d` cherry-picked onto
   `sunstone-touch-notifications` as **`eb8ad886`, `f1534a23` (local commits, not pushed)**, plus
   our own two files pinned (`lock/TouchKeyboard.qml`, `panels/brightness/Panel.qml`).
   `test/shell.d/qtquick-color-pin-test.sh` passes; restart shows the 6 pre-existing errors only.
8. 35 h suspend on 10-28/29; journald's watchdog aborted once on resume (harmless so far).
9. hyprgrass re-pinned for Hyprland 0.57.0 (`packaging/hyprgrass-sunstone`, pkgrel 2).

Tablet backups of replaced files: `/root/omarchy-bak-20261030/before.tar` (fork files),
`/root/sunstone-power-key.bak-20261030`, `/root/sunstone-osk.bak-20261030`,
`/root/LockView.qml.bak-20261030`, `/tmp/sunstone-tablet.lua.bak` (lost on reboot).

## omarchy-mobile (github.com/derekross/omarchy-mobile) — ideas, ranked

Same stack (Hyprland Lua, Omarchy shell plugin format). Done from it: 1 and 2 below.
1. ~~OSK above the lock~~. 2. ~~Power key~~. 3. Lock PIN pad (their patches 0003/0011).
4. **Pre-setup SSH exposure**: an image install has `alarm/alarm` reachable by SSH from the LAN
   until setup finishes; theirs ships no password, locks root, key-only SSH. Operator's call (the
   defaults are deliberate). 5. Touch notifications/menus (patches 0017–0020; 0019/0020 apply).
6. Quick-settings sheet instead of side bars (their 1040×480 landscape ≈ our 1000×600 at scale 2).
7. Safe `omarchy update` wrapper; long term, a patch set over official Omarchy instead of a fork.
8. Screen-off sleep policy (`omamobile-sleepd`), wake-IRQ logging, standby-drain method.

## Open

1. ~~Commit~~ Done: fork `eb8ad886`, `f1534a23`, `0361cf60` (lock changes); `image/omarchy.pin`
   → `0361cf60`; both pushed to Gitea. The image tarball has not been rebuilt with the new pin.
2. Tablet `LANG=C` (`/etc/locale.conf`): Qt warns on every start; `C.UTF-8` is installed.
3. A "grace period" (a second press within N s wakes without the password) — offered, not asked for.
4. Carried: installer first real run, Stage 3 Setup screen, side bars, RTC early wake, quattro.

## Guardrails (carried forward)

As in the previous checkpoints. New: restart the shell only while unlocked (a restart under the
lock leaves Hyprland's dead-lock screen); check `omarchy-hyprland-session-locked` (exit 1 =
unlocked), not `omarchy-shell lock isLocked`, over SSH.
