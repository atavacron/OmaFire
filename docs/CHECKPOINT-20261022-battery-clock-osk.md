# Checkpoint — 2026-10-22 (battery as BAT0, NIST clock, on-screen keyboard everywhere)

Fire Max 11 "sunstone" → Linux/Omarchy port. Resume entry point; follows
`docs/CHECKPOINT-20261021-cover-close-suspend.md`. **Nothing was flashed** — still p20 = v2-AQ,
kernel #29, the hand-grown p26 rootfs. Changes were deployed to the tablet by hand and are in
the overlay / packaging / omarchy-arm, so the next image build carries them.

## One-line state

Omarchy now sees the battery (`BAT0`), the clock is Eastern time from NIST, and the on-screen
keyboard comes up in every text field we tried: terminal, Chromium, Qt fields (polkit prompt),
and the Omarchy menu/launcher filter (tap the "Go…" line).

## Done

1. **Battery: `linux-sunstone29-modules` 7.2.3-3** (`a9e525b`; details in the 10-21 checkpoint's
   "2026-10-22" section): supply renamed `BAT0` (Omarchy's `omarchy-battery-status` and upower's
   `battery_BAT0` find it), and the suspend PM ops that 7.2.3-2 never contained — the cause of
   the "i2c i2c-1: Transfer while suspended" warning (the 5 s poll landing in the suspend
   window). Two RTC-woken suspends since: no warning.
2. **Clock** (`8ada530`): `etc/localtime` → `America/Chicago`;
   `etc/systemd/timesyncd.conf.d/10-sunstone-nist.conf` (time.nist.gov + time-a-g, time-b-g,
   time-a-b, time-a-wwv; Arch pool as fallback). Synced to time.nist.gov, stratum 1; the first
   sync corrected 3.5 s. The shell caches the zone: restart it after a change.
3. **Qt text fields get the keyboard** (`3082b88`): Omarchy's
   `/usr/lib/environment.d/10-omarchy-fcitx.conf` sets `QT_IM_MODULE=fcitx`, but fcitx5 is off
   here, so Qt never asked for an input method. `QT_IM_MODULE=wayland` in
   `~/.config/environment.d/90-sunstone-osk.conf` and `hl.env` in `sunstone-tablet.lua`.
   Control test: polkit prompt → keyboard with `wayland`, none with `fcitx`. foot and Chromium
   already worked (keyboard on focus, typing, hides on tap-away / window close).
4. **Omarchy menu filter** (omarchy-arm `a2ad1648`, pin bumped; squeekboard-sunstone 6.3;
   `sunstone-osk`): the filter line is a key catcher, not a text field. A touch tap on it shows
   the keyboard (`sm.puri.OSK0` SetVisible); while up, the menu window's bottom margin is the
   keyboard height (read from `hyprctl layers -j`, namespace `osk`) and its keyboard focus is
   on-demand; closing the menu hides the keyboard. Verified: tap "Go…" → keyboard, type "chr" →
   Chromium rows, Enter launches it; tapping outside closes menu and keyboard.
   Two Hyprland behaviours made this harder than a tap handler, found by experiment:
   - Touches go to the full-screen menu even where the keyboard is drawn on top of it (same
     layer, keyboard mapped later). Hence the margin.
   - While a layer surface holds *exclusive* keyboard focus, touches outside it are dropped
     (the keyboard got none with the margin alone). Hence on-demand while the keyboard is up.
   - `squeekboard-sunstone` 1.43.1-6.3 (patch 0103): `SQUEEKBOARD_LAYER=overlay` puts the
     keyboard on the overlay layer, so it draws above full-screen overlays; `sunstone-osk start`
     sets it. Built natively on the tablet (~3 min), installed.

5. **Touch gestures** (hyprgrass-sunstone 0.8.2-1, `packaging/hyprgrass-sunstone`): hyprgrass at
   its own hyprpm.toml pin for Hyprland v0.56.2 (`8e605468`; Hyprland `efb50993` is what runs),
   built on the tablet (needs `glm` + `cmake` to find it, wf-touch tests off). Loaded from
   `sunstone-tablet.lua`; no config errors. Verified with injected touches
   (`sunstone-touch.py`, new `mswipe N …` step for several fingers): right-edge swipe → ws 2,
   left-edge → ws 1, bottom-edge up → Apps menu, 3 fingers up → maximized, 3 fingers down →
   window closed, 3 fingers left (full width) → next workspace; a short (450 px) one stays below
   the workspace gesture's threshold. Hyprland's built-in `workspace_swipe_touch` cannot work
   here: its edge zone is gaps_out + border, both 0 in this layout. Image: added to
   `packages-custom.txt` and the custom-phase build loop.

