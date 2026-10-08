# CHECKPOINT — 2026-09-14 (touch attempt 2 landed & falsified; two new root causes; attempt 3 armed)

Resume from this file. Supersedes `CHECKPOINT-20260913-touch-reset.md` as the starting point.
Everything in that file's "RESUME ORDER" steps 1–4 is **done**; steps 5–7 are re-stated below.

## RESUME HERE — 2026-09-14 07:00 (newest; the SESSION END block below it is superseded)

**Device state at handover.** Tablet ON, booted into the Arch+Omarchy rootfs (p26), reachable on
`/dev/ttyACM0`: `unit=active module=1 drm=1 touch=3 ext4err=0`, and **no card** (`/sys/class/drm/` holds
only `version`). The module is currently loaded from the verifier's reload cycles with `drm=1`;
**boot** loads it `drm=0` via `/etc/modprobe.d/panel_pwr.conf`, deliberately (§5h.3).

**Done and verified**
* **Touch** — works and persists at boot unattended (`panel-pwr-rebind.service`, late + bounded):
  `hid-over-i2c 0603:6E0C` plus two Stylus devices. Only physical events are unproven (one swipe).
* **Panel driver** — powers pp1800/enable/ctp-rst (and attempts the TPS65132 bias), carries the
  decoded vendor init sequences, attaches to `1c008000.disp_dsi0.2` and binds all three SKU nodes.
  `linux/sunstone-mods/panel_pwr_nt36523b/panel_pwr_nt36523b.c`; `.ko` `77bb0e7e165af3f4`,
  driver.c `d223ac49d4da061e`, header `edb9637973246816`.
* **p26** — repaired and clean (`ext4 errors: 0`); safety net `undo-kit/p26-pre-fsck.img.gz` (13.9 GiB).
* **Verification** — `/tmp/hermes-verify-panel-driver.sh`: **55 passed, 0 failed**, section G runs two
  reload cycles. It lives in `/tmp` (host scratch), so re-create it from §7 if the host reboots.

**Not done — the picture.** No DRM card. The gate is `mtk_disp_ovl_adaptor` rejecting this DT's
`mt8188-disp-merge` / `mt8188-disp-ethdr` (it accepts only `mt8195-disp-merge` / `mt8195-disp-ethdr`)
→ it logs "Skipping unknown component", its set never completes (§5h.4). **Proven:** the skip happens.
**Not proven:** that this is the card's only gate — the master's eight components are all bound and it
never logs a bind, so if no card appears after the DT fix, read the master's bind path
(`mtk_drm_probe` → `component_master_add_with_match`, `mtk_drm_drv.c:1199`) rather than guessing another
DT change. A `drm=1` load is **required** for a card: the DSI component is only registered inside
`mtk_dsi_host_attach()`, which the attach triggers.

**Read before touching the device**
* **Never `reboot` from the shell.** Three times it hung the *shutdown* (getty stopped, gadget from the
  old session still up, console dead, no boot). Reboot from TWRP with `adb reboot`, or power-cycle.
  §5h.5 has the control that proves it (same config, booted in ~120 s).
* The panel driver must use **`devm_drm_panel_add()`** — hand-managing DRM's panel registry left a stale
  panel on its global list that oopsed the next load inside `of_drm_find_panel` (§5h.5).
* Console: `python3 docs/lab/acm.py send '<cmd>' <timeout>` is the only channel. Bounded reads, never
  two readers on ttyGS0 at once.

**Rollback, armed now:** `PART=dtbo IMG=$PWD/docs/lab/undo-kit/dtbo.img bash docs/lab/flash-A-hybrid.sh`
— p10 is *recorded* as attempt 3 (`414dbdebc3453236`, from the last flash in the previous session; not
re-measured this session because adb only exists in TWRP, so confirm it with a device-side sha before
flashing anything). Pristine copy `fa904a75556964ca…` in `docs/lab/undo-kit/`. p20 (kernel A) was never
touched this session, so it remains the one-step rollback.

**Next step:** §7 item 1 — build the p10 dtbo fragment adding the `mt8195` compatibles, using
`docs/lab/mk-p10-touch-dt.sh` as the template and proving only those lines changed; flash from TWRP;
then `drm=1` and look for the card. **Fallback (2 minutes):** the touch swipe test, the last unproven
link in touch.

## SESSION END — 2026-09-14 ~02:00 (superseded by the block above; kept for history)

**Device state right now:** tablet is **ON and booted into the Arch+Omarchy rootfs** (p26), reachable
on `/dev/ttyACM0` (gadget `0525:a4a7`). It got there because attempt 2 flashed cleanly this session.

| item | state |
|---|---|
| p20 (boot) | kernel A `linux/boot-A-patched.img` — untouched this session |
| p21 (recovery) | TWRP (documented; not re-verified this session) |
| p22 (vendor_boot) | pristine `01b3daa945e75e3d…` — untouched |
| p10 (dtbo) | **attempt 3** `414dbdebc3453236…` (flashed 01:58:59, rc=0) — FALSIFIED, see §5b |
| p26 (rootfs) | Arch+Omarchy, **ext4 errors climbing — see §6** |
| p3/p4/p5/p25 | never touched |

**Attempt 3 was flashed at 01:58:59 (rc=0), booted, handoff confirmed — and it is FALSIFIED. See
§5b: both of its changes are proven to fire on hardware, and the controller still does not ACK.
The blocker is structural, not a DT tweak — the touch controller is powered by the panel/LCM power
tree. Do not spend more flash cycles on touch-only DT permutations.**

## 1. ATTEMPT 2 LANDED — AND THE FAILURE MODE CHANGED (first new evidence)

`PART=dtbo IMG=docs/lab/dtb/work/p10-touch2.img` flashed at 01:37:45 (`docs/lab/flash-A-hybrid-20260914-013743.log`):
`flash rc=0`, ACM gadget up t=27s, `sunstone: found rootfs on /dev/mmcblk0p26`, handoff confirmed,
shell answered `df` — **DONE rc=0**. The live tree confirms the DT landed:

```
/proc/device-tree/i2c@11280000/nt36523n@1/reset-gpios = 00 00 00 16 00 00 00 05 00 00 00 00
                                                        (pio, pin 5, flag 0)
```

Touch is still not working, but **not in the same way as attempt 1**:

* `/sys/bus/i2c/devices/0-0001/driver` does not exist · `/dev/input/` does not exist.
* dmesg grew a line attempt 1 never had:
  `i2c 0-0001: deferred probe pending: (reason unknown)`
* `echo 0-0001 > /sys/bus/i2c/drivers/i2c_hid_of/bind` → **rc=1, ENXIO** (`write error: No such
  device or address`) — still the i2c "no ACK", and `__i2c_hid_core_probe()` returns ENXIO from
  `i2c_hid_probe_address()` (`i2c-hid-core.c:1049-1053`) at **debug** level, which is why no error
  line appears in dmesg.

## 2. ROOT CAUSE OF THE DEFERRAL — `CONFIG_GPIO_SHARED_PROXY=m` WAS NEVER LOADED (FIXED, PERSISTENT)

`gpiolib-shared.c` serves **every** shared-GPIO consumer through a machine lookup table whose key is
`KBUILD_MODNAME ".proxy.%u"` → `gpiolib_shared.proxy.<id>` (`gpiolib-shared.c:474-480`). That key
resolves only once a **proxy gpiochip** exists, and the gpiochip appears only when
`gpio-shared-proxy.ko` binds the proxy auxiliary device. Until then the consumer's gpio lookup finds
nothing and returns `-EPROBE_DEFER`, and `i2c-hid-of.c:117-119` propagates it **bare**:

```c
ihid_of->reset_gpio = devm_gpiod_get_optional(dev, "reset", GPIOD_OUT_HIGH);
if (IS_ERR(ihid_of->reset_gpio))
        return PTR_ERR(ihid_of->reset_gpio);      /* no dev_err_probe -> no reason string */
```

Proof on hardware (all four steps observed this session):

| step | observation |
|---|---|
| before load | `devices_deferred` lists `0-0001` with **no reason**; `/sys/bus/auxiliary/drivers/` has no proxy; `reset.gpio.0/waiting_for_supplier` = 1; `lsmod` has no `gpio_shared_proxy` |
| `modprobe gpio-shared-proxy` | `MODPROBE_RC=0`; driver registers; `waiting_for_supplier` → **0** |
| immediate effect | `i2c_hid_of 0-0001: supply vdd not found, using dummy regulator` ×2 at t=251.7s — **the probe RAN**, i.e. the reset lookup completed |
| autoload at boot | **never happened** — `/etc/modules-load.d/` was EMPTY and there is no proxy driver after a cold boot |

**FIX (done, and it must survive rootfs re-provisioning):**

* device: `/etc/modules-load.d/gpio-shared-proxy.conf` → `gpio-shared-proxy`
* repo mirror: `linux/rootfs/etc/modules-load.d/gpio-shared-proxy.conf` (sha `92864f9ca7a8ab10…`),
  with the full rationale in its comment header.

