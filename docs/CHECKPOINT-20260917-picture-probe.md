# CHECKPOINT — 2026-09-17 — picture probe: fbcon was always bound, DCS reads time out, first-attach init artefact

**Resume entry point.** Supersedes `CHECKPOINT-20260916-pwrfix.md` for state (that file stays the
power/backlight reference).

## 0. State in one line

Device up on the bring-up rootfs (PID 1 = `/bin/grok-init`) via `/dev/ttyACM0`; the DRM card was
rebuilt by hand after a module reload (**card1 + card1-DSI-2** — ids shift on every reload); fbcon
is bound to fb0 (`bind=1`, `Console: switching to colour frame buffer device 150x125`); fb0/blank
forced back to 0; module reloaded as `panel_pwr_nt36523b 2026-09-17.1` (sha `33479f458748ccd2`)
with `rd_dcs=1`; a 300-row white band is held in fb0 with console messages suppressed (`dmesg -n 1`).
**The glass itself is still unjudged by eye.**

## 1. Proven this session (supersedes older guesses)

1. **The panel bridge pre_enable DOES run at commit.** The `pwrfix §4` hypothesis "bridge enable path
   never runs at commit" is **dead**: `panel_pwr_nt36523b ...: prepare: drm, seq=kd_hsd` logs on
   every modeset, and `drm_panel_prepare` appears in the WARN call trace. Statically consistent:
   `mtk_dsi_bridge_atomic_pre_enable` powers the PHY, and `panel_bridge->bridge.pre_enable_prev_first
   = panel->prepare_prev_first` (bridge/panel.c:302) makes the DSI's pre_enable run *before* the
   panel's DCS init.

2. **The `Wait DSI IRQ(0x8) Timeout` / `failed to switch cmd mode` / `init: write 0 … -62` on the
   cold-boot attach is a first-attach artefact, not a systematic fault.** On a fresh prepare after
   reload the same 349-write init runs in **8 ms, 0 failed** (967.110 → 967.118), versus **5.8 s with
   one `-62`** on the boot attach (25.126 → 31.484). Mechanism: `DSI_MODE_CTRL` still held a
   video-mode value (`#define MODE (3)`, `CMD_MODE 0`) left by the bootloader; `mtk_dsi_host_transfer()`
   stops the engine and waits `VM_DONE` (500 ms) before switching to cmd mode, `VM_DONE` never arrives
   because *our* engine had never started, so write 0 (the page select) is lost and the remaining ~348
   writes each pay one frame (16.6 ms = one 1200x2000 frame) for the stop/switch/restore cycle.

3. **DCS reads do not answer on this link — and that is NOT proof the panel is silent.**
   Every register (`0x04` ID1..3, `0x0a` power mode, `0x0b`..`0x0f`, `0x05`..`0x09`) returns `-62`
   after ~2 s, with `Wait DSI IRQ(0x00000003)` = `CMD_DONE|LPRX_RD_RDY` both timing out. Writes do
   complete `CMD_DONE`, reads never do → this is at least partly mtk's read path. Recorded as
   inconclusive; do not use it to conclude the panel is dead or alive.

4. **fbcon was never missing.** The `(M)`/`(S)` prefix in `/sys/class/vtconsole/vtconN/name` is
   *module vs built-in* (`drivers/tty/vt/vt.c:4307`), **not** the bound flag. The bound flag is
   `/sys/class/vtconsole/vtconN/bind`, and fbcon has been bound all along (`vtcon1/bind = 1`,
   `vtcon0/bind = 0`). The earlier `echo 1 > .../bind` writes were no-ops, not failures.

5. **Framebuffer blank state is a live trap.** `fb0/blank` went to `4` (FB_BLANK_POWERDOWN) across
   rmmod/insmod. Always `cat /sys/class/graphics/fb0/blank` and `echo 0 >` it before judging a black
   screen. (Same trap as the older `oops_in_progress=1` note.)

## 2. The one thing still open: the glass

Machine side is green end to end: card built, CRTC active, plane bound to the fbdev framebuffer, no
DSI underrun/timeouts in the video path, backlight `lp8556 6 wrote, 0 failed`, init `349 writes,
0 failed` in 8 ms, fbcon bound and drawing into the scanned buffer, `blank=0`. **Nothing left in the
logs distinguishes "the panel is showing that buffer" from "the panel is dark".** A 300-row white
band is held in fb0 right now for a human glance (recipe in §4.4).

Read the result as:
- **white band visible** → transport + panel are fine end to end; the remaining work is content and
  the desktop (the old "no pattern" verdict was a black framebuffer, not a dead link).
- **still black** → the init is not landing on the glass; next is the init/transport order (the
  `-62` on write 0 is the prime suspect), then the untried transport axes.
- **streaks/noise** → past the black plateau; timing/PHY (`vdo_mode` 2–6, `lanes`, `fmt`, PLL).

## 3. Tooling changes made this session

- **`docs/lab/deploy-module.sh`: `CHUNK` default 1800 → 700.** MEASURED: an 1800-char
  `echo -n '<b64>' >> file` **arrives truncated** and leaves the shell in a quote-continuation
  (`>` prompt) that silently swallows every following line — this is what made two deploys fail with
  a 0-byte file (the failure looks like a dead console, not a length problem). 800 chars verified
  intact. **If a transfer lands empty: send a lone `'` + newline to close the stuck quote, verify
  with `echo CLEAN_$((1+1))`, and only then retry.**
- **`panel_pwr_nt36523b` 2026-09-17.1** (sha `33479f458748ccd2`): new `rd_dcs` module param (DCS
  identity/state read-back from the deferred work item, i.e. process context — the DSI read path
  sleeps); `schedule_delayed_work` → `mod_delayed_work` in `panel_prepare` (removes the
  `__queue_delayed_work` WARN at `workqueue.c:2559`: prepare runs twice in quick succession — fbdev
  init commit, then the first client modeset).
- **`docs/lab/jev_picture_triage.py`**: one bounded Jev/System One request (packed state + 4 Noul +
  1 Choice) that ranked the next probe. Result 2026-09-17: `next_probe = content_probe 0.77`
  (confidence 0.68), every hypothesis `≤ 0.30` — i.e. its own read was "the symptom is
  uninformative". Judgment over the supplied text only: a prompt to look, never a gate.

## 4. Reload recipe (exactly what was run today)

