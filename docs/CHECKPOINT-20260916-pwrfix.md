# CHECKPOINT — 2026-09-16 — Fire Max 11 (MT8188 / sunstone), cold-boot power regression + VAUX18 workaround

**Resume entry point.** Supersedes `CHECKPOINT-20260915-2200-display-resume.md` for state
(device rebooted since; that file stays the display reference).
Prior: `CHECKPOINT-20260915-card-alive.md` §10 (backlight evidence),
`CHECKPOINT-20260915-resume.md` (slot table — still valid, p20/p21/p22/p10/p26 unchanged).

## 0. State in one line

Device up on Arch+Omarchy (p26) via `/dev/ttyACM0`, cold-booted (previous `up 2:44` session
ended in a reboot). **DRM card rebuilt** (`card0` + `card0-DSI-1`, connector 36 / CRTC 61 /
plane 37, XR24), **backlight proven ON twice** (LP8556 reg dump `0x01=0x80`, brightness forced
`0x00=0xFF`, `disp_pwm0` at 100% duty `500000/499847 ns`, `gpio-25` + `gpio-144` hi), modeset
held open — but the glass shows **lit-black, no pattern**, across kd_hsd/tg_inx blobs,
vdo_mode 0/1, AR24/XR24. Picture still open. Touch still dead (CTP NACKs at bind).

## 1. Root cause of the regression: VRF18 is off and unwritable from the AP

After the reboot the panel driver failed where it used to succeed:

```
panel_pwr ... disp_dsi0.2: Enable pp1800 fail, -1     (boot and every reload)
i2c_hid_of 0-0001: Failed to enable supplies: -1      (touch, same -EPERM)
sunstone_bl_i2c: lp8556@0x2c -> -6, mp3314 -> -6, sy7758 -> -6 (nothing ACKs)
VRF18  use 0 open 0  (regulator_summary); CON0 0x1ba8 = 0x0, MON 0x1baa = 0x0
```

Two independent defects stack (both measured today with a throwaway `regtest.ko`,
since removed from the device; sources not kept — results below are the record):

1. **PMIC write protection (hardware).** Raw `regmap_update_bits(0x1ba8, 0x1, 0x1)` returns
   `0` but re-read stays `0x0`. Control: the same write to VRF12 (`0x1bb8`) sticks
   (`0x0` → `0x1`). So VRF18's SW enable bit is ignored by the PMIC (secure/HW-controlled
   RF LDO) while sibling LDO writes work. The kernel *cannot* turn VRF18 on.
2. **Empty regulator constraints (software).** Base DT container is `mt6359regulator`;
   the mainline driver looks for `regulators` (`regulators_node = "regulators"`,
   `of_match = "ldo_vrf18"`), so `regulator_of_get_init_node` finds nothing, constraints
   come back zeroed (`valid_ops_mask = 0`, sysfs `min/max = 0/0`), and every
   `regulator_enable` on an *off* regulator fails `-EPERM` at the `CHANGE_STATUS` check
   without ever reaching the (doomed) write. Already-ON regulators (VUSB, VAUX18, …)
   still take references via the is-enabled fast path — which is why only cold-boot-off
   rails break, and why this never showed on warm reboots that inherited LK's state.

Previous sessions worked because LK left VRF18 on; this cold boot left it off.

## 2. Workaround (runtime-only, in place): VAUX18 carries the 1.8 V rail

VAUX18 (`ldo_vaux18`, live phandle `0x10b`) is bootloader-on (`CON0 0x1c88 = 0x1`) and
takes references fine. New module **`linux/sunstone-mods/sunstone_pwr_fix/`** applies a
runtime OF overlay (same `of_overlay_fdt_apply` pattern as `sunstone_bl_pwm`) retargeting
all three VRF18 consumers at their live paths with the measured phandle:

- `/disp_dsi0@1c008000/panel@2` `pp1800-supply`: `0x117` → `0x10b`
- `/i2c@11280000/nt36523n@1` `vdd-supply`, `vddl-supply`: `0x117` → `0x10b`

Verified live (`od` shows `00 00 01 0b` ×3). After overlay + panel reload:
`pp1800 enabled (is_enabled=1)`, all three DSI nodes probe+attach (**.2 attaches for the
first time this boot**), LP8556 ACKs again. Panel and touch share the rail by design, so
both move together. **Caveat:** VAUX18 current capacity vs VRF18 is unchecked — this is a
bring-up stand-in, not a product fix. Reboot reverts it (overlay lives in `/tmp` on the
device until someone installs it like `install-panel-pwr.sh` does for the panel module).