**Corrected mis-attribution (do not repeat it):** `reset.gpio` is **not** this proxy. It is
`drivers/reset/reset-gpio.c:82 { .name = "reset.gpio" }` — a different module, for consumers of
shared GPIOs through the **RESET framework**. `i2c_hid_of` uses the GPIO API, so `reset-gpio.ko` is
irrelevant here. The reason-less deferral is the proxy gpiochip not existing, per §2.

## 3. WHY ATTEMPT 2 COULD NOT HAVE WORKED — THE RESET POLARITY IS INVERTED

`i2c-hid-of.c` starts the line with `GPIOD_OUT_HIGH` under the comment
`/* Start out with reset asserted */`, and its `power_up` does
`gpiod_set_value_cansleep(ihid_of->reset_gpio, 0)`. So **logical 1 = asserted, logical 0 = released**
— the standard active-low reset convention. `gpiod_set_value(desc, 0)` therefore only drives the pin
**physically HIGH (released)** when the descriptor is flagged `GPIO_ACTIVE_LOW`.

Attempt 2 used the vendor's flag cell (`0` = ACTIVE_HIGH), which makes `power_up` drive the pin
**physically LOW**, i.e. it holds the controller **in reset for the whole HID descriptor read** and
guarantees the NAK. The vendor's flag `0` is not polarity evidence — their driver pokes the raw gpio
and re-asserts the correct sequence itself (`novatek,reset-gpio = <&pio 5 0>`).

Corroboration that **HIGH is the released/operating level**: every consumer of gpio-5 declares flag
`0` (`panel@2` and `panel@3` `ctp-rst-gpios = <&pio 5 0>`), and the shared-GPIO framework's resting
state for the line is `out hi` — which is where the panel driver leaves it while the panel is in use.

Bonus: with `GPIO_ACTIVE_LOW` the driver's own sequence becomes *assert at request → release in
power_up*, i.e. a proper reset pulse, matching the vendor's assert/release order.

## 4. WHY ATTEMPT 3 ALSO ADDS POWER — VRF18 IS OFF

`i2c-hid-of.c:121-123` requests **two** supplies by name — `vdd` and `vddl` — and the touch node
declares **neither**, so both fall back to dummy regulators and nothing is ever switched on. The
panel/touch assembly's 1.8 V rail is `pp1800`:

```
panel@0/panel@2/panel@3  pp1800-supply = <&mt6359_vrf18_reg>   (live: phandle 0x117)
regulator_summary        VRF18   use 0   open 0   1800mV   <-- OFF
```

The vendor's touch node has no supply property either — the vendor brings the rail up from its
**panel driver, which does not exist in mainline yet**. So attempt 3 points both supply names at that
rail and lets `i2c_hid_of_power_up()`'s `regulator_bulk_enable()` switch it on.

Note the diagnostic consequence: `power_down` disables it again on a failed probe, so VRF18's state
alone does not prove it was enabled. Poll `regulator_summary` *during* a bind (python loop on the
device) if that distinction matters.

## 5. ATTEMPT 3 — BUILT, VERIFIED, NOT YET FLASHED

```
RESET=1 RESET_FLAG=1 SUPPLY=1 OUT=$PWD/docs/lab/dtb/work/p10-touch3.img bash docs/lab/mk-p10-touch-dt.sh
sha256 414dbdebc345323621cc1d81f5115f9c7a3ab0ba7748ecfec34283ffb05f09b4   (entries 2 & 3, +296 B each,
slack left before the AVB blob 2,230 B)
```

The compiled touch node (both entries, byte-verified by the harness):

```
compatible = "hid-over-i2c";
hid-descr-addr = <0x00>;
interrupts-extended = <&pio>, <0x06 0x08>;
reset-gpios = <&pio>, <0x05 0x01>;          <- flag 1 = GPIO_ACTIVE_LOW (the polarity fix)
vdd-supply = <&mt6359_vrf18_reg>;           <- the pp1800 rail, enabled by power_up
vddl-supply = <&mt6359_vrf18_reg>;
```

Both new paths are appended to the **existing** `__fixups__` lines (`pio = …` and
`mt6359_vrf18_reg = …`), so the applier resolves them exactly like the panel nodes' own
`pp1800-supply`; the pre-existing panel fixup paths are asserted intact.

**Independent verification: `bash docs/lab/harness/hermes-verify-p10-touch.sh` — three modes, all
green: attempt 1 **100/0**, attempt 2 **106/0**, attempt 3 **123/0**.** The harness re-derives each
mode from the pristine dtbo, requires the prelude to still reproduce the lower attempts
bit-for-bit, and runs mutation controls (non-pristine source, corrupt magic, wrong entry offset,
double-edit, duplicate properties, incoherent option set, out-of-range flag).

## 5b. ATTEMPT 3 ON HARDWARE — FALSIFIED; THE REAL GATE FOUND (2026-09-14 ~02:00)

Flash: fastboot appeared t=246 s, `flash rc=0` at 01:58:59, gadget up t=27 s, handoff confirmed
02:01:13 (`docs/lab/flash-A-hybrid-20260914-015451.log`). Both entries landed, live tree:

```
reset-gpios  = 00 00 00 16 00 00 00 05 00 00 00 01    (pio, pin 5, flag 1 = GPIO_ACTIVE_LOW)
vdd-supply   = 00 00 01 17                            (mt6359_vrf18_reg resolved!)
vddl-supply  = 00 00 01 17
```

So the `__fixups__` symbol mechanism works for supply phandles too, not just `pio`. Two side
results confirmed at boot: `gpio_shared_proxy` appears in the t=18.7 s module list (**the
`modules-load.d` fix works**), and `0-0001` is **gone from `devices_deferred`** — the reset lookup
now resolves, and it is absent only because the probe returns a real error instead of deferring.

**Both of attempt 3's changes provably fire.** `docs/lab/touch-probe-sampler.py` (shipped over the
console as base64, md5 `b95c4cbd7b4c0ec4c0001d05ba8c0c98`) samples gpio-5/gpio-6 and VRF18 while
forcing a bind:

```
before  gpio-5=out lo  gpio-6=in  lo  VRF18=use0/open0
t=  9ms gpio-5=out lo  gpio-6=in  lo  VRF18=use2/open2   <- vdd AND vddl on: the rail IS enabled
t= 66ms gpio-5=out hi  gpio-6=in  lo  VRF18=use2/open2   <- after the 50 ms delay: reset RELEASED
t= 74ms gpio-5=out lo  ...            VRF18=use2/open2   <- 2nd power_up (the driver's own reset retry)
t=135ms gpio-5=out lo  gpio-6=in  lo  VRF18=use0/open0   <- power_down after the failed read
bind rc=6 (ENXIO)
```

Two complete power+reset cycles — rail on, 50 ms, reset released, descriptor read — and no ACK.
gpio-6 (the touch IRQ) never moved either. `i2c-hid-of.c:45-66` confirms the order is
`regulator_bulk_enable` → `msleep(post-power-on-delay-ms)` → `gpiod_set_value(reset, 0)` →
`msleep(post-reset-deassert-delay-ms)` → read, i.e. our read happens 0 ms after the release.

### WHY: the vendor powers the CTP from the PANEL/LCM driver

Evidence extracted offline from the Fire OS dump (`docs/lab/undo-kit/super.img`; no hardware
touched, no new files written):

* The vendor's touch driver is a **kernel module** with `alias=of:N*T*Ci2c-hid-of-nvt-ts` (the
  compatible our p10 edit renames away from) and `depends=mtk_disp_notify,…`. Its strings:
  `devm regulator bulk get failed`, `regulator bulk enable failed`, `post power on delay %dms`,
  `Release reset_gpio %d`, **`display share tp resetpin control init`**, and a firmware path
  (`Boot_Update_Firmware`, `Not found nt36523n fw, exit.`, `Reset state 0x%02X pass`), with the
  firmware blobs at ~89 MB (`novatek_ts_fw_hid_inx.bin`, `boe_novatek_ts_fw.bin`,
  `inx_novatek_ts_fw.bin`, `hsd_novatek_ts_fw.bin`).
* The **LCM drivers** live in the same image, one per SKU — `ft8205_*`, `ili9882t_*`, and
  **`nt36523b_*`** for this unit (`lcm=1-nt36523b_wuxga_dsi_vdo_drv`; panel strings
  `panel-nt36523b-wuxga-dsi-vdo`, plus "nt36523b kd hsd / tg inx" and "nt36523n kd hsd / tg inx").
* Our variant exports **`nt36523b_share_powerpin_on`** and
  **`nt36523b_share_tp_resetpin_control`**, with a refcounted state machine
  (`lcm_power_manager`, `lcm_power_controller`, `LCM_ON`/`LCM_ON1`/`LCM_ON2`/`LCM_OFF`/`LCM_DSB`,
  `panel_prepare_power`/`panel_unprepare_power`), and fetches exactly: `pp1800`, `avdd-gpios`,
  `avee-gpios`, `lcden-gpios`, `reset-gpios`, `ctp-rst-gpios`.
* It states the ordering itself: **`Touch poweron should NOT before LCM poweron`** (guard message,
  with `skip, because res_cnt(%d) <= 0`).