```sh
# 1. reload the panel module (returns 0 even with a client holding DRM master; the DRM card
#    is torn down and /sys/class/drm/ empties)
rmmod panel_pwr_nt36523b
# 2. transfer first (NEVER assume — sha256 is verified on the device by the script)
REMOTE=/tmp NO_LOAD=1 bash docs/lab/deploy-module.sh linux/sunstone-mods/panel_pwr_nt36523b/panel_pwr_nt36523b.ko
insmod /tmp/panel_pwr_nt36523b.ko drm=1 vdo_mode=0 rd_dcs=1
#    -> card returns as card1/card1-DSI-2: connector and CRTC ids SHIFT on every reload,
#       so never hardcode the old conn=36 / crtc=61
# 3. blank trap
cat /sys/class/graphics/fb0/blank        # 4 = powerdown (black!) -> echo 0 > ...
# 4. content probe that does not need a rebuild
dmesg -n 1                               # stop the VT repainting over the probe
dd if=/dev/zero bs=4800 count=300 2>/dev/null | tr '\000' '\377' \
  | dd of=/dev/fb0 bs=4800 count=300 conv=notrunc
dd if=/dev/fb0 bs=4800 count=1 2>/dev/null | hexdump -C | head -2   # read-back proof
```

## 5. Non-negotiables (unchanged)

Never `reboot` from a shell (shutdown hang) — power-cycle or TWRP `adb reboot`. Never flash
p3/p4/p5/lk/preloader; never a rootfs into p25; do NOT flash `401a42fa…`. Console
`docs/lab/acm.py send` only, bounded, one reader. VRF18 is still unwritable from the AP, but this
boot never hit it (`pp1800 fail` count = 0 — LK left the rail on).

## 6. Verification of this session's two edits (ad-hoc — no suite exists in this repo)

There is no canonical test/lint/build target here, so both edits were verified by a throwaway script
under `/tmp` (deleted afterwards) plus the following direct commands. Re-run these to re-check:

```sh
# 1. the changed script parses and carries the new default
bash -n docs/lab/deploy-module.sh && grep -nE '^CHUNK=' docs/lab/deploy-module.sh   # -> CHUNK=${CHUNK:-700}

# 2. the changed source compiles clean, from scratch (touch forces a real compile)
touch linux/sunstone-mods/panel_pwr_nt36523b/panel_pwr_nt36523b.c
make -C linux/build M=$PWD/linux/sunstone-mods/panel_pwr_nt36523b \
     ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- modules      # rc 0, log = CC/MODPOST/LD only, 0 warnings/errors

# 3. the artifact deployed on the device is byte-identical to the tree's build
sha256sum linux/sunstone-mods/panel_pwr_nt36523b/panel_pwr_nt36523b.ko   # 33479f458748ccd2…
python3 docs/lab/acm.py send 'sha256sum /tmp/panel_pwr_nt36523b.ko'      # same 64 hex chars
```

Observed 2026-09-17 (all green once two buggy assertions in the throwaway script — an inverted
grep condition, twice — were corrected):

| Claim | Evidence |
|---|---|
| `deploy-module.sh` parses; default is 700; old 1800 gone | `bash -n` rc 0, grep of the default line |
| Source compiles clean after `touch` (real recompile, not a no-op) | `make` rc 0; log 7 lines = `CC [M]`, `MODPOST`, `LD [M]` and nothing else — **0** `warning:`/`error:` |
| Build is reproducible and matches the device | rebuilt sha `33479f458748ccd28e74d27a1607bbcdd70020bc123b5c324d8c4c956b1e4996` == device `/tmp/panel_pwr_nt36523b.ko` sha |
| The transfer path really delivers at CHUNK=700 | that same device sha was produced by a `deploy-module.sh` run at the new default |
| New behaviour fires on hardware | `lsmod` loaded; dmesg `panel_pwr_nt36523b 2026-09-17.1: probe` × 3 nodes; `parameters/rd_dcs` = 1; `dcsread 0x04` lines emitted |
| WARN regression fixed | `__queue_delayed_work` WARNs in the ring buffer: 2 total, both at 31.494/31.495 (pre-fix load); **0** at or after the 967.0 reload |
| Blank trap clear | `cat /sys/class/graphics/fb0/blank` = 0 |

**Not verified, and not verifiable from the machine:** whether the panel is displaying the buffer.
Every layer above it is green; that last hop needs a human glance at the glass (§2).

## 7. 2026-09-17, later — THE TOUCH WALL IS DOWN (root cause: an unloaded driver)

### 7.1 Root cause

`CONFIG_GPIO_SHARED=y` + `CONFIG_GPIO_SHARED_PROXY=m`. The MT8188 panel/CTP control lines are
declared **shared** in the vendor DT, so `gpiolib-shared` intercepts requests for them and returns
`ERR_PTR(-EPROBE_DEFER)` (`drivers/gpio/gpiolib-shared.c:657`) until its **auxiliary device** is
bound — and that device's driver is the module `gpio-shared-proxy.ko`
(`alias=auxiliary:gpiolib_shared.proxy`). **Nothing on the bring-up rootfs loads it** (the Arch
rootfs did, via `/etc/modules-load.d/gpio-shared-proxy.conf` — which is exactly why touch worked
there and not here). Consequences, both symptoms, one cause:

| | measured |
|---|---|
| every control line | `enable(-517) ctp-rst(-517) avdd(-517) avee(-517) leden(-517)` `request failed`, still at t=967 s and after a module reload |
| what the driver did | logged the lines as `--absent--` and **skipped the CTP reset stage** (`skipped (pw_ctp=1)`) |
| CTP result | powered but never reset -> never answered on I2C (`0-0001` sat in `waiting_for_supplier` on `10005000.pinctrl`) |
| panel result | `enable` + the AVDD/AVEE rail switches never driven -> backlit but dark, while DCS init was accepted |
| gpiochips before / after | **1** -> **23** the instant the proxy driver loaded |

### 7.2 Fix, in order (all verified live)

```sh
# 1. the missing provider. In-tree build matches the running kernel
#    (vermagic=7.2.3-dirty SMP preempt mod_unload aarch64, alias=auxiliary:gpiolib_shared.proxy)
bash docs/lab/deploy-module.sh linux/build/drivers/gpio/gpio-shared-proxy.ko
#    -> ls /sys/bus/gpio/devices/ goes from 1 to 23 gpiochips

# 2. reload the panel module: it now ACQUIRES every line and the reset pulse runs
rmmod panel_pwr_nt36523b; insmod /tmp/panel_pwr_nt36523b.ko drm=1 vdo_mode=0
#    [2353.229] pp1800 acquired / enable acquired / ctp-rst acquired / avdd acquired / avee acquired / leden acquired
#    [2353.288] == 5. reset pulse (vendor: 1 -> 10 ms -> 0 -> 2 ms -> 1 -> 12 ms)
#    [2353.289] ctp-rst set 1 -> logical=1 raw=1
#    [2353.300] ctp-rst set 0 -> logical=0 raw=0
#    [2353.303] ctp-rst set 1 -> logical=1 raw=1

# 3. the HID transport was ALSO an unloaded module (I2C_HID_CORE=m, I2C_HID_OF=m, HID_MULTITOUCH=m)
REMOTE=/tmp NO_LOAD=1 bash docs/lab/deploy-module.sh linux/build/drivers/hid/i2c-hid/i2c-hid.ko
REMOTE=/tmp NO_LOAD=1 bash docs/lab/deploy-module.sh linux/build/drivers/hid/i2c-hid/i2c-hid-of.ko
REMOTE=/tmp NO_LOAD=1 bash docs/lab/deploy-module.sh linux/build/drivers/hid/hid-multitouch.ko
insmod /tmp/i2c-hid.ko; insmod /tmp/i2c-hid-of.ko; insmod /tmp/hid-multitouch.ko

# 4. unblank AFTER every module reload — fb0/blank returns to 4 (powerdown) each time
echo 0 > /sys/class/graphics/fb0/blank
```

