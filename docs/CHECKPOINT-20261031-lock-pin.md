# Checkpoint — 2026-10-31 (lock PIN pad, PIN overlay, image rebuilt)

Fire Max 11 "sunstone" → Linux/Omarchy port. Follows `docs/CHECKPOINT-20261030-lock-touch.md`
(its 10-31 addendum is the forensic log of this day; this file is the resume point).
**Nothing was flashed** — still p20 = v2-AQ, kernel #29, the hand-grown p26 rootfs. Everything
below is deployed to the tablet by hand (sha256-checked) and committed: omarchy-arm
`sunstone-touch-notifications` **`3061c10c`** (= `image/omarchy.pin`), main up to the commit that
adds this file; both pushed to Gitea.

## One-line state

The tablet unlocks with a PIN on a number pad (the password stays reachable with "ABC"), the PIN
is set, changed and removed on the same pad from Setup > Security > Lock PIN, and the shareable
image is rebuilt on that fork commit (see Image below). The operator set a real PIN and confirmed
both the lock pad and the setup card work by touch.

## Resume here

1. Tablet: <lan-ip> (`ssh -o HostName=<lan-ip> -o HostKeyAlias=<lan-ip>
   sunstone[-root]`); it idles to suspend after 10 min (wake: power key or cover). "No route to
   host" usually means it is asleep. Passwords unchanged (10-30 checkpoint).
