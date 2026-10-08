# XDA amonet-sunstone thread — what is actually a test

Parsed 2026-09-06 from Rortiz2 OP (`amonet-sunstone-v1.0.0`) through Woolium #52.
Sources read on the host (no flash):

- `https://github.com/R0rt1z2/twrp_device_amazon_sunstone` (TWRP-12.1)
- `https://github.com/R0rt1z2/kaeru` `board/amazon/board-sunstone.c`
- Local `tools/amonet-sunstone/` (already extracted)

Unlock on this unit is already done. This file is a keep/skip list, not a re-run of unlock.

## Skip (brick gate or already done)

| Thread item | Why skip |
|---|---|
| `./unlock.sh` / `unlock.bat` | Already unlocked. TWRP + kaeru `2.0.0-g0e8094e-dirty`. |
| Magisk zip/apk (bibikalka #4, Michajin #5) | Writes `boot`. Isolation stays recovery-only. Fire OS stays. |
| Stock firmware zip via TWRP | Not needed. Would replace Fire OS. |
| `tz.img` → `tee1_real` / `tee2_real` (downgrade) | TrustZone write. Hard no. |
| `sudo ./bootrom-step.sh` + `fastboot-step.sh` | Unbrick only. Device is not bricked. |
| `fastboot flashing unlock_critical` | Kaeru then allows `boot0` / `preloader` writes. Hard no. |
| Flash official `sunstone-kaeru.bin` for advertised `fastboot boot` | Still an `lk` flash. Hard no. |
| LineageOS | Rortiz2 #6 “I will be doing LOS” — no zip, no ETA (#10). |
| Format Data / wipe (tux #14–#20) | Android FBE, not our isolation WDT. |
| `amonet` `kernel.patch` | Host usbfs `check_ctrlrecip` bypass for BROM. Not a tablet kernel patch. |
| Rortiz2 #27 firmware reflash (`tee*` / `mcupm` / `spmfw` / `sspm` / `dpm` / `vendor_boot` / `dtbo`) | Restoration recipe for *their* broken units. Hard no on this tablet. “EXCEPT PRELOADER AND LK” still writes TEE and MCUPM. |
| `fastboot flash lk_real sunstone-kaeru.bin` (#38, from fastbootd) | LK write. Workaround for a *stuck volume key*. This unit is not in that loop. |
| `fastboot erase misc` (#38) | Would change BCB. Not needed. |
| GSI / DSU / Doze-Off LOS (#22–#52) | Amazon broke DSU (#49). Manual GSI also fails. Not a mainline console path. |
| `twrp format data` + stock `update.zip` (#27) | Wipes userdata / replaces Fire OS. |

OP “Important information” already matches our gate: do not flash LK / TEE1|2 / MCUPM / Preloader from Fire OS.

## OP kaeru command list vs this unit

XDA OP copy-pastes the generic kaeru list onto sunstone. Live `oem help` and upstream `board-sunstone.c` disagree.

| Command | This kaeru | Notes |
|---|---|---|
| `fastboot oem kaeru-version` | yes | `2.0.0-g0e8094e-dirty` |
| `fastboot oem dmesg` | yes | New LK session after WDT (`boot_mode=99`, `boot_reason=4`). Not the dead kernel. |
| `fastboot oem dmesg pl` / `all` | **yes, captured §72** | `cmd_oem_dmesg`: empty = LK; `pl` = preloader at `0x7D2C0008`; `all` = both. Files: `fastboot-oem-dmesg-{pl,lk,all}-2026-09-06-164644.txt`. |
| `fastboot boot image.img` | **no** | Not registered. Karat-only (`board-karat.c` `cmd_boot`). TWRP `BoardConfig.mk` has `TW_NO_FASTBOOT_BOOT := true`. |
| `fastboot fetch partition` | yes | `MAX_FETCH_SIZE 0x100000` (1 MiB). Read-only. We already have undo-kit dumps. |
| Volume Up at boot | yes | kaeru `KEY_VOLUME_UP` → recovery. Explains tux loop if the key is stuck. |
| `boot-recovery.sh` (`handshake2.py FACTORYM`) | host script | Forces recovery via preloader factory handshake. We already have `adb reboot recovery`. Do not treat as BROM unbrick. |

Protected-by-kaeru flash list is only `boot0` / `preloader` / `singlebootloader` until `unlock_critical`. **`lk` and `tee*` are not protected.** That is why a homemade kaeru flash is possible and forbidden.

## TWRP device tree (Amazon 5.10 recovery — working USB/MMC/glass)

`BoardConfig.mk` extras we do **not** put on the isolation Image today:

```
bootopt=64S3,32N2,64N2
androidboot.selinux=permissive
enforcing=0
printk.devkmsg=on
panic=0
sysctl.kernel.panic_on_oops=0
```

`panic=0` only stops a software reboot-on-panic. TOPRGU still needs pets. Cheap to add on the next recovery pack; not a substitute for UART.

USB (`recovery/root/init.recovery.usb.rc`):

- `sys.usb.controller` = `112b1000.usb` (mtu3)
- configfs gadget, `idProduct 0x4EE2` → host `18d1:4ee2` (matches live TWRP)
- `wait /sys/class/udc/112b1000.usb 15`

That wait is **userspace after the UDC exists**. TWRP `TW_EXCLUDE_DEFAULT_USB_INIT := true` because default Android USB init is wrong here. It does not create `112b1000.usb` if mainline mtu3 never probes. Isolation still dies on kernel bind (`phy_get` / no UDC), not on this rc.

MMC (`recovery.fstab`): cache is ext4 at `/dev/block/platform/bootdevice/by-name/cache` (our `mmcblk0p24` / `179:24`). Userdata is FBE `aes-256-xts` — tux “Unable to decrypt FBE device” is that, not WDT.

TWRP `prebuilts/Image.gz` is Amazon **5.10**. That kernel already talks MMC, USB, NT36523B, Novatek HID on this board. Mainline 7.2.3 does not.

## Posts #21–#52 + attached logs

Copies: `docs/lab/xda-bibikalka-mmc.log` (bibikalka #4/#32, **his** Sandisk), `docs/lab/xda-woolium-gsi-logcat.txt` (Woolium #42, labelled GSI, is actually **TWRP/recovery** logcat).

### mmc.log (not this unit)

Sandisk `RC30B007`, eMMC 5.1, `CARD_TYPE 0x57` (HS400 200 MHz 1.8 V + strobe), CMDQ depth 32 **enabled**, boot partition 1 enabled (`PARTITION_CONFIG 0x48`). Life A=`0x04` B=`0x05` Pre-EOL=`0x01` (worn but not dying). tux’s later dump was A/B=`0x01` (new). Isolation MMC failure is probe (clk/pinctrl), not worn flash. Optional TWRP read on **this** unit: `mmc extcsd read /dev/block/mmcblk0` — EXT_CSD only, no write.

### Woolium logcat (Amazon 5.10 recovery after a GSI mess)

Not a GSI boot. `scontext=u:r:recovery:s0`, `configfs-gadget`, `Functionfs`. Useful Amazon-kernel facts (this unit’s Fire OS `dmesg-2026-09-05.txt` already matches the healthy case):

| Line | Meaning |
|---|---|
| `mdump-reserve-memory: 0x7d2c0000–0x7d300000` | Same 256 KiB buffer kaeru `oem dmesg pl` dumps. |
| `Warning: unable to open an initial console.` | Also on **working** Fire OS. `console=tty0` in vendor_boot; UART is not the Amazon console. |
| `mtk-msdc 11240000.mmc` cmd8/55 `-110` | SD slot empty. eMMC is `11230000`; `mmcblk0p5` is referenced, so eMMC **did** bind. |
| `husb311_usb_type_c 4-004e: read chip ID fail(-6)` | I2C Type-C died on *his* recovery after GSI. Our Fire OS: `vid=0x2e99 pid=0x0311`. |
| `configfs-gadget 112b1000.usb: failed to start g1: -19` | UDC **exists** (`112b1000.usb`). Gadget start is ENODEV — second problem. Our isolation never creates the UDC. |
| `Cannot find disp pinctrl!` | TWRP glass still works. Missing pinctrl ≠ black panel. |

Fire OS on this unit already shows `mtu3 112b1000.usb`: `IP version 0x1006(U2 IP)`, `is_u3_dr: 0`, `max_speed: high-speed`. ssusb0 is USB2-only. Mainline still has to bind that UDC; gadget `-19` is not our current failure.

### Other thread facts (already true here)

- TWRP needs a matching `vendor_boot` (#25). Do not flash it.
- `tee1`/`tee2` from **fastbootd** report partition size 0 and `Value too large` (#29–#31). Need kaeru bootloader — and we still do not flash tee.
- Volume-Up stuck → kaeru always takes recovery (#35–#45). This unit is not in that loop. Do not flash `lk_real` to work around it.
- A-only, `slot-count` 0 (#52). Header v3, no A/B slots. Matches our packs.

## Tests that may help (none run from this parse)

Keep isolation **recovery-only**, restore TWRP, Fire OS on `boot`. Confirm with the user before any of these.

1. **Host, no Image change:** ~~`adb reboot bootloader` then `fastboot oem dmesg pl` / `all`.~~ **Done §72.** After isolation WDT the PL dump is a *new* session; still cheaper than `oem mem read`. Do not dump `0x42C89B10`.
2. **Next isolation extras only:** ~~TWRP `panic=0 printk.devkmsg=on`.~~ **Done §73.** Kaeru still **95s**. Not a panic-reboot.
3. **Control experiment (recovery-only):** ~~TWRP Amazon 5.10 + stock ramdisk.~~ **Done §74.** Fire OS bounce at **57s**, not kaeru. TWRP kernel ≠ stock recovery kernel. No `1949:06bb`.
4. **N-count pending-list** (already proposed after §69): still the next *mainline* isolation if we stay on 7.2.3. Do not combine with (3).
5. **Optional TWRP read:** `mmc extcsd read /dev/block/mmcblk0` on this serial (health only). Do not use bibikalka’s log as ours.

Do not swallow remaining `-EPROBE_DEFER` until N-count shows the pending list is non-empty.

UART `ttyS0` @ `11001100` (1.8 V, pads unknown) remains the console gate.