Result — **touch enumerates and registers input devices**:

```
input: hid-over-i2c 0603:6E0C Touchscreen as .../i2c-0/0-0001/0018:0603:6E0C.0001/input/input0
input: hid-over-i2c 0603:6E0C Stylus      as .../input/input1
hid-multitouch 0018:0603:6E0C.0001: input: I2C HID v1.00 Device [hid-over-i2c 0603:6E0C] on 0-0001
/dev/input/event0  event1  event2
```

### 7.3 What is still open on touch

- `i2c_hid_of 0-0001: device returned incorrect report (21 vs 3 expected)` and `(0 vs 10 expected)`,
  with `hid-multitouch ...: failed to fetch feature 3 / feature 10`. The input devices exist, but the
  multitouch feature reports are still malformed — the same class as the old `79/768` note. Physical
  contact is untested.
- **Durability gap:** this is runtime-only. Nothing loads `gpio-shared-proxy` or the i2c-hid modules
  from the bring-up rootfs; the recipe in §7.2 must be re-run after every boot until they are added
  to the boot module set (or the p26 Arch rootfs's `modules-load.d` is extended and that rootfs is
  used instead).
- `sunstone_pwr_fix` was NOT needed for the CTP this boot: `pp1800` acquired and `is_enabled=1`
  without it (`pp1800 fail` count 0), so the VRF18 retarget stays a cold-boot-only fallback.

### 7.4 Method note

The discriminator was the `-517` on **all five** lines at t=967 s (not a probe race) plus "only one
gpiochip exists"; the user asked for a Jev/System One second opinion
(`docs/lab/jev_touch_triage.py`), which returned `missing_proxy_driver_is_cause 0.73`,
`same_cause_dark_panel 0.67`, `reset_alone_is_enough 0.52` and `next_probe = load_proxy 0.98`
(confidence 0.96) — and the kernel source agrees (`gpiolib-shared.c:657`, `alias=auxiliary:`). Jev
ranked the probe; the machine settled it.

## 8. 2026-09-17 — CTP follow-up: hardware path complete, Novatek init still missing; console wedged

### 8.1 What the CTP actually does now (measured, after the proxy fix)

- Binds, gets a **valid** HID report descriptor — it decodes as a proper 1200x2000 multitouch screen
  (`05 0d 09 04 a1 01 … 26 b0 04` = X max 1200, `26 d0 07` = Y max 2000). The 68,200-byte
  `/sys/kernel/debug/hid/<dev>/rdesc` is a **debugfs artifact** (one dump appended per module load;
  i2c-hid was loaded three times), not corruption.
- IRQ registered: `22: … mt-eint 6 Level hid-over-i2c`. It fired **1791 times during enumeration and
  then froze** — tapping for two minutes moved it by **zero**, and `/dev/input/event0` captured
  **0 bytes**. So the controller is powered, out of reset, answering I2C, and **not sensing**.
- `hid-multitouch … failed to fetch feature 3` / `feature 10` with i2c-hid reporting wrong read
  lengths (`21 vs 3 expected`, `0 vs 10 expected`) — the driver never gets to switch the controller
  into touchscreen report mode.

### 8.2 Why: the vendor driver does Novatek-specific work

`docs/lab/sunstone-extract/modules-lcm/i2c-hid-nt36523n.ko` (vendor, 5.10 — cannot load here) contains
the whole handshake: `nvt_change_mode`, gesture/WKG-mode switching
(`panel_gesture_mode_set_by_nt36523b`, `failed to enable WKG Mode`), pen support, `novatek,wakeup-id`,
and a flash/firmware flow — `nvt_get_flash_info`, `nvt_read_fw_open`, `Read_Flash_MID_DID_GCM()`,
`Verify_Flash_GCM()`, `nvt_check_fw_reset_state`, `Upgrade fw success`. The matching blobs are already
in the tree: `docs/lab/firmware/novatek_ts_fw_hid_inx.bin` (192 KB, **`_inx` = this unit's panel
family**, which is also why the display blob had to be `tg_inx` and not `kd_hsd`).

So touch now needs *driver work*, not wiring: put the CTP into normal reporting mode (and/or satisfy
its firmware check). Next probe was to be: pull the descriptor, parse the Feature reports to identify
IDs 3 and 10, then set the mode — via a small out-of-tree module or a quirk in our `hid-multitouch.ko`.

### 8.3 Console wedged — cause and rule (IMPORTANT)

While fetching that descriptor, this command wedged the console:

```sh
dd if=/sys/kernel/debug/hid/0018:0603:6E0C.0002/rdesc bs=1 count=22733 | gzip -9c | base64 -w0 > /tmp/fetch.b64
```

**Never run a foreground `dd bs=1` (or any slow foreground read) on a debugfs file over this console.**
Symptoms: the tty still echoes typed characters (line discipline alive) but **no command ever
executes**, `^C`/`^D` do nothing, and the USB gadget stays enumerated — i.e. the kernel and the device
state are fine, the shell is simply gone/blocked and nothing respawns it on ttyGS0. Recovery is a
**physical power-cycle** (no shell, so a shell-side reboot is impossible — and forbidden anyway).

Rule adopted: read files off the device with `docs/lab/fetch-file.sh`, which now uses `head -c`/`cat`
(single-pass reads) and runs the staging pipeline **in the background**, polling for a `.done` marker —
a slow read can no longer block the shell.

### 8.4 Resume after the power-cycle (state to restore)

Everything below is runtime-only, so it must be re-applied; nothing was flashed and no persistent state
changed. Order matters (see 7.2 and 8.1):

1. `bash docs/lab/deploy-module.sh linux/build/drivers/gpio/gpio-shared-proxy.ko`  ← **first**, or every
   panel/CTP gpio defers `-517` forever
2. `bash docs/lab/deploy-module.sh linux/sunstone-mods/panel_pwr_nt36523b/panel_pwr_nt36523b.ko` then
   `rmmod/insmod /tmp/panel_pwr_nt36523b.ko drm=1 vdo_mode=0 seq=1` (**seq=1 = tg_inx = this unit's
   panel family**)
