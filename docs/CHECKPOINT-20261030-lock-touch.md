# Checkpoint — 2026-10-30 (touch lock screen, power key, Qt 6.12 shell fix)

Fire Max 11 "sunstone" → Linux/Omarchy port. Follows `docs/CHECKPOINT-20261023-image-installer-plan.md`.
**Nothing was flashed** — still p20 = v2-AQ, kernel #29, the hand-grown p26 rootfs. All changes
below are deployed to the tablet by hand and committed: main `4998653` (`linux/sunstone-rootfs/`,
docs) and omarchy-arm `sunstone-touch-notifications` `0361cf60` (= `image/omarchy.pin`), both
pushed to Gitea.

## One-line state

Lock-before-sleep is back on: the lock screen is typed on with squeekboard (drawn above the lock),
the power key works like a tablet's, and the shell's colours survive Qt 6.12 (upstream fix
cherry-picked). Ideas list from omarchy-mobile below.

## Resume here

1. Tablet: <lan-ip> (`ssh -o HostName=<lan-ip> -o HostKeyAlias=<lan-ip>
   sunstone[-root]`); it idles to suspend after 10 min (wake: power key or cover). USB console:
   host `/dev/ttyACM1`. Passwords: `alarm`/`alarm`, root `alarm` (see Done 2).
2. State left: lock-before-sleep on; the lock screen types on squeekboard; power key as in Done 5.
   Tablet `/usr/share/omarchy` = fork `0361cf60` for every file changed since `8c61e4da`
   (checked by sha256 2026-10-30); overlay files = main `4998653`.
3. Before touching the shell over SSH: `export LANG=C.UTF-8`, take `OMARCHY_PATH`,
   `WAYLAND_DISPLAY`, `HYPRLAND_INSTANCE_SIGNATURE` from `systemctl --user show-environment`,
   and restart it (`omarchy-restart-shell`) only when `omarchy-hyprland-session-locked` exits 1.
   After a fork change, deploy every changed file and compare sha256s before restarting.
4. Next work (pick one): omarchy-mobile ideas 3 (lock PIN pad), 5 (touch notifications/menus),
   6 (quick-settings sheet); or the carried items in Open 4. Waiting on the operator: Open 2-3 and
   idea 4 (SSH before setup).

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

## Addendum 2026-10-31: lock PIN pad (deployed to the tablet by hand, see the end)

omarchy-mobile idea 3, done our way: a **separate lock-screen PIN**, not a numeric account
password (sudo, polkit and login keep the password). Fork worktree `tools/omarchy-arm-lock`
(branch `sunstone-touch-notifications`, commit `f1d64304`, pushed; `image/omarchy.pin` moved to it):

- `bin/omarchy-lock-pin status|set|remove|verify`: sha512crypt hash + PIN length in
  `~/.local/state/omarchy/lock-pin` (0600); PIN over stdin; five wrong in a row lock it out 30 s,
  doubling to 10 min (`lock-pin-failures`). Exit 0 right, 1 wrong, 2 none, 3 locked out, 4 bad.
- `bin/omarchy-setup-security-pin` / `bin/omarchy-remove-security-pin` (gum, floating terminal;
  the current PIN is asked for first) behind **Setup > Security > Lock PIN** and **Remove >
  Security > Lock PIN** (`default/omarchy/omarchy-menu.jsonc`).
- `shell/plugins/lock/Keypad.qml` (after omarchy-mobile's, MIT), `LockView.qml` (`pinConfigured`,
  `pinLength`, `padShown`; the pad submits by itself at the PIN's length; "ABC"/"123" in the field
  swaps to the password and keyboard and back; a tap no longer calls squeekboard up while the pad
  is in charge, and the pad folds it), `Service.qml` (watches the PIN file, `submitPin` runs the
  helper with the PIN on stdin, lockout countdown in the field, `pin` in `lock status`).
- Tests: `test/shell.d/lock-pin-cli-test.sh`, `lock-pin-pad-test.sh` (+ fixture; runs on Qt's
  offscreen platform, no compositor). Both pass; the existing overflow lock test, the menu tests
  and `./test/cli` still pass.
- Overlay (main): `sunstone-power-key` skips the squeekboard call when a PIN is set; README note.

**Deployed 2026-10-31** (all sha256s compared): the three `bin/` scripts, `lock/*.qml`, the menu
JSONC, the tests, and `/usr/local/bin/sunstone-power-key`; `omarchy-menu refresh`; shell restarted
while unlocked. Both tests pass on the tablet. Checked live with a test PIN (since removed): the
lock shows the pad and "Enter PIN", squeekboard stays down (`Visible false`), a wrong PIN reads
"Wrong PIN (1)", the right one unlocks (digits via `wtype`, the hardware-key path; the touch path
is covered by the fixture). **No PIN is set now: set one from Setup > Security > Lock PIN.**
Backup of the replaced files: `/root/omarchy-bak-20261031/before.tar`; staged copy
`/root/deploy-lockpin-20261031`. The tablet's menu JSONC carried a hand-added row not in the
repo, `setup.tablet` ("Tablet setup" → `sunstone-setup`); it is now in the fork (`f1d64304`, guarded on the
command) and deployed. Fork and main committed and pushed. **Image rebuilt 2026-10-31** with
the pin (`image/build-rootfs-docker.sh prep,omarchy,overlay,finish`, `build/build-rootfs-20261031.log`):
tarball `build/sunstone-rootfs.tar.zst` sha256 **`660227c059f2d3683639643fe5a249a09eee9c2644319d57189b3624dc867bdf`**
(2.72 GiB). **QEMU boot PASS** (`build/qemu-boot-test-20261031.log`: no failed units, keyring
created, root fills its disk). **Release rebuilt** (`image/make-release.sh`,
`build/make-release-20261031.log`): `build/release/` boot.img `19147974…` (unchanged, v2-AQ, kernel
#29), userdata.img sparse **`e563efcd370d34f6e3e7f3818eab36adaf474d65ea3f27855ca73a774a62f739`**
(10.1 GiB), BUILD-INFO from `5669397`, pin `f1d64304`. **`qemu-boot-test.sh release` PASS**
(`build/qemu-release-test-20261031.log`: root grew 14 → 20 GiB, no failed units). This release
has not been flashed; the installer's first real run on hardware is still open.

**Later on 2026-10-31: the PIN is set on a number pad, not in a terminal.** The floating gum
terminal was covered by squeekboard on the tablet. Now `shell/plugins/lock-pin/` (overlay
`omarchy.lock-pin`: `PinCard.qml` with current / new / confirm steps or remove mode, on
`shell/Ui/NumberPad.qml`, moved there from the lock plugin) is what Setup > Security > Lock PIN
and Remove > Security > Lock PIN open; the two gum scripts are gone. Test
`lock-pin-card-test.sh` drives the card against the real helper offscreen. Also committed: the
tablet's `shell/plugins/tablet-setup/` overlay (first-boot setup), which had been hand-deployed
since 10-23 and was in no repo. Fork `020548d8` (pushed), `image/omarchy.pin` moved to it.
Deployed to the tablet (sha256-checked, shell restarted unlocked): the overlay opens and draws
the pad (screenshot checked). **Image not yet rebuilt on this pin.**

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