So in Fire OS the CTP's VDDI comes from the LCM power-up (the "shared power pin"), the TP reset is
managed by the LCM driver, and the touch driver does only I²C + firmware. This also explains why
**both** reset polarities NAK: with the chip unpowered, driving its reset either way is inert
(attempt 1 held it HIGH, attempt 2 LOW, attempt 3 released it HIGH — all NAK).

> **SUPERSEDED 2026-09-14 07:00 — kept as the historical diagnosis that produced the panel driver.**
> Touch and the panel driver both work today (§5f, §5h.5); the gate that remains is the display card
> (§5h.4, §7). Do not read the conclusion below as the current state.

**Consequence — the roadmap just merged:** touch bring-up is downstream of the panel driver, the
same parked blocker as the DRM card and the picture. The minimum that can plausibly unblock the CTP
is a "power-only" panel step (assert pp1800 + the shared power pin in the vendor's order) — and
doing that blind risks the panel through AVDD/AVEE sequencing, so the vendor's exact order must be
read out of the extracted LCM module **first**.

`post-reset-deassert-delay-ms` remains a real but secondary unknown (the driver reads it, our DT
sets nothing → 0 ms between release and the read). It cannot explain a NAK from an unpowered chip.
Note also the in-source warning (i2c-hid-of.c:110-112) that this property "MUST not be used in
devicetree files without first adding it to the DT bindings" — fine for a test, not upstreamable.

## 5c. THE VENDOR POWER/RESET CONTRACT — EXTRACTED (2026-09-14, offline)

`super.img` holds only two images: `vendor` (1044480 sectors, super offset 1 MB–535 MB) and `system`.
Everything below came out of `vendor`, with **no hardware touched**:

```bash
python3 tools/lpunpack.py -p vendor docs/lab/undo-kit/super.img work-super/   # 0.16 s, 534 MB
# offset -> ext4 block -> inode -> path, without mounting:
debugfs -R "icheck $((OFF/4096))" work-super/vendor.img ; debugfs -R "ncheck <inode>" work-super/vendor.img
debugfs -R "dump /lib/modules/panel-nt36523b_wuxga_dsi_vdo.ko panel.ko" work-super/vendor.img
```

| module | sha256 (first 16) | role |
|---|---|---|
| `/lib/modules/panel-nt36523b_wuxga_dsi_vdo.ko` | `d882bd2f0734372c` | the LCM/panel driver — **owns the CTP power and reset** |
| `/lib/modules/i2c-hid-nt36523n.ko` | `a9991619c59a048d` | the touch driver (`alias=of:N*T*Ci2c-hid-of-nvt-ts`) |

Copies kept in `work-super/` (`vendor.img` deleted — it re-extracts in 0.16 s; `panel.dis` is the full
`aarch64-linux-gnu-objdump -dr` listing).

**The contract, read from the relocations of both modules:**

* the panel module **exports** `nt36523b_share_powerpin_on` / `_off` and
  `nt36523b_share_tp_resetpin_control` (`__ksymtab_*` entries);
* the touch module calls **`nt36523b_share_tp_resetpin_control`** — and only that one of the three —
  plus its own `devm_regulator_bulk_get` → `regulator_bulk_enable` → `msleep` →
  `nvt_bootloader_reset` (its firmware path), and `regulator_bulk_disable` on power-down.

So the CTP **reset pin** is owned by the panel driver (it is shared with the display) and the touch
driver only asks that driver to pulse it. The touch driver's own bulk supplies are incidental — the
vendor's touch node declares no `vdd`/`vddl` either, so they are dummy regulators there too. The
CTP's actual **power** comes from the LCM power-up, which is exactly what the
`Touch poweron should NOT before LCM poweron` guard enforces. (`share_powerpin_on` is exported but
this touch module does not call it — corrected after the verifier flagged it; do not restate the
earlier looser wording.)

Every claim in this section is re-derived from `super.img` by
`bash docs/lab/harness/hermes-verify-vendor-lcm-contract.sh` — **33/0**, including module sha256s,
the export/call contract, the address order of `regulator_enable` → `bias_on`, the guard string, the
resource names, and a tampered-module negative control.

**The vendor's power-on order** (read out of `lcm_power_manager`, the 1644-byte refcounted state
machine that both exported functions call; gpio members are stored by `devm_gpiod_get` in
`panel_probe` for names `avdd`, `avee`, `enable`, `ctp-rst` + `devm_regulator_get("pp1800")`):

```
 gpiod_set_value(ctlA, 0)                 # two control lines deasserted
 gpiod_set_value(ctlB, 0)
 usleep_range(1000, 1500)                 # 1 ms
 regulator_enable(pp1800)                 # <- "Enable pp1800 fail" on error
 usleep_range(3000, 5000)                 # 3-5 ms
 gpiod_set_value(ctlB, 1)
 usleep_range(5000, 5001)                 # 5 ms
 bias_on(...)                             # the AVDD/AVEE bias sequence
 usleep_range(12000, 12001)               # 12 ms
 # then a RESET PULSE on the panel-reset gpio:  1 -> 10 ms -> 0 -> 2 ms -> 1 -> 12 ms
 # (a second variant: 0 -> 1 ms -> 1 -> 5 ms -> 0 -> 1 ms -> 1 -> 10-15 ms; one path msleep(150))
```

**The bias rails are a separate I²C chip.** `bias_on` / `bias_off` are **UND** in the panel module:
they are exported by `/lib/modules/bias_i2c.ko` (sha256 `214c3726c77b0fd8…`), which all three panel
modules call. So AVDD/AVEE are sequenced over I²C by a bias-IC driver, not by the `avdd-gpios` /
`avee-gpios` pins alone — another reason the CTP's power cannot be reproduced by poking a single pin.

`panel_ext_reset(dev, value)` is the raw panel-reset setter; `panel_prepare_power` (entered by the
touch driver as state 2) **early-returns if the powered flag at struct +136 is already set**, and
`panel_unprepare_power` does the reverse (msleep → gpio sets → `regulator_disable`). The ordering
guard `Touch poweron should NOT before LCM poweron` lives in a state-0xfe branch.

**What this means for mainline:** a "power-only" step cannot be reduced to asserting one pin. The
minimum that can power the CTP is the same sequence the panel needs — **pp1800 → bias (AVDD/AVEE) →
reset pulse** — which is why touch and display are one work item, and why the AVDD/AVEE order above
(retrieved from the vendor rather than guessed) is the crucial input for implementing it safely.

## 5d. THE LIVE DT TARGETS FOR THE PANEL WORK (read off the running kernel A)

Read over the console this session, so these are the values the driver must match — and none of them
need a DT change to start:

```
/sys/firmware/devicetree/base/disp_dsi0@1c008000/panel@0  compatible=[panel,ft8205_wuxga_dsi_vdo]    status=okay
/sys/firmware/devicetree/base/disp_dsi0@1c008000/panel@2  compatible=[panel,nt36523b_wuxga_dsi_vdo]  status=okay   <- OURS
/sys/firmware/devicetree/base/disp_dsi0@1c008000/panel@3  compatible=[panel,ili9882t_wuxga_dsi_vdo] status=okay
/sys/firmware/devicetree/base/i2c@11280000/nt36523n@1     compatible=[hid-over-i2c]                (our p10 rename, live)
```

* `mtk-dsi` **is already bound** — `/sys/bus/platform/drivers/mtk-dsi/1c008000.disp_dsi0` — and
  `/sys/class/drm/` contains only `version`: the DSI host is up, there is simply no panel/bridge
  bound to `panel@2`, so no DRM card is built. **The panel node is the only missing piece.**
* All three SKU panel nodes are `status = okay`; the SKU is selected at boot by the bootloader
  (`idme/lcm_id`, `chosen/atag,videolfb-lcmname`, `atag,videolfb-islcm_inited`). A driver matching
  only `panel,nt36523b_wuxga_dsi_vdo` binds just ours — no DT edit, therefore **no p10 flash and no
  reboot** to test the panel path.
* These compatibles are the `of_match_table` entries for milestone 1 (the out-of-tree power module)
  and for the eventual in-tree panel driver.

## 5e. THE MAINLINE PANEL DRIVER IS ALREADY IN OUR TREE (found 2026-09-14)

`linux/upstream/drivers/gpu/drm/panel/panel-novatek-nt36523.c` (1272 lines) — upstream's NT36523 driver,
built as a **module** and already shipped on the device at
`/lib/modules/7.2.3-dirty/kernel/drivers/gpu/drm/panel/panel-novatek-nt36523.ko`.

* of_match_table: `lenovo,j606f-boe-nt36523w`, `xiaomi,elish-boe-nt36523`, `xiaomi,elish-csot-nt36523`,
  each with its own `init_sequence` — **none matches our `panel,nt36523b_wuxga_dsi_vdo`**.
* mandatory resources: `devm_regulator_get(dev, "vddio")` and
  `devm_gpiod_get(dev, "reset", GPIOD_OUT_HIGH)`. Our `panel@2` has **neither** (it has `pp1800-supply`
  + `enable/avdd/avee/ctp-rst/leden-gpios`) — so this driver cannot bind our node as-is even with a
  compatible added.
* its `nt36523_reset()` is `1 → 12 ms → 0 → 12 ms → 1 → 12 ms → 0 → 12 ms`, the same shape as the vendor's
  extracted pulse — this driver descends from the same vendor code, so it is the right **template**.