3. `REMOTE=/tmp NO_LOAD=1 bash docs/lab/deploy-module.sh linux/build/drivers/hid/i2c-hid/i2c-hid.ko`
   (and `i2c-hid-of.ko`, `hid-multitouch.ko`), then `insmod` them — **after** the panel module, because
   the panel's power sequence pulses the CTP reset
4. `echo 0 > /sys/class/graphics/fb0/blank` (returns to 4 on every module reload)
5. `mount -t debugfs none /sys/kernel/debug` (needed for the gpio/DSI-clock/HID views and
   `/sys/kernel/debug/irq/`)
6. Re-check DSI clocks: `grep -iE "dsi|mipitx" /sys/kernel/debug/clk/clk_summary` — expect
   `mipi_tx0_pll 1010592000` for tg_inx; a different value means the wrong mode is loaded.

**Still open on the display:** the glass was backlit-dark with `tg_inx`; rails, `enable`, clocks, init
and CRTC are all verified correct, so the remaining candidates are the untried transport axes
(`lanes`, `fmt`) or the panel-side video timing — Jev was going to rank those next.

## 9. 2026-09-17 (later) — the Arch+Omarchy rootfs lane: card, backlight, and the `leden` regression

After the power-cycle in §8.3 the board booted the **p26 Arch+Omarchy rootfs** (auto root login on
ttyGS0) — a *different lane* from the initramfs, and a better one: it loads `gpio_shared_proxy` +
`i2c-hid`/`i2c-hid-of`/`hid-multitouch` **at boot** via `modules-load.d`, so the panel/CTP lines and the
CTP reset happen by themselves, and it has `/usr/bin/modetest` installed.

Two things are missing there, and both look like hardware faults but are not:

1. **No DRM card.** `sunstone_drm_gate` is not in that rootfs's `/lib/modules/7.2.3-dirty` (no sunstone
   modules at all). Deploy it, then **reload the panel module** — the gate alone is not enough, because
   the master's bind attempt already happened while `mmsys_dev_num` was still 2, and the component
   framework only retries when a component is added. Sequence that works:
   `modprobe sunstone_drm_gate` → `rmmod panel_pwr_nt36523b; modprobe panel_pwr_nt36523b drm=1 seq=1`
   → `bound 1c000000.disp_ovl … 1c008000.disp_dsi0` + `Initialized mediatek` + `fb0: mediatekdrmfb`.

2. **No backlight, and the rootfs ships the PRE-FIX panel module (`2026-09-14.2`).** With `leden`
   (gpio-144) low the LED controller has **no supply**, so all three candidates NACK:
   `lp8556@0x2c -> -6`, `mp3314@0x28 -> -6`, `sy7758@0x2e -> -6`, and `sunstone_bl_i2c` prints
   "no candidate chip answered — nothing to enable". This is exactly the §8 failure mode of the
   2026-09-15 checkpoint ("LED drive no longer gated on `owns_power`, now also driven from `probe()`")
   — the initramfs had the fixed module, this rootfs has the old one. Deploying the current
   `panel_pwr_nt36523b.ko` and reloading gives `leden set 1 -> logical=1 raw=1` (**`leden out hi`**),
   after which reloading `sunstone_bl_i2c` reports `lp8556@0x2c … -> 128 (ACK)` (mp3314/sy7758 still
   -6, as expected for the TI variant) and `lp8556@0x2c on-settings: 6 wrote, 0 failed` — **backlight on**.

**Lesson:** on this rootfs, "all LED chips NACK" means the *enable line* is low, not a dead bus. Check
`grep leden /sys/kernel/debug/gpio` before suspecting wiring, and confirm the installed panel module
version (`2026-09-17.1`, not `2026-09-14.2`).

State at the end of this session: connector 36 **connected**, both modes exposed
(`tg_inx` clock 168432 / `kd_hsd` clock 166604), CRTC 61 active on fb 62 (= the fbdev fb, so `/dev/fb0`
writes are scanned), `fb0/blank` still 4 (`-EBUSY`) but the CRTC is on, backlight on. §9 of the
2026-09-15 checkpoint proved modetest's colour bars appear on the panel **only while the DRM client is
held open** — a killed client reverts the CRTC to `enable=0` and the panel reads "lit but dark".

## 10. 2026-09-17 (final) — THE PICTURE WORKS; the desktop wall is the GPU, and its cause is proven

### 10.1 The display is solved — it was the wrong SKU's init table

With the backlight on (§9), the glass showed a **garbled** image: "white lines of various thicknesses
and green". That was the **`kd_hsd`** init table being sent to an **INX** panel. Reloading with
`seq=1` (`tg_inx`) — this unit's family per the DTS binding — produced a **correct image**: the user
reported "a rather neat image with angled colour bars and some reticuls and evenly matched vertical
lines". That is modetest's own test pattern rendering properly.

```
insmod /tmp/panel_pwr_nt36523b.ko drm=1 seq=1 vdo_mode=1     ← the working combination
init tg_inx: 339 writes (1026 bytes), 0 failed
modetest -M mediatek -s 36:1200x2000 -P 37@61:1200x2000@AR24  (HELD open) → CRTC 61 → panel
```

Proven chain now: shared-GPIO proxy → DSI enable/AVDD/AVEE → `leden` → LP8556 backlight → **correct
INX init table** → DSI transport (lanes=4 fmt=RGB888) → CRTC → panel. `vdo_mode` 0 vs 1 and
`lanes`/`fmt` were *not* the problem; the table was.

The two tables are genuinely different panels' data (different `0x3a`, `0x35`, `0x55` values and
different `0xb0…0xb9` GIP tables), which is why the wrong one garbles rather than blanks.

### 10.2 The desktop wall: no GL render device, and we know exactly why

- Hyprland 0.56.1, Mesa 26.2.2, seatd, and `hyprland.desktop` are all installed on p26. `sddm`
  fails with exit **127** because the **Qt6 libraries are absent** (`libQt6Core/Qml/DBus/Network.so.6
  → not found`) — irrelevant for Hyprland, which needs no Qt.
- Hyprland's guard: `--i-am-really-stupid` (it refuses to run as root otherwise).
- `seatd` must be running with `LIBSEAT_BACKEND=seatd` (the shell's logind session has `SEAT = "-"`,
  so the logind/libseat path cannot take DRM control).
- Then Aquamarine fails: `CDRMRenderer(drm): Can't create renderer, no matching devices found`,
  `drm: Failed to initialize renderer state for /dev/dri/card0`,
  `[EGL] eglInitialize … DRI2: failed to get compatible render device`.
- **`/dev/dri` has only `card0` — there is no render node (`renderD128`).** EGL enumerates render
  nodes, so it finds nothing.
- **Why there is no render node (proven, not inferred):** the Mali node is
  `mali@13000000`, `compatible = "mediatek,mali", "arm,mali-valhall"` — MediaTek's vendor naming,
  which appears **nowhere** in the built kernel image. `CONFIG_DRM_PANFROST=y` is built in and
  unpatched, and its table matches `mediatek,mt8188-mali` (this SoC!), `mediatek,mt8183-mali`,
  `arm,mali-bifrost`, `arm,mali-valhall-jm` — so no driver has ever matched the node, and dmesg has
  no GPU probe line at all.
