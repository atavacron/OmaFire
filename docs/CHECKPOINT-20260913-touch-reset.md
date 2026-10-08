# CHECKPOINT — 2026-09-13 (touch: DT attempt 1 landed, root cause found, attempt 2 armed)

Resume from this file. Supersedes `CHECKPOINT-20260911-0325-resume.md` as the starting point.
That file's FIRST ACTION (the armed p22 revert) **is done** — see section 0.

## SESSION END — 2026-09-13 ~15:45, RESUME HERE

**Device: POWERED OFF on a flat battery.** `/dev/ttyACM0` and the USB gadget were already
gone when the shutdown command was sent, so the last power-down was **NOT clean** — the
p26/ext4 damage in §5.2 may have worsened. Charge the tablet before anything else.

Session closed with the flash watcher **killed** (not left running) and **attempt 2 never
flashed**. Nothing is half-written: p10 holds the attempt-1 image, p22 is pristine, p20 is
kernel A. The device is in a safe, off, recoverable state.

### RESUME ORDER (recommended — flash first, saves a boot cycle on a flat battery)

1. **Charge.** Then, if p26 matters for the session, plan the e2fsck (step 5) early.
2. **Straight to fastboot**: power-hold → **Vol-Down + Power** → Recovery menu →
   **"reboot to bootloader"**. No need to boot Linux first.
3. **Flash attempt 2** (dtbo only — p10 is the only thing that changes):
   ```bash
   cd .
   PART=dtbo IMG=$PWD/docs/lab/dtb/work/p10-touch2.img WAIT_SECS=1800 \
     bash docs/lab/flash-A-hybrid.sh      # run in background, notify_on_complete
   ```
   It flashes, reboots, proves the p26 handoff and the rootfs console by itself (`rc=0`).
4. **Check touch** on the console (one bounded read at a time):
   `cat /sys/bus/i2c/devices/0-0001/driver` · `ls /dev/input/` ·
   `dmesg | grep -iE "i2c_hid|hid-over|0-0001"` · `/proc/device-tree/i2c@11280000/nt36523n@1/reset-gpios`
   (expect a 12-byte phandle+5+0 → `00 00 00 16 00 00 00 05 00 00 00 00`).
   Success = a driver symlink, `/dev/input/eventN`, and HID registration lines in dmesg.
5. **e2fsck p26** (§5.2) — do it before long runs, and do not skip it: the last shutdown was
   unclean. Best path is TWRP (root adbd + `e2fsck`) with p26 unmounted; the initramfs
   `e2fsck` is the alternative. Nothing can dump the current p26 yet, so consider one first.
6. **If ENXIO persists** after attempt 2 → attempt 3 = supplies (§2, `vdd`/`vddl` on the touch
   node). Rollback for any DT attempt: `PART=dtbo IMG=$PWD/docs/lab/undo-kit/dtbo.img`.
7. **Parked, not touched this session**: GPU retry (its diagnosis + the `.rej` design live in
   `CHECKPOINT-20260911-0325-resume.md` §B, now with the fresh `mtk-smi-larb -110` evidence in
   §5.3), and the panel driver — still the gate for the DRM card and the picture.

### Re-deploying the console GPIO tool (it lived in the device's /tmp, now wiped)

```bash
# host: pipe the saved base64 into the device shell over the console, then use it
cd .
python3 docs/lab/acm.py send "echo $(cat docs/lab/gpio5-deployed.b64) | base64 -d > /tmp/gpio5.py" 10
# then, e.g.:  python3 /tmp/gpio5.py 0     (md5 must be 7dd2c70c42cd03edf740d58d6d260044)
```
Kept because it is the working pattern for any userspace GPIO poke over this console
(base64 → device file, no network), and it was what **disproved** the userspace-reset theory.

## 0. THE REVERT LANDED (session's first action, verified)

`PART=vendor_boot IMG=docs/lab/undo-kit/vendor_boot.img` was flashed the moment the tablet
was found sitting in fastboot (it had been left there; the 03:23 watcher had died before
landing it). Log `docs/lab/flash-A-hybrid-20260913-150002.log`:

```
flash rc=0                      p22 -> pristine 01b3daa9…
ACM GADGET UP at t=27s
sunstone: found rootfs on /dev/mmcblk0p26 / handing off — switch_root
CONFIRMED: console shell reports /dev/mmcblk0p26 mounted   (x, ~100 s after handoff)
DONE rc=0
```

