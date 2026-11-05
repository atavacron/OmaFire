# Checkpoint — 2026-11-05 (Update > Omarchy on the ARM install)

Fork `sunstone-touch-notifications` **`9fad4bc5`** (= `image/omarchy.pin`, pushed to Gitea).
Nothing flashed, nothing deployed to the tablet yet: it went to sleep during the survey and the
USB console cannot wake it (`/dev/ttyACM0` on the host is the Seeed XIAO, not the tablet; the
tablet's gadget is soft-disconnected across sleep). Image not rebuilt on the new pin.

## What was wrong

Menu > Update > Omarchy runs `omarchy-launch-floating-terminal-with-presentation omarchy-update`.
Upstream Omarchy 4.0 updates itself as the `omarchy` pacman package from pkgs.omarchy.org, which
has no aarch64 tree. On the tablet `/usr/share/omarchy` is a plain copy (no `.git`, no package;
install.sh copied it 2026-09-05, hand-deployed since), so the pipeline would have:

- skipped the Omarchy tree entirely (`omarchy-update-dev` only pulls a dev link),
- died in `omarchy-update-keyring` (`omarchy-pkg-add omarchy-keyring`: no aarch64 build) and,
  past that, in `omarchy-update-aur-pkgs` (`yay` is not installed; the port's own packages show
  up as foreign), each tripping the `set -e` "Something went wrong" trap,
- asked to reboot after every run (`omarchy-update-restart` takes "no pacman-owned vmlinuz
  matches the running kernel" as a kernel update; our kernel is a flashed boot.img),
- offered Update > Channel, whose `omarchy-channel-set` runs `omarchy-refresh-pacman` and
  would overwrite the Arch Linux ARM `pacman.conf` with the x86 one.

The arm64-port.md note said as much: "omarchy update is untested on ARM".

## Done (fork `9fad4bc5`)

- `bin/omarchy-source-checkout`: prints the checkout Omarchy runs from when no package owns it
  (a dev link, or `/usr/share/omarchy` with a real `.git` and no `omarchy`/`omarchy-dev`
  package). Exit 1 on a package-backed install or a copy without `.git`.
- `omarchy-update-dev`: pulls that clone (`sudo git pull --ff-only` when root owns it) and, if
  commits arrived and it is `/usr/share/omarchy`, replays `install/arm/settings.sh` under the
  Hyprland reload guard (the omarchy-settings package transaction's equivalent: /usr/bin links,
  /etc drop-ins, units, /etc/skel). Dev-link behaviour unchanged.
- `omarchy-update-available`: fetch, and when the fetch fails (the user cannot write root's
  `.git`) compare HEAD with `git ls-remote` of the upstream branch; a head the clone does not
  contain is "omarchy-dev-checkout new commits on origin/BRANCH (hash)". The bar's update icon
  (`SystemUpdate.qml`, every 6 h) runs this.
- `omarchy-update-keyring`: the omarchy-keyring block only with an `[omarchy]` repository in
  `pacman.conf` (`OMARCHY_PACMAN_CONF` overridable); refreshes `archlinuxarm-keyring` beside
  `archlinux-keyring` (both installed on the tablet, both in [core]).
- `omarchy-update-aur-pkgs`: skips with a note when yay is missing.
- `omarchy-update-restart`: kernel "updated" only if a pacman-owned vmlinuz exists and none
  matches the running kernel.
- `omarchy-update-confirm`: "What's new" shows the clone's remote (credentials stripped) and
  branch. `omarchy-version`: `4.0.0.alpha (hash)`. `omarchy-channel-current`: `checkout`.
  `omarchy-channel-set`: refuses on aarch64. Menu `update.channel` hidden on aarch64.
- `install/arm/settings.sh`: adds the clone as `safe.directory` in `/etc/gitconfig` (git refuses
  to read a root-owned repository as another user otherwise).
- Tests: `test/shell.d/update-source-checkout-test.sh` (11 checks); `update-available-test`
  and `update-dev-test` get `$ROOT/bin` on PATH. Full suite: 6 pre-existing failures only
  (bin-style, config, qtquick-color-pin, snapper, unowned-system-paths: missing omarchy-pkgs
  checkout / older style offenders; identical on the untouched HEAD), everything else passes.
- Docs: `docs/arm64-port.md` (the "untested" bullet replaced), `manual/30-updates.md` ("On ARM").

Main repo: `image/omarchy.pin` → `9fad4bc5`; `image/build-rootfs.sh` puts the image's clone on
the pin's branch tracking `origin/<branch>` (a detached HEAD has no upstream, so the old image
could never pull) and `reset --hard` in the network fallback; `image/packages.txt` +
`xdg-terminal-exec` (on the tablet it is an orphan, and `omarchy-update-orphan-pkgs` offers to
remove orphans; the floating terminal needs it); `image/adopt-omarchy-checkout.sh` (below).

## Left: the tablet (needs it awake, and a decision)

The Gitea repo `user/omarchy-arm` is **private** (anonymous `ls-remote` fails; API says
`private: true`, SSH on `ssh://git@gitea.invalid:30009/user/omarchy-arm.git`). The tablet can
only pull with credentials. Options, user's call:

1. Make the repo public on Gitea (LAN-only server; the content is a fork of a public project).
   Then: `adopt-omarchy-checkout.sh http://gitea.invalid:30008/user/omarchy-arm.git`.
2. A read-only deploy key: on the tablet as root
   `install -d -m755 /etc/omarchy-arm; ssh-keygen -t ed25519 -N '' -f /etc/omarchy-arm/update-key;
   chgrp wheel /etc/omarchy-arm/update-key; chmod 640 /etc/omarchy-arm/update-key;
   ssh-keyscan -p 30009 gitea.invalid > /etc/omarchy-arm/known_hosts`, add `update-key.pub` under
   the repo's Settings > Deploy Keys (read-only), then
   `OMARCHY_SSH_KEY=/etc/omarchy-arm/update-key adopt-omarchy-checkout.sh ssh://git@gitea.invalid:30009/user/omarchy-arm.git`.
   (The session tried to add the key through the API; auto mode declined that.)

Either way, then (as root, over `ssh sunstone-root`; the script is in `image/`, copy it over):

1. `pacman -D --asexplicit xdg-terminal-exec` (orphan otherwise; also rust, meson, glm are
   orphans from builds and can go).
2. `adopt-omarchy-checkout.sh REMOTE` — clones at depth 1, lists what the old tree has that the
   clone lacks (expected: only `test/shell.d/hw-fingerprint-test.sh` and `idle-test.sh`, older on
   the tablet), swaps under the reload guard, runs settings.sh. Old tree kept at
   `/usr/share/omarchy.omarchy-arm.bak`.
3. As alarm: `omarchy-version` → `4.0.0.alpha (9fad4bc5)`; `omarchy-channel-current` →
   `checkout`; `omarchy-update-available` → "Omarchy is up to date" (exit 1). Push a trivial
   commit to the fork and check it flips to "new commits on origin/sunstone-touch-notifications".
4. Then Menu > Update > Omarchy on the glass. **The first full run is a real `pacman -Syu`**:
   `checkupdates` listed 87 packages on 2026-11-05, among them hyprland 0.57.0→0.57.1,
   aquamarine 0.15.1→0.16.0, hyprgraphics, mesa 26.2.5→26.2.6, linux-firmware-mediatek
   20260916→20261019 (the mt7921s WiFi/BT firmware the tablet runs is the stock one from that
   package), linux-aarch64 7.3→7.3.1 (irrelevant: we boot a flashed boot.img; consider
   `IgnorePkg = linux-aarch64`). squeekboard-sunstone/gnome-desktop are not in the list (the
   custom builds are newer). No snapper, no btrfs: no snapshot, no rollback but the pacman cache
   (`paccache -rk2` keeps two). sudo asks alarm's password in the floating terminal (foot);
   squeekboard should come up for it. Treat the run as the one-time ABI-matched set upgrade it is;
   verify the shell, touch, WiFi, BT and the keyboard afterwards, before rebuilding the image.
5. Rebuild the image on the pin (`image/build-rootfs-docker.sh`, then `qemu-boot-test.sh`,
   `make-release.sh`); the image's own first `-Syu` still breaks the keyboard until
   `packaging/squeekboard-sunstone` 6.4 is in it (checkpoint 10-31).

Beyond: a shareable image must point `omarchy.pin`'s repo at something public (GitHub); the
fork branch is only on Gitea.

## Later the same day: the tablet adopted, then "App Failure: Invalid arguments"

Done on the tablet: `xdg-terminal-exec` explicit; read-only deploy key "sunstone tablet
omarchy-update (read-only)" (Gitea key id 1) as `~/.ssh/omarchy-arm-update` for root and alarm (ssh
refuses a group-readable key, so not `/etc/omarchy-arm/update-key`); Gitea host key in
`/etc/omarchy-arm/known_hosts`; `/root/adopt-omarchy-checkout.sh` ran: `/usr/share/omarchy` is the
clone, old tree at `/usr/share/omarchy.omarchy-arm.bak`. `omarchy-update-dev` then pulled
`9fad4bc5..aeedf954` (fork fix: channel-current under `set -u`; the two 644 commands executable in
git, since settings.sh's chmod dirtied the clone and blocked the pull). `omarchy-update-available`
as alarm: pending commit by ls-remote, then "up to date". Pin `aeedf954`.

Then every menu action, Update included, failed with "App Failure: Invalid arguments". Cause: a
Quickshell `SystemClock` bug in the repeated 01:00 hour of the DST fall-back (2026-11-01) spun a
1 ms timer and its warning filled `/run/user/1000` (359 MB `log.log`, 363 MB tmpfs) on Nov 1;
uwsm's app daemon has failed with ENOSPC since. Emptied the log (nothing restarted), `uwsm-app --
true` works again. Patch and reproducer: `packaging/quickshell-sunstone/` (not built; upstream
master has the same code; next fall-back 2027-11-07).

Next: user runs Menu > Update > Omarchy again; the first full run is the 87-package `-Syu`.

Then: the update terminal opened under the overlay keyboard, its lower half hidden (user
cancelled at the confirm prompt; nothing installed). `sunstone-osk fit` now moves the focused
floating window above the keyboard while it is up and puts it back when it hides; deployed (backups
`/root/deploy-oskfit-20261105/`), started in the running session, checked with the menu's own
floating terminal: 875x600 at y 18 became 875x353 at y 41, ending 6 px above the keyboard (top 400
of 600); screenshot showed the prompt line visible. Restored on hide.

Then: the first real run stopped at pacman's dependency check: "installing hyprland (0.57.1-1)
breaks dependency 'hyprland=0.57.0' required by hyprgrass-sunstone". Nothing was upgraded (only
`paccache -rk2` ran: 62 old packages, 509 MB). Fix: `packaging/hyprgrass-sunstone` 0.8.2-3 builds
for the installed Hyprland (prepare() takes hyprgrass's own hyprpm.toml pin for that release: 0.57.0
-> 8ca1af71, 0.57.1 -> 355ee6e6; newest pin as a fallback), records it in
`/usr/share/hyprgrass-sunstone/hyprland-version` and depends on `hyprland>=` it.
`sunstone-hyprgrass-rebuild --if-needed` + the post-update hook rebuild it inside Update > Omarchy.
On the tablet: built natively for 0.57.0 and installed (the old .so kept in
`/root/deploy-hyprgrass-20261105/`; the 0.8.2-2 package itself had been pruned from the cache);
the plugin stayed loaded; `pacman -Sup` now resolves all 87 packages including hyprland 0.57.1.
Next: user runs Update > Omarchy again; the hook should rebuild for 0.57.1 before the reboot prompt
(it may ask the sudo password again if the upgrade outlasts sudo's timeout).

Then (during the update, from the post-update hook's "Install Dictation with Voxtype" notification):
`omarchy-voxtype-install` failed at "omarchy-pkg-aur-add: yay: command not found". voxtype-bin
ships aarch64 binaries (AUR arch x86_64 aarch64; deps alsa-lib curl gcc-libs glibc, all present),
so only the helper was missing. Fork `29cbcfce` (= pin): `omarchy-pkg-aur-add` builds yay first
(base-devel git go, AUR clone, makepkg -si), test `pkg-aur-add-bootstrap-test.sh`; pulled on the
tablet. Once yay exists, Update runs `yay -Sua` over the port's local packages, and two names
collide with the AUR (`optee-client` 4.10 vs our 3.14 for OP-TEE 3.14, `ttfx` 0.5.1 vs 0.5.0): the
tablet's `/etc/pacman.conf` now has `IgnorePkg = optee-client ttfx` (backup in
`/root/deploy-hyprgrass-20261105/`), and the image build writes the same line.

**First full Update > Omarchy on the tablet: PASS** (2026-11-05, rebooted 10:26). Hyprland v0.57.1
running, hyprgrass v0.8.2 loaded (rebuilt for 0.57.1 by the post-update hook), no config errors,
kernel still #29 (`7.2.3-sunstone29-dirty`; the stock linux-aarch64 upgrade only wrote an unused
/boot initramfs), WiFi connected, Bluetooth powered, squeekboard 6.4 and both `sunstone-osk`
followers running, shell up, no failed units. Orphans glm/meson/rust removed (user said yes; the
gesture rebuild reinstalls glm/meson when needed). Boot errors are the same as the boots before
(mt8188 ETDM1_IN "bck rate 36864000 not support", 20 lines; bluetoothd RFCOMM HFP). Hyprland showed
its once-per-version "Support Hyprland" dialog. The pacman icon-cache hook printed "The generated
cache was invalid" (cosmetic, not chased). Not yet tried: Voxtype install with the yay bootstrap.

Dictation by touch: fork `ac516009` (= pin). Omarchy starts Voxtype from F9 or Super+Ctrl+X only,
and Hyprland ignores keybinds from squeekboard, so the bar's mic (`shell/plugins/bar/indicators/
Dictation.qml`) now toggles recording on a tap (`voxtype record toggle`; right click keeps opening
the settings), stays lit while transcribing, and hides when Voxtype is not installed
(`omarchy-voxtype-status` says "unavailable"); indicator-contract test updated and passing in a live
session. The tablet's bar had no indicator group since 10-31: `~/.config/omarchy/shell.json` gets
`{"id":"omarchy.indicators","items":["Dictation"],"alwaysShow":true}` after omarchy.agents (backup
`shell.json.bak-dictation-20261105`; tablet-local, not in the overlay or image). Shell restarted,
no QML errors; the mic is hidden until Voxtype is installed, then `omarchy-voxtype-install`
restarts the shell and it appears. Tap-to-record itself not yet seen on the glass.

Voxtype installed (10:46): the first AUR install built yay 13.1.0 (base-devel git go via sudo),
then voxtype-bin 1.1.1 failed on a GitHub 504 for `voxtype-1.1.1-linux-aarch64-osd-gtk4`
(intermittent: host 504, tablet 200); the six aarch64 release files were fetched into
`~/.cache/yay/voxtype-bin/` with retries (all "Good signature" from Voxtype Release Signing) and
the retry installed it, model `ggml-base.en.bin` (loads in 0.26 s), `voxtype.service` active, the
bar mic visible. Fork `b3e6a138` (= pin): the AUR question is a `gum confirm` defaulting to yes
(two attempts had ended on a bare Enter = No under the old `[y/N]` read).

**Dictation cannot work yet: the tablet has no microphone.** `voxtype record start` → "Audio
connection failed: The requested device is no longer available". PipeWire has no source at all
(UCM HiFi profile: speaker only); ALSA lists UL1-UL4 capture PCMs, and the boot's ETDM1_IN/UL8_FE
"bck rate 36864000 not support" errors are that capture path failing. Microphones are ROADMAP row
2 (AFE uplink zeros, parked 2026-10-12); a Bluetooth headset mic would need HFP, and bluetoothd
reports RFCOMM "Protocol not supported" (kernel without RFCOMM). Also: voxtype's OSD child exits 127
three times at start and is given up (`voxtype-osd-gtk4` not on PATH; cosmetic).