- The vendor node also **lacks `clocks`/`clock-names`/`power-domains`/`mali-supply`/`sram-supply`**
  (it has `reg`, 5 interrupts named GPU/MMU/JOB/EVENT/PWR, `operating-points-v2`, `#cooling-cells`,
  `ged-supply`). Mainline panfrost requires clocks named core/coregroup/stacks and a power domain,
  so a compatible rename alone would still fail probe.
- Kernel log: `mtk-power-controller … sync_state() pending due to gpufreq` — the vendor GPU-DVFS
  (`gpufreq`) is a device-link dependency mainline does not implement, and the GPU power domain is
  named as pending.
- No software-render compositor is installed (no sway/labwc/cage/weston); Hyprland has no
  software/pixman backend, so `kms_swrast` cannot substitute. (Mesa's `kms_swrast_dri.so`,
  `swrast_dri.so`, `mediatek_dri.so`, `zink_dri.so`, `panfrost_dri.so` are all present.)

### 10.3 Jev/System One verdict (docs/lab/jev_gpu_triage.py, jev-1.13.0, 728 ms)

`compatible_mismatch_is_the_whole_cause 0.590` · `gpufreq_blocks_gpu_power 0.580` ·
`clocks_and_pd_are_required 0.490` (no committed view) · `hyprland_needs_a_real_render_node 0.130`
(it believes a software path may exist — worth revisiting) · **`next_probe = build_mali_overlay
0.93, confidence 0.91`**.

### 10.4 Next step (in order) and fallback

1. **Build `sunstone_mali_fix.ko`**: a runtime OF overlay (same pattern as `sunstone_pwr_fix.c` /
   `sunstone_bl_pwm.c`, both of which call `of_overlay_fdt_apply()`) that sets
   `compatible = "mediatek,mt8188-mali"` on `/mali@13000000` **and** adds mainline's
   `clocks`/`clock-names`/`power-domains` from `mt8188.dtsi`'s own GPU node, then re-probes.
   Success test: panfrost binds, `/dev/dri/renderD128` appears, `dmesg` shows the GPU probe.
   The overlay must be compiled **against the live DT dump** (`docs/lab/dtb/live/`, which carries
   `__symbols__/`) so its phandle references match the running tree.

   **Node map already collected (2026-09-17) — use this instead of re-deriving:**

   | symbol | path in the live DT | note |
   |---|---|---|
   | `mali` | `/mali@13000000` | **root-level** node; compatible `mediatek,mali` + `arm,mali-valhall` (unmatched). Has `reg`, 5 interrupts (GPU/MMU/JOB/EVENT/PWR), `operating-points-v2`, `#cooling-cells`, `ged-supply`; **lacks** `clocks`, `clock-names`, `power-domains`, `mali-supply`, `sram-supply` |
   | `mfgcfg` | `/syscon@13fbf000` | compatible `mediatek,mt8188-mfgcfg` + `syscon` — **mainline-compatible**, so the clock provider binds. `CLK_MFGCFG_BG3D = 0` (`include/dt-bindings/clock/mediatek,mt8188-clk.h:355`) |
   | `scpsys` | `/syscon@10006000` | power-controller container; children are `mediatek,mt8188-sleep` (`sleep@10006000`) and `syscon@10006000` (`syscon`,`simple-mfd`). `MT8188_POWER_DOMAIN_MFG2 = 2`, `MFG3 = 3` (`include/dt-bindings/power/mediatek,mt8188-power.h`). **Verify the live PD indices before trusting the mainline numbering.** |
   | `gpufreq` | `/gpufreq` | compatible `mediatek,gpufreq` (vendor-only driver; absent from mainline). Owns `clocks`, `clock-names`, `nvmem-cells`, `power-domains`, `vgpu-supply`, `vsram_gpu-supply` — this consumer is why the power controller logs `sync_state() pending due to gpufreq` |

   Mainline's reference node (`upstream/arch/arm64/boot/dts/mediatek/mt8188.dtsi:2227-2251`) is:
   `compatible = "mediatek,mt8188-mali", "arm,mali-valhall-jm"` · `clocks = <&mfgcfg CLK_MFGCFG_BG3D>`
   (one unnamed clock) · `interrupts` = GIC_SPI 383/382/381, `interrupt-names = "job","mmu","gpu"` ·
   `power-domains = <&spm MFG2>,<MFG3>,<MFG4>`, `power-domain-names = "core0","core1","core2"` ·
   `nvmem-cells = <&gpu_speedbin>`, `nvmem-cell-names = "speed-bin"` · `operating-points-v2 = <&gpu_opp_table>`.

   **Implementation note:** a DTBO fragment cannot *replace* an existing property
   (`of_add_property()` returns `-EEXIST`), so either `__delete-property__`/`__delete-node__`
   handling in the overlay, or — cleaner — do the edit from the module with the **changeset API**
   (`of_changeset_init` → `of_changeset_update_property(node, prop)` → `of_changeset_apply`), which
   supports replacing a property and can look provider phandles up at runtime
   (`of_find_node_by_path("/syscon@13fbf000")`), avoiding any compile-time phandle mismatch with the
   live tree.
2. If the GPU still won't power: neutralise the `gpufreq` device-link/power-domain dependency in the
   same overlay and retry.
3. Then Hyprland: `seatd` running + `LIBSEAT_BACKEND=seatd` + `MESA_LOADER_DRIVER_OVERRIDE` as
   needed + `Hyprland --i-am-really-stupid`, with `HYPRLAND_*`/`AQ_DRM_DEVICES=/dev/dri/card0`.
4. **Fallback for a usable screen now** (no GL): hold a DRM client (modetest, or our own kiosk
   binary) — the panel renders correctly that way today.

### 10.5 `sunstone_mali_fix.ko` — built, deployed, and it took panfrost to the power domain

Built and shipped (`linux/sunstone-mods/sunstone_mali_fix/`, sha256 `add59d79d6c6fff4cb168f6a…`, 13,200 B,
vermagic `7.2.3-dirty SMP preempt mod_unload aarch64`). It edits the live tree with the changeset API
(`of_changeset_update_property` + `of_changeset_apply`, params `pd_base`/`pd_count`/`dry`), setting
`compatible = "mediatek,mt8188-mali", "arm,mali-valhall-jm"`, `clocks = <&mfgcfg 0>`, and
`power-domains = <&scpsys pd_base..>` with `power-domain-names = "core0"..`.

**Result — the driver now matches, which was the whole point:**

```
before:  /dev/dri = card0 only, no probe line at all (node matched no driver)
after:   panfrost 13000000.mali: failed to get pm-domain core0(0): -110
         panfrost 13000000.mali: Fatal error during GPU init
```