6. **The keyboard in Omarchy's other pickers** (omarchy-arm `483d539d`, pin bumped): the menu's
   code is now `shell/Ui/OnScreenKeyboard.qml`, used by the menu, emoji, clipboard and reminder
   overlays (tap the filter line). It also polls squeekboard's `Visible` once a second while up:
   the keyboard is shared, and the emoji picker's hide() had left the menu open at 400 px with
   no keyboard. Verified: menu "chr", emoji "smi", clipboard shrinks above the keyboard; menu
   back to 600 px within a second of an external hide. Fork tests (menu ×3, clipboard, emojis,
   reminders): 0 failures. The image picker (a carousel, no filter line) is left as is.

7. **The bar moves only in a layout edit mode** (omarchy-arm `ee3587e5`, pin bumped). The
   operator's swipe moved the bar to the left: Omarchy moves the bar when its middle is dragged
   towards an edge, and a finger sliding across the bar does that by accident (`shell.json` bar
   position rewritten at 20:27:23). Operator's call: nothing on screen should move unless in a
   maintenance mode, as on Android. Now `omarchy-shell layout edit|done|status` / Setup > Edit
   layout; it locks again after a move or a minute. Verified: locked, a swipe and a
   hold-and-drag leave it in place; editing, a drag moves it, then locked again. Fork tests
   (bar ×4, menu ×4): 0 failures. `sunstone-touch.py` gets a `drag … HOLD MS` step.
   **Side bars** (omarchy-arm `8c61e4da`): a bar on the left or right could not be dragged back.
   Two causes: it lies in hyprgrass's 15 px edge zone, and on the 600 px-tall screen a vertical
   bar is full of widgets with no free middle to grab. Now, in edit mode, the whole bar is the
   handle (widgets do not act), and edit mode runs `omarchy-hook layout-edit start|end`; the
   overlay's `home/alarm/.config/omarchy/hooks/layout-edit.d/sunstone-edge-gestures` sets
   hyprgrass's `edge_margin` to 0 meanwhile and restores it (runtime change verified: left-edge
   swipe ignored at 0, works at 15). Verified: top→right→top, top→left→top, margin back to 15,
   bar buttons work once locked; bar tests 0 failures.

## Test state left on the tablet (restore when testing ends)

- **Sleep lock stopped** (`systemctl --user stop omarchy-sleep-lock.service`; back at the next
  login) and **idle on stay-awake** (`omarchy-toggle-idle stay-awake`, persisted — undo with
  `omarchy-toggle-idle allow-idle`). Operator's request, for testing.
- **The tablet's address moved to <lan-ip>** (DHCP, after a sleep). `~/.ssh/config` still
  says `.102`; used `-o HostName=<lan-ip> -o HostKeyAlias=<lan-ip>`. Fix: a DHCP
  reservation, or `HostName sunstone.local` (avahi resolves it).
- Backups: `/root/lab/menu-backup-20261022/Menu.qml` (pre-change menu),
  `/tmp/sunstone-tablet.lua.bak` (tmpfs).

## Open

1. **RTC alarm wakes ~18 s early** (both RTC-armed tests; `mt6359-rtc` the only wakeup source
   that moved). Only matters for RTC-timed wakes.
2. Keyboard: stay away while the keyboard cover is attached (row 11).
3. ~~Menu stays short if the keyboard is hidden elsewhere~~ fixed in `483d539d`.
4. Carried: image rebuild waits for `tools/omarchy-arm` to leave `integrate/quattro-20261021`
   and check out the pin (`8c61e4da`); Stage 2 installer.

## Test-method notes

- `pkill -f <pattern>` over SSH killed its own SSH command (the pattern was in the command
  line) — the standing guardrail; use `pkill -x <comm>`.
- `hyprctl dispatch exec …` does nothing on this Lua-config Hyprland; use
  `hyprctl dispatch 'hl.dsp.exec_cmd("…")'`. Commands backgrounded with `&` in an SSH session die
  with it.
- `xkbcli interactive-wayland` under `script -qfc` shows the keys a plain client receives
  (output to a file is otherwise buffered).

## Guardrails (carried forward)

As in the previous checkpoints.