So the device is back on the last-good state: kernel A-patched in p20, **stock DT in p22**,
Arch+Omarchy on p26. Device state now:

| item | state |
|---|---|
| p20 (boot) | `linux/boot-A-patched.img` `51c4314667ff79dc` — untouched all session |
| p21 (recovery) | TWRP, untouched |
| p22 (vendor_boot) | **pristine** `01b3daa945e75e3d…` (revert landed) |
| p10 (dtbo) | **attempt 1 image** `246588303ecbf8ea…` (see §2); pristine `fa904a75556964ca…` safe in undo-kit |
| p26 | Arch Linux ARM + Omarchy rootfs — **has ext4 damage, see §5** |
| p3/p4/p5/p25 | never touched |

On p26: `/root/backup/dtbo-p10-orig.img` = `fa904a75556964ca…` — re-verified this session,
matches undo-kit, so p10 is restorable from the device itself.

## 1. BASELINE (pre-change, fresh evidence)

Captured over the ACM console before any p10 write:

```
live DT  /proc/device-tree/i2c@11280000/nt36523n@1/compatible = "i2c-hid-of-nvt-ts"
/sys/bus/i2c/devices/0-0001 present, nothing bound, /dev/input/ DOES NOT EXIST
modules already loaded by the rootfs display-init service:
    hid_multitouch i2c_hid_of i2c_hid panel_novatek_nt36523 backlight fuse
i2c07 buses all up: /dev/i2c-0 … /dev/i2c-6 (the i2c fix from 2026-09-11 holds)
```

## 2. TOUCH — attempt 1 (compatible + IRQ): DT LANDED, DRIVER MATCHED, CHIP DOESN'T ACK

Built with the new `docs/lab/mk-p10-touch-dt.sh` (edits dtbo entries 2 **and** 3), verified
with `docs/lab/harness/hermes-verify-p10-touch.sh`, flashed `PART=dtbo`, boot `rc=0`.

Two changes, both confirmed **in the live tree** after the flash:

```
compatible  = "hid-over-i2c"                                  <- was "i2c-hid-of-nvt-ts"
interrupts-extended = <0x16 0x6 0x8>                          <- read out of /proc/device-tree
```
`0x16` is exactly `pinctrl@10005000`'s phandle, so the **`__fixups__` mechanism worked**: the
overlay's `0xFFFFFFFF` placeholder was substituted with the real phandle at apply time. That
was the main structural risk in editing p10 and it is now proven on hardware.

Then:

```
dmesg: i2c_hid_of 0-0001: supply vdd  not found, using dummy regulator
       i2c_hid_of 0-0001: supply vddl not found, using dummy regulator
modalias = of:Nnt36523nT(null)Chid-over-i2c      <- matches i2c_hid_of's of_device_id
echo 0-0001 > /sys/bus/i2c/drivers/i2c_hid_of/bind   ->  rc=1, ENXIO
```

**ENXIO is the i2c "no ACK" error** — the controller never answers the HID descriptor read.
Probe is otherwise silent because the only silent return in `i2c_hid_core_probe()` is the
`-EPROBE_DEFER` branch; `devices_deferred` does **not** list 0-0001 and
`waiting_for_supplier`=0, which is what pointed at a real (ENXIO) failure rather than deferral.

### The reset line, and why it can't be poked from userspace

* gpio-5 is the CTP reset, shared with the three panel nodes' `ctp-rst-gpios`; the touch node
  only has the vendor property `novatek,reset-gpio = <&pio 5 0>` which **no mainline driver reads**.
* Live state: `gpio-5  (|shared) out hi` — driven high and never released, because the panel
  driver that normally sequences it does not exist.
* It is claimed by the kernel's **shared-GPIO framework** (`drivers/gpio/gpiolib-shared.c`,
  consumer label literally `"shared"`; `gpiod_request_commit(desc, "shared")` at line 571).
  A pin referenced by *multiple* DT consumers goes through this path. Hence
  `GPIO_V2_GET_LINE_IOCTL` on `/dev/gpiochip0` line 5 → **EBUSY** (verified with the tool
  below). Userspace simply cannot drive it while the framework holds it.
* The framework creates one auxiliary proxy per consumer (`/sys/bus/auxiliary/devices/gpiolib_shared.proxy.*`)
  and **special-cases the `reset-gpios` property name** (gpiplib-shared.c:275), so a *driver*
  requesting con_id "reset" does get the line. That is attempt 2.