Two bugs found and fixed on the way, both worth keeping:

- **The compatible fix works.** Binding with
  `echo 13000000.mali > /sys/bus/platform/drivers/panfrost/bind` reaches panfrost's probe.
- **DT properties are BIG-endian.** Writing native-order `u32`s produced
  `OF: /mali@13000000: could not find phandle -419430400` (a byte-swapped phandle, so no provider
  resolved). Fixed with `cpu_to_be32()` on every value. Any future DT-writing module must do this.
- `of_node_name()` does not exist in this tree (use `node->full_name`).

**Remaining fault:** the GPU power domain times out (`-ETIMEDOUT`) when panfrost powers `core0`.
A `pd_base` sweep (1…4) never reaches init, and `/dev/dri` stays `card0` only — so this is a real
power-on failure, not a wrong index. The kernel's genpd map (`/sys/kernel/debug/pm_genpd/`) confirms
the domains exist: **`mfg0 mfg1 mfg2 mfg3 mfg4`**. Most likely cause is the vendor `gpufreq` node:
`/gpufreq` (compatible `mediatek,gpufreq`) is the only thing that owns `vgpu-supply` /
`vsram_gpu-supply` / the MFG clocks, and the power controller still logs
`sync_state() pending due to gpufreq`, i.e. the GPU domain's power-up is normally sequenced by that
vendor driver, which mainline lacks.

**Next probes, cheapest first:**
- (a) Add `domain-supply`/regulator references to the `mfg2/mfg3/mfg4` subnodes under
  `/syscon@10006000` so the domain has its supplies before power-on.
- (b) Provide a **stub driver for `mediatek,gpufreq`** (probe, then do nothing) — cheap test of
  whether the pending gpufreq dependency is what blocks the domain.
- (c) Mine the vendor's `gpufreq`/GPU module for its power-up sequence, exactly as the panel init
  tables were mined.

**Verification of the module (ad-hoc, not a suite — none exists for an out-of-tree module):** a fresh
`make clean` + cross-build of `sunstone_mali_fix.c` emits **0 errors / 0 warnings**, links the module,
and is **byte-identical to the artifact on the device**
(`sha256 add59d79d6c6fff4cb168f6a46cb83d535d4d8e8116c34532f92599150c5f21c`, 13,200 B, vermagic
`7.2.3-dirty SMP preempt mod_unload aarch64`), with `pd_base`/`pd_count`/`dry` present. Guards cover
the endianness fix (structurally: `cpu_to_be32` + length `n * sizeof(__be32)`; numerically: a
native-order write of phandle `0xE7` decodes to `0xE7000000` — the device's `-419430400` — while the
fixed path round-trips to `0x000000E7`) and this turn's cleanup (no `pdnames` special case, no
`(void)pdname`, `pd_count` clamped to the `names[]` bound, names freed on the single `out:` path) —
**15/15**.

Two honest notes. (1) An earlier revision of this checker reported two FAILs that were **defects in
the checker** (wrong `clean` target so nothing relinked; grep context shorter than the function), not
in the module. (2) After the KISS/DRY cleanup the source no longer matched the binary the tablet was
running (`3ae5f2565947bc5e…`), so the cleaned build was **redeployed and re-tested on device**: the
on-device `.ko` sha is `add59d79d6c6fff4cb168f6a46cb83d535d4d8e8116c34532f92599150c5f21c` (identical to
the host artifact) and panfrost reaches exactly the same place — `failed to get pm-domain core0(0):
-110` — i.e. the cleanup is behaviour-preserving on hardware.

**Still observed, not verified by any host script:** the device behaviour itself (`panfrost` matching
the node and reaching the power domain; the `-110`).

**Until the GPU is up, the panel is still usable**: hold a DRM client (modetest, or our own kiosk
binary) and the 1200x2000 panel renders correctly — that is today's working state.

### 10.6 `sunstone_gpufreq_stub.ko` — built, and it proves the wall is deeper than the rails

Built and deployed (`linux/sunstone-mods/sunstone_gpufreq_stub/`, sha256
`cf5219cfbc230658f63191728cfa6f05c5af2229…`, no params, alias `of:N*T*Cmediatek,gpufreq`). It binds
the vendor `/gpufreq` node and enables `vgpu-supply` / `vsram_gpu-supply` — and **it never probed**,
which is itself the finding. Verified on the device: the module loads, `dmesg` contains **no** probe
line from it, `/sys/bus/platform/devices/gpufreq/driver` is empty, and
`waiting_for_supplier = 1` — i.e. fw_devlink is provably holding the node.

```
/sys/bus/platform/devices/gpufreq/waiting_for_supplier          ← deferred by fw_devlink
supplier:platform:10000000.syscon            supplier:platform:10006000.syscon:power-controller
supplier:platform:1000c000.syscon            supplier:platform:10024000.pwrap:mt6359
supplier:platform:13fbf000.syscon            consumer:platform:ged
```

So `/gpufreq` cannot bind (five unmet suppliers + a `ged` consumer), which is the same stuck consumer
the power controller logs as `sync_state() pending due to ...gpufreq`. The GPU rails cannot be
brought up through that node.

**And the rails were the wrong theory anyway.** Mainline's own MT8188 MFG domains are *bare*:

```
power-domain@MT8188_POWER_DOMAIN_MFG2 { reg = <2>; #power-domain-cells = <0>; };   (same for MFG3/4)
```

— no `clocks`, no `domain-supply`. `mtk-pm-domains` powers them with plain SPM writes, so the
fallback of "add domain supplies" (recorded above as 10.5(a)) is **void**.

The genpd tree is hierarchical — `mfg0 → mfg1 → (mfg2, mfg3, mfg4)`, all `off-0` — and the MFG clocks
are already claimed and enabled by the genpd devices themselves (`mfgcfg_bg3d` at 390 MHz, `Y`;
`clk_summary` shows `mfg1@1` as the consumer). So clocks, parents and indices are all plausible, yet
powering `core0` still returns `-ETIMEDOUT`.

**Conclusion:** the remaining fault is inside SCPSYS/SPM — either the parent chain or, more likely,
mainline's MT8188 domain/MTCMOS table not matching this vendor SPM (the vendor ships its own
`mtk-scpsys.ko`, `mtk-scpsys-bringup.ko` and `mtk-vmm-spm.ko`, all extractable from
`docs/lab/sunstone-extract/`). This is deep kernel work with an uncertain payoff, not a probe.

**Pivot options, honestly costed:**

| option | delivers | cost |
|---|---|---|
| (i) SCPSYS/SPM reverse-engineering | hardware GL → Hyprland/Omarchy desktop | high, unbounded: vendor SPM table + firmware semantics |
| (ii) self-sustaining display | the tablet *boots to a picture* (module set + a small kiosk DRM client on p26), no session of mine holding it | ~1 h, well understood |
| (iii) Novatek CTP mode-set | usable touch input | hours, understood but laborious |

