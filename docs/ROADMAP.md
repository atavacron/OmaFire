# Roadmap — Omarchy on the Fire Max 11 (sunstone)

Target: a **shareable image** that other owners can flash, which boots from power-off to a working
Omarchy desktop, unattended. Current state: `docs/CHECKPOINT.md` (it points at the newest
checkpoint).

## Shareable image (the headline goal)

Design, staged plan and acceptance: **`docs/IMAGE.md`**. The reproducible rootfs definition lives
in **`image/`** (package manifests + the omarchy-arm commit pin). **Stage 0 done (2026-10-14):**
the rootfs is now *described* reproducibly — `image/packages.txt` (171 repo packages),
`packages-custom.txt` (built from `packaging/`), `packages-device-provided.txt` (not bundled, for
licensing: `fireos-optee-tas`, the lessac voice), `omarchy.pin` (omarchy-arm @ 202389d4). The p20
boot image and the port overlay (`linux/sunstone-rootfs/`) already build reproducibly. **Stage 1
builds end-to-end (2026-10-15):** `image/build-rootfs.sh` (+ `build-rootfs-docker.sh`,
`build-one-pkg.sh`, `check-manifest.sh`) produces the full Omarchy rootfs from a stock ALARM base
— 1026 packages, the four custom packages, the pinned Omarchy tree and the overlay — as a 3.5 GB
zstd tarball. Rootfs carries `linux-sunstone29-modules`, and `image/qemu-boot-test.sh` boots the tarball to a
login prompt under QEMU virt — **Stage 1 complete (2026-10-15)**. **Then:** Stage 2 on-device
installer and Stage 3 first-boot setup.

## Battery and charging status in the OS

**Status: stage 1 done (2026-10-08):** `sunstone_battery` (RT9467 ADC → `usb` + `battery` power
supplies, voltage-estimated capacity); upower and the bar see it (CHECKPOINT-20261008-lk-log-found.md
§23). Stage 3 partly done (2026-10-11): measured battery current (PMIC fuel gauge via IMP,
both directions), battery temperature and the vendor OCV curve, so upower shows time to empty
(§34, v2-Y). Still open: coulomb counting (FGADC CAR) instead of the voltage estimate, the
battery-ID cell selection, and stage 4 (charge policy). Original plan:

**Status (was): planned.** The hardware already works: on USB power the tablet runs from USB and charges
(verified 2026-09-28: IBUS ~2.05 A at 4.55 V, ~470 mA into the cell, VSYS 4.30 V > VBAT 4.275 V,
`CHG_STAT` "charge in progress"). But the OS cannot see any of it:
`/sys/class/power_supply/` is empty and `upower` reports a placeholder 0%. So there is no battery
percentage or charging indicator in the bar, and no low-battery warning or shutdown. For a
shareable image that is a real gap: users run on battery blind.

What exists:
* Charger: `richtek,rt9467` on i2c-1 @ 0x5b. The mainline driver is
  `drivers/power/supply/rt9467-charger.c`, but `CONFIG_CHARGER_RT9467` is **not set** in the
  current build, and there is no DT node. Its registers are volatile (reset on power-cycle);
  `sunstone-usb-power.service` re-applies IAICR 3.0 A every boot. Its ADC gives VBUS, VSYS, VBAT,
  IBUS and IBAT (charge current only).
* Fuel gauge: the PMIC's `mediatek,mt6359p-gauge` (vendor `mt6359p_battery.ko`). There is no
  mainline driver, but `CONFIG_MEDIATEK_MT6359_AUXADC=m` is on, so battery voltage and temperature
  are reachable.
* Type-C: `hynetek,husb311` is undriven, so there is no PD. That is fine for 5 V charging.

Plan, in stages:

1. **Out-of-tree `sunstone_battery` module (no flash).** Register two `power_supply` devices from
   the RT9467 ADC and status registers:
   * `usb` (type USB): `online` = PWR_RDY, plus `voltage_now` and `current_now` (IBUS).
   * `battery` (type Battery): `status` from `CHG_STAT` (charging / full / discharging when
     PWR_RDY=0), `voltage_now`, and `capacity` estimated from VBAT with a Li-ion OCV table,
     compensated for charge current, with the CV target 4.35 V (reg 0x04 = `0x5a`) as 100%.
   That gives upower and the Omarchy bar a battery icon and percentage, and lets the existing
   low-battery logic work. Voltage-based SoC is only approximate, especially under load and near
   full, so label it as an estimate. Load it the way the other sunstone modules are loaded.
2. **Real charger driver.** Build `rt9467-charger` (out-of-tree `M=` build if its dependencies are
   in the running kernel, otherwise `CONFIG_CHARGER_RT9467=m` plus a kernel build) and add a
   `richtek,rt9467` node through a runtime overlay, as `sunstone_pwr_fix` does. Watch out: its
   BC1.2 detection shares D+/D- with the USB gadget and would drop IAICR back to 500 mA, so disable
   or override it. Once the driver owns `input_current_limit`, `sunstone-usb-power.sh` becomes
   redundant.