## 3. Backlight, completely (three legs, all now verified live)

1. **I2C config:** the 6-write `bl_on` replay still lands (`6 wrote, 0 failed`, from probe
   work item as designed — the atomic-context rule from the 2200 file holds).
2. **Brightness was the dark-screen bug #1:** LP8556 `0x00` (brightness) POR-defaults to
   `0x00` and the 6-write table never touches it — on a cold boot the chip is configured
   yet at zero brightness. New prototype **`linux/sunstone-mods/sunstone_bl_brt/`** writes
   `0x00 ← 0xff` (verified re-read `0xff`, control `0x80` intact). **This write belongs in
   the panel `bl_on` table permanently** (one-line change, not yet made).
3. **PWM:** `BRT_MODE` default is PWM-pin-controlled, so the I2C half alone is not enough:
   `modprobe pwm-mtk-disp` (after the bl_pwm overlay, already loaded) → `pwmchip0`, then
   `export 0; period 500000; duty 500000; enable` → debugfs confirms
   `enabled, 500000/499847 ns, normal`, pin 29 = `disp_pwm0 func1`. (Prior session ran 30%;
   100% used today.) User confirms the glass is **lit** after these three.

## 4. Picture: lit-black, narrowed but open (be honest about this)

With backlight proven on and `crtc[61] enable=1 active=1`, `connector[36] → crtc-0`,
`plane[37] → crtc-0 fb=63`, zero DSI IRQ timeouts, user reports glow with no pattern.
Tried today, all with modeset held open via fifo-fed `modetest` (plain backgrounded
modetest exits early now that flips complete — use the pipe hold):

| init blob | vdo_mode | plane fmt | glass |
|---|---|---|---|
| kd_hsd (349) | 1 (burst+cont) | AR24, XR24 | lit-black |
| tg_inx (339) | 1 | XR24 | lit-black |
| kd_hsd | 0 (burst+noncont+LPM) | XR24 | lit-black |

Both blobs end with `… 0x35, 0x3b, 0x11 (sleep out), 0x64, 0x29 (display on)` — init is
complete on the wire either way. Remaining hypotheses, ranked:
1. **Bridge enable path never runs at commit.** No `prepare:` log appears for any modetest
   modeset (only insmod-time ones), yet CRTC goes active — and `mtk_dsi.c` contains no
   `drm_panel_*` calls itself (attach only resolves `next_bridge`). If the panel_bridge
   pre_enable/enable is skipped, DSI may never leave ULPS / panel never gets its
   commit-time sequence. Next: ftrace the bridge chain or dump DSI regs in video mode.
2. **Transport still wrong in an untried axis** (`lanes`/`fmt`/PLL — only `vdo_mode` 0/1
   swept; 2–6, alternate `pll_clk`, and the `tg_inx` *mode* timing vs `kd_hsd` timing
   still open). Note §3.1's sweep assumed the vdo_mode axis; do not re-sweep 0/1.
3. **Framebuffer content unverified** (`fb=63` exists; tight CMA seen once:
   `modetest -v` → `failed to create dumb buffer: Cannot allocate memory` under two
   concurrent modetests — not reproduced single-client, no CMA failures in dmesg).

## 5. Touch (unchanged, still blocked)

`bind 0-0001` → `ENXIO`, no probe logs (chip NACKs HID descriptor read). Panel rail is up
and `ctp-rst` (gpio-5) idles hi, but the controller never answers — consistent with it
still being effectively unpowered for its core (VAUX18 moves IO; the CTP core may need
the same VRF18-backed sequence) or needing its own reset dance post-power. Parked behind
the picture per §3 of the 2200 file; the `79/768` malformed-report state was never
reached this boot.

## 6. Module inventory delta (host paths, build like the others)

| module | sha256 (first 12) | status |
|---|---|---|
| `sunstone_pwr_fix` | `7ea5e5a763ca` | NEW, proven (overlay applies, supplies move, panel powers) |
| `sunstone_bl_brt` | `a5941d140551` | NEW prototype, proven (brightness sticks); fold into `bl_on` table |
| `panel_pwr_nt36523b` | `418cd74df26c` | unchanged |
| `sunstone_drm_gate` | `73659b6cc34c` | unchanged, still armed (`mmsys_dev_num` 2→1) |
| `sunstone_bl_pwm` / `bl_i2c` / `oops_clear` | `e45f4b0f8d55` / `152cce7f857c` / `b89022aef0db` | unchanged |