* mode flags: `MIPI_DSI_MODE_VIDEO | MIPI_DSI_CLOCK_NON_CONTINUOUS | MIPI_DSI_MODE_LPM` (+ VIDEO_BURST
  for the j606f variant) — consistent with `wuxga_dsi_vdo`.

Consequence: the picture needs either (a) a p10 change adding a mainline compatible + `vddio-supply` +
`reset-gpios` (flash + reboot, and it would run a *different* panel module's init sequence), or (b) our own
driver — same compatible the node already has, using the node's real resources and the vendor's extracted
DCS tables from §5c. (b) stays flash-free as an insmod'able module, and is the plan.

## 5f. MILESTONE 1 DONE — THE PANEL-POWER REPLAY POWERS THE CTP (2026-09-14 ~03:20)

New deliverables (both verified, see the note at the end):

| path | what it is |
|---|---|
| `linux/sunstone-mods/panel_pwr_nt36523b/panel_pwr_nt36523b.c` + `Makefile` | mipi_dsi_driver on `panel,nt36523b_wuxga_dsi_vdo`, replays the §5c order; params `pw_pp1800/pw_enable/pw_bias/pw_ctp/pw_hold` |
| `docs/lab/deploy-module.sh` | ships a `.ko` to the tablet over the **console** (no network on the device) as gzip+base64 in 4×1800-char appends, sha256-verified on both sides before `insmod` |

Build (out-of-tree, no flash): `make -C linux/build M=$PWD ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- modules`
→ `vermagic 7.2.3-dirty SMP preempt mod_unload aarch64`, i.e. exactly kernel A; the device has **no
CONFIG_MODVERSIONS**, so this loads and can be iterated without touching p20.

**Result: the CTP comes up.** After `insmod`, rebinding the touch node
(`echo 0-0001 > /sys/bus/i2c/drivers/i2c_hid_of/{unbind,bind}`) yields a real I²C-HID device:

```
i2c_hid_of 0-0001: device returned incorrect report (85 vs 3 expected)
input: hid-over-i2c 0603:6E0C as /devices/.../0-0001/0018:0603:6E0C.0001/input/input0
hid-multitouch: input: I2C HID v1.00 Device [hid-over-i2c 0603:6E0C] on 0-0001
N: Name="hid-over-i2c 0603:6E0C"  H: Handlers=event0  B: ABS=673800001000003   (+ 2 stylus nodes)
```

VID `0603` = Novatek; that ABS mask is a proper multitouch set. `gpio-6` (touch IRQ) went `in lo` →
`in hi`. `gpio-25` (enable) `out hi`, `gpio-5` `out hi`, `pp1800 is_enabled=1`.

**Two findings that correct the earlier story — both read off the module's own log:**

1. **The panel-side `ctp-rst` pulse is out-voted *while the touch consumer is bound*.** At the first
   load the log showed `ctp-rst set 0 -> logical=1 raw=1` — we asked for logical 0 and the line did
   not move, because the pin is **shared** and the touch consumer (ACTIVE_LOW) held it released. It
   is *conditional*, not a no-op by nature: after the rollback+reboot, when i2c-hid-of had failed to
   bind and nobody else held the line, the same module logged `ctp-rst set 0 -> logical=0 raw=0`, so
   the panel-side assert *does* move the pin when it is the only consumer. Either way the win is
   **`pp1800` + `enable` (gpio25)**; the CTP reset is owned and pulsed by i2c-hid-of during its own
   probe, so the panel driver must not rely on contending for it.
2. **`bias` (avdd gpio130 / avee gpio129) is NOT needed for the touch** — iteration 1 ran with
   `pw.bias=0` and the CTP still enumerated. Bias is only in play for the picture.

**Bug found on hardware and fixed:** `dump_line()`/`set_line()` used `gpiod_get_value()` /
`gpiod_get_raw_value()`, which `WARN_ON()` on a can-sleep chip (`drivers/gpio/gpiolib.c:3629`) — the
gpiolib-shared proxy chip is can_sleep, so every load produced ~6 backtraces. Now the `_cansleep`
variants; reload shows **`WARNINGS after reload: 0`**.

**Verification (ad-hoc, not a suite — this repo has no canonical test command):**
`bash /tmp/hermes-verify-panel-pwr.sh` → **25/0**. Covers: clean rebuild with zero compiler warnings;
vermagic == kernel A; the compatible is in the object; it registers a `mipi_dsi_driver`; all 5 params
exported; object contains **no** non-cansleep gpiod getter (the regression test for the bug above);
`deploy-module.sh` parses; the chunked transfer reassembles **byte-for-byte**; a 1-char base64
mutation changes the hash (so the sha guard is not vacuous); the device is running exactly this build
(`5314c60507096b32`); WARNINGs 0; and it re-confirms the shared-pin signature above. It also caught
**two bugs in itself** (it counted 6 lines instead of 3 `N: Name=` nodes, and it contained a sha-vs-
itself tautology) — recorded here so the pattern is not repeated. Script deliberately left at
`/tmp/hermes-verify-panel-pwr.sh`: a deleted script is unreadable evidence.

**Still unproven:** that a physical touch produces events. `/tmp/ev0.raw` (a `cat /dev/input/event0`
capture) was 0 bytes — no touch occurred during the window. Also note `failed to fetch feature 3/10`
(feature reports the device answers badly), which matches the vendor module's firmware path
(`nvt_bootloader_reset`, `novatek_ts_fw_*.bin`) and may or may not matter for basic reporting.

**Next:** (a) capture a real touch event; (b) make it survive reboot **without a flash** — copy the
`.ko` into `/lib/modules/7.2.3-dirty/extra/` and add `/etc/modules-load.d/panel_pwr.conf` (the same
trick that made `gpio-shared-proxy` deterministic); (c) the **picture**: pull the DCS init tables
(§5c) and the bias-IC protocol out of `bias_i2c.ko` (`i2c@11282000/bias_ic@3e`), then extend this
module into a real `drm_panel` (init sequence + `attach`) using `panel-novatek-nt36523.c` (§5e) as
the template.

## 5g. THE BOOT-PATH EXPERIMENT STALLED — RECOVERED, CAUSE NOT ISOLATED (2026-09-14 ~04:00–04:50)

What happened: I enabled `modules-load.d/panel_pwr.conf` + the rebind unit and rebooted from the
shell (clean `reboot`, no flash). The device re-appeared on USB and the gadget enumerated, but
ttyGS0 never answered. The user reset it into TWRP; from there (adb; **in TWRP the rootfs is at
`/data`**) I pulled the persistent journal, rolled the three artifacts back, and rebooted:
**baseline restored** — console at ~80 s, `panel module 0`, gpio-5/6/25 low, 0 CTP nodes, multi-user
active. Re-`insmod`ing the module in the running system brought touch straight back (3 CTP nodes,
`gpio-6 in hi IRQ`, `event0/1/2`).

What the journal proves (boot `0` = stalled, boot `-1` = the good 2-hour session):

* **our module was NOT hanging**: `systemd-modules-load: Inserted module 'panel_pwr_nt36523b'`, the
  entire probe sequence logged, `== done`, `Finished Load Kernel Modules`.
* boot `-1` carried the **same anomalies** and still reached multi-user:
  `dev-console.device: Job ... timed out` + `Timed out waiting for device /dev/console` +
  `Dependency failed for Serial Getty on console` at 14:40:48 → `Started Serial Getty on ttyGS0` at
  14:40:49 → `Reached target Multi-User System`. So **the console normally takes ~90 s on this
  device**, and the null-deref Oops in `kobject_uevent_env` (Comm: udevadm) happens on good boots too.
  Both were mine to misread: my first wait loop polled with a bare *read*, and a quiet console emits
  nothing — a probe must be a `send` whose echo proves the shell.
* boot `0` went silent right after that same ~89 s timeout: no getty, no multi-user.
* p26 damage grew: `error count since last fsck: 63 → 64` (inode 3057306), one journal file was
  unreadable (`adb pull`: I/O error), and TWRP's `ls /data` printed tzdata noise.

Conclusion: the stall correlates with the two new boot artifacts but is **not attributable to the
module probe**, and with a never-fsck'ed, damaged p26 in the picture the foundation is not sound
enough to bisect boot-path changes. The unit is now written to load **late** (`After=multi-user.target`)
and bound (`TimeoutStartSec=25`) so a bad probe costs a failed unit, not the console — but that is
*risk reduction*, not a diagnosis. **Order: e2fsck p26 (from TWRP, unmounted) → re-apply ONE artifact
at a time, rebooting between, probing the console with an echoing `send`.**

> **SUPERSEDED — see §5i.1.** After the fsck, the *same* late+bounded unit brought touch up at boot
> (`ctp nodes: 3`, `ext4 errors: 0`) with no stall at all. The module-load explanation above is
> **withdrawn**: a dirty filesystem whose journald/journal spool and `/var/lib/lastlog` were corrupt
> is the stronger candidate. Kept here because the mistake is instructive — the two artifacts merely
> *coincided* with a stall, and "correlates with" was written up as if it were "caused by".

## 5h. WHY THERE IS NO DESKTOP, AND THE PANEL DATA NOW DECODED (2026-09-14 ~05:00)

Symptom reported: *"the screen never displayed any desktop."* Cause, from the machine's own state:

```
/dev/dri/        -> No such file or directory      /sys/class/drm/ -> version (no card, no connector)
sddm.service     -> loaded failed failed           graphical.target -> active (reached, no greeter)
1c008000.disp_dsi0.2 -> panel_pwr_nt36523b         (our power module; no drm_panel, no attach)
```

No `drm_panel` → `mediatek-drm` never builds a card → no KMS device → sddm cannot present → no
desktop. Nothing userspace-side can change this: it is the panel driver (§5e), i.e. the picture half.
Note a desktop does **not** need panfrost to start — Hyprland can run on Mesa's software GL once a
KMS device exists; panfrost (§B of the parked GPU item) is about performance.

**Panel init sequence decoded** — new tool `docs/lab/decode-vendor-lcm-init.py` turns the vendor's
`*_init_cmd` tables into plain (DCS cmd, payload) pairs. Table entry format, read off
`panel_init_dcs_cmd` (24-byte stride, `len@+8`, `const u8 *data@+16`, `data[0]` = cmd, stop at
`len == 0`); the table lives in `.rodata` with **zeroed pointer fields filled by
`R_AARCH64_ABS64` relocations** against `.data..compoundliteral.<n>` payloads. Pitfall the first
version hit: in a relocatable object every section has `sh_addr == 0`, so "which section contains
this address" is meaningless — resolve each symbol through its **Ndx** column instead.

```
python3 docs/lab/decode-vendor-lcm-init.py work-super/panel.ko kd_hsd_init_cmd --json /tmp/kd_hsd.json
  -> 349 entries, 1047 bytes        tg_inx_init_cmd -> 339 entries, 1026 bytes
  both start: FF 20, FB 01, then per-register tuning
  kd_hsd: 0x58<-43 0x05<-f1 0xae<-a0 0x0d<-63 0x94<-c0 0x95<-09
  tg_inx:          0x05<-d9 0x06<-c0          0x0d<-23 0x94<-00 0x95<-f5
```

These are the two `nt36523b` panel-maker variants (the module also holds `nt36523n_*` tables for the
N part). Which one is in this unit is chosen at runtime by the vendor's `get_lcm_id()`; a driver can
carry both behind a module parameter rather than guessing.

**Still to obtain for the picture:** the mode/timings (not in the DT panel node — they live inside
`panel.ko`, so decode them the same way) and the bias IC protocol (`bias_i2c.ko` ← the DT node is
`i2c@11282000/bias_ic@3e`, compatible `lcm_bias`, reg 0x3e). Then extend `panel_pwr_nt36523b` into a
real `drm_panel` (prepare/enable + the decoded init sequence + `get_modes` + `attach`) on the §5e
template.

### 5h.1 Both remaining inputs decoded (2026-09-14 ~05:20)

**Mode.** The vendor module carries 120-byte mode structs next to its init tables — `kd_hsd_mode`,
`tg_inx_mode`, `nt36523n_tg_inx_mode` — read by `panel_get_modes`. Field layout (u32 clock in kHz,
then u16 hdisplay/hsync_start/hsync_end/htotal/hskew, u16 vdisplay/vsync_start/vsync_end/vtotal):

```
kd_hsd           clock 166604 kHz   1200x2000   htotal 1280  hs 1238/1242   vtotal 2176  vs 2030/2034
tg_inx           clock 168432 kHz   1200x2000   htotal 1276  hs 1240/1248   vtotal 2200  vs 2026/2027
nt36523n_tg_inx  clock 167112 kHz   1200x2000   htotal 1266  hs 1234/1242   vtotal 2200  vs 2030/2031
```

Sanity: 1280 × 2176 × ~60 Hz ≈ 167 MHz, matching the clock field — so this is a real mode, not
noise. All three variants are 1200×2000; only porches/clock differ. (The earlier "1200x1920" guess in
earlier notes was wrong: WUXGA here is 1200×2000.)

**Bias IC = TI TPS65132.** `bias_i2c.ko` exports `bias_on`/`bias_off` plus `bias_write_byte` /
`bias_read_byte`, matches `compatible = "lcm_bias"` (the DT node), carries
`bias_tps65132_settings` and `bias_sy7758_lp8556_settings`, and logs `[KE/BIAS] bias_ic_check
vendor = %d`. The node's `reg = 0x3e` is the TPS65132's **fixed** I²C address, so the identification
does not rest on the name alone. `bias_on` writes a register/value sequence through
`bias_write_byte` (write lengths 1 and 2) with `usleep_range` 5000–5001 and 6000–7000 gaps — i.e.
OUTP/OUTN set, settle, then enable. A driver must replay that to light the panel: without AVDD/AVEE
the DSI link can be perfect and the screen still stays black.

## 5i. FOUNDATION: p26 IS EXT2-STYLE, DIRTY, AND 8 MOUNTS FROM A FORCED FSCK (2026-09-14 ~05:40)

"Fix the foundation" started with the superblock read over ttyGS0 while the system was running
(`tune2fs -l /dev/mmcblk0p26`) — read-only, so nothing was risked:

```
Filesystem state:    not clean with errors        Last mounted on: /newroot
Filesystem features: ext_attr dir_index filetype sparse_super large_file
Errors behavior:     Continue        Mount count: 29        Maximum mount count: 37
Last checked: Fri Jan 1 02:08:31 2010 (i.e. never)   Inodes 3514368   Blocks 14052933
EXT4-fs error (mmcblk0p26): ext4_lookup:1787: inode #3057306: comm login: deleted inode referenced: 3057384
EXT4-fs (mmcblk0p26): error count since last fsck: 98      (was 63, then 64, earlier today)
```

Three things this settles:

1. **No journal.** The feature list has no `has_journal`, which is why TWRP showed p26 as *ext2* and
   why an unclean shutdown leaves directories dirty with no replay to fall back on. **e2fsck is the
   only repair path.**
2. **The damage is a stale directory entry**, not a lost file: inode 3057306 is a directory holding an
   entry for the deleted inode 3057384, and `comm login` shows every console login path lookup trips
   it. That is the textbook thing e2fsck fixes ("...has deleted/unused inode... Clear<y>?"), so data
   loss risk is low — but it is *not* zero, and p26 is the only Linux rootfs.
3. **It is getting worse, and there is a deadline:** error count 63 → 64 → **98**, and mount count is
   29 of a maximum of 37. Eight more mounts and the kernel forces a filesystem check at boot — on a
   filesystem whose last check claims 2010.

New tool: `docs/lab/twrp-fsck-p26.sh` (state / image / dry-run / prove-copy / repair). Guards tested
without a device: no adb device → exit 2, no image → exit 2, bad argument → usage, exit 1. The
sequence it exists to enforce, so the repair is *testable* instead of hopeful:

1. `--image` — stream p26 to the host compressed (53.6 GiB over adb, ~20-40 min; `gzip -t` verified).
2. `--dry-run` — `e2fsck -fn` on the device: see the damage list, change nothing (it refuses to run if
   TWRP still has p26 mounted at /data, exit 3).
3. `--prove-copy` — expand the image to a **sparse** file on the host (`dd conv=sparse`, ~12 GB real
   for 53.6 GiB apparent), run `e2fsck -fy` on the *copy*, re-check it clean, and mount it read-only
   to prove the tree survives.
4. `--repair` — only then `e2fsck -fy` on the device, re-check, and re-read the superblock.

Blocked on: the tablet must be in TWRP (adb is unavailable while our Linux system is running — its
gadget is serial-only, so nothing can even be pulled from it). **Needs the user:** power-hold → Vol-Down + Power.

**What was actually wrong.** Two numbers must be kept apart: the *damage* as e2fsck accounts for it
while it cannot fix anything, and the *net change* a repair converges to.

Damage, measured afterwards by running `e2fsck -fn` on the archived pre-fsck image (101,398 lines of
output; the repair run's own head had been hidden by a `tail`):

```
illegal-block reports:          85694
inode-clear prompts:             3427
block-bitmap differences:        4264   (46 of them range entries)
"Running additional passes to resolve blocks claimed by more than one inode..."
stale dirents:                      2   both /var/lib/lastlog/lastlog2.db-journal
```

Net change of the repair, from e2fsck's own summary lines on the device:

```
Illegal block #21..#26 in inode 3057370.  CLEARED.  -> Too many illegal blocks. Clear inode? yes
Entry 'lastlog2.db-journal' in /var/lib/lastlog (3057306) has deleted/unused inode 3057384. Clear? yes
Entry 'system@…journal~' in /var/log/journal/7980d9… (3057351) … Clear? yes
block bitmap -12224001 / inode bitmap -3057370 corrected; group #373 free counts fixed
-> Filesystem state: clean    181569 -> 181568 files, 2735355 -> 2735354 blocks
```

**Both are true and they are consistent**: one inode with a garbage block tree (a `*.journal~` spool
file — the very file that I/O-errored during `adb pull`) makes e2fsck emit ~85k illegal-block reports
and ~4k bitmap differences *for as long as it cannot fix them*, because it re-walks the same
corruption in its "additional passes". Once the inode is cleared and it restarts, convergence is a
net **one inode and one block**. The in-use inode count falling by exactly 1 is what rules out the
alarming reading (that 3,427 inodes were cleared): had they been, ~3,427 entries would have vanished,
and the copy proof showed identical entry counts. Both casualties are transient files; no real data
was involved.

**Correction to this checkpoint's earlier wording:** the first version of this section called the
damage "small — one block, one inode". That was the *net* figure read off the repair's converged
tail, and it understated the pre-repair accounting by ~4 orders of magnitude. The outcome claim was
never affected (clean re-check, no lost files), but the damage description was.

### 5i.1 REPAIRED, AND THE BOOT-PATH QUESTION SETTLED (2026-09-14 ~05:00–05:15)

Order actually run: `--image` (13.9 GiB gz, `gzip -t` OK, at `docs/lab/undo-kit/p26-pre-fsck.img.gz`)
→ `--dry-run` on the device → `--prove-copy` on the host → `--repair` on the device. Superblock:
volume `sunstone-root`, UUID `<uuid>`, 3514368 inodes / 14052933 blocks.

**What was actually wrong** (the device's `e2fsck -fy` output; the copy showed only the same end
state, its tail hid passes 1–2):

```
Illegal block #21..#26 in inode 3057370.  CLEARED.   -> Too many illegal blocks. Clear inode? yes
Entry 'lastlog2.db-journal' in /var/lib/lastlog (3057306) has deleted/unused inode 3057384. Clear? yes
Entry 'system@…journal~' in /var/log/journal/7980d9… (3057351) has deleted/unused inode 3057370. Clear? yes
Block bitmap -12224001 / inode bitmap -3057370 corrected; group #373 free counts fixed
-> Filesystem state: clean    181569 -> 181568 files, 2735355 -> 2735354 blocks
```

Both casualties are **transient files** damaged by an unclean shutdown: a `*.journal~` spool file
(whose inode had garbage block pointers — that is the file that I/O-errored during `adb pull`) and a
`lastlog2.db-journal`. `/var/lib/lastlog` is exactly what `login`/PAM walks, which is why every
console login printed `deleted inode referenced`. The copy proof showed **identical entry counts
before/after** (`/` 6, `/etc` 67, `/usr/bin` 1262, `/usr/lib/systemd` 65, `/usr/share` 78) — no file
was lost, no pass-3 orphan reconnection was needed.

**Boot-path question settled.** With the fs clean, `install-panel-pwr.sh` + a reboot produced:

```
console alive after ~90 s        unit: active        module: 1
gpio-25 out hi   gpio-5 out hi   gpio-6 in hi IRQ
ctp nodes: 3     input: event0 event1 event2     ext4 errors: 0
journalctl -b -u panel-pwr-rebind: Starting … Finished
```

So the late (`After=multi-user.target`) + bounded (`TimeoutStartSec=25`) unit **does** bring touch up
unattended, with no `modules-load.d` at all — and the boot did not stall. That reframes §5g: the dirty
filesystem (journald flushing to the corrupt `*.journal~`, `login` walking poisoned `/var/lib/lastlog`)
is a much better candidate for the boot-0 stall than the module load ever was. The earlier claim that
"loading a module in modules-load.d stalls early boot" should be treated as **withdrawn**, not merely
unproven, and the current design is the one to keep: no modules-load.d for this module, one late
bounded unit.

Still unproven: **physical touch events** (`/tmp/ev0.raw` has never caught a contact).

### 5h.2 THE PANEL DRIVER WORKS; THE PICTURE'S GATE MOVED TO THE LARBs (2026-09-14 ~05:45)

`panel_pwr_nt36523b` is now a real panel driver (`2026-09-14.2`): the proven power replay plus
`devm_drm_panel_alloc` + `drm_panel_add` + `devm_mipi_dsi_attach`, `get_modes` = the vendor's
1200x2000 mode, and `prepare` sending the decoded init sequence (349 kd_hsd / 339 tg_inx writes from
`panel_init_data.h`, generated by `docs/lab/gen-panel-init-h.py`), then `leden` high. New params:
`pwr`, `drm`, `seq` (0 = kd_hsd), `pw_leden`. Power defaults to on, and a **failed attach no longer
fails the probe** — the devres teardown of a failing probe drops the panel rail and takes the touch
controller with it (observed: `i2c_hid_of … incomplete report (79/768)` spam after the first attempt).

Four things had to be right, each of which the first attempt got wrong:

| symptom | cause | fix |
|---|---|---|
| `attach failed: -517` | `mtk_dsi_host_attach()` (mtk_dsi.c:998) resolves its next bridge from the host's **port 1** and defers when that node has no driver; all three SKU nodes are `status=okay` | bind `panel,ft8205_wuxga_dsi_vdo` and `panel,ili9882t_wuxga_dsi_vdo` too, as graph filler only — no gpios, no regulators, no power (`struct sku` gates it) |
| `Failed to register i2c client lcm_bias at 0x3e (-16)` | the OF core already instantiates a client for every i2c child node | `of_find_i2c_device_by_node()` instead of `i2c_new_client_device()` |
| `drm_panel_init` implicit; `drm_panel_add` void | this kernel's DRM API differs from the older shape | `devm_drm_panel_alloc(dev, struct panel_pwr, panel, &funcs, DRM_MODE_CONNECTOR_DSI)` |
| regulator WARNING in `_regulator_put` | probe teardown after the failed attach | attach failure is no longer fatal |

Result: `attached to 1c008000.disp_dsi0.2/.3/.0` for all three DSI devices. **Still no card**, and the
blocker is no longer the panel: the display's SMI/LARB components never probe —

```
mtk-smi-larb 15120000.larb: deferred probe timeout, ignoring dependency
mtk-smi-larb 15120000.larb: probe with driver mtk-smi-larb failed with error -110   (-ETIMEDOUT)
   … 15140000, 15230000, 15530000, 15630000, 16008000, 16009000, and the rest
```

This is the LARB pile-up from section 6, now the sole gate for the picture. `mediatek-drm` is bound
(aux devices `.3.auto`/`.5.auto`) and the display blocks are up (ovl, rdma, color, ccorr, aal, gamma,
merge, mutex, mtk-dsi); the SMI commons (`1400e000`, `14012000`, `1c024000`) show no driver bound.
Next: why `mtk-smi-larb` times out — check the LARB's `power-domains`/clock vs what mainline expects,
since a register access timing out usually means the block is unpowered.

Also unresolved: the bias IC does **not** ACK — `bias reg 0x03 <- 0x5b: FAILED` (needs the error code
and a check that the IC is powered; the DCS init path is independent of it).

### 5h.3 THE DRM HALF IS NOT BOOT-SAFE YET — TWO REAL BUGS, AND A BOOT THAT STALLED (2026-09-14 ~06:00)

Attaching to DSI works on a clean first load, but the drm_panel half is not ready to live at boot.
Two defects, both found by exercising reload cycles rather than by reading code:

1. **`rmmod` left a stale `drm_panel` on DRM's global list.** The next `insmod` oopsed inside the
   *DRM core* —
   `of_drm_find_panel+0x78` ← `drm_of_find_panel_or_bridge` ← `devm_drm_of_get_bridge` ←
   `mtk_dsi_host_attach` ← `devm_mipi_dsi_attach` ← `panel_pwr_probe` — i.e. the attach path walked a
   freed entry. Consequence: **repeated rmmod/insmod is unsafe until the panel lifetime is fixed**.
2. **`rmmod` warned in the regulator core** (`core.c:2674`, `WARN_ON(regulator->enable_count)`):
   the module enables pp1800 and never disables it before devres puts it. The `pw_hold` parameter
   that caused this is gone — its premise was wrong anyway, since putting VRF18 drops the rail
   regardless of what we do to the control lines. `remove()` and `unprepare()` now always power down.

3. **A boot whose unit loaded the drm-capable build never reached a console.** After installing that
   build and rebooting, the tablet re-enumerated as our gadget (`Gadget Serial v2.4 / Linux
   7.2.3-dirty with mtu3`) but ttyGS0 never answered — the same signature as the section 5g stall,
   and this time the only difference from a boot that *does* work is the drm-capable build.
   Inference, not proof: the attach path can hang the boot. (Section 5g's dirty-fs explanation still
   stands for that earlier stall; these are two different stalls.)

Consequence for the boot path: the unit now loads the module **power-only**, via
`/etc/modprobe.d/panel_pwr.conf` → `options panel_pwr_nt36523b drm=0`. That keeps the proven touch
behaviour and leaves the picture path to a deliberate manual attempt:

```
rmmod panel_pwr_nt36523b; insmod /lib/modules/7.2.3-dirty/extra/panel_pwr_nt36523b.ko drm=1
```

Before that is worth doing: fix the panel-lifetime bug, and get the display's SMI/LARBs probing
(`mtk-smi-larb -110`), because a card is still not built without them.

Also measured here (worth keeping): with the DSI pipeline down, every DCS write is rejected after
~0.5 s — 349 writes took 179 s — which is why `panel_send_init()` now gives up after 5 consecutive
failures and `init_now` sends only the first N entries if a probe-time probe is ever wanted.

**Recovered and verified (2026-09-14 ~06:00).** From TWRP over adb (`VIA=adb ROOT=/data
bash docs/lab/install-panel-pwr.sh`): module reinstalled, `options panel_pwr_nt36523b drm=0` written
to `/etc/modprobe.d/panel_pwr.conf`, stale early-load conf removed. One gap in the script showed up
here: **TWRP has no `systemctl`, so `enable` is skipped and the unit's symlink is never created** —
`ln -sf /etc/systemd/system/panel-pwr-rebind.service
/etc/systemd/system/multi-user.target.wants/panel-pwr-rebind.service` has to be done by hand (the
target path must be the one the *booted* system sees, not the `/data`-prefixed one). After a reboot:

```
console alive after ~80 s     unit: active      module: 1      drm param: 0
gpio-5 out hi   gpio-6 in hi IRQ   gpio-25 out hi        ext4 errors: 0
N: Name "hid-over-i2c 0603:6E0C" + 2 x Stylus  (3 devices — a bare `grep -c 0603` says 9:
      it also matches the P:/H: lines. Filter on "^N: Name".)
module log: panel@0 "not our SKU ... drm=0: power only" / panel@2 acquires pp1800+enable+ctp-rst
```

The three WARNING/Oops lines in the ring are all pre-existing and unrelated: the two
`of_bus_n_addr_cells`/`_size_cells` DT warnings at t=0 (swapper/0) and the `kobject_uevent_env` NULL
deref at t≈19 s (Comm: udevadm) that good boots carry as well.

### 5h.4 THE CARD'S GATE, NAMED: A DT COMPATIBLE MISMATCH IN THE OVL-ADAPTOR (2026-09-14 ~06:30)

Chasing "no card" past the panel produced three separate facts, only one of which was the panel.

**1. The card needs our attach, and that is why `drm=0` blocks it.** `component_add()` for the DSI
lives inside `mtk_dsi_host_attach()` (`mtk_dsi.c:1012`), which only runs when a panel calls
`mipi_dsi_attach()`. With the boot-safe `drm=0`, seven of the master's eight components are present
and the DSI never is — so **no card, by construction**. The picture therefore requires a `drm=1` load,
which after the §5h.3 fixes is now clean: `rmmod` + `insmod drm=1` returned rc=0, attached all three
DSI devices, and produced no oops (the `panel_added` guard was the fix — `drm_panel_remove()` on a
panel that was never added calls `list_del()` on a zeroed `list_head`, which is what corrupted DRM's
panel list).

**2. The DRM master's own component list is complete.** `mediatek-drm.3.auto` matches eight nodes —
`disp_ovl`, `disp_rdma`, `disp_color`, `disp_ccorr`, `disp_aal`, `disp_gamma`, `disp_dsi0`,
`disp_vpp_merge5` — and **every one has a bound driver**. So the master's own matches are not the
blocker. `.5.auto` matches only `disp_vpp_merge5`.

**3. The actual blocker: the ovl-adaptor does not recognise our DT's nodes.**
`mediatek-disp-ovl-adaptor.6.auto` logs

```
Skipping unknown component /disp_vpp_merge0@1c014000
Skipping unknown component /disp_vpp_merge5@1c110000
```

because its accepted set (`mtk_disp_ovl_adaptor.c:487`) is exactly

```
mediatek,mt8188-disp-padding
mediatek,mt8195-disp-ethdr
mediatek,mt8195-disp-merge
mediatek,mt8195-vdo1-rdma
```

while the vendor DT declares `mediatek,mt8188-disp-ethdr` (`disp_ethdr@1c114000`) and
`mediatek,mt8188-disp-merge` (`disp_vpp_merge0@1c014000`, `disp_vpp_merge5@1c110000`). Unmatched →
skipped → the adaptor's component set never completes → the master never binds → no card, with no
error message anywhere. The LARB `-110` failures (§5h.2) are real but are **not** what the card is
waiting on.

**Fix, cheapest first.** These drivers are **built into the kernel, not modules**
(`/lib/modules/7.2.3-dirty/kernel/drivers/gpu/drm/mediatek/` is empty), so patching the table means a
kernel rebuild + a p20 flash. The cheaper and more reversible change is a **p10 dtbo** edit: add the
`mt8195` compatible *ahead of* the existing one on those three nodes —

```
disp_ethdr@1c114000      compatible = "mediatek,mt8195-disp-ethdr", "mediatek,mt8188-disp-ethdr"
disp_vpp_merge0@1c014000 compatible = "mediatek,mt8195-disp-merge", "mediatek,mt8188-disp-merge"
disp_vpp_merge5@1c110000 compatible = "mediatek,mt8195-disp-merge", "mediatek,mt8188-disp-merge"
```

Listing both keeps every other driver matching, and the adaptor scans the whole property. p10 is
already the DT we flash (`docs/lab/mk-p10-touch-dt.sh`, attempts in `docs/lab/dtb/work/`), and its
rollback is `PART=dtbo IMG=$PWD/docs/lab/undo-kit/dtbo.img` (device copy `fa904a75…`). Also worth
noting: no padding node exists in this DT, which the adaptor's table also lists — if the merge/ethdr
fix is not sufficient, that absence is the next suspect.

### 5h.5 THE PANEL LIFETIME FIX, VERIFIED — AND WHY A SHELL `reboot` MUST BE AVOIDED (2026-09-14 ~06:45)

**The fix.** The intermittent DRM-core oops was a panel *lifetime* bug, not a guard problem. The panel
is allocated with `devm_drm_panel_alloc()`, and hand-managing the registry (`drm_panel_add()` +
`drm_panel_remove()`) left a window where the panel sat on DRM's global list after its devm memory had
been freed — so the next load's `of_drm_find_panel()` (reached via `mtk_dsi_host_attach()`) walked a
freed entry. This kernel provides **`devm_drm_panel_add()`** for exactly this pattern, so the driver
now uses it and all three hand-written `drm_panel_remove()` calls are gone (including the one in the
non-fatal attach-failure path). The object now references `devm_drm_panel_add` and no longer references
`drm_panel_add`/`drm_panel_remove` at all.

**How it was verified — and the first claim that was wrong.** A single clean reload cycle is not
evidence: the fault is intermittent. The first version of the regression test ran one cycle, passed,
and I called it fixed; running **two** cycles then failed (oops, panel lost power). With the devm fix
in place, two consecutive cycles pass:

```
cycle 1: rc=0  oops: 0  module: 1  sku: 3  touch: 3  gpio-25 out hi
cycle 2: rc=0  oops: 0  module: 1  sku: 3  touch: 3  gpio-25 out hi
```

`/tmp/hermes-verify-panel-driver.sh` now runs 55 checks, 0 failures, and stamps the sha256 of the
driver, the generated header and the `.ko` in its result line (`driver.c=d223ac49d4da061e`,
`header=edb9637973246816`, `ko=77bb0e7e165af3f4`) so a result cannot be reused for a different
revision. Two harness bugs were found and fixed while doing this: the test needed to re-transfer the
module (a reboot wipes `/tmp`), and two checks matched `drm_panel_add` as a substring of
`devm_drm_panel_add`.

**A shell `reboot` is not a working reboot on this device.** Three times this session, `reboot` from
the running system left the tablet unreachable: the gadget still enumerated as our kernel A
(`Gadget Serial v2.4 / Linux 7.2.3-dirty with mtu3`) but ttyGS0 never answered — 320 s of silence.
The symptom fits a hang **during shutdown**, not at boot: systemd stops the getty early in shutdown,
so the console dies while the USB gadget from the old session is still up. The discriminating evidence
is that the *same* boot configuration came back in ~120 s when started with `adb reboot` from TWRP
(the console read even captured `sunstone: found rootfs on /dev/mmcblk0p26` … `sunstone login: root`).
So: **reboot from TWRP, or power-cycle — never `reboot` from the shell.** This also means the earlier
suspicion that the drm-capable build caused the second stall was wrong; that stall was this same
shutdown hang.

## 6. PRE-EXISTING / PARKED (unchanged, but p26 is getting worse)
1. **p26 ext4 damage is accumulating** — `EXT4-fs error (device mmcblk0p26): ext4_lookup:1787:
   inode #3057306: comm login: deleted inode referenced: 3057384`, repeating on every login, and
   now `error count since last fsck: **63**`. No fsck has ever been run on it, and the 2026-09-13
   power-down was unclean. **Recommended: TWRP (p21) → ensure p26 unmounted → `e2fsck -fp`**, and
   consider a fresh dump of p26 first (only the 2026-09-10 Fire OS images exist; host has 532 GB
   free, the dump is 53.6 GiB ≈ 50 min).
2. **Kernel Oops at t≈18.3 s, every boot, kernel A** — `kobject_uevent_env+0x48` ←
   `kobject_synth_uevent` ← `uevent_store` ← `udevadm`. A plausible reason gpio-shared-proxy was
   never autoloaded (§2). Worth fixing; modules-load.d side-steps it for this module.
3. **GPU retry + panel driver** — still the gate for the DRM card and the picture
   (`CHECKPOINT-20260911-0325-resume.md` §B for the diagram; §5.3 there is the `mtk-smi-larb`
   `-110` evidence, still present in dmesg).

## 7. RESUME ORDER (rewritten 2026-09-14 ~07:00 — touch and the panel driver are DONE)

**State in one line.** Touch works and persists at boot unattended; the panel driver works (it powers
the panel, decodes the vendor init, attaches to the DSI host, binds all three SKU nodes). The
**picture** is the remaining half, and it is gated by a DT compatible mismatch in the ovl-adaptor
(§5h.4) — not by the panel, and not directly by the LARBs.

1. **The card: build a dtbo fragment (p10).** Add the `mt8195` compatible *ahead of* the `mt8188` one
   on three nodes:
   ```
   disp_ethdr@1c114000       compatible = "mediatek,mt8195-disp-ethdr", "mediatek,mt8188-disp-ethdr"
   disp_vpp_merge0@1c014000  compatible = "mediatek,mt8195-disp-merge", "mediatek,mt8188-disp-merge"
   disp_vpp_merge5@1c110000  compatible = "mediatek,mt8195-disp-merge", "mediatek,mt8188-disp-merge"
   ```
   Start from `docs/lab/mk-p10-touch-dt.sh` — it already has the pristine-sha guard, the entry-layout
   assertions, the dtc round-trip diff and the `__fixups__` registration. The new change must clear the
   same bar: **only** those compatible lines change, and entries 2 and 3 keep the touch fixes intact.
   Note the fragments are in a `/plugin/` overlay whose `target = <&label>` references resolve through
   the base tree's symbols (`merge0`, `merge5` are present; use `target-path` for ethdr if it has none).
   *Cost of being wrong:* the dtbo is what carries the working touch config, so a bad build costs touch
   (or worse) until the rollback runs.
2. **Flash it from TWRP** (never a shell reboot — see §5h.5), then test the card with a `drm=1` load:
   ```bash
   rmmod panel_pwr_nt36523b
   insmod /lib/modules/7.2.3-dirty/extra/panel_pwr_nt36523b.ko drm=1
   ls /sys/class/drm/ /dev/dri/ 2>&1
   dmesg | grep -iE "mediatek-drm|component|drm" | tail
   ```
   A `drm=1` load is **required** for a card: `component_add()` for the DSI lives inside
   `mtk_dsi_host_attach()`, which only runs when a panel calls `mipi_dsi_attach()`. Boot stays `drm=0`
   for safety, so "no card" at boot is expected and is not a fault.
3. **Carry this uncertainty honestly:** the adaptor's skip is *proven*; that it is the card's *only*
   remaining gate is **not**. The master's eight components are all bound and it never logs a bind, so if
   the card still does not appear after the flash, the next thing to read is the master's own bind path
   (`mtk_drm_probe` → `component_master_add_with_match`, `mtk_drm_drv.c:1199`) — not another DT guess.
4. **Only then does the panel's DCS init get its first chance to run** (it has never executed — §5h.5 F).
   Expect `init kd_hsd: 349 writes (1047 bytes), N failed`; with the pipeline up the writes should be
   accepted instead of each costing ~0.5 s.
5. **Touch's last unproven link:** physical events. One swipe on the glass while capturing
   `/dev/input/event0` — two minutes.
6. **Bias IC (TPS65132 @0x3e)** still NACKs (`bias reg 0x03 <- 0x5b: FAILED`). Non-fatal (the driver
   ignores it); worth one look only if the picture comes up dim or wrongly coloured.
7. **The panel verifier:** `/tmp/hermes-verify-panel-driver.sh` — 55 checks, section G runs **two**
   reload cycles (one cycle is not evidence, §5h.5), and the result line stamps the revision hashes.
   Re-transfer the module before the reload test after any reboot (its G0 section does that now).
8. **Rollback for any DT attempt** (device copy also exists, verified):
   ```bash
   PART=dtbo IMG=$PWD/docs/lab/undo-kit/dtbo.img bash docs/lab/flash-A-hybrid.sh
   # on the device: /root/backup/dtbo-p10-orig.img = fa904a75556964ca…
   ```
   p10 today holds attempt 3 (`414dbdebc3453236`) — i.e. the *pristine* dtbo plus the touch fixes, which
   is what the last two good boots ran.
9. **p26**: repaired and clean (`ext4 errors: 0`); re-run `docs/lab/twrp-fsck-p26.sh --state` from TWRP
   if the error count ever climbs again. Safety net `docs/lab/undo-kit/p26-pre-fsck.img.gz` (13.9 GiB).

## 8. TOOLING AND FACT CORRECTIONS THIS SESSION

| file | sha256 (first 16) | change |
|---|---|---|
| `docs/lab/mk-p10-touch-dt.sh` | `d85cb43b96f4075c` | `RESET_FLAG` and `SUPPLY` env knobs; supplies appended to the **existing** `mt6359_vrf18_reg` fixups line; the diff guard is now **coverage-based** (dtc renders a whole `__fixups__` list as one line, so the old hand-counted "N lines added" was re-derived wrongly every time); refuses `SUPPLY=1` with `RESET=0`; **refuses any `RESET`/`RESET_FLAG`/`SUPPLY` outside {0,1}** (that DT cell is a bitfield — 2 = `GPIO_OPEN_DRAIN` — so a stray value would change the electrical behaviour silently); attempt-1 and attempt-2 builds still reproduce **bit-for-bit** |
| `docs/lab/harness/hermes-verify-p10-touch.sh` | `ae03ec170ee1f6db` | third mode (`IMG=…/p10-touch3.img`); polarity rationale re-derived from `i2c-hid-of.c` source; proxy/`reset.gpio` module facts checked against source; pin/modalias checks use **full** fixup paths; controls added for the incoherent option set and the out-of-range flag |
| `linux/rootfs/etc/modules-load.d/gpio-shared-proxy.conf` | `92864f9ca7a8ab10` | new (repo mirror of the device fix, §2) |
| `docs/lab/touch-probe-sampler.py` | md5 `b95c4cbd7b4c0ec4c0001d05ba8c0c98` | new — samples gpio-5/gpio-6 + VRF18 in a tight loop while forcing a bind, which is how §5b proved the rail turns on and the reset releases on hardware. Ship it with `echo $(base64 -w0 docs/lab/touch-probe-sampler.py) \| base64 -d > /tmp/sample.py` over the console. |
| `docs/lab/dtb/work/p10-touch3.img` | `414dbdebc3453236` | attempt 3 (now in p10; falsified — keep for the record) |

A separate ad-hoc pass (scratch script under `/tmp`, since there is no suite here) confirmed the
builder still emits all three recorded images bit-for-bit (`246588303ecbf8ea` / `c502d0980864ec35` /
`414dbdebc3453236`), that both refusals fire with no image written, and that the rootfs conf carries
exactly one non-comment directive.

**Two inherited claims corrected with fresh measurements — keep the corrections:**

1. *"dtc silently DROPS a property whose value is `&symbol` when the symbol is unresolvable and no
   `__fixups__` entry names it."* **Wrong stage.** Measured in this overlay source (harness control
   `D5b`, re-run every time): dtc compiles it with **rc=0 and no error**, keeps the raw
   `0xffffffff`, and **auto-creates** the `__fixups__` entry naming that label. The property dies at
   **apply** time, when the applier cannot resolve the symbol — that is what the 2026-09-13 session
   observed in the live tree. Consequence that still drives the builder: a **numeric** `0xFFFFFFFF`
   placeholder gets **no** auto-created entry, so the builder must append those paths itself (and it
   asserts each symbol's fixups line exists, so it can never invent one).
2. *"the framework special-cases `reset-gpios` so a driver requesting `reset` on the shared proxy
   gets the line; the blocker is the shared-GPIO claim."* Mostly right, but incomplete — the
   missing half was the **module** (§2), and `reset.gpio.N` is a different subsystem's device (§2).

## 9. GUARDRAILS (unchanged, still binding)

* Never write p3/p4 (TEE), p5 (metadata), lk/preloader. Never write a rootfs into p25 (super).
* Device writes go through fastboot/TWRP — not `dd` to raw block devices.
* Fire OS restore order if ever needed: raw p26 first (TWRP), then `boot.img`.
* Console hygiene: **bounded** reads, **one** reader on ttyGS0 at a time.
* **Reboot discipline — CORRECTED 2026-09-14, do not skip.** Do **not** `reboot` from the shell and do
  **not** use `sysrq-trigger`. Three times this session a shell reboot left the tablet unreachable: the
  gadget still enumerated as our kernel but ttyGS0 never answered (320 s of silence) because systemd
  stops the getty early in shutdown and the hang happens *there*, not at boot. Reboot from TWRP with
  `adb reboot`, or power-cycle. Control: the identical boot configuration came up in ~120 s that way
  (§5h.5). The old advice in this file — `sync; echo b > /proc/sysrq-trigger` — was wrong and cost
  three recovery cycles.
* Builders must fail loudly — never "fix" a refusal by loosening an assertion.
* **Not attempted deliberately:** writing the Android BCB (p1 offset 0) to reach fastboot by
  software. Documented as possible, unverified on this unit, recoverable only from the 1 MiB head
  dump — still an explicit decision, not a convenience.
