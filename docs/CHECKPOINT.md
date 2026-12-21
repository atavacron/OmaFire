# Checkpoint — 2026-09-18 03:22

> **Standalone note: `docs/USB-POWER.md`** — the short, self-contained version of the
> 15 W USB power fix (read that one for the "what and why"; the checkpoint below is the
> forensic log).
>
> **NEWEST / RESUME HERE: `docs/FINGERPRINT.md` (section 2026-12-20)** (parked 2026-12-20
> 22:50 local, nothing flashed): **the power-key fingerprint reader works at the TA level; the
> Linux stack on top is half built.** The Goodix TA is driven the way Fire OS's HAL drives it
> (one IRQ buffer per interrupt, continuations followed); `ENROLL` needs only the `PRE_ENROLL`
> challenge in its token. One finger is enrolled (15 swipes, `SAVE` 0, listed again in a fresh
> session, so the TEE's secure storage works) and the TA matches it (14 of 14 swipes
> `AUTHENTICATE_FINISH` 0; another finger 1064). Unprivileged: the Fire OS TAs are a package
> again, `/dev/goodix_fp` is group `teeclnt`. Tool: `tools/gf-probe.c`. In flight: a libfprint
> driver `goodix-tee` (written, in `packaging/libfprint-sunstone/0001-goodix-tee-driver.patch`,
> never compiled) and its package (staged on the tablet in `~/lab/fp/pkg/`, three build-option
> fixes in, one clean `makepkg` run is the resume point); then fprintd, the onboarding panel
> (planned, not started), Omarchy's setup scripts. Committed as `d2cd199` and published on
> GitHub as `3592794`.
>
> **Previous: `docs/CHECKPOINT-20261220-video-decode-fix.md`** (2026-12-20,
> nothing flashed): **video decode is fixed and live.** The GL-sink crash was Mesa 26.3.2's:
> panfrost's compute detile of the decoder's tiled NV12 recurses (upstream `19022985a132`, still
> in `main`). One instruction in `libgallium`, applied by SHA-256 at boot and after every mesa
> transaction by `sunstone-mesa-mtk-detile` (overlay), with a waylandsink fallback for an unknown
> Mesa. `tools/video-check.sh` passes (H.264 720p/1080p60, HEVC, VP9, AV1: luma bit-exact on
> both paths); stock Clapper and glimagesink play 1080p60 with 0 dropped frames at a quarter of a
> core. mpv and browsers decode in software (real time at 1080p); hardware decode there is a
> project of its own. Committed (`614f543`, on GitHub as `29b9f3b`).
>
> **Previous: `docs/CHECKPOINT-20261219-autorotate-reload.md`** (2026-12-19 20:47 UTC,
> nothing flashed): **autorotate stuck in portrait after a Hyprland config reload.** Not inverted —
> sensor `left-up` maps to transform 1; compositor had been reset to native 0 by `monitors.lua`
> (no transform) and the follower only applies on an orientation *event*. Live correction
> `sunstone-autorotate set 1` put DSI-1 back to transform 1. Lasting fix (re-apply `rotation-seen`
> after load/reload) offered, not authorised. Cursor hide is done (`5a511a1`).
>
> **Previous: `docs/CHECKPOINT-20261219-video-decode-regression.md`** (2026-12-19,
> nothing flashed): the GL-sink crash as first seen. **Fixed 2026-12-20** (above); its "tiled
> NV12 cannot be imported" diagnosis was wrong and its env drop-in and Clapper wrapper are gone.
>
> **Previous: `docs/CHECKPOINT-20261219-shutdown-hang.md`** (2026-12-19 13:41,
> nothing flashed, overlay only): **"shutdown reboots" was two things.** (1) On USB the tablet
> *does* power off — the PMIC then powers it back on because a charger is present
> (`bootreason=usb`; LK `pmic_charger_auto_on` → "Power Off Charging"; no PMIC power-off hook
> exists for MT6359 in mainline). Switch is kaeru's `oem off-mode-charge`, not yet touched.
> (2) On battery, `poweroff` hung inside PID 1 — a race between PID 1's daemon stops
> (`iio-sensor-proxy` Type=dbus, bluetooth, the broker) and the user manager still stopping the
> session's D-Bus clients. Fixed with four overlay drop-ins (`After=user@1000.service` on the
> proxy and bluetooth, `Type=simple` on the proxy, `ShutdownWatchdogSec=30s`); installed on the
> device and a full-session shutdown then completed cleanly. Kernel stall detectors are compiled
> out (`DETECT_HUNG_TASK` off) — worth turning on in the next build.
>
> **Previous: `docs/CHECKPOINT-20261218-reflash-head-release.md`** (2026-12-18,
> after the first flash): **the first real flash worked (installer exit 0, 82 sparse chunks) but
> it flashed the stale Nov-1 release (`72cb2d2`) → p26 wiped, no WiFi, everything since Nov 1
> gone.** The rootfs was rebuilt at HEAD (`f55b597`: omarchy `b3e6a138`, voxtype-bin,
> rquickshare-sunstone, mic/pipewire-alsa, pen udev, zswap) with the host's `home-wifi` WiFi
> profile baked into `build/rootfs` (local only, never committed) and `make-release.sh` re-run:
> `build/release` ready, `BUILD-INFO` "from f55b597", `userdata.img` sha `0f52fe13…`, boot =
> v2-AQ, `sha256sum -c` OK. Two squeekboard PKGBUILD fixes on the way: source is the Debian
> orig tarball of v1.43.1 (`gitlab.gnome.org` 406s) and `build()` copies the tag's `Cargo.lock`
> into meson's build dir (crate `pin-project-lite 0.2.15` is yanked). **Done 2026-12-19:**
> reflashed with `da3c34a` (preloader caught on a power-cycle, 85 sparse chunks, boot matches);
> verified over the new `serial-getty@ttyGS0` + SSH: wifi `home-wifi` at **<lan-ip>**,
> `DSI-1` transform 1, autorotate/squeekboard/hyprgrass running, custom packages present.
> Two image fixes on the way (`da3c34a`): `omarchy-install.sh` adds
> `require("hypr.sunstone-tablet")` to the user's `hyprland.lua`; `build-rootfs.sh` enables
> `serial-getty@ttyGS0`. Earlier today:
> **`docs/CHECKPOINT-20261218-kernel-buildable.md`** (2026-12-18,
> nothing flashed): **the repo builds the tablet's kernel byte for byte.** `0000` is
> `git diff v7.2.3` of the tree that built #29 (`~/AI/_k20/src`, 48 files; `0001-0004`
> are folded in). With the kernel's own toolchain (GCC 16.1.0 + binutils 2.47, recovered
> from the Arch archive) `tools/build-kernel.sh` produces an `Image` identical to p20's,
> sha256 `414f525f…`. Modules: 1,458/1,460 identical; the two hand-rebuilt with 16.2.0
> differ only in the compiler banner. Same day: the rootfs drift audit (voxtype vendored,
> rqs_lib committed, pen udev + zswap overlaid). Previous:
> **`docs/CHECKPOINT-20261105-microphones.md`** (2026-11-05, nothing flashed): **microphones working**: our DT had every MT6359 mic type IDLE (Fire OS: DCC) and no UL_SRC_BE codec; two patched modules in `updates/`, a UCM Mic device, PipeWire source, Voxtype transcribes. DT fix pending. Same day, earlier: **`docs/CHECKPOINT-20261105-update-omarchy.md`** (2026-11-05, nothing
> flashed, nothing deployed): Menu > Update > Omarchy made to work on the ARM install, which has no
> omarchy package: the fork (`9fad4bc5` = `image/omarchy.pin`) pulls the clone at
> `/usr/share/omarchy`, replays settings.sh, skips omarchy-keyring/yay, no false kernel reboot, no
> Channel menu on aarch64. The tablet's tree is still a copy without `.git`: run
> `image/adopt-omarchy-checkout.sh` on it once user has chosen how it authenticates to the private
> Gitea repo (public repo or read-only deploy key). Image not rebuilt. Previous:
>
> **`docs/CHECKPOINT-20261031-lock-pin.md`** (2026-10-31, nothing
> flashed): lock-screen PIN on a number pad (`omarchy-lock-pin`, "ABC" password fallback), the
> Lock PIN overlay that sets/changes/removes it on the same pad, the tablet's first-boot overlay
> brought into the fork; fork `3061c10c` = `image/omarchy.pin`. **Image on that pin: tarball
> `d8f22b50…`, release userdata.img `506bf444…` (boot.img `19147974…` unchanged), both QEMU
> boot PASS; nothing flashed.** Later: touch notifications and menus (menu back button + swipe,
> toast close button, touch phrasing; image `4c7ea52c…`/`f6214e34…` PASS) and the quick-settings
> sheet (top-edge swipe, bar gear; image `20478d56…`/`4075c661…` PASS) and the touch menu system
> (the sheet's Apps/Menu/Power open the menu tree as tiles; portrait checked); image on `c04a6a9c`:
> tarball `7f94dbf0…`, release userdata.img `5e7ff9fe…`, both QEMU PASS; nothing flashed. Fork
> `97a2d430` = pin: QA pass fixes (squeekboard 6.4, rebuilt against gnome-desktop 51, installed), then a
> notification shade, a window switcher and a lock-screen glance (sections in the checkpoint); image
> on it: tarball `dee17793…`, release userdata.img `ccff93a7…`, both QEMU PASS; nothing flashed; image on `f88adbe0`: `aebbd20e…`/`005cb7d7…` PASS). The tablet's bar lost its five tablet buttons (the sheet covers them). Previous:
>
> `docs/CHECKPOINT-20261030-lock-touch.md` (2026-10-30, nothing
> flashed): touch lock screen (squeekboard above the lock), tablet power key, Qt 6.12 shell
> colour fix cherry-picked into the fork; omarchy-mobile ideas list; its 10-31 addendum is the
> forensic log of the PIN work. Previous:
>
> `docs/CHECKPOINT-20261023-image-installer-plan.md` (2026-10-23,
> nothing flashed): the image now runs Omarchy's own setup (QEMU boot PASS, tarball now `9397426…`)
> and clones the pin itself; recovery (p21) holds our rescue image, not TWRP; the post-unlock
> installer is designed (fastboot + sparse image, one-command undo, touch-only first boot) and
> steps 1-2 are built on the host (`55ae41b`, QEMU grow test PASS), not yet run on hardware.
>
> **Previous: `docs/CHECKPOINT-20261022-battery-clock-osk.md`** (2026-10-22,
> nothing flashed): battery is `BAT0` for Omarchy (modules 7.2.3-3, which also finally ships the
> battery-poll suspend fix), clock on Eastern time from NIST, and the on-screen keyboard comes up
> in Qt fields and Omarchy's menu and pickers (omarchy-arm `483d539d`, squeekboard-sunstone 6.3); touch gestures through hyprgrass.
> **The sleep lock is stopped and idle is on stay-awake on the tablet for testing.**
>
> **Previous: `docs/CHECKPOINT-20261021-cover-close-suspend.md`** (2026-10-21
> afternoon, **nothing flashed — still v2-AQ, kernel #29**): **closing the cover suspends the
> tablet and opening it wakes it**, on the charger too (asleep 2.3 s after close, WiFi back 4.8 s
> after open). Fixes: the USB gadget is soft-disconnected across sleep (mtu3 refused to suspend
> with a host attached) and the waking power-key press no longer opens the system menu. **The lock
> screen now has a touch keypad** (omarchy-arm `9acac7f8`), so lock-before-sleep is back on.
> Next: idle suspend, then the Stage 2 installer — after the omarchy-arm checkout is back at the
> pin (it is mid-integration; see that file's Image section).
>
> **Previous: `docs/CHECKPOINT-20261021-suspend-groundwork.md`** (2026-10-21, covering
> the work of 2026-10-19 + the image rebuild of 2026-10-21; **nothing flashed — tablet still on
> v2-AQ, kernel #29**): **the tablet suspended and resumed for the first time** (upower, low
> battery, 2026-10-19 00:02 UTC, asleep ~1 h 45 m). Three defects in that suspend/resume are
> fixed: the firmware refuses deep sleep (s2idle only now), mt7921s cannot resume (unloaded and
> reloaded across sleep), the battery poll fired with i2c-1 suspended (cancelled on suspend).
> Also: `sunstone-autorotate` gets one follower per session and one rotation at a time;
> `linux-sunstone29-modules` 7.2.3-2 (fingerprint driver survives unbind while open, battery
> reaches 0/100%); ROADMAP gains a "tablet experience" list (sleep on cover close first). The
> rootfs was rebuilt with all of it (sha `d68a486d…`) and boot-tested under QEMU. Next: sleep on
> cover close (now unblocked), then the Stage 2 on-device installer.
>
> **Previous: `docs/CHECKPOINT-20261015-shareable-image-stage1.md`** (2026-10-15,
> host-side only, **nothing flashed — tablet still on v2-AQ**): **shareable-image Stage 1 done** —
> the p26 rootfs now builds declaratively from a stock Arch Linux ARM base (`image/` manifests +
> `image/build-rootfs.sh` in a privileged Docker/qemu-aarch64 chroot) into a ~3.5 GB zstd tarball
> (1026 packages, kernel #29 modules folded in), and `image/qemu-boot-test.sh` boots it to
> `alarm login:` under QEMU virt. Design/plan: `docs/IMAGE.md`. Next: Stage 2 on-device installer.
>
> **Previous: `docs/CHECKPOINT-20261014-fingerprint-paused.md`** (2026-10-14, project
> PAUSED, nothing mid-flight: **p20 = v2-AQ, kernel #29** — p26 nodelalloc + USB-C 5 V sink + all
> three OP-TEE REE clock groups (gcpu/ecc/spi_fpr). Fingerprint plumbing complete; capture path
> open — **AUTHENTICATE arms the sensor without a HAT (enroll needs one)**. Next: decode the
> per-touch IRQ event sequence, find a HAT-free enroll, then a libfprint driver. Other open:
> USB-C host mode, p26 extent conversion, suspend/resume, battery. Reference: `docs/FINGERPRINT.md`.)
>
> **Previous: `docs/CHECKPOINT-20261013-fingerprint-k27.md`** (2026-10-13 evening:
> **p20 = v2-AQ, kernel #29 (2026-10-14; = v2-AP + gcpu/ecc REE clock groups): p26 mounted nodelalloc (copy-corruption fix) + USB-C port as a 5 V sink (HUSB311)**; system-wide text to speech (speech-dispatcher + Piper); the
> fingerprint sensor (Goodix GF3626ZS1) is detected once the kernel answers OP-TEE's MediaTek
> REE clock-control RPC; next: gcpu/ecc clock groups, TA init sequence, enroll). Reference:
> `docs/FINGERPRINT.md`.
>
> **Previous: `docs/CHECKPOINT-20261013-fingerprint-optee.md`** (2026-10-13, no flash:
> rotation-lock bar button; the secure world is OP-TEE 3.14 and `/dev/tee0` comes up with a lab
> module; Goodix fingerprint stack and TA mapped; `packaging/optee-client` built; **p26 ext4
> without extents corrupts fresh sparse files on copy** — fix pending the operator's choice).
>
> **Previous: `docs/CHECKPOINT-20261012-video-day.md`** (end of 2026-10-12: p20 = v2-AK
> `e2308c92…`, kernel #25, modules pkgrel 2; Bluetooth, RTC, GPU DVFS, hardware video decode and
> playback done; open items and guardrails). Detail: §46-§50 of the file below.
>
> **Previous (2026-10-08 … 2026-10-12): `docs/CHECKPOINT-20261008-lk-log-found.md`**: LK's own
> boot log is in RAM at `mdump` 0x7d2c0000 (not log_store); read-only `sunstone_logdump` module
> reads it. **v2-B result: `[RGU] rst from: lk` — LK hangs on our DT; the kernel never starts.**
> **Baseline v2-T: kernel #21 on our own DT — Omarchy/Hyprland desktop on the GPU with native
> multitouch, WiFi/SSH, thermal, PMIC, charger 3 A, battery status in the bar (sunstone_battery);
> notification tap/swipe work.** State and open items: §22-§24 of that file.
>
> **Previous (2026-10-06 23:50): `docs/CHECKPOINT-20261006-2350-own-dtb-night.md`**
> Own-DTB work: delivery via a boot header v2 image in p20 is proven (p22 stays stock). Our
> stage-2 DT loops before the kernel reaches memory setup; LK is the main suspect. p20 = v2-C
> (stock DTB, boots to the desktop). Detailed log: `docs/CHECKPOINT-20261006-dtb-v2A-flashed.md`.
>
> **Own-DTB work (2026-10-06): `docs/DTB-PORT.md`**: how LK builds the kernel DT, the
> requirements for our own base DTB, and the staged plan.
>
> **Older (2026-09-28): `docs/CHECKPOINT-20260928-1000-coldboot-touch-grok.md`**: cold boot
> reaches the desktop (panel init write retry, CTP re-probe retry), touch is real multitouch and
> taps work in Omarchy, the Grok CLI is installed natively. Open: cold-boot reliability,
> swipe-to-dismiss notifications, Grok sign-in. Planned features: **`docs/ROADMAP.md`** (battery
> and charging status in the OS first).
>
> **Previous: `docs/CHECKPOINT-20260928-hyprland-abi.md`**: the freeze and the
> pointer offset were a Hyprland/aquamarine ABI mismatch, fixed by a matched package set; the
> Omarchy session runs as `alarm`. Previous: `docs/CHECKPOINT-20260927-desktop-back.md`
> (its §6-§7 driver theories are retracted) — **kernel #19:
> Hyprland back on the glass with touch, and WiFi in the same kernel.** The dark panel after
> the WiFi work was a lost post-build rename of the display match tables
> (`mkboot-A-patched.sh`), not a DDP-chain gap. Patches 0040-0043 mapped the MDP blocks by
> mistake and are retired. 0048/0049 put the renames in source. Also fixed the seatd socket path in
> `sunstone-session.sh`. Supersedes `CHECKPOINT-20260926-1630-display-ddp-chain.md` §2-§4.
>
> **PREVIOUS: `docs/CHECKPOINT-20260927-touch-slot-wall.md`** — **the touch
> controller was never dead.** Its firmware is app-ready (the corrected vendor reset-state
> frame returns `data[1] = 0xa3`, one of the three states the vendor predicate accepts) and
> it streams one report per touch (2 487 reports = 2 487 IRIs in a 120 s capture, 0 when
> idle). The wall is its HID report descriptor: it is **neither multitouch protocol A nor
> B** — no Contact Count, no Slot usage in 1 722 bytes — so `hid-multitouch` never engages,
> the kernel never emits `ABS_MT_SLOT`, and libinput, which identifies contacts by slot,
> produces nothing. Touch now works through the *pointer* path (`sunstone_mt_fix`,
> direction measured and calibrated to `rot=3`), so taps and drags register; what is still
> missing is taps landing exactly under the finger, because this libinput 1.28 has no way to
> disable pointer acceleration. §7 is the concrete next step (one hwdb file) and §8 lists
> the bugs I introduced and fixed on the way, so they are not repeated.
>
> **PREVIOUS: `docs/CHECKPOINT-20260926-hyprland-on-gpu.md`** — **Hyprland is
> running on the tablet, on the GPU, and it now starts itself at boot.** The real Omarchy
> compositor renders **GLES 3.0 on the Mali-G57 MC2 (Panfrost)** and scans out over the DSI
> card, in landscape, with a terminal on the glass — the operator has seen the picture. The
> 09-18 blocker ("Aquamarine: can't create renderer, no matching devices found") was never a
> compositor bug: the DSI card has no render node, and aquamarine falls back to *the sole
> render node on the system*, which only exists now that the GPU came up on 09-22. Also new:
> `sunstone-display-up.sh` + `sunstone-session.sh` and their two units (sddm never worked —
> `libQt6DBus.so.6` missing — and is now disabled), `sunstone_pwr_fix.ko` installed into
> `/lib/modules/extra` instead of `/tmp`, and a purpose-built `/root/.config/hypr/hyprland.lua`.
> Read its §6 for the ranked open list: touch is still the wall (the corrected `0x60` CTP
> reset-state replay has still never been run live), then the real Omarchy session as `alarm`,
> then WiFi (needs DT + driver + firmware + flash — the tablet is local-only until then).
>
> **PREVIOUS: `docs/CHECKPOINT-20260926-usb-power-15w.md`** — **USB power is
> FIXED and measured: the tablet was hard-capped at 500 mA and now takes up to 3.0 A
> (15 W) from this PC, going from net-discharging to net-charging at ~0.5 A while running.**
> The cap was the RT9467 charger's `IAICR` register (0x03), not the USB descriptor — the
> kernel hard-clamps `bMaxPower` to 500 mA below SuperSpeed and this port is 480M-only, and
> Linux hosts don't enforce it anyway. Fixed with one register write plus a systemd oneshot
> (the chip's registers are volatile, so it re-applies at boot). Read its §6 for what is
> still open: charge current is still the vendor's 500 mA (needs an explicit go-ahead — it
> is a battery decision), `husb311` is still undriven so no real CC/PD negotiation happens,
> and bringing up the in-tree `rt9467-charger` driver properly is the clean follow-up.
>
> **PREVIOUS: `docs/CHECKPOINT-20260924-2352-battery-dead.md`** — the tablet
> battery died, so all live CTP work is parked. The corrected helper is offline-verified, but the
> old `0x3e` reply remains exploratory because it used the wrong context; the in-tree `.ko` is stale
> and must not be deployed. Resume only after charging and explicit authorization for one bounded
> read-only step; the fallback is offline vendor-chain analysis.
>
> **PREVIOUS: `docs/CHECKPOINT-20260924-2233-ctp-readiness.md`** — prior protocol/context evidence;
> the older live observation is historical, not current device health.
>
> **PREVIOUS: `docs/CHECKPOINT-20260924-0420-omarchy-desktop-live.md`** — desktop bring-up and
> the live touch investigation entry point; read it for the runtime display/session baseline and
> the preceding controlled-capture context.
>
> **PREVIOUS: `docs/CHECKPOINT-20260924-0042-touch-paused-low-battery.md`** — low-battery pause
> and the earlier zero-event captures.
>
> **OLDER: `docs/CHECKPOINT-20260922-gpu-up.md`** — **GPU IS UP**: Mali-G57 MC2
> (Panfrost) rendering with verified GLES2 readback (`GL_RENDERER=Mali-G57 MC2 (Panfrost)`, GLES
> 3.1 Mesa 26.2.2, `GLES2_SMOKE: PASS`). Three runtime gates root-caused: no DT clocks (optional
> clk), `ged-supply` unresolvable (`num_supplies=0`, rail is always-on), MFG domains off-0
> (`sunstone_gpu_fix` overlay: mfgcfg_bg3d clock + mfg2/3/4 + lowercase irq names) + a redundant
> `device_link_add` made non-fatal. Persistence installed (softdep overlay-first + modules-load.d)
> — **not yet live-fire tested**. Read its §5 (console stdin trap: a stray `hexdump` corrupts
> transfers) before touching the console.
>
> **PREVIOUS: `docs/CHECKPOINT-20260922-thermal-gpu.md`** — **thermal SOLVED end-to-end**:
> LVTS defer chain root-caused (`mediatek,devinfo` nvmem supplier missing) and fixed with
> `mtk_devinfo_nvmem` + a vendor-derived sunstone LVTS table (zone ids decoded from the stock
> `soc_temp_lvts.ko`, out of the vendor_boot ramdisk via the new `docs/lab/lp-extract.py`) →
> **14 sane zones (37–49 °C)**, rollback `268338ea…`. GPU shim **built + verified** (`panfrost_sunstone.ko`
> `aad08fc9…`) with deploy sequence staged. Then the host rebooted (outage) and the **tablet battery
> died — it is OFF, charging** (running on host USB is net-negative). **p26 full e2fsck (TWRP) is due**
> (109-error counter, 3 bookkeeping mismatches, no data loss). That file carries artifacts+shas, the
> GPU deploy steps with fallbacks, and the hard-won console/build corrections — read its §7 first.
>
> **PREVIOUS: `docs/CHECKPOINT-20260921-desktop-resume.md`** — resume-from-off procedure, the LCM
> variant #0 fix (`nt36523n_tg_inx`, `a4f6d6f5…`), the pixman labwc desktop recipe (seatd +
> `wlr-randr --transform 90`), the OEM-device-tree finding, and the `sunstone-wdt` core-peg.
>
> **PREVIOUS: `docs/CHECKPOINT-20260921-lines.md`** — the full evidence for the above: §8 (OEM device
> tree, thermal attempt, `sunstone-wdt`, power state as left) and §9 (desktop bring-up, the seatd
> requirement, the rotation discovery).
>
> **PREVIOUS: `docs/CHECKPOINT-20260920-2223.md`** —
> **2026-09-21 22:50 UTC: picture path confirmed on the glass** (user saw the colour
> bars). labwc pid 1686 + foot are up on DSI-1, `wlr-randr` Transform **90**, scanned
> fb 65 has a non-black window (bbox y 1056–1896). Console is `/dev/ttyACM1`
> (QinHeng dongle owns `ttyACM0`). Keep this pixman desktop short on host USB.
> Do not `reboot` from the shell.
>
> **PREVIOUS: `docs/CHECKPOINT-20260920-resume.md`** — brown-out at 2026-09-19 23:43, resume-from-off
> procedure, no `/sys/class/power_supply`.
>
> **PREVIOUS: `docs/CHECKPOINT-20260920-display-orientation.md`** — the display evidence in full
> (arrow oracle, DRM state normal on both fbcon and labwc paths, `madctl_where` fix and its verification,
> card-index instability, ad-hoc 5/5 + 6/6 verification records).
>
> **PREVIOUS: `docs/CHECKPOINT-20260919-madctl-porch.md`** — MADCTL sweep via `dcs_tail`;
> j606f porch ported (since **REVERTED**: L/R jitter).
>
> **PREVIOUS: `docs/CHECKPOINT-20260919-columns-rotation.md`** —
> columns proven rotation-relevant (titlebar-right on glass, MADCTL 00 no-op),
> touch on vendor `0x0b` framing (flash ID still open), fastboot/TWRP blocked,
> portrait bars held on clean boot. MADCTL sweep queued.

> **PREVIOUS: `docs/CHECKPOINT-20260918-labwc-desktop.md`** — **labwc+foot on glass (pixman)**, p20 `cma=64M` live (64 MiB CMA), Hyprland cannot GLES. Six vertical columns remain (vdo_mode 0/1/2/3/6 and PLL 179333 all identical). **Do not reboot/poweroff from the shell.**

> **PREVIOUS: `docs/CHECKPOINT-20260918-touch-channel.md`** — touch: the command channel was
> wrong, and the register framing is now **PROVEN** (registers are `{reg_hi, reg_lo}` big-endian: write
> `{00 01}` then read returns the HID report descriptor). The controller is reachable from kernel space
> on both channels (raw register + HID feature reports) and **provably ignores** the mode sweep *and*
> command-register writes — so it is not mode-gated by anything we can send.
>
> **§3 of that file is a footgun I created and then fixed:** caching a `hid_device` reference pinned the
> device, which made `modprobe -r i2c_hid_of` fail and killed the touch session (no `/dev/input`). Never
> hold a `hid_device`/client reference beyond a single operation in that module.
>
> **§4 is the refined recovery:** reload the transport **including the `i2c_hid` core**, then **retry** —
> client-only rebinds fail, and the post-reload enumeration is a `hid-generic`/`hid-multitouch` race.
>
> Also from that file: **the display works end-to-end** — currently held by a hand-started `modetest`
> client (colour bars), backlight on, `drm=1`. The boot-durable no-`rmmod` units are **staged in
> `linux/rootfs` but NOT installed**, and the old `sunstone-kiosk` unit is **disabled on p26** because it
> wedged the boot on 2026-09-18 (oopsed the DRM stack, killed `ttyGS0`).
>
> **PREVIOUS: `docs/CHECKPOINT-20260917-picture-probe.md`** — **§7: THE TOUCH WALL IS DOWN; §8:
> CTP needs Novatek init, and the console is wedged (power-cycle + §8.4 resume).**
> Root cause was an *unloaded driver*: the panel/CTP control lines are "shared" in the vendor DT, so
> `gpiolib-shared` returns `-EPROBE_DEFER` for all five until `gpio-shared-proxy.ko` (an auxiliary-bus
> driver, `CONFIG_GPIO_SHARED_PROXY=m`) is loaded — nothing on the bring-up rootfs loads it (the Arch
> rootfs did, via `modules-load.d`). Loading it took the gpiochip count 1 → 23, the panel module then
> acquired `enable`/`ctp-rst`/`avdd`/`avee`/`leden` and ran the **CTP reset pulse for the first time**;
> with `i2c-hid.ko` + `i2c-hid-of.ko` + `hid-multitouch.ko` then loaded, the CTP enumerates
> (`hid-over-i2c 0603:6E0C Touchscreen` + `Stylus`, `/dev/input/event0-2`). One cause explained both
> symptoms (touch dead *and* panel backlit-but-dark: `enable` + the AVDD/AVEE switches were never
> driven). §7.2 is the exact recipe; §7.3 lists what is still open (malformed multitouch feature
> reports, and the fact that this is runtime-only — nothing persists it across boot yet).
>
> Also from §1–§6: the "bridge enable path never runs" hypothesis is dead (panel prepare does run at
> commit); the cold-boot `-62` on the panel init's first write is a **first-attach artefact** (fresh
> reload init: 349 writes in 8 ms, 0 failed); DCS **reads** never answer (`-62`, `CMD_DONE|LPRX_RD_RDY`
> timeouts — inconclusive, not proof); fbcon was **always bound** (`(M)/(S)` in vtconsole is
> module-vs-builtin, not the bound flag); and `fb0/blank` can silently be `4` — it returns to 4 on
> *every* module reload, so unblank before judging a black screen. Also: `deploy-module.sh` CHUNK is now
> **700** (an 1800-char line arrives truncated and hangs the shell in a quote-continuation).
>
> **PREVIOUS: `docs/CHECKPOINT-20260916-pwrfix.md`** — cold boot exposed a power
> regression (VRF18 off + PMIC-write-protected + empty regulator constraints, §1) worked
> around at runtime by retargeting the 1.8 V rail to VAUX18 (`sunstone_pwr_fix`, §2); backlight
> fully diagnosed (brightness POR=0 → `sunstone_bl_brt` + PWM 100%, §3); glass is lit-black
> with card + modeset held (sweep so far: kd_hsd/tg_inx × vdo 0/1 × AR24/XR24, §4). Touch
> still dead (§5). Open: bridge-enable path (no prepare at commit) vs transport axes.
>
> **PREVIOUS: `docs/CHECKPOINT-20260915-2200-display-resume.md`** — the card is alive
> (`card0` + `card0-DSI-1`), the display chain is proven end to end, and the backlight fault is
> fixed: **the LP8556 loses its registers on a panel power cycle**, and they cannot be replayed
> from `panel_prepare()` (the DRM commit path is atomic — I2C cannot sleep there: measured
> `0 wrote, 6 failed` vs `6 wrote, 0 failed` from a work item). **Open: the picture is still
> streaky and unjudged on glass** — the transport sweep (`lanes`/`fmt`/`vdo_mode`) is live in
> `panel_pwr_nt36523b` and needs a human eye, then the desktop packages (hyprland 47.6 MiB) over
> a USB gadget. Device healthy as left, `up 2:44`, no reboot needed.

> **PREVIOUS: `docs/CHECKPOINT-20260915-resume.md`** (session close
> 2026-09-15 ~02:25 — one-line state, slot table, card-gate chain, resume order,
> guardrails). Detail log: `docs/CHECKPOINT-20260915-disp-dtbo.md` (§0–§7).
> Device healthy: p10 attempt 3, touch 3 nodes, console alive, no card.
> Do NOT flash `401a42fa…` (boot freeze).

> **OLDER: `docs/CHECKPOINT-20260914-touch-attempt3.md`** — **touch is DONE and persists
> at boot** (the panel-powered CTP enumerates as `hid-over-i2c 0603:6E0C`), and the **panel driver is
> DONE** (it replays the vendor's decoded power sequence, attaches to the DSI host, and binds all three
> SKU nodes). The **picture is the remaining half**: there is still no DRM card, and the gate is now a
> **DT compatible mismatch in `mtk_disp_ovl_adaptor`** — the driver accepts `mt8195-disp-merge` /
> `mt8195-disp-ethdr`, this DT declares `mt8188-*`, so it logs "Skipping unknown component" and its set
> never completes. §5h.4 has the evidence; **§7 is the resume order** (build a p10 dtbo fragment adding
> the `mt8195` compatibles, flash from TWRP, then test with a `drm=1` load — the DSI component is only
> registered by the attach, so boot's `drm=0` shows no card by design).
>
> **Two hard-won corrections are in that file — read them before touching the device:**
> **never `reboot` from the shell** (three times it hung the *shutdown*: getty stopped, gadget still up,
> console dead, no boot — reboot from TWRP `adb reboot` or power-cycle, §5h.5 has the control that
> proves it), and the panel driver must use **`devm_drm_panel_add()`** (hand-managing DRM's panel
> registry left a stale panel that oopsed the next load inside `of_drm_find_panel`; verified only by
> running *two* reload cycles, §5h.5). Still **unproven** and listed in §7: that the adaptor skip is the
> card's *only* gate, the panel's DCS init (never executed — needs a card), physical touch events, and
> the bias IC NACK.
>
> **`docs/CHECKPOINT-20260913-touch-reset.md`** — the armed p22 revert
> **landed** (device back on pristine p22 + kernel A + p26 rootfs, verified end to end), and
> touch is now *diagnosed*: the new p10/dtbo builder landed both DT changes (compatible +
> `interrupts-extended`, `__fixups__` resolution proven on hardware) and `i2c_hid_of` matched
> and probed — but the chip returns **ENXIO (no ACK) because the shared CTP reset gpio-5 is
> held by the kernel's shared-GPIO framework and nothing releases it**. Attempt 2
> (`reset-gpios`, `p10-touch2.img` `c502d098…`) is built, verified 90/0, and **never flashed**:
> the session ended with the tablet **powered off on a flat battery, and that power-down was
> not clean** — so resume by charging, going straight to fastboot (Recovery → "reboot to
> bootloader"), flashing attempt 2, and then **running e2fsck on p26 before long runs**. That
> file's SESSION END block has the exact order; it also records two other pre-existing defects
> (kernel Oops in `kobject_uevent_env`, smi-larb `-110`). Read it first.
>
> **`docs/CHECKPOINT-20260911-0325-resume.md`** — the GPU/panel analysis and the (now
> completed) revert instruction; keep for §B's `.rej`-derived GPU diagnosis and the kernel
> tree drift warning.
>
> **`docs/CHECKPOINT-20260911-0250-gpu-touch.md`** — GPU + touch survey with the full
> per-driver analysis (panfrost's clock/power-domain/supply requirements, the touch
> compatible and IRQ findings, and the p22 DT-table layout).
>
> **`docs/CHECKPOINT-20260911-0100-graphics.md`** — the display
> bring-up. Root cause of "no DRM at all" found: **Amazon's stock DTB uses vendor-kernel
> compatible strings that mainline's drivers don't match**, and an unmatched DT node is
> silent (no probe, nothing in dmesg). Layers 1 and 2 are fixed and verified on hardware;
> the panel is the gate for both the card and the picture, and needs a new driver (source
> build).
>
> **`docs/CHECKPOINT-20260911-0040.md`** — **Arch Linux ARM + Omarchy
> now BOOT on the tablet**: mainline 7.2.3, systemd as PID 1, root filesystem on
> `/dev/mmcblk0p26` (53 GB ext4), interactive root shell over the USB ACM console.
> `docs/CHECKPOINT-20260910-2355.md` covers the p24 pilot and the p26 install
> mechanics; `CHECKPOINT-20260910-2215.md` keeps the root-cause analysis of why kernels
> B/C/D/E never boot (the tree lost its sunstone patch stack). The operator instructions
> below still apply in full.
>
> Quick state at 00:40 2026-09-11: p20 = `linux/boot-A-hybrid.img` (kernel A, `b225e7a0…`);
> p21 = TWRP; **p26 = the Arch+Omarchy rootfs (Fire OS userdata overwritten)**; p25 and
> Fire OS's code untouched, so `docs/lab/restore-fireos.sh` plus the clean p26 dump still
> restore Fire OS. Next: hardware bring-up — no DRM device yet (`mtk-dsi` -110), then touch,
> wifi, watchdog.
>
> **Quick state at 07:00 2026-09-14 (current).** p20 = kernel A (our boot, the one-step rollback);
> p21 = TWRP; p10 = dtbo **attempt 3** — pristine plus the touch fixes, `414dbdebc3453236` (pristine
> copy `fa904a75556964ca…` in `docs/lab/undo-kit/`); p26 = the Arch+Omarchy rootfs, **repaired and
> clean** (`ext4 errors: 0`, ext2-style with no journal, so fsck only from TWRP). Touch works at boot
> unattended via `panel-pwr-rebind.service`, with the module loaded `drm=0` (the attach path is not
> boot-safe). **No DRM card yet** — see §5h.4 and §7 in the file above. Fire OS remains restorable
> (undo kit complete; the only gap stays p26 userdata, which we overwrote deliberately).

## Operator instructions (read first on resume)

Fire Max 11 sunstone. Read this file first. Workspace `.` on Omarchy 4.0.2.

```
Fire Max 11 sunstone. Read docs/CHECKPOINT.md and ~/.grok/memory/forbidden.md.
Isolation is recovery-only; restore twrpacm after (linux/iso-ourkern-twrpkms.sh).
Do not flash lk/preloader/tee/vendor_boot/boot.
p25 is the "super" partition (Fire OS system/vendor, valid LP metadata). NEVER write a rootfs there.
Rootfs landing zones: p24 cache (540 MB, console only) or p26 userdata (53.6 GB, wipes Fire OS data).
Do not re-flash 0007–0009, linuxrd, kmsrd, or SHA 1b062657 / 773cde2d / 422386f6 /
  0fb0665e / 199edaae / d994a308 / 82bc4632 / 98611849 / 205b7af5 / f0332ca2 /
  a94c9932 / be9933d7 / 1ab68aa1 / c7a3236f / ed6e9d2c / 4a87e7fa / 601687f1 /
  782c4064 / b53db142 / 054f4479 / eeb68ebd.
ACM rebind: keep sys.usb.config=mtp,adb; sleep 1 after UDC none.
Do not guess UART pads.
Do not pacman -S hyprland. Do not add USB f4. Do not enable Fire OS Wi-Fi.
GSI — ask first.
Cache kmsg payload starts at offset 64 after SUNSTONE-KMSG.
USB-dark after skip-MFG4: power-hold, then restore twrpacm. Do not wait forever for kaeru (WDT is petted).
Gadget-only restore: `adb reboot bootloader` will fail; wait for kaeru or power-hold.
```

## Model that wrote this checkpoint

Longcat-2.0 (Meituan) via Hermes Agent on Nous inference provider. Session model: `meituan/longcat-2.0:free`. If a different model resumes this session, read this section first — terminology, style, and analysis framing may differ, but the technical facts below are model-independent.

## Where we are

**STATUS 2026-09-10 19:01 — FIRE OS RESTORED AND BOOTING.** The boot slot (p20) was flashed back with
`docs/lab/undo-kit/boot.img` (33,554,432 B, sha256 6f24efa8…) via the "reboot to bootloader" entry in
Android Recovery. Verified: Fire OS 8.3.3.5 (RS8335/2972), sys.boot_completed=1, stock kernel
5.10.43-android12, /sdcard user data intact (3.9 GB used), 241 packages, /system + /vendor (dm-0) fine.
Reusable restore script: `docs/lab/restore-fireos.sh` (waits for fastboot, flashes boot, reboots, watches adb).
Rollback path: `adb reboot bootloader` → `fastboot flash boot docs/lab/undo-kit/boot.img` → `fastboot reboot`.

**How to reach fastboot on this device (important):** Vol-Down + Power lands in *Recovery*, not fastboot —
MediaTek LK selects the recovery slot on that combo. Fastboot is only reachable via the `bootloader`
boot command: pick "reboot to bootloader" in the Android Recovery menu, or write "bootloader" to the
Android BCB at offset 0 of /dev/mmcblk0p1. Do NOT write the BCB from inside our initramfs — the host's
raw-block-write guard blocks dd/redirect to block devices. Use the Recovery menu entry.

### Superseded earlier state (kept for history)

Our kernel 7.2.3 #7 booted to a busybox initramfs shell; Fire OS could not boot because our kernel occupied p20.

### What we accomplished

1. **Kernel 7.2.3 boots successfully** — USB ACM gadget works (0525:a4a7 at t=14s), serial console on /dev/ttyACM0
2. **Panel driver** — `sunstone_inx_desc` struct + `amazon,sunstone-inx-nt36523b` compatible added to `panel-novatek-nt36523.c`
3. **DT overlay** — `disp_dsi0` enabled, `vddio-supply` set, `reset-gpios` set, endpoint cross-references correct in `mt8188-amazon-sunstone.dtb`
4. **Kernel config** — `CONFIG_DRM_PANEL_NOVATEK_NT36523=m`, `CONFIG_DRM_MEDIATEK=y`, `CONFIG_DRM_PANFROST=y`, `CONFIG_DRM_MIPI_DSI=y`, `CONFIG_USB_GADGET=y`, `CONFIG_USB_F_FS=y`, `CONFIG_USB_CONFIGFS=y`, `CONFIG_USB_LIBCOMPOSITE=y`
5. **DTB + Image** — Built and verified (boot.img v3 format, 14.3 MB compressed)
6. **USB gadget initramfs** — busybox shell on ttyACM0, can interact with tablet
7. **Display init service** — `sunstone-display-init.service` loads panel + touchscreen modules
8. **USB gadget service** — `usb-gadget-setup.service` creates configfs + FunctionFS + UDC binding
9. **Rootfs** — 9.5GB at `linux/rootfs/` with Hyprland + panfrost + full GUI stack

## Undo kit — COMPLETE AND VERIFIED 2026-09-10

`docs/lab/undo-kit/` holds a full stock dump; `sha256sum -c SHA256SUMS` passes on all 17 files.
Covers the entire Fire OS boot chain and system: boot.img, recovery.img, lk.img, tee1/tee2.img,
vendor_boot.img, dtbo.img, vbmeta.img, mmcblk0boot0/1.bin, gpt-primary.bin, mmcblk0-head-1MiB.bin,
and **super.img (3.90 GiB, sha 297b7532…) = Fire OS system+vendor**.

So Fire OS itself is fully restorable today. The ONLY gap is p26 userdata (apps/files).
Dump path for p26: flash `recovery-twrp.img` (TWRP 3.7.1, root adbd) → boot recovery →
`adb exec-out dd if=/dev/block/by-name/userdata` → host. TWRP is proven to work on this unit
(it produced super.img). Unrooted Fire OS adb cannot read raw block devices (EACCES).

## p26 userdata backups — 2026-09-10

Unrooted Fire OS adb gets EACCES on raw block devices, so the dump was taken in TWRP
(root adbd, uid=0). TWRP decrypts userdata via keymaster 4.x metadata encryption into
`/dev/block/dm-2`; we dumped the RAW encrypted partition `/dev/block/by-name/userdata`
(57560813568 B = 53.60 GiB, `blockdev --getsize64` matches file size exactly).

| Image | Hash | Notes |
|-------|------|-------|
| `backup/sunstone-20260910/userdata-p26.raw` | `5d36d382e48c986b1984b57d98b6d18e2deebe140aa7a599cc6da3f2a29addce` | Taken while /data was mounted rw (live-mount snapshot). Verified device-vs-host AND independently re-hashed on host. |
| `backup/sunstone-20260910/userdata-p26-clean.raw` | `0660f88cb8b483bda56504bf5276dd0b50b4af11aac97ddbdf1dac82ea3b0776` | **PREFERRED.** Quiesced: /data AND /sdcard unmounted, dm-2 absent from /proc/mounts. Verified device-vs-host (20:52:56) AND independently re-hashed on host. |

Hashes differ between the two images — expected, and evidence the quiesce mattered: with /data
unmounted, the ext4 journal still held unflushed metadata, so raw blocks differ from the
mounted-read snapshot. Both are consistent with the device at their respective read moments.

### Block-for-block diff of the two images (2026-09-10, local only)

14,052,933 blocks compared (entire 53.6 GiB): **3 blocks differ, 990 bytes of 57,560,813,568 (0.0000017%)**.
No bulk data region differs at all.

| Offset | Bytes differing | Location within block |
|--------|-----------------|-----------------------|
| 0x0000000000 (0) | 48 | bytes 1072–1407 |
| 0x6a8402000 (28,592,578,560) | 15 | bytes 16–31 |
| 0x6a8425000 (28,592,721,920) | 927 | spread across the block |

The two high blocks are only 143,360 bytes apart (35 blocks).

**Open question, deliberately NOT resolved:** byte 1072 in block 0 is exactly where ext4 puts
`s_wtime` (superblock at 1024; s_mtime 1068, s_wtime 1072, s_mnt_count 1076, s_state 1082,
s_lastcheck 1088), and a 48-byte change spanning 1072–1407 is what a mount/unmount cycle would
produce. BUT with metadata_csum enabled the superblock checksum at 2044 should also have changed,
and it did not — so the superblock explanation is NOT asserted. The partition is metadata-encrypted
(keymaster) so the bytes are ciphertext with no checkable signature; structures cannot be identified
offline. Conclusion: 3 blocks / <1 KiB rules out user-data-scale change and is consistent with
TWRP mount/unmount activity, but that is "sufficient," not "proven."

Analysis scripts: `/tmp/p26-diff.py` (block diff), `/tmp/p26-blocks.py` (per-block byte detail),
`/tmp/p26-regions.json` (region list). Regenerate if /tmp is cleared.

**Test that would settle it if ever needed:** boot TWRP, unmount /data, take a third dump, compare
to `userdata-p26-clean.raw`. Byte-identical → filesystem quiescent and image consistent (proven).
Differs again by a similar amount → something writes on every mount cycle. Costs ~50 min + TWRP
re-flash. User declined this; the 990-byte delta is immaterial for a restore (Android runs differ
in these same fields after any normal boot).

Status after backup (2026-09-10 23:29): TWRP removed, **stock recovery restored to p21**
(flashed `undo-kit/recovery.img`, sha 1a56490d… matches SHA256SUMS), Fire OS 8.3.3.5 booted
with boot_completed=1 and /data intact (3.9 GB used). Both p20 and p21 are stock. Device is
in a normal, fully reversible state.

Scripts: `linux/twrp-dump-clean.sh` (quiesce + dump + verify, preferred),
`linux/twrp-dump-only.sh` (dump-only, TWRP already running),
`linux/twrp-dump-userdata.sh` (flash TWRP + boot + dump, one-shot).

Verification is built into the scripts: size check (file must equal `blockdev --getsize64`),
then host sha256 vs device sha256 (device-side `sha256sum` on the raw partition). On match
the `.sha256` file is written; on mismatch no checksum is produced and rc=3.

TWRP flash/restore recipe (bootloader-level, proven):
1. `adb reboot bootloader` (Fire OS up) → fastboot appears in ~11s
2. `fastboot flash recovery docs/lab/undo-kit/recovery-twrp.img`
3. `fastboot reboot recovery` → TWRP adb up in ~18s, uid=0
4. dump as above
5. Restore stock: `fastboot flash recovery docs/lab/undo-kit/recovery.img`

### Restore procedure for p26 (only if the p26 plan is executed)
Preconditions: do NOT let Android boot against an image that is not its own filesystem —
vold can format and re-key, permanently destroying the old image's decryptability.
1. Boot TWRP, confirm `blockdev --getsize64 /dev/block/by-name/userdata` = 57560813568
2. `adb push` / stream the image back to `/dev/block/by-name/userdata` (53.6 GiB write)
3. Restore `docs/lab/undo-kit/boot.img` to p20, `docs/lab/undo-kit/recovery.img` to p21
4. Boot Fire OS; Android replays the ext4 journal and should find its data intact
5. Keys in p5 metadata + TEE (p3/p4) must be untouched — never flash lk/tee/metadata



| Part | Name | Size | Verified status |
|------|------|------|-----------------|
| p1 | misc | 1 MB | all zeros (BCB clean) |
| p2 | lk | 3 MB | untouched |
| p5 | metadata | 32 MB | untouched |
| p10 | dtbo | 1 MB | untouched |
| p18 | expdb | 20 MB | untouched |
| p20 | boot | 32 MB | **OUR boot-ourkern-min.img** (header: kernel 11.98 MB + ramdisk 2.35 MB = exact match) → Fire OS does NOT boot |
| p21 | recovery | 48 MB | stock recovery.img (header: kernel 19.15 MB + ramdisk 6.76 MB = exact match) |
| p22 | vendor_boot | 16 MB | stock VNDRBOOT magic, untouched |
| p23 | vbmeta | 64 KB | untouched |
| p24 | cache | 540 MB | our kmsg dumps ("SUNSTONE-KMSG" at 0x400); remainder free → SAFE for a small console rootfs |
| p25 | super | 3993 MB | **VALID LP metadata (magic "gDla" at 0x1000 AND 0x2000) → Fire OS system/vendor lives here. VERIFIED STOCK DUMP EXISTS: `docs/lab/undo-kit/super.img` (4187594752 B, sha 297b7532…, taken via TWRP post-unlock).** |
| p26 | userdata | 53.6 GB | encrypted (random bytes at 0x0/0x400/0x438 → FBE/metadata crypto). Only large space. **NOT dumped — this is the one gap in the undo kit.** Unrooted adb shell gets EACCES on raw block devices; dumping requires TWRP root adb. |

Partitions span the entire 58.2 GB eMMC — there is NO free space.

Corrections to earlier notes: p25 is super (NOT empty), p24 is 540 MB (NOT 270 MB), p26 is 53.6 GB (NOT 26.8 GB).
Our kernel config has no f2fs and no dm-crypto → p26 cannot be mounted even read-only (mount → EINVAL).

Gadget: configfs g1 exposes only `acm.usb0` — no mass_storage function, so USB mass-storage rootfs transfer requires a kernel rebuild (CONFIG_USB_CONFIGFS_MASS_STORAGE).
Console access from host: `screen -r 1752398.pts-1.buildhost` (root shell on /dev/ttyACM0, stable 3 h+ on build #7).

### Current images on disk

| Image | Path | Size | Notes |
|-------|------|------|-------|
| Stock boot | `docs/lab/undo-kit/boot.img` | 32 MB | Restores Fire OS |
| Our boot (minimal) | `linux/boot-ourkern-min.img` | 14.3 MB | Kernel + busybox initramfs, no rootfs |
| Our boot (TWRP) | `linux/boot-ourkern-twrpkms.img` | 37.7 MB | Too big for boot partition |
| Stock recovery | `docs/lab/undo-kit/recovery.img` | 48 MB | Stock recovery |
| TWRP recovery | `docs/lab/undo-kit/recovery-twrprd.img` | 48 MB | TWRP |
| Kernel only | `linux/build/arch/arm64/boot/Image` | 37 MB | Full kernel |
| Compressed kernel | `linux/Image.gz` | 12 MB | kernel + initramfs |
| Rootfs | `linux/rootfs/` | 9.5 GB | Full Omarchy GUI rootfs |

### Key technical findings

1. **Kernel boots to busybox shell** — USB ACM gadget works at t=14s, /dev/ttyACM0 on host
2. **Fire OS doesn't boot** — Our kernel has no rootfs to switch to, panics/hangs
3. **`reboot` from serial shell doesn't work** — Need hardware power cycle
4. **fastboot flash hangs** — MediaTek bootloader issue, device goes USB-dark after failed boot
5. **LK overrides cmdline** — `root=/dev/ram` overrides our `root=/dev/block/mmcblk0p24`
6. **p26 is the only partition big enough** for the full 9.5GB rootfs, but wiping it kills Fire OS data
7. **adb backup** — Not yet done (we got distracted by boot issues)

### What needs to happen next (REVISED 2026-09-10 after live partition verification)

**Dual-boot layout (recommended, keeps Fire OS intact):**
- p20 boot     → stock Fire OS boot.img (normal power-on = Fire OS)
- p21 recovery → our kernel 7.2.3 + initramfs that pivots to the Linux rootfs (Vol-Down+Power = Linux)
- p24 cache    → Linux console rootfs (540 MB budget)

Entering Linux costs one button combo, and Fire OS always boots normally. Recovery image must be
≤ 48 MB (50,331,648 B) — our kernel Image+initramfs is ~15 MB, so there is ample headroom.

**Fitting the rootfs in 540 MB:** the 9.5 GB Omarchy tree is 7.9 GB /usr + 1.4 GB /var (GUI stack).
Console-only with squashfs compression lands well under 540 MB. The kernel already has squashfs +
tmpfs + autofs built in, so a read-only squashed rootfs with a tmpfs overlay for /var, /etc, /tmp is
the natural fit. Needs one initramfs change: find+loop-mount the rootfs and switch_root.

**Full GUI Omarchy is NOT compatible with keeping Fire OS.** /data (p26) is the only 53 GB space and
Android needs it for its own storage — overwriting it with an ext4 Linux rootfs breaks Fire OS, and we
have no stock super/userdata dump to fall back on.

Steps:
1. `adb backup` Fire OS apps/user data (insurance; optional if staying on the p24 path)
2. Prune the existing rootfs to a console tree (drop hyprland/wayland/GUI packages)
3. mksquashfs → rootfs.squashfs, confirm < 540 MB
4. initramfs: mount /dev/mmcblk0p24, loop-mount the squashfs, switch_root
5. Repack ≤ 48 MB, `fastboot flash recovery`, boot with Vol-Down+Power
6. Keep `docs/lab/undo-kit/recovery.img` to restore the stock recovery slot when done

### Known risks

- Panel init sequence is `j606f_boe_init_sequence` (placeholder, not vendor-specific)
- `avee-supply` dropped from panel DT (may need both `avdd` and `avee`)
- Touchscreen firmware `novatek_ts_fw_hid_inx.bin` may be needed
- No UART debug output configured
- USB gadget FunctionFS daemon (ffs-server/gusbcmd) may not be present in rootfs
- `CONFIG_USB_DWC3_EXYNOS=y` and other unrelated drivers may cause issues
- `CONFIG_USB_DWC3_DUAL_ROLE=y` may conflict with peripheral-only mode

### Files changed

1. `linux/arch/arm64/boot/dts/mediatek/mt8188-amazon-sunstone.dts` — disp_dsi0 enabled, panel binding fixed
2. `linux/build/.config` — `CONFIG_DRM_PANEL_NOVATEK_NT36523=m` and other display/USB options
3. `linux/upstream/drivers/gpu/drm/panel/panel-novatek-nt36523.c` — `sunstone_inx_desc` + compatible string
4. `linux/rootfs/etc/systemd/system/sunstone-display-init.service` — loads panel + touchscreen
5. `linux/rootfs/usr/local/bin/sunstone-display-init.sh` — display init script
6. `linux/rootfs/etc/systemd/system/usb-gadget-setup.service` — USB gadget setup
7. `linux/rootfs/usr/local/bin/usb-gadget-setup.sh` — configfs + FunctionFS + UDC binding
8. `linux/rootfs/usr/local/bin/usb-gadget-setup.sh` — USB gadget script

### Verification commands

```bash
# Check kernel boots
dmesg | grep -iE "panfrost|drm|gpu|error|fail" | tail -20

# Check USB gadget
lsusb | grep -i "0525\|1d6b"
ls -la /dev/ttyACM*

# Check partitions (from initramfs shell)
cat /proc/partitions
hexdump -C /dev/block/mmcblk0p26 | head -5

# Check rootfs size
du -sh linux/rootfs/
```