2. The omarchy-arm checkout `tools/omarchy-arm` is still mid-integration (`integrate/quattro-20261021`,
   thousands of staged changes): **do not touch it**. Work on the pinned branch in the worktree
   **`tools/omarchy-arm-lock`** (ignored by main's git); the image build fetches the pin from the
   shared object store, so commits there are enough.
3. Before touching the shell over SSH: `export LANG=C.UTF-8`, take `PATH`, `OMARCHY_PATH`,
   `WAYLAND_DISPLAY`, `HYPRLAND_INSTANCE_SIGNATURE` from `systemctl --user show-environment`
   (a bare SSH shell lacks `/usr/share/omarchy/bin`), restart the shell only while
   `omarchy-hyprland-session-locked` exits 1, and compare sha256s after every deploy.
4. Tests that touch QML run without a compositor: `QT_QPA_PLATFORM=offscreen` with
   `WAYLAND_DISPLAY` unset (the `lock-pin-*` tests do this themselves). Never run the whole
   `./test/shell` suite on the PC desktop.
5. Synthetic touches for checks: `tools/tablet-test/sunstone-touch.py` as root on the tablet
   (logical 1000×600 coordinates; `grim -s 1` screenshots match).
6. Next work (pick one): installer's first hardware run (image track; see Image), omarchy-mobile
   ideas 5 (touch notifications/menus) and 6 (quick-settings sheet), kernel #30 rebase
   (ROADMAP). Waiting on the operator: tablet locale `LANG=C`, pre-setup SSH exposure, grace
   period.

## Done (all in the fork unless noted)

1. **`bin/omarchy-lock-pin status|set|remove|verify`**: sha512crypt hash + length in
   `~/.local/state/omarchy/lock-pin` (0600), PIN over stdin, five wrong in a row lock it out 30 s
   doubling to 10 min. Exit 0 right, 1 wrong, 2 none, 3 locked out (seconds on stdout), 4 bad.
2. **Lock screen** (`shell/plugins/lock/LockView.qml`, `Service.qml`): with a PIN the lock shows
   `shell/Ui/NumberPad.qml` (after omarchy-mobile's, MIT), submits at the PIN's length, "ABC"/"123"
   swaps to the password + keyboard and back, folds squeekboard while the pad is up; a lockout
   counts down in the field; `lock status` reports `pin`.
3. **Lock PIN overlay** `shell/plugins/lock-pin/` (`omarchy.lock-pin`, `Pin.qml` + `PinCard.qml`):
   Setup > Security > Lock PIN (`{}`) and Remove > Security > Lock PIN (`{"mode":"remove"}`).
   Steps are numbered ("Step 1 of 3: your current PIN" …) and announce the next one; the pad keeps
   one size; a key takes its tap (the backdrop closes on a tap outside the card). The first cut was
   gum in a floating terminal — squeekboard covered it on the tablet; those scripts are gone.
4. **Menu**: the two rows above, plus **Setup > Tablet setup** (`sunstone-setup`, guarded on the
   command) which had been hand-added on the tablet.
5. **`shell/plugins/tablet-setup/`** (first-boot overlay, hand-deployed since 10-23) is now in
   the fork, byte for byte as on the tablet.
6. **Overlay (main)**: `sunstone-power-key` skips the squeekboard call while a PIN is set.
7. **Tests**: `lock-pin-cli-test.sh`, `lock-pin-pad-test.sh`, `lock-pin-card-test.sh` (the card
   against the real helper, offscreen). All pass on the host and on the tablet; menu, smoke and
   CLI suites still pass.
8. **Image**: `image/omarchy.pin` → `3061c10c`. Builds on earlier commits of the day
   (`4ff3c92e`: tarball `660227c0…`, release userdata.img `e563efcd…`) passed both QEMU tests.
   **Build on `3061c10c` (chain `build/chain-20261031d.log`, all four steps PASS):** tarball
   `build/sunstone-rootfs.tar.zst` sha256 `d8f22b50bede059b6789a1fd015d36effe4ebcd9c62b43517f083e28249e7b24`
   (2.72 GiB), release `build/release/userdata.img` sha256
   `506bf4444dbd685fa7b970e6c8b7149c3f6b97d3a126ab86a25e9294e0bfd8ea`, boot.img `19147974…` unchanged;
   QEMU boot and release tests PASS (`build/qemu-*-test-20261031d.log`).

Tablet backups: `/root/omarchy-bak-20261031/before.tar` (files replaced today, including the
pre-PIN lock plugin and menu), staged copies `/root/deploy-lockpin-20261031`,
`/root/deploy-lockpin2-20261031`.

## Touch notifications and menus (later on 2026-10-31, omarchy-mobile idea 5)

Fork **`1f2ac2fe`** (= `image/omarchy.pin`), deployed to the tablet (sha256-checked, shell
restarted unlocked, checked with synthetic touches and screenshots):
- **Menu**: a back chevron in the header below the top level and swipe right on the card to go
  back (`Menu.qml`, after omarchy-mobile 0018).
- **Toasts**: on a seat with a touch screen (`hyprctl -j devices` at shell start) every toast
  shows its close glyph on a 44 px target; hover pauses the countdown for mice/touchpads/styluses
  only (`NotificationCard.qml`, `Service.qml`, after 0017; our swipe to dismiss stays).
- **Phrasing**: `omarchy-notification-send` says "Tap to edit/open" and drops Super hints on a
  touch seat (`OMARCHY_NOTIFICATION_PHRASING=touch|desktop` overrides; after 0020).
- Tests: `notification-touch-close-test.sh` (offscreen), `notification-touch-phrasing-test.sh`.
- Not taken: 0019 (forget one notification by IPC; it serves their quick-settings sheet).
- Image on `1f2ac2fe`: tarball `4c7ea52c…`, release userdata.img `f6214e34…`, both QEMU tests
  PASS (`build/*-20261031e.log`).

## Quick-settings sheet (later still on 2026-10-31, omarchy-mobile idea 6)

Fork **`b02f4285`** (= `image/omarchy.pin`), deployed and checked by synthetic touch: a swipe down
from the top edge opens it, a tile toggles its backend (Stay awake on/off read back through
`omarchy-toggle-idle status`), a swipe up closes it. `shell/plugins/quick-settings/`
(`QuickSettings.qml` overlay, `Sheet.qml` content, `Tile.qml`, `SliderRow.qml`) +
`bin/omarchy-quick-settings-state`; test `quick-settings-test.sh` (offscreen). Tablet-side state:
the gear module in the bar profiles and shell.json (README), the hyprgrass bind in
`sunstone-tablet.lua` (overlay, main). Known cosmetic: a finger starting the top-edge swipe
crosses the bar, so a bar widget under it (the clock) may show its popup for a moment. Image on
`b02f4285`: tarball `20478d56…`, release userdata.img `4075c661…`, both QEMU tests PASS
(`build/*-20261031f.log`).

## Touch menu system (last on 2026-10-31)

Fork **`020fcafd`** (= `image/omarchy.pin`), deployed and walked by synthetic touch (screenshots:
root "Go", Setup, swipe-right back, Apps with icons). The swipe-down sheet is now the whole menu:
Lock / Apps / Menu / Power along its bottom open a **menu page** that draws Omarchy's menu tree
as tiles (back chevron + title; scrolls; submenu tiles drill in; action tiles run and close;
swipe right / chevron / Escape go up, and from the first menu back to the quick page). The rows,
guards, providers and actions are the list menu's own: `Menu.qml` gains `touchRows` and
`touchActivate`, called in-process through `shell.callIfLoaded`, so the JSONC stays the single
source of truth (`shell/plugins/quick-settings/MenuTile.qml`, `Sheet.qml` menu page). Not yet:
a search line on the menu page (the list menu's filter), images for theme/background rows.
**Portrait and other sizes** (`c04a6a9c`): checked in portrait on the tablet (two columns of
tiles and of menu tiles, Apps scrolling); every size is in `Style.space` units and the card
follows the panel width; the menu page scrolls within the window, the quick page needs ~440 px
of height below the bar (a 600 px landscape tablet fits). `{"menu":"<id>"}` as the summon
payload opens straight onto that menu. Image on `020fcafd`: tarball `75f67c2a…`, release
userdata.img `be072445…`, both QEMU tests PASS (`build/*-20261031g.log`). **Image on `c04a6a9c`
(the final pin of the day): tarball `build/sunstone-rootfs.tar.zst` sha256
`7f94dbf09306a45e…`, release `build/release/userdata.img` sha256 `5e7ff9fe77f872b7…`, boot.img
`19147974…` unchanged; both QEMU tests PASS (`build/*-20261031h.log`). Nothing flashed.**
**Fix after that (`561697cb`, = pin now):** an Apps tile launched nothing — the sheet closed
before calling the menu, and closing unloads it; it runs the row first now (Chromium opened from
the tile). Image on `561697cb`: tarball `38b49390…`, release userdata.img `ffe1f2fb…`, both QEMU tests PASS
(`build/*-20261031i.log`). **Floating window close button** (`f88adbe0`, = pin now):
`shell/plugins/window-close/` (service, `omarchy.window-close`) draws a round X under the bar's
right end while a window is active and `toggles/window-close-button` exists (overlay ships it;
deployed and touched on the tablet). It closes the *active* window: tap the window first when a
floating one (imv) is not focused. Image on `f88adbe0`: tarball `aebbd20e…`, release userdata.img
`005cb7d7…`, both QEMU tests PASS (`build/*-20261031j.log`). **Search line on the menu page**
(`64f1b9a8`, = pin now): a field under the header brings squeekboard up (the sheet ends above it),
narrows the tiles to matches anywhere below the current menu, deeper hits show their path; back
clears it first (checked: "bright" finds Brightness under Setup). Image on this pin: see
`docs/CHECKPOINT.md`'s NEWEST line.

**Bar (tablet state, 2026-10-31 end):** the five tablet buttons (full screen, close, keyboard,
rotation lock, gear) were taken out of the bar's right group in both profiles and the live
`shell.json` (backups `~/bar-bak-20261031/`), since the sheet and the three-finger gestures cover
them; the bar is workspaces, indicators, clock, weather, update, then Bluetooth / Wi-Fi / volume /
monitor / battery. README notes it. Then `omarchy.indicators` went from the centre group too: its
inactive toggle icons unfold on hover left of the clock, which a finger or the stylus on the bar
brought up ("the buttons left of the day and time"); the sheet covers those states.

## QA pass (2026-10-31 night, Opus 5.5)

Every menu row walked through the tile menu's own bridge (`touchRows`): 58 menus, 284 rows, none
empty, every command present. Rows that open something (Learn, Trigger, Style, Setup, Update,
About, System > Screensaver: 45 of them) were run through `touchActivate` on the tablet and the
window or overlay they opened was checked and closed; toggles were flipped twice and had to come
back; the quick-settings tiles, sliders, chevrons and bottom buttons, every bar widget, the edge
and three-finger gestures and the window close button were driven with `sunstone-touch.py`.
Not run (checked only): Install, Remove, Update > Omarchy / Config / Firmware / Password / Time /
Wi-Fi, Security setups, Direct Boot, DNS switches, Defaults, Logout / Reboot / Shutdown /
Suspend, and Lock (the operator's PIN). Harness: scratchpad `qa/` (walk, harness, toggles,
pairs, sheet, bar).

Found and fixed (fork `4640ab6e` = pin, main):
- **Squeekboard could not start**: gnome-desktop 1:51 (2026-10-29 upgrade) moved
  libgnome-desktop-3 from .so.20 to .so.21; the running keyboard predated it, so the first
  restart (a Keyboard style change) left the session without one, and any reboot since 10-29
  would have. Stopgap now: started with `LD_LIBRARY_PATH=~/.cache/osk-compat` (an alias .so.20 ->
  .so.21; squeekboard uses only gnome_xkb_info_new / _get_layout_info, both present). Fix:
  `squeekboard-sunstone` 6.4 rebuilt against 51 on the tablet and installed (`pacman -U`, operator's
  go-ahead; NEEDED libgnome-desktop-3.so.21); stopgap removed; two back-to-back restarts through
  `sunstone-osk` keep it up. The image is internally consistent but breaks the same way on its first -Syu.
- `sunstone-osk` (main): the restart raced the old keyboard's D-Bus name and skipped starting
  when none ran; it now waits for the name and always starts one.
- Share (Clipboard / File / Folder / Receive) needs LocalSend, which has no aarch64 package:
  hidden without it. Update > Hardware > Trackpad hidden without a touchpad.
- Transcode did nothing with empty ~/Pictures and ~/Videos: `omarchy-menu-file` says so now.
- Touchscreen toggle would disable the only pointer (and stay off across reboots): refused
  while no mouse or touchpad exists.
- Toasts: dismiss on a shorter swipe, either way (a critical one stuck at the right edge).
- Bar tooltips stuck after a finger tap (the clock's "Right-click to toggle format"): hover
  handler limited to mouse, touchpad and stylus.
- About window brought the keyboard up: `org.omarchy.about` in `osk-noautoshow` (the overlay
  file is now tracked with the tablet's three entries).
Logged, not fixed: uwsm-app's error toast shows Qt's missing-image placeholder as its icon;
night light takes ~3 s to apply (a second tap before then reverses it).

## Phone-style additions (2026-11-01 small hours, Fable 5.1)

From the "state of the art" review: a notification shade, a window switcher and a lock-screen
glance. Fork **`896d660e`** (= `image/omarchy.pin`), deployed, shell restarted unlocked,
checked with synthetic touches and screenshots:
- **Notification shade**: a Notifications chip (with a count) at the top of the quick page, or
  `{"page":"notifications"}`; the toasts on screen and the history as one list, newest first;
  tap runs the row's action or takes it away, the x takes it away, Clear all takes them all.
  Data and actions are the notifications service's, through an in-process touch bridge
  (`touchList` / `touchActivate` / `touchForget` / `touchClear` in `notifications/Service.qml`).
- **Window switcher**: a Windows chip (count), or `{"page":"recents"}`; every open window as a
  card with icon and title, the active one outlined; tap switches (Hyprland `hl.dsp.focus` by
  address from a detached command, since the toplevel protocol's activate lost to the focus
  returning after the sheet closed; the address needs its `0x`), the x closes.
- **Lock glance** (`lock/LockGlance.qml`): with a PIN, the lock opens on the time, date, battery
  and up to three notifications; a tap anywhere, a tap on "Swipe up to unlock" or a key moves to
  the pad; it returns on lock, when the screen goes dark, and after 15 s idle. A finger's swipe did
  not reach the drag handler on the session-lock surface (taps do), so the swipe is a bonus.
- Also fixed on the way: the sheet's backdrop MouseArea stole the cards' taps (one passive tap
  handler over the window now closes only outside the card); the chip counts load on open.
- Tests: the sheet fixture covers the shade rows, Clear all and the recents page; the lock pad
  fixture covers the glance (cards, "N more", dismiss).
Not done from the list: a share tool (warpinator and kdeconnect exist for aarch64, LocalSend
does not; a package install, the operator's call), split view, stylus, text scaling, screenshot
markup, agent prompt, widgets. The floating close button no longer shows over the screensaver (`97a2d430`). Image on `896d660e`: tarball `73ed19fa…`,
release userdata.img `57372c5c…`, both QEMU tests PASS (`build/*-20261101a.log`). **Image on `97a2d430` (the final pin):** tarball `build/sunstone-rootfs.tar.zst` sha256
`dee177937646a43fe00d639932c75ca9e94df55bb7861b1c3b85ddb1e4de1d59`, release `build/release/userdata.img` sha256
`ccff93a74761c6aa08de2d5b59a6aa55eceb9d0373d013b3b818feb8afe4fd9d`, boot.img `19147974…` unchanged; both QEMU tests PASS
(`build/*-20261101b.log`). Nothing flashed.

## Open

1. Image: nothing flashed; the installer (`build/release/install.sh`) has never run on hardware.
2. Tablet `LANG=C`: Qt warns on every shell command over SSH (`C.UTF-8` is installed).
3. Carried: Stage 3 Setup screen in the image (sudoers drop-ins, idle timeouts), side bars, RTC
   early wake, quattro integration (the other checkout).

## Guardrails (carried forward)

As in the previous checkpoints, plus Resume 2-4 above.