### ATTEMPT 2 — built and verified, NOT YET FLASHED

`docs/lab/dtb/work/p10-touch2.img` sha `c502d0980864ec35978350ae1b0db98e5757ec7c12680eaa7b8ee1073c09956e`

```
reset-gpios = <&pio 5 GPIO_ACTIVE_HIGH>;      (+ its __fixups__ entry)
```
**Why ACTIVE_HIGH and not ACTIVE_LOW:** `i2c_hid_of_power_up()` drives the line to *logical 0*.
With ACTIVE_HIGH that is physically LOW — a change from the failing state. With ACTIVE_LOW it
would be physically HIGH, i.e. leave the pin exactly where it already is. Flag 0 also matches
the vendor's own `novatek,reset-gpio = <&pio 5 0>`.

Flash it with:

```bash
PART=dtbo IMG=$PWD/docs/lab/dtb/work/p10-touch2.img WAIT_SECS=1800 bash docs/lab/flash-A-hybrid.sh
```

A 30-minute watcher was armed at 15:39 and **timed out at 16:09** (the tablet stayed in the
rootfs; it needs the human button dance: power-hold → Vol-Down+Power → Recovery → "reboot to
bootloader"). The second watcher was then **killed** and the tablet **powered down on a flat
battery at ~15:45 — see the SESSION END block at the top of this file for the resume order.**
Attempt 2 has still never been flashed.

### If attempt 2 still returns ENXIO — prepared attempt 3

Then the reset is not the only blocker and the next suspect is **power**: the touch node
references no supply at all, while the panel nodes reference `pp1800-supply` (a 1.8 V rail the
absent panel driver would enable). Attempt 3 = add `vdd-supply` / `vddl-supply` (i2c-hid-of
requests exactly those two names) pointing at the same rail — another one-line DT change on
the same flash path. Check `/sys/kernel/debug/regulator/regulator_summary` first
(VIO18/VCN18 are 1800 mV; `use 0` on most rails).

## 3. TOOLING BUILT THIS SESSION

| file | purpose | state |
|---|---|---|
| `docs/lab/mk-p10-touch-dt.sh` | rebuild p10 (dtbo) with the touch DT fixes. `RESET=1` default adds `reset-gpios`; `RESET=0` builds attempt 1. Table-driven edits + `__fixups__` registration + round-trip tree diff, all fail-loud. An **off-by-8 in the AVB footer read** and three other builder bugs were found and fixed by the harness. | ✅ |
| `docs/lab/harness/hermes-verify-p10-touch.sh` | independent re-derivation + mutation controls. **attempt 2: 90/0, attempt 1: 82/0.** Includes a control proving `RESET=0` rebuilds attempt 1 *bit-for-bit*. | ✅ |
| `docs/lab/gpio5-deployed.py` | the GPIO tool shipped to the device over the console (base64, md5 `7dd2c70c42cd03edf740d58d6d260044`, 818 B, lives at `/tmp/gpio5.py` there). Takes gpiochip0 line 5 as a raw output, drives a level, force-binds i2c-hid while holding it. Blocked by the shared-GPIO claim (EBUSY) — kept because it is the working pattern for any future userspace GPIO poke over the console. | ✅ |
| `docs/lab/dtb/work/p10-touch.img` | attempt 1 image `246588303ecbf8ea…` (currently IN p10) | ✅ |
| `docs/lab/dtb/work/p10-touch2.img` | attempt 2 image `c502d0980864ec35…` | ✅ |

### p10 (dtbo) layout, measured — same pattern as p22 but a DIFFERENT table

```
header 32 B : magic 0xd7b7ab1e, header_size 32, entry_size 32, count 4, entries_offset 32,
              page_size 2048, version 0
entries     : 4 x 32 B at offset 32
dtbs        : contiguous from offset 160, NO page alignment
              0: off 160     size 128,325      2: off 257,706 size 127,710  <- touch SKUs
              1: off 128,485 size 129,221      3: off 385,416 size 127,858  <- touch SKUs
then        : zero padding, AVB vbmeta blob @ vbmeta_offset 516,096, 64 B AVBf footer last
```
AVB footer field layout used by the builder/harness: `original_image_size` at **len-52**,
`vbmeta_offset` at **len-44** (the off-by-8 that bit the harness). AVB is **not enforced** on
this unit (our own boot.img carries no AVB footer and boots), so the blob is preserved
byte-for-byte and only the size field is refreshed. Growth is bounded by the 2,518 B of slack
before the vbmeta blob at `new_total = 513,578`.

## 4. WHAT THE DT WORK TAUGHT (reusable)

* The decomposable p10 pattern works: extract entry → `dtc -I dtb -O dts` → edit text →
  `dtc -I dts -O dtb` → splice back with the table + AVB fixups. Entries 0/1 and the whole
  tail stay byte-identical (asserted).
* **dtc silently DROPS a property whose value is `&symbol` when that symbol is unresolvable**
  and no `__fixups__` entry names it — the whole property disappears from the compiled blob
  with rc=0. Writing the overlay phandle **placeholder `0xFFFFFFFF` numerically, plus a
  matching `__fixups__` entry**, round-trips intact. This cost three debug cycles to find.
* dtc re-emits cells padded (`0x6` → `0x06`) and renders fixup-backed cells as `&symbol`;
  comparisons must normalise or accept both forms.
* `docs/lab/dtb/HARDWARE.md` and this file are the two sources of truth for the DT layout.

## 5. PRE-EXISTING DEFECTS OBSERVED (not caused by this session's changes)

1. **Kernel Oops at t≈18.3 s, every boot, on kernel A** — `Unable to handle kernel NULL
   pointer dereference` in `kobject_uevent_env+0x48` from `kobject_synth_uevent` ←
   `uevent_store` ← `udevadm` writing a synthetic uevent during coldplug. 3 warn/oops sites
   per boot. Pre-existing (present on the pre-change boot too). Taints the kernel and kills
   that `udevadm`, so module autoload ordering is not fully trustworthy — worth fixing before
   chasing subtler bring-up failures.
2. **ext4 damage on p26** — `EXT4-fs error (device mmcblk0p26): ext4_lookup:1787: inode
   #3057306: comm login: deleted inode referenced: 3057384`, repeated during login. Almost
   certainly fallout from the 2026-09-11 hang boot (GPU DT) that was killed mid-write. The
   rootfs still works but this should be repaired with `e2fsck -fp` from the initramfs or TWRP
   before it gets worse — and there is **no dump of the current p26**, only the Fire OS data
   images in `backup/sunstone-20260910/`.
3. **`mtk-smi-larb` -110 timeouts** at t≈27.9 s for 15120000/15140000/15230000/15530000/
   15630000/16008000.larb, plus many `deferred probe pending` LARBs. Directly relevant to the
   parked GPU retry (the `.rej` diagnosis in `CHECKPOINT-20260911-0325-resume.md` §B says the
   MFG4 power domain times out) — the SMI/LARB side of the GPU must be part of that work.

## 6. NEXT STEPS, IN RECOMMENDED ORDER

1. **Flash attempt 2** (needs fastboot): `PART=dtbo IMG=…/p10-touch2.img`. Then check
   `/sys/bus/i2c/devices/0-0001/driver`, `/dev/input/`, `dmesg | grep i2c_hid`, and
   `evtest`/`/dev/input/event*`. Rollback: `docs/lab/undo-kit/dtbo.img`.
2. **If ENXIO persists** → attempt 3 = supplies (see §2).
3. **Repair p26 with e2fsck** (§5.2) before the rootfs is relied on for long runs.
4. GPU retry (§5.3 + the `.rej` design) and the **panel driver** — still the gate for the DRM
   card and the picture, and both need the kernel build path with the tree drift reconciled.

## 7. GUARDRAILS (unchanged, still binding)

* Never write p3/p4 (TEE), p5 (metadata), lk/preloader.
* `dd` to raw block devices is blocked by policy — device writes go through fastboot/TWRP.
* Fire OS restore order if ever needed: raw p26 first (TWRP), then `boot.img`.
* Console hygiene: read BOUNDED, one reader on ttyGS0 at a time, reboot via
  `sync; echo b > /proc/sysrq-trigger`.
* Builders must fail loudly — do not "fix" a refusal by loosening an assertion.
* **Not attempted deliberately:** writing the Android BCB (`p1` offset 0) to select fastboot
  by software. It is documented as possible, but it is unverified on this unit and its only
  recovery is the 1 MiB head dump in the undo-kit, so it was left for an explicit decision.