Build: `make -C linux/build M=$PWD/linux/sunstone-mods/<mod> ARCH=arm64
CROSS_COMPILE=aarch64-linux-gnu- modules`; ship via `docs/lab/deploy-module.sh`.
On-device `/tmp` currently holds: gate, oops_clear, bl_pwm (+`pwm-mtk-disp` modprobed,
pwm0 exported @100%), bl_i2c, pwr_fix (ovcs 2), panel (`drm=1 vdo_mode=0 seq=0` last),
blbrt/brt applied, modetest holding on pipe (600 s window, re-hold per §1 of the 2200 file
with the fifo variant — plain `&` exits early now).

## 7. Non-negotiables (still binding)

- Never `reboot` from a shell (shutdown hang). Power-cycle or TWRP `adb reboot`.
- Never flash p3/p4/p5/lk/preloader; never rootfs into p25; do NOT flash `401a42fa…`.
- Console `docs/lab/acm.py send` only, bounded, one reader; gadget re-enumeration drops a
  read — retry.
- VRF18 cannot be fixed from the AP: any durable fix is either the VAUX18 retarget made
  boot-persistent (ordering: overlay before panel probe) or a secure-world/PMIC-key path
  for VRF18 — both need explicit user sign-off, neither attempted today.

## 8. SESSION CLOSE 2026-09-16 ~19:15 UTC (host) — device rebooted, resume recipe

Device fresh-booted under us (`up 28 min`, new boot id, only boot modules:
`panel_pwr_nt36523b` drm=0, `hid_multitouch`/`i2c_hid_of` unbound, no card, `/tmp` empty).
Everything runtime is gone, as designed. No flash state changed all session
(p20/p21/p22/p10/p26 per `CHECKPOINT-20260915-resume.md` §1). Host repo holds the new
modules built and verified: `sunstone_pwr_fix` (`7ea5e5a763ca`), `sunstone_bl_brt`
(`a5941d140551`); other SHAs in §6 unchanged — **no rebuild needed, only redeploy.**

Resume order (each step verified today; total ~15 min of transfers):

1. Deploy + insmod helpers (auto-load on deploy):
   `bash docs/lab/deploy-module.sh linux/sunstone-mods/sunstone_oops_clear/sunstone_oops_clear.ko`
   then `sunstone_bl_pwm`, `sunstone_bl_i2c`, `sunstone_drm_gate` (expect `mmsys_dev_num
   2 -> 1, read back = 1`), then `sunstone_pwr_fix` (expect `ovcs_id`, supplies read back
   `00 00 01 0b` ×3).
2. `REMOTE=/tmp NO_LOAD=1 bash docs/lab/deploy-module.sh
   linux/sunstone-mods/panel_pwr_nt36523b/panel_pwr_nt36523b.ko`, then
   `rmmod panel_pwr_nt36523b; insmod /tmp/panel_pwr_nt36523b.ko drm=1 vdo_mode=1 seq=0`
   (expect `card0` + `card0-DSI-1`, `6 wrote, 0 failed`).
3. `modprobe pwm-mtk-disp`, export pwm0, `period 500000`, `duty_cycle 500000`, `enable`
   (expect debugfs `enabled, 500000/499847 ns`; pin 29 = `disp_pwm0 func1`).
4. Deploy + insmod `sunstone_bl_brt` (expect re-read `0x00 → 255`); re-run after every
   panel power cycle (brightness is not in the 6-write table yet — folding it into `bl_on`
   is open work, §3).
5. Hold modeset with the fifo variant (plain backgrounded modetest exits early now that
   flips complete):
   `sleep 600 > /tmp/hold.pipe & setsid timeout 600 modetest -M mediatek -s
   36:1200x2000 -P 37@61:1200x2000@XR24 < /tmp/hold.pipe >/tmp/mt.log 2>&1 &`
   then verify `pgrep modetest` + `crtc[61] enable=1 active=1`.
6. Glass should be lit (backlight proven twice). If lit-black again, next hypotheses in
   order (§4): ftrace the bridge pre_enable/enable chain across a commit (prepare never
   logs at modeset), then transport axes `vdo_mode` 2–6 / `lanes` / `fmt` (0/1 swept),
   then framebuffer-content check (`fb` exists; tight CMA seen once under two concurrent
   modetests — keep one holder at a time).
7. Touch parked (`bind 0-0001` → ENXIO behind the picture; §5). Do not chase before the
   picture resolves.