**Recommended order: (ii), then (iii), then (i).** (ii) turns today's hard-won display into a
durable, demonstrable state; (iii) makes it usable; (i) is the only route to a *compositor* and should
be taken on deliberately, not by drift.

### 10.7 Workstream (ii) staged — the boot-time kiosk, awaiting consent to install

**Staged in the rootfs tree** (which *is* the p26 image source — `linux/rootfs/usr/local/bin/` and
`linux/rootfs/etc/systemd/system/` already hold the existing sunstone units):

| file | mode | role |
|---|---|---|
| `linux/rootfs/usr/local/bin/sunstone-kiosk.sh` | `711` (matches `sunstone-display-init.sh`) | discovers connector/CRTC/plane per boot, holds a DRM master on a FIFO with `modetest` |
| `linux/rootfs/etc/systemd/system/sunstone-kiosk.service` | `644` (matches `sunstone-display-init.service`) | `Type=simple`, `After=multi-user.target`, `TimeoutStartSec=60`, `ExecStartPre` gate→panel, `Restart=on-failure` |

Verified host-side, **22/22 ad-hoc** (`sh -n`; `systemd-analyze verify` whose only diagnostic for this
unit is the expected host-only "Command ... is not executable"; gate-before-panel ordering;
`rmmod`-before-`modprobe`; proven `drm=1 seq=1`; no early/sysinit path; **no `modules-load.d` entry**,
so the documented 2026-09-14 boot-hang path is provably not taken). Boot behaviour itself is *not*
verifiable host-side and needs a power-cycle.

**Deliberately NOT installed yet.** The write was refused by the safety layer (it wanted explicit
consent for a compound persistent write) and I did not retry it. Device state as of now:
`/usr/lib/modules/7.2.3-dirty/extra/` holds **1** pre-existing file (our set is still only in
`/tmp`, which is **tmpfs** and therefore not persistent), and `sunstone-kiosk.service` is absent.

**Install recipe once authorised** (three writes, all reversible):

```
install -d /usr/lib/modules/7.2.3-dirty/extra
cp /tmp/sunstone_drm_gate.ko /tmp/panel_pwr_nt36523b.ko /tmp/sunstone_bl_*.ko \
   /tmp/sunstone_mali_fix.ko /tmp/sunstone_gpufreq_stub.ko /usr/lib/modules/7.2.3-dirty/extra/
depmod -a
# push the two staged files, then:
systemctl daemon-reload && systemctl enable --now sunstone-kiosk.service
```

Reverting: `systemctl disable --now sunstone-kiosk`, remove the unit + script, `rm extra/sunstone_*`.
Nothing is flashed, no boot partition is touched, `modules-load.d` is left alone.

**Correction to §9** (observed 2026-09-17, with the holding `modetest` client gone): the CRTC does
**not** always drop to `enable=0` when the client exits — it stayed enabled, scanning the fbdev
buffer (`CRTC 61 → fb 62, 1200x2000`, `enable`/`leden` still `out hi`). So the panel keeps showing
*whatever is in that buffer*. The practical consequence is unchanged: a boot still needs a client to
*paint*, which is exactly what the kiosk unit is for.

### 10.8 INSTALLED — the panel now comes up under systemd (authorised 2026-09-17)

User authorised the three p26 writes ("proceed"). What is now persistent:

```
/usr/lib/modules/7.2.3-dirty/extra/   7 sunstone modules + depmod -a; `modprobe -n` resolves both
                                      sunstone_drm_gate and panel_pwr_nt36523b by name
/usr/local/bin/sunstone-kiosk.sh      1904 B, mode 711, sha256 a7a35859c7f3b5e2…
/etc/systemd/system/sunstone-kiosk.service  1851 B, mode 644, sha256 b9d0a1fb9e773976…
enabled -> /etc/systemd/system/multi-user.target.wants/sunstone-kiosk.service
```

Live state with the unit running: `active`, cgroup holds `modetest -M mediatek -s 36:1200x2000 -P
37@61:1200x2000@AR24` plus its `sleep infinity`, `/dev/dri/card0` present, CRTC 61 → fb 63
(1200x2000), log records the discovered ids.

**Simulated cold start (strongest available evidence short of a power-cycle).** Device returned to the
boot state — gate unloaded, panel module loaded with `drm=0` (as `panel-pwr-rebind.service` leaves it),
`/dev/dri/` absent entirely:

```
COLD : card=(absent)           panel=1  gate=0
AFTER: active=active  card=card0  clients=1   CRTC 61 -> fb 63 (1200x2000)
```

One `systemctl start` walked the whole chain: gate → panel reload with `drm=1 seq=1` → card appears →
ids discovered → client holds the master. That is the same sequence `ExecStartPre`/`ExecStart` will run
at boot.

**Still needs one tablet power-cycle to confirm the real boot path** (nothing here can reboot the device
from the shell by design). Check afterwards: `systemctl is-active sunstone-kiosk` → `active`,
`ls /dev/dri/` → `card0`, and the panel showing the pattern.

**New tool: `docs/lab/push-file.sh`** (host → device text push; reverse of `fetch-file.sh`, 600-char
base64 chunks, sha256 verified both sides). Its own verification found and fixed **two real defects in
it**, both worth remembering: (1) `set -e` let a failing `send()` abort the script *silently*, so a
broken push looked like a success that merely printed no verification line; (2) capturing the console
reply with `tail -1` grabbed the *shell prompt* rather than the sha, so every **successful** push
reported a mismatch and exited 1. Both are fixed and the tool is now verified on both paths
(success: exit 0 + verification line + mode applied + staging cleaned; failure: explicit error +
exit 1).

**Touch** is still open and independent of all this: the CTP binds, gets a valid descriptor and
raises IRQs, but never senses — it needs the Novatek mode-set/firmware flow (§8.2).

## 11. The Novatek touch protocol, extracted from the vendor driver (2026-09-18)

The Android side hands us the whole sequence, so this no longer needs guessing. Artefacts used:
`docs/lab/sunstone-extract/modules-lcm/i2c-hid-nt36523n.ko` (393 KB, **unstripped** — it carries a
full symbol table) and the vendor DT node `docs/lab/dtb/live/base/i2c@11280000/nt36523n@1/`.

### 11.1 What the vendor driver is

Its own source path is visible in the strings: `drivers/hid/i2c_hid_of_nvt_ts/i2c-hid-of-nvt-ts.c` —
i.e. a **patched copy of `i2c-hid-of`** bound by `compatible = "i2c-hid-of-nvt-ts"`. Mainline's
`i2c-hid-of` matches **only** `"hid-over-i2c"`, so the fact that our kernel binds that client at all
means our boot DTB already carries a patched compatible (consistent with
`docs/lab/dtb/work/dtbo2-touch-orig.dtb`).