3. **Real fuel gauge.** Coulomb counting via the MT6359P gauge (port the vendor driver or write a
   minimal one on top of the AUXADC and the gauge's counter registers), plus the battery profile
   from the vendor DT/ramdisk. This replaces the voltage estimate from stage 1.
4. **Charge policy (needs an explicit go-ahead).** Charge current `F_ICHG` is still the vendor's
   500 mA (reg 0x07 = `0x10`). Raising it, for example to 1.5 A, is a battery and thermal decision.
   Also consider a charge limit (such as 80%) for tablets left plugged in.

Acceptance: on a cold boot the bar shows a battery percentage within about 10% of truth, the
correct charging/discharging state within a few seconds of plugging or unplugging, and a
low-battery notification before the cell reaches the undervoltage cutoff.

## Hardware support

Survey of 2026-10-11: Fire OS's modules (vendor_boot ramdisk + vendor partition, `work-super/mods`)
and its DT against what runs on our kernel (checkpoint §38). Chips are from the vendor DT/dtbo.

**Sensor complement (complete — no others exist).** Fire OS ships drivers for only two real
sensors: the accelerometer (`mc34xx`/MC3416, `stk8xxx`/STK8BA58 across SKUs) and the ambient-light +
proximity combo (`ltr578`/LTR-578ALSPS). `sensor_probe` registers exactly `accel` + `alsps`. There
is **no gyroscope, magnetometer/compass, barometer, or GNSS/GPS** — not in `work-super/mods` nor the
vendor DT (matches the published Fire Max 11 spec: Wi-Fi-only, accelerometer + ALS). Both are done
(rows 1 and 3). The generic `st_magn`/`st_lsm6dsx`/`gnss-mtk` `.ko` under `linux/build/…` are just
mainline modules the kernel compiled; they match no chip on this board.

**Working:** display/panel/backlight, GPU (DVFS 390-950 MHz), touch + pen digitizer, WiFi and Bluetooth (MT7902
SDIO), USB gadget console, eMMC, RTC, hardware video decode (H.264/HEVC/VP9/AV1), PMIC rails, power key + volume down, LVTS thermal, watchdog,
charger input limit, battery voltage/current/temperature (§34), zram (#23).

**v2-AA (§38, DT only, on p20 and verified):** CPU DVFS (cpufreq-hw, MCUPM firmware; little 0.5-2.0 GHz, big
0.65-2.2 GHz, schedutil), volume up (gpio-keys, GPIO42), case cover (SW_LID, GPIO1; display
off/on, logind ignores the lid).

Remaining, in planned order:

| # | Hardware | Vendor chip / driver | Mainline | Work |
|---|----------|----------------------|----------|------|
| 1 | ~~Accelerometer (auto-rotate)~~ | **done (§39, v2-AB on p20):** MC3416 at i2c3 0x4c on this unit (new `mc3416` IIO driver); STK8BA58 SKUs still undescribed | — | — |
| 2 | Audio | **speakers done (§41-43, kernel #24, UCM, PipeWire sink).** Mics **working (2026-11-05, CHECKPOINT-20261105-microphones.md)**: the DT had every MT6359 mic type IDLE (Fire OS: DCC on AIN0/AIN2) and no UL_SRC_BE codec; fixed by two patched modules in `updates/` and a UCM Mic device; DT fix pending. Headset (USB-C, was4780/accdet) blocked on the same uplink | AFE, MT6359 codec and accdet yes | find the AFE uplink enable (diff vs. stock registers); then headset + accdet |
| 2b | Voice pipeline (software, after the mics) | — | openWakeWord / sherpa-onnx (wake word), whisper.cpp or sherpa-onnx streaming (speech to text), Piper (text to speech); all CPU, NEON | **text to speech done (2026-10-13):** speech-dispatcher with Piper as the default module (packaging/piper-tts-sunstone), espeak-ng fallback, Chromium speechSynthesis on. The rest depends on the AFE uplink (row 2). Then: PipeWire capture → wake word → recognizer; "ask your agent" by voice; TTS for replies and notifications; a menu entry and bar state. The MT8188 APU (apusys, ~2 TOPS INT8) would only buy always-on listening at low power, and needs suspend/resume plus a remoteproc driver, vendor firmware and a reverse-engineered MDLA interface: out of scope |
| 3 | Ambient light / proximity | **light done (§45):** LTR-578ALS at i2c3 0x53 = LTR-308 register map → `ltrf216a` driver (+ ltr578 entry, patch 0003; `liteon,ltr578`, v2-AF DT), iio-sensor-proxy, `sunstone-autobrightness` | ltrf216a | window factor for the tinted glass (vendor cal_factoy); proximity half unused; menu entry for the lock |
| 4 | ~~Bluetooth~~ | **done (§46, modules pkgrel 7):** MT7902 BT function 037a:790a → mainline `btmtksdio` (CONFIG_BT_MTKSDIO=m), firmware BT_RAM_CODE_MT7902_1_1_hdr.bin from linux-firmware, BlueZ enabled; scan finds devices, WiFi unaffected | btmtksdio | pair a real device (audio sink, keyboard); bar panel check |
| 5 | USB-C | **stage 1 done (2026-10-14, v2-AP, kernel #29):** the port controller is a Hynetek **HUSB311** (0x2e99/0x0311) at 0x4e on the vendor i2c4, ALERT GPIO0; TCPM sink-only 5 V port (`tcpci_rt1711h` as a module so it starts after mtu3; patch 0004 re-reads CC after probe); attach, orientation and the source's Rp current work; ssusb0 still a fixed peripheral. `fusb251`, `was4780` (audio switch), `max20342` undescribed | husb311 in `tcpci_rt1711h` | stage 2: VBUS source via the RT9467 OTG boost → power-role dual, ssusb0 role switch (port graph) → host mode; PD sink PDOs above 5 V only with a charge-policy decision |
| 6 | ~~GPU DVFS~~ | **done (§48, v2-AJ):** stock mt8188 OPP table + efuse speed bin (6), vgpu/vsram_gpu ranges and coupling as geralt (SRAM rail not always-on: the MediaTek coupler refuses enable-time balancing otherwise); 390-950 MHz, 575-750 mV, glmark2 311 → 521 | panfrost devfreq | GPU thermal throttling untested |
| 7 | ~~Suspend / resume~~ | **done (2026-10-21, CHECKPOINT-20261021-cover-close-suspend.md):** s2idle only (the firmware refuses deep); wake on power key and cover; panel, touch, WiFi (mt7921s reloaded across sleep), USB gadget (pullup dropped across sleep) and the session come back; cover close and 10 min idle suspend | — | deep sleep (PSCI SYSTEM_SUSPEND fails); measure s2idle drain |
| 8 | ~~RTC~~ | **done (§47, v2-AG):** MT6359 RTC node enabled, `rtc-mt6397`; rtc0 at 3.7 s, system clock right before WiFi, timesyncd writes NTP time back; preloader checks unaffected (year shown as 2094 there: mainline stores years since 1900, the preloader reads since 1968) | rtc-mt6397 | — |
| 9 | ~~Hardware video decode / playback~~, encode | **done (§49-§50; 2026-12-20 `docs/CHECKPOINT-20261220-video-decode-fix.md`):** mtk-vcodec-dec on the geralt SCP firmware, H.264/HEVC/VP9/AV1 bit-exact against ffmpeg on every frame (`tools/video-check.sh`). Mesa 26.3.2 panfrost detiles the frames in a compute pass and the GL sinks import them directly; its detile recursion (upstream `19022985a132`) is patched on disk by `sunstone-mesa-mtk-detile`, with a waylandsink fallback for a Mesa it does not know. 1080p60 in glimagesink: 0 dropped frames, a quarter of one core; stock gst-plugins-bad 1.28.10 needs no patch (the old v4l2codecs one is retired). Open: mpv/ffmpeg/browsers have no stateless-V4L2 path (software decode plays 1080p in real time at 1.3 to 2 cores); encoder (video_encoder + larb19 disabled); send the Mesa fix upstream | mtk-vcodec, gst, mesa | venc; hardware decode for mpv/Chromium would need ffmpeg-v4l2-request with MM21 support plus a VA-API bridge; MDP3 only if a non-GL consumer needs it |
| 10 | Real fuel gauge, charge policy | MT6359P gauge (CAR), battery ID ADC | no | battery stages 3-4 above |
| 11 | Keyboard cover | `hid-sanidine`, pogo-pin extcon, keyboard hall (GPIO30) | no | needs the accessory to test |
| 12 | Fingerprint (power key) | **paused 2026-10-14 (`docs/FINGERPRINT.md`, CHECKPOINT-20261014-fingerprint-paused.md):** plumbing complete — Goodix GF3626ZS1 behind **OP-TEE 3.14**; all three REE clock groups (`spi_fpr`/`gcpu`/`ecc`) answered by kernel #29 (v2-AQ); optee-client + Fire OS TAs packaged; `/dev/goodix_fp` (`goodix_fp_tee`: power 113, reset 117, IRQ 9); TA detects+inits the sensor. Capture path open: **AUTHENTICATE (no HAT) arms the sensor** (real touch → IRQ event mask 0x2), **ENROLL needs a gatekeeper-signed HAT** we can't produce | optee (built in) | decode the per-touch IRQ event sequence under authenticate; find a HAT-free enroll (GF_CMD_TEST_UNTRUSTED_ENROLL?); libfprint driver → install `goodix-tee.ready` → fprintd → PAM |
| 13 | Cameras | `imgsensor`, MTK cam ISP, CCU, lens actuators `gt9769`/`gt9772s` | no MT8188 camsys upstream | very hard; maybe raw sensor via a minimal path |
| — | AI accelerator (`apusys`) | vendor only | no | out of scope |

## Tablet experience: beyond "it boots" (2026-10-19)

Omarchy is a keyboard-first laptop desktop; these are what would make it feel built for a tablet.
In priority order; hardware rows refer to the table above.

1. **Sleep on cover close (done 2026-10-21, CHECKPOINT-20261021-cover-close-suspend.md), and
   idle suspend (done 2026-10-21: an Omarchy idle `suspend` step, omarchy-arm fork; 10 min on the
   tablet).** Hardware row 7. The cover is already
   SW_LID (GPIO1) and logind ignores it; the panel just goes off while CPU, WiFi and sensors stay
   up. Goal: cover close → suspend, power key or cover open → resume with panel, touch, WiFi and
   sensors back, in under a second. Then idle suspend. Biggest battery-life win.
1a. ~~**Touch input on the lock screen.**~~ **Done 2026-10-21** (omarchy-arm `9acac7f8`): a
   finger tap wakes the blanked lock screen and shows an on-screen keypad (a session lock sits
   above squeekboard, so the desktop OSK can never show there). Lock-before-sleep is back on.
   Fingerprint unlock (#5) hooks into the same plugin.
2. **Honest battery percentage.** Hardware row 10 (coulomb counting via the MT6359P gauge in
   place of the voltage estimate) and battery stage 4 (charge policy, needs a go-ahead).
3. **Touch gestures in Hyprland.** *Done (2026-10-22, hyprgrass-sunstone 0.8.2):* edge
   swipes left/right for workspaces, up from the bottom for the apps menu; 3 fingers
   left/right (workspace, following the fingers), down (close), up (maximize). Open: tune by
   hand (sensitivity, edge margin), and a top-edge gesture (notifications?) if wanted.
4. **On-screen keyboard on text focus.** *Mostly done (2026-10-22):* it appears on its own in
   the terminal (foot), Chromium, GTK apps, and — after `QT_IM_MODULE=wayland` — Qt text
   fields such as the shell's polkit password prompt; it hides when focus leaves the field.
   The Omarchy menu/launcher, emoji, clipboard and reminder pickers: tap the filter line
   (omarchy-arm `Ui/OnScreenKeyboard`, `483d539d`). Open: staying away while the keyboard
   cover is attached (row 11).
5. **Fingerprint unlock and sudo.** Hardware row 12: libfprint driver → fprintd → PAM for the
   lock screen and `sudo`.
6. **Stylus as a first-class tool.** The digitizer reports a stylus (`hid-over-i2c 0603:6E0C
   Stylus`); Xournal++ is installed. Palm rejection while the pen hovers, the pen following the
   panel transform on rotation, a pen button for a quick note or screenshot annotation.
7. **Keyboard-cover / tablet mode switch.** Hardware row 11. Attached: laptop layout, no OSK.
   Detached: larger touch targets, gestures, OSK.
8. **USB-C host mode.** Hardware row 5 stage 2 (sticks, keyboards, hubs).

Later / optional: cameras (row 13, very hard), Android apps via Waydroid (kernel config
binder/ashmem, GPU path), the speech pipeline once the mics work (row 2b).

## Test rig: cold-room replica of the tablet (future)

Proposed 2026-10-12. A full MT8188 emulator is not realistic (no QEMU model; dozens of
undocumented blocks). Instead:
1. **Userspace replica:** QEMU `virt` (aarch64, TCG on the x86 host) booting a copy of the
   tablet's rootfs (from a fresh backup) with virtio disk/net/GPU: rehearse `pacman -Syu`,
   test PKGBUILDs (linux-sunstone-modules, squeekboard-sunstone), session scripts, bar/menu
   changes, systemd units and recovery steps without touching p26. No tablet hardware.
2. **Recorded hardware:** the tablet records devices with umockdev (sysfs, udev, evdev,
   ioctls: accelerometer, touch, battery, keys) plus DT/sysfs snapshots and logs per kernel/
   boot image; the replica replays them (uinput / IIO dummy where umockdev does not fit).
3. **Agent pipeline:** the tablet's harness (Claude Code there, guardrails in
   /home/alarm/.claude/CLAUDE.md) and the PC's exchange tasks and reports (shared branch or
   capture directory): the PC side iterates in the replica and asks the tablet side only for
   hardware-specific checks. Flashing, filesystem and package-stack changes stay with the
   operator.
Existing pieces: tools/lk-dt-check.py (LK's DT handling), tools/qemu-dt-diff.py,
tools/tablet-test (uinput touch, screenshots).

## Other items for the shareable image (from the checkpoints)

* **Kernel #30: rebase onto 7.2.11+ for security fixes (2026-10-29).** Kernel #29 is mainline
  7.2.3, which has no stable fixes since then. Checked Debian DSA-6568-1 (273 kernel CVEs)
  against the kernel CNA's `vulns` repo: 267 are still open on 7.2.3, and roughly 90 of those
  are in code k29.config builds. The tablet-relevant ones are mac80211/cfg80211 (~20),
  Bluetooth, TCP/IPv4/IPv6 (98374, 98432, 99999), netfilter, io_uring, exec/pidfd,
  evdev, dma-buf heaps, dwc3/USB gadget, MMC, ALSA, and arm64 percpu LSE (98248). 7.2.11 is
  the first 7.2.y that clears all of them (99999 is fixed only there). Plan: rebase the four
  `linux/kernel-29/*.patch` onto 7.2.11 or later, carry k29.config forward
  (`make olddefconfig`), rebuild `linux-sunstone-modules`, and flash as a separate, planned
  step under the CHECKPOINT flashing guardrails. Afterwards, follow 7.2.y stable releases
  instead of staying pinned to a point release.

* **Own device tree (stage 2 reached 2026-10-08).** p20 = v2-H boots Arch to systemd on our DT
  (`docs/CHECKPOINT-20261008-lk-log-found.md`). Remaining stages, in order: WiFi (SSH back),
  PMIC + regulators, thermal, display + touch, GPU, charger, CPU idle/DVFS
  (`docs/DTB-PORT.md` §4). Rootfs files the port installs now live in
  `linux/sunstone-rootfs/`.
* **Root filesystem robustness (2026-10-12):** p26 is ext2-like (no journal); add a journal
  (and consider a fresh mkfs.ext4 with defaults for the shareable image), keep the initramfs fsck.
  CHECKPOINT §42.
* **WiFi stall under sustained load (2026-10-12):** MT7902 SDIO firmware stops answering
  (`Message 000500c0 timeout`, `driver own failed`) after minutes of full-speed transfer, recovers
  by itself ~30 s later. Long transfers need resumable tools until it is understood (SDIO clock,
  power save, firmware version). CHECKPOINT §42.
* ~~**Kernel config gaps**: no nf_tables in #19, so `ufw` failed every boot~~ — resolved: kernel
  #29 loads nf_tables/nft_compat and `ufw` is active (checked 2026-10-21).
* ~~**cups**: start-limit every boot, `/var/spool/cups` missing~~ — resolved: `cups.socket` and
  `cups.path` are active and the spool exists (checked 2026-10-21).
* **sudo** (2026-10-21): stock `/etc/sudoers` leaves `%wheel` commented out and Omarchy's
  drop-ins assume an installer enabled it, so `alarm` had no sudo (and the tablet's p26 had lost
  `/etc/sudoers` altogether). Fixed by `etc/sudoers.d/10-sunstone-wheel` in the overlay (0440).
  Omarchy's own `etc/sudoers.d/omarchy-*` drop-ins and the tablet's idle timeouts
  (`~/.config/omarchy/shell.json` "idle") are still not in the image: Stage 3 first-boot work.
* **Cold-boot reliability**: several unattended cold boots in a row, each reaching the desktop
  with touch. Includes the userspace stall seen once, and touch starting late once
  (`CHECKPOINT-20260928-1000-coldboot-touch-grok.md` §3.1).
* ~~**udevadm oops at ~18 s every boot**~~ fixed in kernel #20a (g_serial double registration;
  CHECKPOINT-20261008-lk-log-found.md §10-§12). #19 also spun CPU1 at 100 % (`sunstone-wdt`).
* ~~**Display off/on (DPMS)**, then remove stay-awake~~ — done: idle display-off and the lock
  screen blank and wake the panel; stay-awake is off.
* **Touch-friendly Omarchy**: swipe-to-dismiss notifications (done, omarchy-arm `892bb93a`), the
  lock-screen keypad (done), the on-screen keyboard on text focus and in Omarchy's pickers
  (tablet experience #4, done 2026-10-22), touch gestures (#3, done 2026-10-22), a lock PIN
  with a number pad in place of the password (done 2026-10-31, deployed; CHECKPOINT-20261030 addendum).
  Touch notifications and menus (menu back button and swipe, toast close button, touch phrasing)
  and the quick-settings sheet (top-edge swipe, bar gear): done 2026-10-31, CHECKPOINT-20261031.
  The sheet is also a touch menu system: Apps / Menu / Power open the menu tree as tiles (same
  JSONC, guards and actions through the menu plugin) with a search line; done 2026-10-31.
* **Grok CLI on the tablet**: installed natively (`docs/lab/grok-install.sh`). Sign-in and
  access (SSH key, privileges) are still to be decided.
* **p26 ext4 errors**: offline `fsck`, and a clean filesystem in the image.
* **`sunstone_mt_fix` rmmod use-after-free.**