Symbols that matter (`nm`):

```
T nvt_change_mode          T nvt_bootloader_reset      T Erase_Flash_GCM
r hid_reset_cmd            r flash_info_table          r NT36523N_flash_map
d dev_attr_nvt_touch_ready d flash_read_data_cmd       b gesture_mode
U nt36523b_share_tp_resetpin_control   <- provided by the PANEL module
```

That last one is the TDDI coupling made concrete: the touch **reset pin is shared with the panel
driver**, matching the module's `depends: ...panel-nt36523b_wuxga_dsi_vdo,mtk_disp_notify,...`.

### 11.2 The vendor DT node (decoded, big-endian)

| property | value |
|---|---|
| `compatible` | `i2c-hid-of-nvt-ts` |
| `reg` | `1` (i2c address 0x01 — our `0-0001`) |
| `novatek,reset-gpio` | controller phandle 22, **pin 5** — our `ctp-rst` |
| `irq-gpios` | controller phandle 22, **pin 6**, flags 0 — matches the CTP's `mt-eint 6` in `/proc/interrupts` |
| `novatek,wakeup-id` | **0x0A** |
| `post-power-on-delay-ms` | **50** |

### 11.3 The two commands that mainline never sends

Disassembled with `aarch64-linux-gnu-objdump` (the host's `objdump` is x86-only and silently emits
nothing for this object — that cost a detour). Both are **plain 2-byte I2C writes**, *not* HID
feature reports:

```asm
nvt_change_mode(mode):   payload[0] = 0x50 ; payload[1] = mode ; len = 2 ; bl CTP_I2C_WRITE
                         (mode != 0 -> ~20000-tick wait)
nvt_bootloader_reset():  w9 = 0x6900 -> payload = {0x00, 0x69} ; len = 2 ; bl CTP_I2C_WRITE
```

So: **reset = write `{0x00, 0x69}`**, **mode-set = write `{0x50, <mode>}`**.

This is the missing link for our symptom — IRQs fire, the descriptor is valid, but no reports, because
nothing ever issues this mode-set after the chip is reset. And it explains the feature-channel errors we
saw (`Command %x is not HIDGET/SETFEATURE`, `failed to fetch feature 3/10`): that is the vendor
driver's *own* flash/gesture machinery, not something mainline needs.

### 11.4 Why this is cheap to test — userspace first, no kernel work

Because both commands are ordinary I2C writes to address 0x01, they can be issued **from userspace**
(`i2cset`, or via `i2c-dev` from a script) against the live i2c bus, then `/dev/input/event*` checked
for reports. Proposed sequence, once a shell is available:

```
modprobe sunstone_drm_gate; panel module up with drm=1 (display on — TDDI coupling)
# ctp reset is owned by the panel; ensure a clean reset just before binding i2c-hid
modprobe i2c-hid-of hid-multitouch
i2cset -y <bus> 0x01 0x00 0x69            # bootloader reset
i2cset -y <bus> 0x01 0x50 <mode>          # change mode  (sweep mode: 0x01 first)
# then: hexdump /dev/input/event* while tapping
```

Only if the userspace poke cannot work (e.g. direct writes disturb the HID session) do we need a small
out-of-tree module that does reset + mode-set in the right order relative to `i2c-hid`'s own reset.

**Fallback:** if no mode value produces reports, the chip may be in its bootloader (needing a firmware
download — the vendor has `flash_info_table`, `NT36523N_flash_map`, `Read_Flash_MID_DID_GCM`,
`Verify/Write/Erase_Flash_GCM`, and we hold a matching FW blob at
`docs/lab/firmware/novatek_ts_fw_hid_inx.bin`), in which case the next probe is reading the flash
MID/DID/PID and the fw reset state to see which mode the chip is actually in.

### 11.5 What the first live experiments proved (2026-09-18) — and the channel mistake

**Result of the live attempts.** With `sunstone_ctp_cmd.ko` (kernel-space `i2c_transfer`, because
i2c-dev returns EBUSY while `i2c-hid` owns address 0x01):

| attempt | outcome |
|---|---|
| `{00,69}` reset + `{50,01/00/02/03}` over 5 min of tapping | **0 input events, `mt-eint` frozen at 10981** |
| hardware reset (via i2c-hid unbind/rebind, i.e. the shared pin) | **`mt-eint` 10981 → 11035** — the controller asserted again, once |
| reset + `{50,01}`, then 3 min of tapping with both signals logged | **`mt-eint` flat at 11036 the whole time, 0 events** |

So the controller is enumerated, powered and ACKing I2C, and a *hardware* reset does wake its
interrupt line, but it does not sense in this state: the two extracted commands are **necessary but not
sufficient**.

**The read path exposed why.** The module's new read capability (`nvt_check_fw_reset_state` semantics:
write `{0x60,0x00}`, read 6 bytes, inspect response byte 1, expect `0x65`) was implemented and run:

```
read after [60 00] -> [05 0d 75 08 95 01]
```

Those bytes are HID **descriptor** content, not a vendor register: `05 0d` = Usage Page (Digitizer),
`75 08` = Report Size (8), `95 01` = Report Count (1). A plain I2C read at the device address returns
the HID descriptor stream, because that address *is* the HID interface.

**Conclusion: the vendor's command channel is HID feature reports, not raw register reads.** That is
consistent with everything else we saw in the vendor module — `Command %x is not HIDGET/SETFEATURE`
appearing as an error string, and the `failed to fetch feature 3` / `failed to fetch feature 10`
messages from `hid-multitouch` on this unit. So `{0x50, mode}` and the fw-reset-state poll must be
issued as **SET_FEATURE / GET_FEATURE** on a vendor report ID (the leading `0x50` is plausibly that
report ID), through `hid_hw_raw_request()` on the client's `hid_device` — *not* as raw I2C writes.

**Next step:** extend the module to locate the `hid_device` for `0-0001` (walk the i2c client's child on
the HID bus) and send the vendor payloads with
`hid_hw_raw_request(hdev, id, buf, len, HID_FEATURE_REPORT, HID_REQ_SET_REPORT)`, then retry the mode
set and the reset-state read.

**Fallback:** if feature reports do not wake it either, the remaining vendor-only pieces are the
fw-reset-state poll result (bootloader vs application firmware — we hold the matching INX FW blob) and
the `mtk_disp_notify` coupling; the heavyweight option is enabling `CONFIG_HIDRAW` so userspace can
talk to the chip with hid-tools.

**Also learned (recorded because it cost a run):** never unbind/rebind `0-0001` to reset the touch
session — it leaves the HID client bound with `/dev/input` and `/sys/class/input` empty. Reload the
transport instead: `modprobe -r i2c_hid_of hid_multitouch` then modprobe them back; touch then
re-enumerates and the event nodes return.
