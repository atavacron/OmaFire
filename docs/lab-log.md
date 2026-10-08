# Fire Max 11 (sunstone) — lab log

**Resume:** `docs/CHECKPOINT.md` (2026-09-08 23:06).

Working notes for a later article: how we unlocked this tablet without eating an OTA that could patch temp-root. Not a polished how-to yet. Dates are local (oldhost, 2026-09-05).

**v1 goal:** safe unlock + undo kit. Fire OS stays. No Magisk, no Linux kernel, no Omarchy ISO.

**Device (this unit)**

| Field | Value |
|---|---|
| Product | Amazon Fire Max 11 (2023) |
| Codename / model | `sunstone` / `KFSNWI` |
| Serial | `SUNSTONE-SERIAL` |
| SoC | MediaTek MT8188 (`ro.boot.hardware=mt8188`) |
| RAM (kernel) | ~3.8 GiB `MemTotal` (4 GB SKU) |
| USB (MTP, pre-debug) | `1949:06b1` Lab126 KFSNWI, config `mtp` |
| USB (ADB, Fire OS) | `1949:06b8` Lab126 KFSNWI |
| USB (kaeru fastboot) | `1949:06b0` Lab126 Android |
| USB (TWRP) | `18d1:4ee2` Amazon Fire Max 11 / Google MTP+debug |
| Host bus | USB 3-7, Bus 003 |

**Firmware at ADB-up (after factory reset, OTA skipped)**

| Field | Value |
|---|---|
| Fire OS | **8.3.3.5** (`Fire OS 8.3.3.5 (RS8335/2972)`) |
| Build | `RS8335.2972N` |
| Incremental | `0027716721796` |
| Fingerprint | `Amazon/sunstone/sunstone:11/RS8335.2972N/0027716721796:user/amz-p,release-keys` |
| Android / SDK | 11 / 30 |
| Security patch | 2025-04-01 |
| Kernel | `5.10.43-android12-9-g7ec28efd738a` |
| Bootloader | **locked** (`ro.boot.flash.locked=1`, `verifiedbootstate=green`) |
| Wi-Fi / airplane | both `0` (Wi-Fi off) |

GhostLock-5.10 lists 8.3.3.5 / `RS8335.2972N` / `0027716721796` / `-g7ec28efd738a` as supported. Newest listed as of this log: 8.3.3.8. **Do not take an OTA past the table.**

Sources (do not re-host exploits; link the authors):

- Temp root: https://xdaforums.com/t/temp-root-fire-max-11-2023-sunstone.4798590/
- Unlock / TWRP / kaeru: https://xdaforums.com/t/unlock-root-twrp-unbrick-fire-max-11-2023-sunstone.4800303/
- GhostLock README: https://github.com/R0rt1z2/GhostLock-5.10
- Stock zips: https://github.com/fireos-archive/fireos-archive (Fire Max 11 13th gen)

---

## What we already did

### 1. Identify the tablet on USB

PC saw `1949:06b1` Amazon / Lab126 `KFSNWI`, serial `SUNSTONE-SERIAL`, MTP only. `adb devices` empty. `mtp-detect` saw the VID/PID then `PTP_ERROR_IO` (screen locked).

### 2. PIN unknown → recovery factory reset

Settings reset needs the PIN. From power-off:

1. Hold Power ~40s if needed until fully off.
2. Hold **Power + Volume Down** until Amazon logo, release.
3. Android Recovery: Volume moves, Power selects.
4. **wipe data/factory reset** → confirm → **reboot system now**.

If Volume Down just boots Fire OS, try Power + Volume Up. This unit’s working combo was Volume Down (first wipe succeeded).

**Side effect:** factory reset re-enables Amazon OTA packages. GhostLock’s OTA disable does not survive a wipe.

### 3. Abort setup OTA

After wipe, Fire OS tried to download new firmware. That is the patch window. Powered the tablet off before it rebooted into the update.

On next boot, **skipped Wi-Fi / skipped setup** so it could not resume the download:

1. Language → continue.
2. Wi-Fi list: tap any network.
3. Password screen: **Cancel**.
4. **Skip Setup** → Skip again.
5. Land on Fire home **without** Amazon login and **without** the installer.

Wi-Fi stayed off (`wifi_on=0`).

### 4. Developer options + USB debugging

No internet required:

Settings → Device Options → About Fire Tablet → tap **Serial Number** 7 times → back → Developer Options → **USB debugging** (and related ADB options) on.

USB PID changed `06b1` (MTP) → `06b8` (ADB).

### 5. Host udev (this PC, Ubuntu)

Stock `51-android.rules` has some Amazon product IDs, **not** `06b8`. Device node was `root:root` `0664`. `adb devices` showed:

`SUNSTONE-SERIAL  no permissions (missing udev rules? user is in the plugdev group)`

RSA prompt does **not** appear in this state. The PC never opened the gadget.

Installed `/etc/udev/rules.d/51-amazon-adb.rules`:

```
SUBSYSTEM=="usb", ATTR{idVendor}=="1949", MODE="0664", GROUP="plugdev", TAG+="uaccess"
```

Then: `udevadm control --reload-rules`, `udevadm trigger`, `adb kill-server`, `adb start-server`. User is in `plugdev`. Toggle USB debugging; unplug/replug if needed.

### 6. RSA authorization

After udev, Fire OS showed **Allow USB debugging?** User accepted. Then:

```
SUNSTONE-SERIAL    device usb:3-7 product:sunstone model:KFSNWI device:sunstone
```

Pulled `docs/lab/getprop-2026-09-05.txt` and `docs/lab/by-name-2026-09-05.txt`.

### Partition map (names only, no dumps yet)

eMMC GPT as seen from unprivileged `ls /dev/block/by-name`:

| Name | Block |
|---|---|
| misc | mmcblk0p1 |
| **lk** | mmcblk0p2 |
| **tee1** | mmcblk0p3 |
| **tee2** | mmcblk0p4 |
| metadata | mmcblk0p5 |
| boot_para | mmcblk0p6 |
| nvcfg | mmcblk0p7 |
| spmfw | mmcblk0p8 |
| sspm | mmcblk0p9 |
| dtbo | mmcblk0p10 |
| apusys | mmcblk0p11 |
| dpm | mmcblk0p12 |
| **mcupm** | mmcblk0p13 |
| cam_vpu1 / cam_vpu2 | p14 / p15 |
| nvdata_persist | p16 |
| misc_ext | p17 |
| expdb | p18 |
| reserved | p19 |
| **boot** | mmcblk0p20 |
| **recovery** | mmcblk0p21 |
| vendor_boot | mmcblk0p22 |
| vbmeta | mmcblk0p23 |
| cache | p24 |
| super | p25 |
| userdata | p26 |

Also `mmcblk0boot0` / `mmcblk0boot1` (preloader territory). **Never flash lk / tee* / mcupm / preloader except Rortiz2 unlock or his unbrick scripts.**

---

## 7. Temp root (GhostLock-5.10 v1.0.3) — 2026-09-05 11:18

Built from https://github.com/R0rt1z2/GhostLock-5.10 (commit cloned same day) with Android NDK r29. Preload SHA-256:

`e9016d8cb97af3cf86ed3a0cdf0a4d9e0f007559e2734d8dbc051060eb87fc39  build/sunstone/bin/preload`

Did **not** use interactive `root.sh` (`exec adb shell -t su`). Used `tools/ghostlock-temp-root.sh`, which is the same reboot/push/wait loop and exits on `ghostlock.proof`.

Attempt 1 of 8 succeeded (~90s including reboot). Log matched **Fire OS 8.3.3.5 (RS8335.2972N / 0027716721796)**.

OTA disable from the exploit log:

- `pm disable com.amazon.device.software.ota ok`
- `pm disable com.amazon.kindle.otter.oobe.forced.ota ok`

Confirmed disabled packages after root. `su` via `/data/local/tmp/su` → `uid=0(root)`. Wi-Fi still off.

Temp root lasts until reboot. Do not reboot until unlock is finished or you accept re-running GhostLock.

Full log: `docs/lab/ghostlock-2026-09-05.log`

## 8. Stock undo-kit dumps — 2026-09-05 11:19

Read-only `dd` of named partitions to `/data/local/tmp/undo`, then `adb pull` to `docs/lab/undo-kit/`. **No writes to lk/tee/preloader.** Checksums in `docs/lab/undo-kit/README.md` and `SHA256SUMS`.

Also dumped `vendor_boot`, `dtbo`, `vbmeta`, `mmcblk0boot0/1` (read-only), GPT primary (34 sectors), first 1 MiB of eMMC. Did not dump `userdata`. `super` dumped later from TWRP (§37).

## 9. Unlock (kaeru + TWRP) — 2026-09-05 11:24

Zip copies (identical SHA-256 `a37350c077e687dd40164aaa52508335459dfe4750a0444aba78d36772b0f0e4`):

- `~/Downloads/amonet-sunstone-v1.0.0.zip`
- `amonet-sunstone-v1.0.0.zip`

Extracted to `tools/amonet-dist/amonet`. Piped `y` into `./unlock.sh`. Device was still GhostLock-rooted. On-device log:

```
r0rt1z2 was here :)
uid = 0, euid = 0, boot mode = android
KFSNWI, Android 11 (SDK 30)
Amazon/sunstone/sunstone:11/RS8335.2972N/0027716721796:user/amz-p,release-keys
Unlocking bootloader...
ok
ok
ok
Unlock OK
Rebooting to TWRP...
```

Full log: `docs/lab/unlock-2026-09-05.log`

After reboot: `adb` shows `recovery` / `product:twrp_sunstone` / **TWRP 3.7.1_12-0**. USB gadget switched to Google `18d1:4ee2` (MTP+debug). `ro.boot.verifiedbootstate=orange`.

TWRP maps `lk`, `tee1`, `tee2` to `/dev/null` and exposes `lk_real` / `tee1_real` / `tee2_real`. That is the brick-protection. Dumped `lk_real` → `lk-kaeru.img`. `recovery` dump matches `twrp.img` from the zip (`bf83f32f13ef3cb496b0fa3d8fc2633beed59b626e002f94b82695f802786e5c`).

Host `fastboot` is not installed, so `fastboot oem` / RAM-boot was not confirmed in this sitting. Scripts `boot-fastboot.sh` / `boot-recovery.sh` are in `tools/amonet-dist/amonet/`.

## 10. Reboot TWRP → Fire OS — 2026-09-05

`adb reboot` from TWRP. Fire OS **8.3.3.5** came back (`product:sunstone` / `KFSNWI`, USB `1949:06b8`). `sys.boot_completed=1`.

| Prop | After unlock boot |
|---|---|
| `ro.boot.verifiedbootstate` | `orange` |
| `ro.boot.flash.locked` | `0` |
| `ro.boot.unlocked_kernel` | `true` |

OTA still disabled: `com.amazon.device.software.ota`, `com.amazon.kindle.otter.oobe.forced.ota`. Wi-Fi still off. Temp-root is gone (expected; `uid=2000` shell). TWRP remains on the recovery partition.

## 11. DTB extract — 2026-09-05

`tools/extract-dtbs.py` on stock `boot.img` / `dtbo.img` / `vendor_boot.img` → `docs/lab/dtb/`. `boot.img` has no FDT. Base SoC tree is in `vendor_boot`. Four DTBO overlays; this unit booted **dtbo_idx=3**.

Hardware notes: `docs/lab/dtb/HARDWARE.md`. Index: `docs/lab/dtb/INDEX.md`.

## 12. dmesg + firmware pull — 2026-09-05

`dmesg` and `/vendor/firmware` need root (SELinux hid the files from `adb pull`). GhostLock again (attempt 1). Dumped:

- `docs/lab/dmesg-2026-09-05.txt` (4747 lines)
- `docs/lab/firmware/` (338 files, ~13 MiB)

This unit: **NT36523B Innolux panel**, **Novatek I2C-HID touch** (`0603:6E0C`), **MT7902** Wi-Fi/BT. Notes: `docs/lab/firmware/README.md`. Blobs gitignored.

Temp-root is live on this boot until the next reboot.

## 13. Skeleton DTS — 2026-09-05

`linux/arch/arm64/boot/dts/mediatek/mt8188-amazon-sunstone.dts`

Includes SoC `mt8188.dtsi` + `mt6359.dtsi`, not Ciri. Live DT pulled to `docs/lab/dtb/live/base` while GhostLock was up (`model = MT8188JV/A`). Panel GPIOs and Novatek `i2c@11280000` / `0x01` taken from that tree.

## 14. Host fastboot + stock RAM-boot — 2026-09-05

Host Google platform-tools **37.0.1** is at `tools/platform-tools/fastboot` (not on PATH; no apt/sudo). USB gadget in kaeru LK fastboot is `1949:06b0`, serial `SUNSTONE-SERIAL`.

| Var | Value |
|---|---|
| `oem kaeru-version` | `kaeru v2.0.0-g0e8094e-dirty` |
| `product` | `sunstone` |
| `unlocked` | `yes` |
| `is-userspace` | `no` (LK, not fastbootd) |
| `version-bootloader` | `sunstone-bc5d1af-20240328063535-20240328070319` |
| `max-download-size` | `0x8000000` |
| `partition-size:boot` | `0x2000000` (32 MiB) |
| battery | 4372 mV |

`oem help` (saved `docs/lab/fastboot-oem-help.txt`): `prechg`, `dump-boot-args`, `relock`, `flags`, `ultraflash_en`, `ultraflash:`, `get_socid`, `off-mode-charge`, `printk-ratelimit`, `kaeru-version`, `dmesg`, `shutdown`, `poweroff`, `partitions`, `idme`, `mem`, `help`. **No `boot`.** `oem help` only lists `oem *` prefixes, so a non-oem `boot` would not appear here even if registered.

Stock RAM-boot of `docs/lab/undo-kit/boot.img` (32 MiB, ANDROID! header v3):

```
Sending 'boot.img' (32768 KB)                      OKAY [  0.800s]
Booting                                            FAILED (remote: 'unknown command')
```

`fastboot oem boot` with the same download buffer (`download_base:0x56900000`, `download_size:0x2000000`) also `unknown command`. LK dmesg:

```
[fastboot: command buf]-[boot]-[len=4]
[unknown command]*[boot]*
```

Proof file: `docs/lab/fastboot-boot-unknown.txt`. **Did not `fastboot flash boot`. Did not `oem ultraflash`. Did not `oem relock`.**

**Root cause:** this sunstone kaeru never registers `fastboot boot`. Upstream `board/amazon/board-sunstone.c` (`fastboot_init_hook`) registers `flash:`, `erase:`, `reboot`, `fetch:`, `getvar:`, `flashing unlock_critical` / `lock_critical`, `oem kaeru-version`, plus `FASTBOOT_CMD` `oem dmesg` / `shutdown` / `poweroff`. Karat (`board-karat.c`) **does** `fastboot_register("boot", cmd_boot, 1)` and walks the downloaded `boot.img` into `boot_linux()`. Sunstone has a `memory_layout_hook` that grows LK's ramdisk window to 64 MiB at `0x7C000000` (comment: larger ramdisk would land on running LK) — prep for RAM-boot, no handler. XDA OP copy-pastes the generic kaeru list (`fastboot boot image.img`) onto sunstone; this dirty build does not implement it. Stock LK still contains `cmd_boot,boot_hdr = NULL` / `continue` strings; Amazon did not export `boot` as a fastboot command.

Lab hazards this sitting:

- `fastboot getvar all | head` desyncs USB (host closes the pipe while LK is still sending INFO). Reset with `USBDEVFS_RESET` on `/dev/bus/usb/003/<dev>`.
- `oem mem read 562C001C` (upstream `CONFIG_FASTBOOT_CMDLIST_ADDRESS`) coincided with the gadget dropping. Do not treat that address as verified for `g0e8094e-dirty`. Do not poke `oem mem write`.

The tablet left fastboot and came back as Fire OS 8.3.3.5 on the **already-flashed** stock `boot` (not the download buffer). ADB `1949:06b8`, `sys.boot_completed=1`, `verifiedbootstate=orange`, `flash.locked=0`, `unlocked_kernel=true`, Wi-Fi still off. `pm list packages -d` still shows `com.amazon.device.software.ota` and `com.amazon.kindle.otter.oobe.forced.ota`. Temp-root is gone (expected).

Stock RAM-boot is **blocked** on this kaeru until **upstream** sunstone grows `cmd_boot`. We will not port/flash a homemade kaeru (hard-brick gate).

## 15. Host-only kernel build — 2026-09-05

Approved slice: kernel + DTS on the PC. Tablet stayed on Fire OS (`product:sunstone`, `boot_completed=1`). No `flash`.

| Item | Value |
|---|---|
| Kernel | Linux **7.2.3** (`UTS_RELEASE 7.2.3-dirty`; dirty = local DTS/Makefile overlay) |
| Toolchain | Docker `sunstone-kbuild` (Ubuntu 24.04, `gcc-aarch64-linux-gnu`) |
| Image | `linux/build/arch/arm64/boot/Image` — ARM64 boot executable, **49 MiB** |
| DTB | `linux/build/arch/arm64/boot/dts/mediatek/mt8188-amazon-sunstone.dtb` — 72 KiB, `compatible = "amazon,sunstone", "mediatek,mt8188"` |
| Config | `arm64 defconfig` + `linux/sunstone.config` |
| Build | `./linux/build-sunstone.sh Image` |

Spec: `docs/superpowers/specs/2026-09-05-sunstone-host-linux-design.md`. Not RAM-bootable until upstream `fastboot boot`.

## 16. Console rootfs = Arch Linux ARM — 2026-09-05

Debian minbase was started and **abandoned**. Omarchy is Arch; console base is ALARM.

| Item | Value |
|---|---|
| Tarball | `linux/dl/ArchLinuxARM-aarch64-latest.tar.gz` 791 MiB, SHA-256 `42a4eeaa038994ffd31fa173256ef2f0ef511358eeb41b9ea1f8626391b9b319` (mirror 2026-08-05) |
| Rootfs | `linux/rootfs/` 2.1 GiB, `NAME="Arch Linux ARM"`, `pacman`/`bash` are ELF aarch64 |
| Hostname | `sunstone` |
| Console | systemd `serial-getty@{ttyS0,console,ttyGS0}` autologin root |
| Firmware | vendor blobs under `rootfs/usr/lib/firmware/` |
| Initramfs | `linux/initramfs.cpio.gz` 2.4 MiB (static aarch64 busybox; ramdisk only) |
| Overlay | later: §18 Omarchy on this tree (`./linux/mkomarchy.sh`) |

Tablet still Fire OS. No flash. Rebuild: `./linux/mkrootfs.sh`.

## 17. Phosh overlay — 2026-09-05

Host-only. QEMU aarch64 chroot `pacman -S` into the ALARM tree. **405 packages**, +~2 GiB (rootfs now 4.7 GiB). Tablet still Fire OS.

| Item | Value |
|---|---|
| Shell | `phosh` 0.57.0-1 aarch64 (`phosh-session` → `phoc` + `gnome-session --session=phosh`) |
| Compositor | `phoc` 0.57.0-1 |
| Terminal | `gnome-console` / `kgx` |
| GPU userspace | `mesa` 26.2.2 (Panfrost when the kernel enables the GPU) |
| Sensors | `iio-sensor-proxy` 3.9 |
| Session | `etc/systemd/system/sunstone-phosh.service` — user `alarm`, tty1, `WantedBy=graphical.target` |
| Default target | `graphical.target` |
| Serial | `serial-getty@ttyS0` still enabled |
| Not run | `tools/omarchy-arm/install.sh` |

Rebuild: `./linux/mkphosh.sh`. Pacman sandbox disabled in this tree (`DisableSandbox`) because QEMU/Landlock cannot use user `alpm`. On a real boot, that can be turned back on.

## 18. Omarchy overlay — 2026-09-05

Host-only. Unofficial [omarchy-arm](https://github.com/alexisraitano-myffu/omarchy-arm) `arm64` @ `579f15c`, profile `generic-aarch64`, **`--skip-packages --no-aur`** after a host `pacman -Sdd` of the repo set (Hyprland vs aquamarine SONAME). Rootfs **4.7 GiB → 9.6 GiB**. Tablet still Fire OS. No flash.

| Item | Value |
|---|---|
| Marker | `linux/rootfs/etc/sunstone-omarchy-overlay` |
| Tree | `/usr/share/omarchy`, `/etc/omarchy.conf` (`OMARCHY_PATH`) |
| Compositor | `Hyprland` 0.56.1-3 aarch64 (`/usr/bin/Hyprland`) |
| Display manager | `sddm` 0.21.0-7 — enabled as `display-manager.service` |
| Terminal / browser | `foot` 1.28.0, `chromium` 152.0.7977.75 |
| User | `alarm` — `~/.local/state/omarchy/done/finalize-user` |
| Phosh | packages remain; `sunstone-phosh.service` **disabled** |
| Serial | `serial-getty@ttyS0` still enabled |
| Optional AUR | not installed (no Zig/LLVM; no `mise` / `xdg-terminal-exec` / `ufw-docker`) |

ALARM extra is inconsistent: Hyprland 0.56.1 wants `libaquamarine.so.13`; published `aquamarine` 0.15.0-2 provides `so.14`. Hyprland **will not start** until extra ships a matching pair. `hyprutils` 0.14.1 still provides `libhyprutils.so.13`.

Rebuild: `./linux/mkomarchy.sh`. `ufw` is stubbed during the privileged QEMU chroot so it cannot rewrite this machine's iptables; units are enabled afterwards with host `systemctl --root=linux/rootfs`.

## 19. Host boot.img v3 — 2026-09-05

Host-only pack. Matches stock sunstone Android **header v3** (kernel in `boot.img`, DTB in `vendor_boot`). Tablet still Fire OS. **Not flashed. Not RAM-booted** (`fastboot boot` still missing on this kaeru).

| Item | Value |
|---|---|
| Script | `./linux/mkbootimg.sh` |
| `linux/boot.img` | 17 862 656 bytes (v3, page 4096). SHA-256 `d48ddcfda1388aeda7c282d16f38b54df4ae91e474243b1a9898526f5560e752` |
| kernel | gzip `Image` 15 388 477 → 50 924 032 uncompressed (round-trip matches `linux/build/.../Image`) |
| ramdisk | `linux/initramfs.cpio.gz` 2 467 306 (busybox console) |
| `linux/vendor_boot.img` | 77 824 bytes. SHA-256 `d63376b5a051f0facec6e511e9d1ccba186e340e29c36d9a097f5254dbb839d6` |
| dtb | `mt8188-amazon-sunstone.dtb` 72 322, `compatible = "amazon,sunstone"` |
| cmdline | `bootopt=64S3,32N2,64N2 console=ttyS0,115200n8 console=tty0` |
| load addrs | copied from stock vendor_boot: kernel `0x40080000`, ramdisk `0x55000000`, dtb/tags `0x54000000` |
| os_version | `0x16000194` (11.0.0 / 2025-04, same as stock boot.img) |

Fits under the 32 MiB `boot` partition and the 64 MiB kaeru download window. `file(1)` misreads v3 as v0; the packer checks the real header.

When upstream sunstone `cmd_boot` exists, RAM-boot this `boot.img`. Karat-style v0 parsers will reject v3 (`page_size` is not in the v3 header). LK's normal `boot_linux()` still loads DTB from **eMMC `vendor_boot`** unless `cmd_boot` is taught to use the downloaded one — so first console may see the stock Amazon tree, not our skeleton DTS, until that is wired.

## 20. USB gadget DTS — 2026-09-05

Host-only. Type-C identified from vendor DT + dtbo3: `ssusb` = `usb@112b1000` = mainline `ssusb0` / `u3phy0` (USB2-only `u2port0`). `ssusb1` is pogo. Forced `dr_mode = "peripheral"` (no husb311/rt1711 TCPC). Initramfs binds configfs ACM and getty on `ttyGS0` if a UDC appears.

| Item | Value |
|---|---|
| DTS | `&ssusb0 { dr_mode = "peripheral"; maximum-speed = "high-speed"; }` + `&u3phy0 { okay }` |
| Kernel | `CONFIG_USB_MTU3_DUAL_ROLE=y`, `CONFIG_USB_CONFIGFS=y`, `CONFIG_USB_F_ACM=y` (built-in) |
| `linux/boot.img` | 17 948 672. SHA-256 `24198866246015fe3f294bb7ac8ade0da35ec07a03815aaafdc348d416f97ed5` |
| `linux/vendor_boot.img` | 77 824. SHA-256 `6c4f34b6ef7f73eed8423d1ac6bc2f14b23fcef621ea8eeb2f0886df02027bc1` |

Rebuild: `./linux/build-sunstone.sh "Image dtbs"` then `./linux/mkrootfs.sh initramfs` then `./linux/mkbootimg.sh`. Not flashed.

## 21. QEMU virt smoke — 2026-09-05

Host-only. `./linux/qemu-boot.sh`: Docker `qemu-system-aarch64 -M virt` (not MT8188) + `Image` 7.2.3 + initramfs. Banner **`sunstone initramfs — console shell`** and BusyBox ash. Does not prove USB gadget, sunstone DTS, or kaeru.

Note: first virt boot logged `g_ether: couldn't find an available UDC`. **Dropped `CONFIG_USB_ETH`** (legacy gadget that could steal `ssusb0` from configfs ACM). Rebuild #3: no `g_ether` symbol, QEMU log has no UDC steal line, initramfs banner still prints. `linux/boot.img` SHA-256 `4deb9eae632738cb1a2662164a71ed40f95c925711d0f92aacb7873a6ede837c`.

## 22. Recovery-slot Linux test — 2026-09-05

Safe path: **`fastboot flash recovery linux/boot.img` only.** Did not write `boot` / `lk` / `tee` / `preloader` / `vendor_boot`.

| Step | Result |
|---|---|
| Identity | kaeru v2.0.0-g0e8094e-dirty, `product:sunstone`, `SUNSTONE-SERIAL` |
| Flash | `Sending 'recovery' (17528 KB) OKAY` / `Writing 'recovery' OKAY` (0.57s) |
| Fallback check | `fastboot reboot` → Fire OS **8.3.3.5** `RS8335.2972N` ADB in 11s |
| Linux try | `adb reboot recovery` |
| USB after | Amazon `1949:06b8` dropped. **No** `1d6b:0104` ACM, no TWRP `18d1`, no Amazon gadget for 60s+ |

Image SHA-256 `4deb9eae…`. TWRP restored same sitting: `fastboot flash recovery docs/lab/undo-kit/recovery-twrp.img` (SHA-256 `bf83f32f…`, write OKAY). Fire OS **8.3.3.5** ADB again.

## 23. MTU3 force-peripheral recovery try — 2026-09-05

Stock vendor DTB is OTG + `usb-role-switch`; that path `get(vbus)` and waits on husb311. Patch `linux/patches/0001-mtu3-sunstone-force-ssusb0-peripheral.patch` sets `usb@112b1000` to `USB_DR_MODE_PERIPHERAL` before that. User: last recovery boot left **Amazon logo** on glass (LK splash; kernel never took the panel).

| Step | Result |
|---|---|
| Image | 7.2.3 # rebuild, `mtu3_plat.o` rebuilt, `boot.img` SHA-256 `24f1d720…` |
| Flash | `recovery` only, 17524 KB OKAY. Fire OS back in 18s |
| `adb reboot recovery` | 50s: no `1d6b:0104`, no `1949`, no `18d1` |

USB still dead. TWRP restored again (`recovery-twrp.img` `bf83f32f…`, write OKAY); Fire OS **8.3.3.5** ADB.

## 24. Splash-paint recovery try — 2026-09-05

`linux/sunstone-splash.c` (`fs_initcall`): fill LK videolfb at `0x7E020000` (~6 MiB, XRGB magenta `0x00FF00FF`) so a recovery-slot boot can show whether Linux ran without a panel driver. Flashed **recovery only** (`boot.img` SHA-256 `d23fb914…`). Fire OS back in 18s, then `adb reboot recovery`. USB: no gadget in 40s. **Look at the glass:** magenta field = kernel reached `fs_initcall`; Amazon logo unchanged = LK never left.

TWRP not on recovery until restored.

## 25. Slim Image recovery try — 2026-09-05

Dropped KVM, netfilter, NFS, BPF syscall, kallsyms-all, ikconfig, ftrace from the fragment. Uncompressed `Image` **48.7 MiB → 43.02 MiB** (stock 45.13). Packed `boot.img` 15.3 MiB, SHA-256 `905d5719…`. Recovery-only flash OKAY; Fire OS back 18s; `adb reboot recovery` 40s no USB. **Glass is the test** (magenta vs Amazon logo). TWRP not on recovery until restored.

## 26. Stock recovery control — 2026-09-05

`fastboot flash recovery docs/lab/undo-kit/recovery.img` (SHA-256 `1a56490d…`, 48 MiB, write OKAY). Fire OS back, then `adb reboot recovery`. At **14s** USB **`1949:06bb`** Lab126 KFSNWI (Fire OS was `1949:06b8`). ADB empty (stock recovery has no debug). **LK does boot the recovery slot.** Our mainline Image is the failure, not `adb reboot recovery`. TWRP restored (`recovery-twrp.img`, write OKAY); Fire OS ADB.

## 27. Isolation (1) stock kernel + our ramdisk — 2026-09-05

`linux/boot-stockkern.img`: kernel copied from stock `recovery.img`, ramdisk `initramfs.cpio.gz`, stock cmdline `bootopt=64S3,32N2,64N2 buildvariant=user`. SHA-256 `217c6493…`. Recovery-only flash OKAY. Fire OS back, `adb reboot recovery`. At **26s** USB **`1949:06b8`** + ADB Fire OS (not `06bb` recovery). LK **did not stay in recovery** with our busybox ramdisk; it bounced to `boot`. Stock recovery ramdisk is required for this slot. TWRP restored.

## 28. Isolation (2) our kernel + stock ramdisk — 2026-09-05

`linux/boot-ourkern-stockrd.img`: slim `Image.gz` + ramdisk from stock `recovery.img`. SHA-256 `d409abdf…`. Recovery-only flash OKAY. Fire OS back, `adb reboot recovery`. After 45s USB **`1949:06b0` kaeru fastboot** (not Fire OS `06b8`, not stock recovery `06bb`). `oem dmesg` saved `docs/lab/fastboot-oem-dmesg-ourkern-stockrd-2026-09-05.txt` — that log is the **fastboot LK session** (`boot_mode = 99`), not the failed kernel. WDT/reset into kaeru. TWRP restored; Fire OS ADB.

Contrast (1): stock kernel + our ramdisk bounced to Fire OS. (2): our kernel + stock ramdisk reset to fastboot. Our kernel is still not a living recovery OS.

## 29. g_serial + our kernel + stock ramdisk — 2026-09-05

`CONFIG_USB_G_SERIAL=y` built-in (`gserial_init`). Image 43.08 MiB. Packed with stock recovery ramdisk SHA-256 `4e5c6de9…`. Recovery-only. Fire OS back, `adb reboot recovery`. At **20s** USB **`1949:06b0` kaeru** again. No `0525:` / `ttyACM`. Gadget never enumerated on the host (mux/TCPC or crash before UDC). TWRP restored from that fastboot.

## 30. Mux / TCPC bind on stock DTB — 2026-09-05

Recovery-slot boots Amazon `vendor_boot` + dtbo3, not our skeleton DTS. USB2 D+/D- look hardwired to `ssusb0`; `was4780@42` is the **audio** switch (`willsemi,was4780-i2c`), not a USB mux. Vendor `mediatek,typec_mux_switch` has no mainline bind. The missing piece is the Type-C port controller: dtbo3 `husb311@4e` on **i2c4** (`compatible = "hynetek,husb311"`), no `connector` child, `interrupt-parent` but no `interrupts`, no `vbus-supply`.

Host-only Image changes (not `vendor_boot`, not `boot`):

| Change | Why |
|---|---|
| `CONFIG_TYPEC=y` `TCPM=y` `TCPCI=y` `RT1711H=y` (built-in) | Stock ramdisk has no modules |
| `tcpci_rt1711h.c` match `hynetek,husb311` | Mainline yaml treats it as an RT1711H rebrand |
| Optional `vbus`; wait TCPC ready; static CC **Rd** if no `connector` | TCPM requires a connector node; do **not** `LOOK4CONNECTION` (that starts DRP / can present Rp) |
| No-irq poll only if TCPM registered; cancel on remove | Stock node has no `interrupts` |
| `mtu3` `vusb33` optional, including `-EPROBE_DEFER` | Stock `vusb33-supply` is `mt6359_vusb_reg`; if pwrap does not bind, probe deferred forever and no UDC. LK already left VUSB on |
| Keep `usb@112b1000` force-peripheral | Stock `dr_mode = "otg"` + `usb-role-switch` still waits on a role switch |

Patches: `linux/patches/0001-mtu3-sunstone-force-ssusb0-peripheral.patch`, `linux/patches/0002-rt1711h-sunstone-husb311-force-rd.patch`. `./linux/build-sunstone.sh` applies both.

| Item | Value |
|---|---|
| Uncompressed `Image` | 45 310 464 (43.21 MiB) |
| `linux/Image.gz` | 12 920 287 |
| Pack | `linux/boot-ourkern-stockrd.img` (our kernel + **stock recovery ramdisk**, v3) |
| Size | 20 017 152 |
| SHA-256 | `672221bd8f30b4111c94150cf5da67276f48943e6c0bba63de265c2a1a06f7ed` |
| Image strings | `hynetek,husb311`, `no Type-C connector node; forcing CC Rd` |

Did not write `boot` / `lk` / `vendor_boot`. Isolation image is gitignored.

On-device, recovery-only:

| Step | Result |
|---|---|
| Flash | `Sending 'recovery' (19548 KB) OKAY` / `Writing 'recovery' OKAY` |
| Fallback | `fastboot reboot` → Fire OS ADB **18s** `1949:06b8` |
| `adb reboot recovery` | **5s** host `ttyACM0` is **not** g_serial — it is MediaTek preloader `0e8d:2000` (`cdc_acm`) on the reboot. Do not treat `ttyACM*` as success without VID `0525` / `1d6b:0104` |
| **29s** | USB **`1949:06b0` kaeru**. No `0525:`, no gadget. Same window as §29 |
| Undo | TWRP `bf83f32f…` write OKAY; Fire OS ADB 18s `1949:06b8` |

TCPC bind in this Image is not enough for the host to see a gadget before WDT. Remaining USB suspects on stock DTB: `usb2-phy0` child stays `status = "disabled"` (dtbo3 only sets `u3phy0` parent okay), so `mtu3` `phy_get` may fail; `i2c4`/`husb311` may never probe; Android recovery init on a mainline kernel still WDT-resets into kaeru even if gadget later would have worked.

USB watch: `docs/lab/usb-watch-tcpc-2026-09-05.log`.

## 31. PHY bind on stock DTB — 2026-09-05

dtbo3 **does** set `u2port0` okay (`fragment@81`, plus `mediatek,rev6 = <2>`) and `u3phy0` parent okay (`fragment@83`). Child-disabled was the wrong lead.

Stock `usb-phy0@11e30000` is `compatible = "mediatek,mt8188-tphy", "mediatek,generic-tphy-v2"`. Mainline `mt8188.dtsi` is **v3**. The tphy of_match table had no `mediatek,mt8188-tphy`, so Amazon’s node bound as **v2**. Worse: child clocks `<&topckgen 0xD6>, <&apmixedsys 0xF>`. Mainline `CLK_TOP_SSUSB_PHY_P2_REF` is **202**; `CLK_TOP_NR_CLK` is **205**. Index **214** is out of range → `clk_bulk_get_optional` returns `-EINVAL` → tphy probe fails → `of_phy_get` is `-EPROBE_DEFER` forever → no UDC.

Host-only Image changes:

| Change | Why |
|---|---|
| Match `mediatek,mt8188-tphy` as tphy **v3** | Same SoC as mainline dtsi; first compatible on Amazon’s node |
| Ignore tphy clock-get failure | Vendor clock index 214 vs mainline 0–204; LK left PHY clocks on |
| mtu3: non-defer phy_get errors → NULL | `phy_init(NULL)` is a no-op; do not block gadget |

Patch: `linux/patches/0003-tphy-sunstone-mt8188-bind.patch`. `0001` also skips a missing PHY. Did not write `vendor_boot`.

| Item | Value |
|---|---|
| Uncompressed `Image` | 45 310 464 (43.21 MiB) |
| Pack | `linux/boot-ourkern-stockrd.img` |
| Size | 20 013 056 |
| SHA-256 | `314659fa9b880b94c29f2c6cf54e67612513a881c6c075b109670267efc5beb7` |
| Image strings | `mediatek,mt8188-tphy`, `PHY clocks unavailable`, `bootloader PHY` |

On-device, recovery-only:

| Step | Result |
|---|---|
| Flash | `Sending 'recovery' (19544 KB) OKAY` / write OKAY |
| Fallback | Fire OS ADB **17s** `1949:06b8` |
| `adb reboot recovery` | **4s** preloader `0e8d:2000`; **7–13s** empty; **14s** preloader **again** (reset); **20s** **`1949:06b0` kaeru**. No `0525:` |
| Undo | TWRP `bf83f32f…` write OKAY; Fire OS ADB 17s `1949:06b8` |

Kernel window shrank vs §30 (~29s). Second preloader at 14s is a reboot, not a gadget. PHY `init`/`power_on` may have overwritten LK’s USB2 PHY. USB watch: `docs/lab/usb-watch-phy-2026-09-05.log`.

Next USB cut if wanted: bind tphy but **skip** `phy_init`/`power_on` on `usb@112b1000` (keep LK PHY), or match Amazon’s `generic-tphy-v2` instead of mainline v3.

## 32. Skip PHY init/power_on on ssusb0 — 2026-09-05

§31 bound tphy as v3 and then `phy_init`/`power_on` overwrote LK’s USB2 analog (kernel window shrank, second preloader at 14s). Keep the bind; do **not** call `phy_init` / `phy_power_on` / `phy_power_off` / `phy_exit` for `usb@112b1000`. Pogo (`ssusb1`) unchanged.

`ssusb->keep_bl_phy` in `mtu3.h` / `mtu3_plat.c`. Still in `linux/patches/0001-mtu3-sunstone-force-ssusb0-peripheral.patch`. Did not write `vendor_boot`.

| Item | Value |
|---|---|
| Pack | `linux/boot-ourkern-stockrd.img` |
| Size | 20 017 152 |
| SHA-256 | `53cea26f4d3f6e2e82386dabc20603b88788e04aa18c6456c8e4ab5c602ee77d` |
| Image string | `ssusb0: keeping bootloader USB2 PHY` |

On-device, recovery-only:

| Step | Result |
|---|---|
| Flash | `Sending 'recovery' (19548 KB) OKAY` / write OKAY |
| Fallback | Fire OS ADB **18s** `1949:06b8` |
| `adb reboot recovery` | **4s** preloader `0e8d:2000`; **7–13s** empty; **14s** preloader **again**; **20s** **`1949:06b0` kaeru**. No `0525:` |
| Undo | TWRP `bf83f32f…` write OKAY; Fire OS ADB 17s `1949:06b8` |

Same 20s two-preloader window as §31. Skipping `phy_init`/`power_on` did **not** restore the §30 ~29s window and did not produce a gadget. The 14s reset is not explained by analog PHY reprogramming alone (`ssusb_ip_sw_reset` still runs; stock recovery ramdisk still WDT). USB watch: `docs/lab/usb-watch-skip-phy-2026-09-05.log`.

## 33. ramoops / pstore — 2026-09-05

Not an app. Built into the Image (`CONFIG_PSTORE=y`, `CONFIG_PSTORE_CONSOLE=y`, `CONFIG_PSTORE_RAM=y`). Recovery still boots Amazon `vendor_boot` DTB, so the buffer is selected on the **boot.img cmdline**, not our skeleton DTS.

Reuse Amazon `aee_debug_kinfo-reserve` at **`0x5FCA0000`** (64 KiB, `no-map` in stock DT). Already reserved, fixed address, dumpable from kaeru with `oem mem read` (read only). Layout: two 16 KiB dmesg records, then 32 KiB console.

| Item | Value |
|---|---|
| Address / size | `0x5FCA0000` / `0x10000` |
| Packer | `linux/mkboot-ourkern-stockrd.sh` appends `ramoops.*` + `loglevel=8 ignore_loglevel` |
| Dump | `linux/dump-ramoops.sh` (kaeru `oem mem read`, never write) |
| Parse | `linux/parse-ramoops.py` |

Read from kaeru **before** restoring TWRP / Fire OS. Fire OS `/sys/fs/pstore` will not show this buffer (Amazon DTB has no ramoops node). AEE may see junk in that 64 KiB until Fire OS re-inits it.

On-device:

| Step | Result |
|---|---|
| Pack | `linux/boot-ourkern-stockrd.img` SHA-256 `7a826085…`, cmdline includes `ramoops.mem_address=0x5FCA0000` |
| Flash recovery | OKAY (19560 KB). Fire OS fallback 18s |
| `adb reboot recovery` | Same 20s two-preloader path to kaeru `1949:06b0`. No gadget |
| Dump | `fastboot oem mem` prints usage then USB dies. `oem mem read 0x5FCA0000 0x100` and even `mem read 40000000 16` from a **clean** kaeru session also `usb_read failed` and bounce to Fire OS. This kaeru cannot dump RAM. |
| Fire OS | `/sys/fs/pstore` empty, `/proc/last_kmsg` empty (expected) |
| Undo | TWRP `bf83f32f…` write OKAY; Fire OS ADB 17s `1949:06b8` |

The logger is in the Image; **retrieval is blocked** on this bootloader, not on pstore. Next observability cut if wanted: print kmsg onto the LK framebuffer (glass, ~7s window) or write the buffer to eMMC from the kernel. Do not keep probing `oem mem read` on this kaeru.

## 34. kmsg on LK framebuffer — 2026-09-05

Magenta splash never showed; writes were cacheable and the display engine may never have seen them. `linux/sunstone-splash.c` is now a `sunfb` console: `memremap(WC)` of `0x7E020000`, 1200-wide XRGB, 2× VGA8x8, yellow `SUNSTONE KMSG` header, printk wrap. `early_initcall` + `CON_PRINTBUFFER`. Glass is the test (not USB).

| Item | Value |
|---|---|
| Pack | `linux/boot-ourkern-stockrd.img` SHA-256 `a30aa536…` |
| Flash recovery | OKAY (19560 KB). Fire OS fallback 17s |
| Glass | First try 15:34:38; replay 15:36:34. Same USB both times. **User: logo only** (no `SUNSTONE KMSG`, no purple). |

`memremap(WC)` of System RAM returns NULL (`kernel/iomem.c`). The console never mapped the buffer, so the panel kept LK’s logo. Next: linear map + `dcache_clean_poc`.

Linear+clean Image packed SHA-256 `9f3d3703…`. Recovery-only 15:40:30, same 20s kaeru USB. TWRP restored. **User: Amazon logo, then Fire animation** (no `SUNSTONE KMSG`, no purple).

Fire animation means the stock recovery ramdisk reached userspace, so the kernel ran. LK videolfb is either not what the panel is scanning, or Android DRM/bootanim takes the overlay before our text is visible. FB kmsg is not a usable log path on this slot.

Huge-banner retry: full magenta fill + ~192px `LINUX` / `KMSG` (24× VGA8x8). No printk overlay. Packed SHA-256 `962a40f0…`. Recovery-only 15:45:00, same 20s kaeru. TWRP restored. **User: Amazon logo and Fire animation** — no magenta, no giant text.

CPU writes to LK `videolfb` `0x7E020000` are not what the panel shows. Fire animation still means the kernel + stock ramdisk reached userspace. Stop painting that buffer.

## 35. kmsg → eMMC cache — 2026-09-05

Kernel `late_initcall` retries writing printk to **`mmcblk0p24` / `cache`** (`SUNSTONE-KMSG` header + 256 KiB). Read back from **TWRP** (`dd`), not Fire OS (no root; it may fsck cache).

| Item | Value |
|---|---|
| Source | `linux/sunstone-kmsg-cache.c` |
| Pull | `linux/pull-cache-kmsg.sh` (TWRP ADB) |
| Pack | `linux/boot-ourkern-stockrd.img` SHA-256 `81694f43…` then GPT-name `71cf8cd1…` |

On-device: recovery-only 15:50:53 (hardcoded `179:24`) and 15:56:20 (`class_find_device` + GPT `volname == "cache"`). Both: TWRP `dd` 256 KiB of `/dev/block/by-name/cache` → **no `SUNSTONE-KMSG`**. Cache still Android `cache_file` labels. eMMC/GPT never showed up in the ~7s kernel window (name lookup cannot help if the disk is absent). Fire OS back after TWRP.

## 36. MMC bind (`mediatek,mt8195-mmc`) — 2026-09-05

Amazon `mmc@11230000` is **only** `compatible = "mediatek,mt8195-mmc"` (no `mt8183-mmc` fallback). Mainline `mtk-sd` of_match had no `mt8195-mmc`, so the host never probed.

Patch `linux/patches/0004-mmc-sunstone-mt8195-bind.patch`: match `mt8195-mmc` / `mt8188-mmc` as `mt8183_compat` (same as `mt8188.dtsi`); if `vmmc`/`vqmmc` `-EPROBE_DEFER` (mt6359), skip and use LK rails.

Packed SHA-256 `301de3ce…`. Recovery-only 16:01:58, same 20s kaeru. TWRP `dd` cache: **still no `SUNSTONE-KMSG`**. Compatible match was necessary but not sufficient in this window (pinctrl, card init, or death before `add_disk`). Fire OS back.

## 37. Super dump — 2026-09-05 23:21

Fire OS ADB up (`1949:06b8`) but GhostLock `/data/local/tmp/su` dead (`connect daemon: Permission denied`). `adb reboot recovery` → TWRP ADB `SUNSTONE-SERIAL` uid=0. `blockdev --getsize64` on `super` = **4187594752**. Streamed `dd if=/dev/block/by-name/super bs=4194304` via `adb exec-out` to `docs/lab/undo-kit/super.img` (~195 s, ~20 MiB/s). `dd` status leaked 89 bytes onto the stream; truncated to exact size. SHA-256 `297b7532921a0ffbaece906f9ffdc9e8e7213617c6034b28e392b3919a19ba90`. LP magic `gDla` at 4096. Rebooted to Fire OS ADB. **No writes.** `userdata` dump started from TWRP then aborted on request; partial file deleted. `userdata` is not in the undo kit.

## 38. Targeted Fire OS extract — 2026-09-05 23:27

Copied undo-kit images to `docs/lab/undo-kit-work/` (reflink; originals untouched). Output `docs/lab/sunstone-extract/`: vendor_boot DTS, dtbo3 overlay DTS, GPT, mkbootimg v3 args, `/chosen` bootargs, `vendor` from `super` via `lpunpack.py`, `/vendor/firmware` (338 files), IKCONFIG from stock kernel, panel/touch `.ko` for strings. No app/Mali/Ghidra. This unit panel remains `nt36523b` / Innolux; DCS not in DT.

## 39. vendor_boot ramdisk strings — 2026-09-05

gzip+cpio of `vendor_boot` ramdisk: 156 `.ko`. eMMC driver is `mtk-sd.ko` (matches `mediatek,mt8195-mmc`). Amazon `phy-mtk-tphy.ko` has **no** `mt8188-tphy` id; Fire OS binds DTB fallback `generic-tphy-v2`. Our patch 0003 matching `mt8188-tphy` as **v3** is therefore not what Amazon runs. `mtk_wdt.ko` refuses timeout ≤ 20s. Notes: `docs/lab/sunstone-extract/ramdisk-notes.md`.

## 40. Isolation pack: tphy v2 + clk_ignore_unused — 2026-09-05

`0003` now binds `mediatek,mt8188-tphy` as `tphy_v2_pdata` (Amazon ramdisk binds the DTB fallback `generic-tphy-v2`, not v3). `mkboot-ourkern-stockrd.sh` adds `clk_ignore_unused pd_ignore_unused` (stock Fire OS cmdline). Packed `linux/boot-ourkern-stockrd.img` SHA-256 `3174929218edd1e0542cfbdca7623ea52b3046c9b32c0ca95f1193c65b0bc647`. Host tests: `python3 linux/tests/test_isolation_pack.py`. **Not flashed.**

## 41. Isolation try: tphy v2 + clk_ignore_unused — 2026-09-05 23:44

`fastboot flash recovery linux/boot-ourkern-stockrd.img` SHA-256 `31749292…` write OKAY. Fire OS fallback ADB OK. `adb reboot recovery`: preloader 4–6s, empty 7–13s, preloader 14–16s, **kaeru `1949:06b0` at 20s**. No gadget (`0525`/`1d6b:0104`). TWRP restored; cache `dd` 256 KiB, **no `SUNSTONE-KMSG`**. Fire OS ADB back. Same two-preloader 20s window as skip-PHY (§32). USB watch: `docs/lab/usb-watch-tphyv2-clkignore-2026-09-05.log`.

## 42. LK vs kaeru strings — 2026-09-05

Read-only `strings` on `lk.img` vs `lk-kaeru.img`. Shared 10816 unique strings; 121 stock-only (mostly leftover DT paths: `usb0_base`, `husb311_type_c_port0`); 278 kaeru-only (stage1/2, `oem dmesg`/`mem`/`help`, R0rt1z2 banner). **`cmd_boot,boot_hdr = NULL` and all `mtk_wdt` / `watchdog@10007000` strings are in both.** No 20s timeout unique to kaeru. Notes: `docs/lab/sunstone-extract/lk-notes.md`. **Not flashed.**

## 43. `oem dump_pllk_log` after isolation — 2026-09-05 23:52

Same 20s kaeru window. Then `fastboot oem dump_pllk_log` → **`unknown command`**. `oem logcat lk` → **`unknown command`**. Strings exist in `lk-kaeru.img`; kaeru did not register them (`oem help` already omitted `logcat`). TWRP restored; Fire OS ADB. USB watch: `docs/lab/usb-watch-dump-pllk-2026-09-05.log`.

## 44. `oem dmesg` after isolation — 2026-09-05 23:55

Kaeru at 20s. `fastboot oem dmesg` OKAY, 656 lines, `docs/lab/fastboot-oem-dmesg-after-iso-tphyv2-2026-09-05.txt`. **This is the new LK/fastboot session**, not the dead kernel: `Hello from kaeru stage 1`, `boot_mode = 99, boot_reason = 4` (MTK WDT). Log-store header: PL log 0xb761 bytes at dram map `0x3ffc0000` — not dumped by this command. TWRP restored; Fire OS ADB. Do not `oem mem read` that buffer (USB dies on this kaeru).

## 45. Isolation try: HS200 / skip-HS400 + non-fatal vmmc — 2026-09-06 00:01

`0004` now clears `MMC_CAP2_HS400|HS400_ES` after `mmc_of_parse`, treats any `mmc_regulator_get_supply` failure as bootloader rails, and `set_ocr` failure is `dev_warn` (still `msdc_init_hw`). Packed SHA-256 `401bd21c…`. Flash recovery OKAY; Fire OS fallback OK. `adb reboot recovery`: same two-preloader window, **kaeru at 20s**. Cache `dd` zeros, **no `SUNSTONE-KMSG`**. TWRP restored; Fire OS ADB. USB watch: `docs/lab/usb-watch-hs200-vmmc-2026-09-06.log`.

## 46. Isolation try: non-fatal pinctrl default/state_uhs — 2026-09-06 00:06

`mtk-sd` no longer aborts probe if `default`/`state_uhs` lookup fails (`dev_warn`, continue). `pinctrl_get` still `-EPROBE_DEFER`s. Packed SHA-256 `07835fe5…`. Flash recovery OKAY; Fire OS fallback OK. Same 20s two-preloader kaeru window. Cache zeros, no `SUNSTONE-KMSG`. TWRP restored; Fire OS ADB. USB watch: `docs/lab/usb-watch-pinctrl-2026-09-06.log`.

## 47. Isolation try: source/hclk/source_cg ungate non-fatal — 2026-09-06 00:11

Clock get of `source`/`hclk`/`source_cg` warns and continues unless `-EPROBE_DEFER`. `msdc_ungate_clock` always proceeds (CKSTB poll fail is `dev_warn`). Amazon `crypto_clk` alias. Packed SHA-256 `069bc6aa…`. Flash recovery OKAY; Fire OS fallback OK. Same 20s two-preloader kaeru window. Cache zeros, no `SUNSTONE-KMSG`. TWRP restored; Fire OS ADB. USB watch: `docs/lab/usb-watch-clk-ungate-2026-09-06.log`.

## 48. Isolation try: early GPIO144 LED wiggle — 2026-09-06 00:20

`linux/sunstone-led.c` `early_initcall`: MMIO iocfg0 `0x10005000`, pin **144** (`leden-gpios`) mode GPIO, DIR out, 8× 80 ms off/on. Packed SHA-256 `ae535a24…`. Flash recovery OKAY. USB: empty through **14s** (was 13s), second preloader **15s**, kaeru **21s** — ~1 s later than prior tries (blink loop is ~1.3 s of `mdelay`). **Glass is the proof** (backlight blinks). TWRP restored; Fire OS ADB. USB watch: `docs/lab/usb-watch-led-wiggle-2026-09-06.log`.

## 49. Isolation try: LCM enable GPIO 25 — 2026-09-06 00:26

`sunstone-led.c` now toggles **GPIO 25** (`enable-gpios`), 5× 200 ms off/on (~2 s). Packed SHA-256 `4b989b3e…`. USB: empty through **15s**, second preloader **16s**, kaeru **22s** (~2 s later than the 14s/20s baseline; matches the `mdelay` loop). **Glass is the proof** (Fire animation goes black). TWRP restored; Fire OS ADB. USB watch: `docs/lab/usb-watch-lcm-en-gpio25-2026-09-06.log`.

## Glass (user 2026-09-06)

Idle panel is black except Amazon logo and Fire animation. GPIO 144 LED wiggle: not seen. GPIO 25 LCM enable: cannot tell (black on black). Do not use “screen went black” as kernel proof on this unit.

## 50. Isolation try: yank LCM after Fire animation — 2026-09-06 00:31

`mdelay(2000)` then GPIO 25 low, hold `mdelay(4000)`. Packed SHA-256 `f9955505…`. USB: empty **7–19s**, second preloader **20s**, kaeru **26s**. That is **+6s** vs the 14s/20s baseline, equal to the 2s+4s delays — host-side evidence `early_initcall` ran. **Glass proof:** Fire animation should appear then cut out. TWRP restored; Fire OS ADB. USB watch: `docs/lab/usb-watch-lcm-yank-after-anim-2026-09-06.log`.

## 51. Isolation try: TOPRGU disarm-only — 2026-09-06 11:38

`sunstone-led.c` writes `WDT_RST_RELOAD` (`0x1971`) then clears `WDT_MODE_EN` with key `0x22000000` at `0x10007000` before the GPIO delays. Packed SHA-256 `0ce39a3a…`. USB: empty **7–19s**, second preloader **20s**, kaeru **26s** — **same as §50**. Disable did not stick (or did not run before the same timeout). No gadget. TWRP restored; Fire OS ADB. USB watch: `docs/lab/usb-watch-wdt-disarm-2026-09-06.log`.

## 52. Isolation try: blocking TOPRGU pet loop — 2026-09-06 11:42

Same disarm, then `for (i = 0; i < 40; i++) { pet; mdelay(500); }` (20s busy-wait) before GPIO yank. Packed SHA-256 `74eb6576…`. USB: empty **7–39s**, second preloader **40s**, kaeru **46s**. **+20s vs §50/§51, equal to the pet loop.** MMIO to TOPRGU works. Pets in the *boot CPU busy-wait* keep the watchdog alive. After the loop ended, WDT still fired ~13s later — EN clear still not sticky. No gadget. TWRP restored; Fire OS ADB. USB watch: `docs/lab/usb-watch-wdt-pet-2026-09-06.log`.

## 53. Isolation try: `mod_timer` heartbeat — 2026-09-06 11:45

Replaced the blocking loop with `timer_setup` / `mod_timer(..., jiffies + HZ)`. Packed SHA-256 `a9021c62…`. USB: kaeru **26s** (back to §50). Jiffies/timer did not pet in time. TWRP restored; Fire OS ADB. USB watch: `docs/lab/usb-watch-wdt-timer-2026-09-06.log`.

## 54. Isolation try: `kthread_run` + `mdelay(1000)` — 2026-09-06 11:48

`kthread_run(sunstone_wdt_thread)` from the same `early_initcall` (after `kthreadd_done`). Thread busy-waits pets. Packed SHA-256 `7088d31b…`. USB: empty **7–25s**, second preloader **26s**, kaeru **32s**. Not the 20s shift. The kthread did not take over before WDT (likely no schedule on the boot CPU until too late; `early_initcall` is pre-`smp_init`). TWRP restored; Fire OS ADB. USB watch: `docs/lab/usb-watch-wdt-kthread-2026-09-06.log`.

**WDT takeaway:** write `0x1971` to `watchdog@10007000` + `0x08` from a running busy-wait on the boot CPU. Do not rely on `WDT_MODE_EN` clear, timers, or an early kthread.

## 55. Isolation try: `device_initcall` kthread + 8s cover — 2026-09-06 11:57

Moved `kthread_run` to `device_initcall`. `early_initcall` still GPIO 6s then 16×500ms pets (8s) to cover `smp_init` → `device_initcall`. Packed SHA-256 `7b27943d…`. USB: empty **7–27s**, second preloader **28s**, kaeru **34s**. **+8s vs §50, equal to the cover loop.** `device_initcall` never took over — too late (hang or delay in earlier initcalls). `CONFIG_PREEMPT=y` already. TWRP restored; Fire OS ADB. USB watch: `docs/lab/usb-watch-wdt-device-2026-09-06.log`.

## 56. Isolation try: `core_initcall` kthread + 8s cover — 2026-09-06 12:00

Same cover; `kthread_run` now `core_initcall` (first `do_initcalls` after `smp_init`). Packed SHA-256 `00932d39…`. USB: empty **7–27s**, second preloader **28s**, kaeru **34s** — **identical to §55.** The kthread still never takes over. Boot CPU is not reaching `do_initcalls` (or not scheduling) before WDT; `smp_init` waiting on secondary CPUs is the leading guess. Amazon cmdline has `maxcpus=8`. TWRP restored; Fire OS ADB. USB watch: `docs/lab/usb-watch-wdt-core-2026-09-06.log`.

**WDT takeaway (updated):** busy-wait pets on the *init* task work. Threads and timers do not get CPU before the reset, even with `CONFIG_PREEMPT=y` and `core_initcall`.

## 57. Isolation try: `maxcpus=1` cmdline — 2026-09-06 12:09

Same Image as §56; packed cmdline now ends with `maxcpus=1` (`linux/mkboot-ourkern-stockrd.sh`). SHA-256 `cf5d5603…`. USB: empty **7–30s**, second preloader **31s**, kaeru **37s**. **+3s vs §56 (34s), not a skip of SMP.** Either DTB `maxcpus=8` still wins the merge, or the stall is not secondary PSCI `CPU_ON`. No gadget. TWRP restored; Fire OS ADB. USB watch: `docs/lab/usb-watch-wdt-maxcpus1-2026-09-06.log`.

## 58. Isolation try: `nosmp` cmdline — 2026-09-06 12:16

Same Image as §56/§57; packed cmdline now ends `maxcpus=1 nosmp`. SHA-256 `db66c495…`. USB: empty **7–30s**, second preloader **31s**, kaeru **37s** — **identical to §57**. `nosmp` did not skip the stall. Either extra cmdline is not last (DTB `maxcpus=8` still wins) or the hang is not secondary bring-up. No gadget. TWRP restored; Fire OS ADB. USB watch: `docs/lab/usb-watch-wdt-nosmp-2026-09-06.log`.

## 59. LK cmdline order (no flash) — 2026-09-06

No `vendor_boot` flash. Two host/device reads:

1. `fastboot oem dump-boot-args` (saved `docs/lab/fastboot-oem-dump-boot-args-2026-09-06.txt`) is **not** the Linux cmdline. It dumps PL/TEE/LK antirollback fuses (`pl_build_date 20240328064432`, `antirback_pl/tee/lk/spm/sspm` versions, `sbc_enabled` / `daa_enabled` / `rpmb_state` / `prod_dev`). Do not use it as a cmdline probe again.
2. Fire OS `dmesg` (`docs/lab/dmesg-2026-09-05.txt`) shows LK merge order of one string (kernel reads `/chosen/bootargs` after LK writes the merge back):

| Chunk | Tokens | Source |
|---|---|---|
| LK-early | `stack_depot_disable=on kasan.stacktrace=off kvm-arm.mode=protected cgroup_disable=pressure cgroup.memory=nokmem` | LK |
| DTB `/chosen` | `console=tty0` … **`maxcpus=8`** … `no_console_suspend=1` | vendor_boot FDT (`docs/lab/sunstone-extract/bootargs.txt`) |
| LK-mid | `clk_ignore_unused pd_ignore_unused has_battery_removed=0 androidboot.boot_devices=… androidboot.fstab_suffix=emmc` | LK |
| boot.img / recovery cmdline | `bootopt=64S3,32N2,64N2 buildvariant=user` | ANDROID! header; isolation extras append here |
| LK/AVB | `root=/dev/ram vbmeta_rollback_index=… androidboot.*` | LK |

LK strings (`app/mt_boot/bootargs.c`): `fdt_bootargs`, `bootargs_ext`, `g_cmdline`. Isolation extras live in recovery.img cmdline (`linux/mkboot-ourkern-stockrd.sh`), so they land in the **boot.img chunk, after DTB `maxcpus=8`**. Linux `early_param` is last-wins (`kernel/smp.c`: `nosmp` sets `setup_max_cpus=0`; `maxcpus=` overwrites it). Packed extra is `maxcpus=1 nosmp`, so `nosmp` is last vs DTB `maxcpus=8`.

**Takeaway:** §58 stall is not “DTB `maxcpus=8` beat `nosmp`.” Hang is after `early_initcall` (the 8s cover ran) and is **not** skipped by SMP cmdline. Residual: cannot dump the isolation cmdline itself (no gadget / no kmsg); same `bootargs.c` path as Fire OS. Do not flash `vendor_boot`. Do not add more SMP tokens.

Next isolation: 20s busy-wait **inside** `core_initcall` (`sunstone_wdt_late`) to test whether `do_initcalls` is reached. Window **~57s** (reached) vs **still 37s** (not reached). Keep the early 8s cover and busy-wait pets.

## 60. Isolation try: 20s busy-wait in `core_initcall` — 2026-09-06 12:29

Same cmdline (`maxcpus=1 nosmp`). `sunstone_wdt_late` now pets 40×500ms **before** `kthread_run`. Packed SHA-256 `aac011f2…`. USB: empty **7–50s**, second preloader **51s**, kaeru **56s**. **+19s vs §58 (37s), equal to the 20s loop.** `do_initcalls` / `core_initcall` **is reached**. After that loop, WDT still fired — `kthread_run` still does not keep pets going (blocks, or the thread never gets CPU). No gadget. TWRP restored; Fire OS ADB. USB watch: `docs/lab/usb-watch-wdt-core20s-2026-09-06.log`.

**WDT takeaway (updated):** busy-wait pets on the *init* task work through `core_initcall`. The hang is **after** `do_initcalls` starts, not `smp_init` waiting on secondaries. Threads still do not take over.

## 61. Isolation try: 20s busy-wait after `kthread_run` — 2026-09-06 13:09

Same cmdline. Keep the §60 20s cover, then 20s more **after** `kthread_run` (runs on return, including `IS_ERR`). Packed SHA-256 `458d88db…`. USB watch (`docs/lab/usb-watch-wdt-after-kthread-2026-09-06.log`): empty **7–89s**, preloader **90s**, watch ended (90s cap). No gadget. Next USB check: kaeru `1949:06b0` already in fastboot — WDT **did** fire; kaeru was a few seconds after preloader (~96s). TWRP restored from that kaeru; Fire OS ADB.

**Read:** window ≫ §60 56s → `kthread_run` **returned** and the after-loop ran. WDT still fired → the kthread still does not keep pets going (never gets CPU, or pets do not land). 90s watch was too short for this kaeru; next watches go to 120s.

Next isolation: `mod_timer` from `core_initcall` (drop the kthread). §53 timers failed from `early_initcall`; we are past `smp_init` now. One variable. Do not flash `vendor_boot`.

## 62. Isolation try: `mod_timer` from `core_initcall` — 2026-09-06 13:16

Dropped the kthread. Same 20s cover, then `timer_setup` / `mod_timer(..., jiffies + HZ)` that pets and reschedules. Packed SHA-256 `89fa7c37…`. USB: empty **7–48s**, second preloader **49s**, kaeru **55s** — **same as §60 (56s)**. Timer did **not** take over after the cover. No gadget. TWRP restored; Fire OS ADB. USB watch: `docs/lab/usb-watch-wdt-core-timer-2026-09-06.log`.

**Read:** jiffies/timer callbacks fail both before `smp_init` (§53) and from `core_initcall` (§62). Likely no timer tick (arch timer / clockevents). That also explains §61: `mdelay` after `kthread_run` never preempts, so the kthread never gets CPU.

Next isolation: after `kthread_run`, **`schedule()`** (yield, not `mdelay`/`msleep`). If the kthread busy-wait pets on CPU0, window goes past 55s. `msleep` would wait on a timer and likely hang. Keep the 20s cover. Do not flash `vendor_boot`.

## 63. Isolation try: `schedule()` after `kthread_run` — 2026-09-06 13:25

Dropped the timer. Same 20s cover, then `kthread_run` (busy-wait pet thread) and **`schedule()`**. Packed SHA-256 `74dffebc…`. USB: empty **7–50s**, second preloader **51s**, kaeru **56s** — **same as §60/§62**. Yield did not hand CPU0 to a petting kthread. No gadget. TWRP restored; Fire OS ADB. USB watch: `docs/lab/usb-watch-wdt-schedule-yield-2026-09-06.log`.

**Read:** last pet is still the 20s init-task cover. `schedule()` either returned immediately or switched to idle. Threads still do not pet.

Next isolation: move the 20s busy-wait to **`late_initcall`** (keep early 8s cover, drop the core 20s). If we reach it, USB device_initcalls already ran — window **~57s** vs **~37s**. Do not flash `vendor_boot`.

## 64. Isolation try: 20s busy-wait at `late_initcall` — 2026-09-06 13:55

Dropped kthread / `schedule()` / core 20s. Early 8s cover stays. 20s pets in `late_initcall`. Packed SHA-256 `a2b06a46…`. USB: empty **7–48s**, second preloader **49s**, kaeru **55s**. **+18s vs §58 (37s), equal to the 20s loop.** `late_initcall` **is reached** — device_initcalls already ran. No gadget (`0525:` / `1d6b:0104`) during that window. WDT still fired after the loop. TWRP restored; Fire OS ADB. USB watch: `docs/lab/usb-watch-wdt-late20s-2026-09-06.log`.

**Read:** hang is **after** `do_initcalls` (or gadget never enumerates). USB built-in probe did not show a gadget in the 20s late window.

Next isolation: longer busy-wait at `late_initcall` (60s) to hold WDT and watch for a delayed gadget. Keep the early 8s cover. Do not flash `vendor_boot`.

## 65. Bundled isolation: 60s late pets + sync cache tracker — 2026-09-06 14:07

One Image, several signals (not several WDT theories — those are already dead):

- 60s busy-wait at `late_initcall` (USB-time)
- `sunstone-bc:` printk breadcrumbs (early / late-enter / dump-try / late-exit)
- sync `sunstone_kmsg_dump_now()` on the init task (no timer workqueue)
- TWRP pull of cache after WDT

Packed SHA-256 `184fbf7b…`. USB: empty **7–88s**, preloader **89s**, kaeru **95s**. **+40s vs §64 (55s)** = the extra 40s of pets (20s→60s). No gadget. TWRP ADB `recovery` at 22s. Cache pull `docs/lab/cache-kmsg-2026-09-06-140929.bin` (256 KiB): **no `SUNSTONE-KMSG`**, LBA 0 is zeros. Fire OS ADB restored. USB watch: `docs/lab/usb-watch-wdt-late60s-kmsg-2026-09-06.log`.

**Read:** 60s hold ran. Gadget is not “just wait longer after `late_initcall`.” MMC cache write still does not land (lookup/open/write failed, or this GPT volname is not `cache` from Linux). Tracker *readout* works (TWRP pull). Tracker *write* does not.

## 66. Bundled isolation: cache `mmcblk0p24`/`179:24` + gserial reprobe — 2026-09-06 15:07

Same 60s late pets. Cache dump now tries volname `cache`, then `mmcblk0p24`, then `MKDEV(179,24)`. Late also logs `usb_get_gadget_udc_name()` and calls `sunstone_gserial_reprobe()` (`0005`). Packed SHA-256 `f4c63f97…`. USB: empty **7–88s**, preloader **89s**, kaeru **95s** — **same as §65**. No gadget. TWRP pull `docs/lab/cache-kmsg-2026-09-06-151011.bin`: still **no `SUNSTONE-KMSG`**, LBA 0 zeros. Fire OS ADB. USB watch: `docs/lab/usb-watch-wdt-late60s-byname-udc-2026-09-06.log`.

**Read:** dumps returned quickly (window not shortened), so open/write failed rather than hung. MMC block device likely never appeared (`-ENODEV` on 179:24). gserial reprobe did not enumerate (`0525:`). Two independent misses: no MMC for tracker, no UDC/gadget on the wire. 20 tests pass.

## 67. Isolation try: `fw_devlink=off` cmdline — 2026-09-06 15:14

Same Image as §66; packed extra now ends `maxcpus=1 nosmp fw_devlink=off`. SHA-256 `8ebd45cf…`. USB: empty **7–88s**, preloader **89s**, kaeru **95s** — **identical to §65/§66**. No gadget. TWRP pull `docs/lab/cache-kmsg-2026-09-06-151632.bin`: still no `SUNSTONE-KMSG`. Fire OS ADB. USB watch: `docs/lab/usb-watch-wdt-fw-devlink-off-2026-09-06.log`.

**Read:** `fw_devlink` is not why MMC/UDC stay missing. Deferred retries still need a workqueue/tick. Next: run deferred probe **on the init CPU** from `late_initcall` (small `dd.c` export + call while petting). Do not flash `vendor_boot`.

## 68. Isolation try: sync deferred-probe flush on init CPU — 2026-09-06 15:53

`0006` adds `sunstone_deferred_probe_flush_sync()`: enable deferred probe, splice pending→active, run `deferred_probe_work_func` on **current** (no `flush_work`). Called from `late_initcall` before the 60s pets. Packed SHA-256 `546b37b7…`. USB: empty **7–88s**, preloader **89s**, kaeru **95s** — **same as §65–§67**. No gadget. TWRP pull `docs/lab/cache-kmsg-2026-09-06-155553.bin`: still no `SUNSTONE-KMSG`. Fire OS ADB. USB watch: `docs/lab/usb-watch-wdt-deferred-flush-2026-09-06.log`.

**Read:** flush **returned** (did not hang in `bus_probe_device`). MMC/UDC still missing. Either the pending list was **empty** (devices never deferred — never probed), or retries failed fast. Next: encode pending-list length as extra busy-wait seconds (USB-time, no disk). Do not flash `vendor_boot`.

## 69. Host probe audit (no flash) — 2026-09-06

Direction change after four identical 95s isolations. Failsafes kept: no `lk` / `preloader` / `tee*` / `vendor_boot` / untested `boot`, no `oem mem`. Full write-up: `docs/lab/probe-audit-2026-09-06.md`.

dtbo3 **does** enable `mmc0` and `ssusb`. Slim Image has no MT6359; remaining **hard `-EPROBE_DEFER`** is MMC clk/pinctrl get and mtu3 phy get. UART console is `ttyS0` @ `11001100` (1.8V class; pads unknown). Next flash, if any: N-count **or** stop returning `-EPROBE_DEFER` on those three gets — recovery only.

## 70. XDA unlock thread parse (no flash) — 2026-09-06

User pasted Rortiz2 OP + bibikalka Magisk notes + tux recovery-loop. Full keep/skip: `docs/lab/xda-unlock-thread-2026-09-06.md`.

Unlock is already on this unit. Do **not** re-run `unlock.sh`, Magisk, stock zip, `tz.img`→`tee*_real`, or `bootrom-step.sh`.

OP `fastboot boot` is karat copy-paste. Upstream `board-sunstone.c` still has no `cmd_boot`. Official TWRP `BoardConfig.mk` sets `TW_NO_FASTBOOT_BOOT := true`. Flashing the zip’s kaeru to get RAM-boot is still an `lk` write.

TWRP USB init waits on UDC `112b1000.usb` (configfs, `18d1:4ee2`). Userspace after mtu3 already bound — does not fix mainline `phy_get` defer.

**Unused read (no Image):** `fastboot oem dmesg pl` / `oem dmesg all` dump the preloader log store without `oem mem read`. Needs a fastboot sitting; ask before `adb reboot bootloader`.

**Optional next isolation extras:** TWRP cmdline `panic=0 printk.devkmsg=on` (does not pet TOPRGU). **Optional control:** Amazon 5.10 TWRP `Image.gz` + our ramdisk, recovery-only, restore TWRP. Do not combine with N-count.

tux #14 loop was a stuck Volume Up (kaeru always takes that key to recovery) plus FBE “Unable to decrypt”; Format Data is not our WDT.

## 71. XDA #21–#52 + attached mmc/logcat (no flash) — 2026-09-06

Copies: `docs/lab/xda-bibikalka-mmc.log`, `docs/lab/xda-woolium-gsi-logcat.txt`. Notes folded into `docs/lab/xda-unlock-thread-2026-09-06.md`.

Do **not** run Rortiz2 #27 (tee/mcupm/sspm/spmfw/dpm/vendor_boot) or #38 `flash lk_real`. Those are recovery recipes for other people’s bricks / stuck Volume Up.

Woolium “GSI logcat” is TWRP: Amazon 5.10 **did** create UDC `112b1000.usb`, then `configfs-gadget … failed to start g1: -19`. Our isolation never gets a UDC. `husb311` chip-ID fail is his unit after GSI; ours probes `vid=0x2e99 pid=0x0311`. `unable to open an initial console` is also on working Fire OS — Amazon does not use UART as console.

mmc.log is bibikalka’s Sandisk (life 0x04/0x05), not this serial. eMMC 5.1 HS400+CMDQ. Isolation MMC miss is probe, not wear.

Amazon broke DSU (#49). Device is A-only (`slot-count` 0). TWRP needs matching `vendor_boot` — do not flash it.

## 72. `oem dmesg pl` / `all` (read-only) — 2026-09-06 16:46

Safest leftover from the XDA parse. No flash, no `oem mem`. `adb reboot bootloader` → kaeru `1949:06b0` at **11s** → dumps → `fastboot reboot` → Fire OS ADB `SUNSTONE-SERIAL` at **17s**.

| File | What |
|---|---|
| `docs/lab/fastboot-oem-dmesg-pl-2026-09-06-164644.txt` | Preloader log (`oem dmesg pl`) |
| `docs/lab/fastboot-oem-dmesg-lk-2026-09-06-164644.txt` | LK (`oem dmesg`) |
| `docs/lab/fastboot-oem-dmesg-all-2026-09-06-164644.txt` | Both |
| `docs/lab/usb-watch-oem-dmesg-pl-2026-09-06-164644.log` | USB watch |

This sitting is a **kernel reboot into fastboot** (`adb reboot bootloader`), not an isolation WDT. PL still says `[RGU] rst from: kernel`, `g_rgu_status: 2`, LK `boot_mode=99 boot_reason=4`. So `boot_reason=4` is **not** proof of TOPRGU killing Linux — MTK tags kernel-initiated reboot the same way.

**New (this unit):**

- TOPRGU `LENGTH=0xFFE0` → ~32 s at 32 kHz×512. `MODE` after PL reconfig `0x7D`. Pet key `0x1971` @ `+0x08` still matches.
- PMIC chip `0x5930` (MT6359). `[platform_vusb_on] VUSB33 is on`.
- eMMC `59640 MB`, HS200 then DAT CRC then pad delay 7, then OK. Not a dead chip.
- SRAM ram-console `0x11D000` size `0x800`. **pstore `0x5EC10000` size `0xE0000` console `0x40000` pmsg `0x10000`.** mrdump mini DRAM **`0x5FCA0000` size `0x10000`** — that is the aee_debug_kinfo we pointed isolation ramoops at. Wrong buffer.
- PL copies last kernel log to DRAM `0x42C89B10` size `524288`. **Do not `oem mem read` it** (USB dies). `oem dmesg` does not dump that address (only `0x7D2C0008` PL / `0x7D2DC000` LK).

Isolation pack still uses `ramoops.mem_address=0x5FCA0000`. A later recovery-only extra could retarget ramoops to Amazon pstore `0x5EC10000` — not done this turn. Still cannot dump it from this kaeru.

## 73. Isolation: `panic=0 printk.devkmsg=on` only — 2026-09-06 16:50

One cmdline extra. Same 60s late pets / cache dump / gserial / deferred flush. Packed SHA-256 `cba22d4d5931bf5a46168e1da8489630ecb92c2ff65a6fbbe3dbcb9dfd074a46`. Tests: 21 OK.

USB: empty **7–88s**, preloader **89s**, kaeru **95s** — **same as §65–§68**. No gadget. TWRP restored. Cache `docs/lab/cache-kmsg-2026-09-06-165312.bin`: no `SUNSTONE-KMSG`. Fire OS ADB `SUNSTONE-SERIAL`. Watch: `docs/lab/usb-watch-wdt-panic0-2026-09-06.log`.

**Read:** hang is not a panic-reboot in the 60s hold. `panic=0` does not pet TOPRGU. `printk.devkmsg=on` needs a console we do not have.

## 74. Isolation: TWRP Amazon 5.10 kernel + stock ramdisk — 2026-09-06 16:58

One variable vs §73: kernel. TWRP `Image.gz` (`7e8ce12d…`, **not** stock recovery `cff8a538…`) + stock recovery ramdisk + **same** isolation cmdline (`maxcpus=1 nosmp fw_devlink=off panic=0 …`). Packed `linux/boot-amazon510-stockrd.img` SHA-256 `c817ba8006be157d40dbdb92ff9afd9704410b1a7b913b9d281436a00fb85863`. 23 tests OK. Recovery-only, TWRP restored.

USB (`docs/lab/usb-watch-amazon510-2026-09-06.log`): empty **7–43s**, preloader **44s**, Fire OS **`1949:06b8` at 57s**. **Not** kaeru `06b0`. **Not** stock recovery `06bb`. No gadget.

**Read:** Amazon 5.10 ran ~36s with no USB, then **rebooted to the boot slot** (Fire OS), not TOPRGU→fastboot. Mainline 7.2.3 still dies into kaeru at 95s with this ramdisk/cmdline. TWRP kernel + stock ramdisk is not stock recovery (§26 `06bb` at 14s). Bounce is closer to §27 (stock kernel + busybox → Fire OS). Board/WDT/DT can boot a 5.10 kernel on this slot; they do not keep it in recovery without the matching ramdisk. Do not treat this as USB gadget proof.

## 75. Isolation: pending-list N extra pets — 2026-09-06 17:43

One variable vs §73: after the 60s late hold, extra = `min(pending-after, 20)` seconds of init-CPU pets (`sunstone_deferred_probe_pending_count()` on `deferred_probe_pending_list`). Packed `linux/boot-ourkern-stockrd.img` SHA-256 `41c989b430aa6dc7b546b16b181623ba2861f4dbbfaca2d561a76c9963383777`. Recovery-only, TWRP restored.

USB (`docs/lab/usb-watch-wdt-pending-n-2026-09-06.log`): empty **7–108s**, preloader **109s**, kaeru **114s**. **+19s vs 95s** ≈ the extra cap of 20s. No gadget. Cache `docs/lab/cache-kmsg-2026-09-06-174642.bin`: no `SUNSTONE-KMSG`. Fire OS ADB `SUNSTONE-SERIAL` transport_id 78.

**Read:** pending-after was **non-empty** (≥19, extra capped at 20). §68 “empty list or retries failed fast” is **disproved** for empty: deferred devices exist after flush. MMC/UDC still missing (flush still returns; no `0525`, no cache kmsg). Next flash (one variable): stop returning `-EPROBE_DEFER` on MMC clk/pinctrl and mtu3 phy get. Do not combine with 5.10. Do not flash `vendor_boot`.

## 76. Isolation: swallow remaining `-EPROBE_DEFER` — 2026-09-06 17:53

One variable vs §75: MMC `msdc_clk_get_boot` / `clk_bulk_get` / `pinctrl_get` and mtu3 `phy_get` warn+continue instead of returning `-EPROBE_DEFER`. Packed `linux/boot-ourkern-stockrd.img` SHA-256 `f6db0d354afe379737c3d1e39e5cd9ce1da9bff3d38550e4ff655803bf518321`. 27 pack tests OK. Recovery-only.

USB (`docs/lab/usb-watch-wdt-swallow-defer-2026-09-06.log`): Fire OS fallback OK. Recovery watch: empty **7–120s**, **no preloader**, **no kaeru**, **no gadget**. Runner `FAILED hung`. Restore watch (`docs/lab/usb-watch-swallow-restore-2026-09-06.log`): still empty until preloader at restore **t=67s** (~5 min after recovery start), then Fire OS **`1949:06b8` at t=78s**. **Not** kaeru. TWRP flash OKAY from that bootloader sitting. Cache pull from TWRP (`docs/lab/cache-kmsg-2026-09-06-swallow.bin`): **no `SUNSTONE-KMSG`**. Fire OS ADB `SUNSTONE-SERIAL` transport_id 83.

**Read:** swallow **stopped the kaeru path**. Mainline lived USB-dark ~5 min then **rebooted to the boot slot**, same class as §74 Amazon 5.10 (57s bounce), not TOPRGU→fastboot. MMC block and UDC still missing (no gadget, no cache kmsg) even with those three gets no longer deferring. Do not re-flash swallow. Do not flash `vendor_boot` / `lk` / `preloader`. Do not treat a black screen as proof.

## 77. Isolation: ramoops → Amazon pstore `0x5EC10000` — 2026-09-06 18:05

One variable vs §76: cmdline only (same swallow Image). `ramoops.mem_address=0x5EC10000 mem_size=0xE0000 console_size=0x40000 record_size=0x20000`. Packed SHA-256 `2a7473bdd0d754b7cbe2efadbbf835fab808e80c63cd5fe6c96deb968509fddb`. Watch **360s**. Recovery-only.

USB (`docs/lab/usb-watch-wdt-ramoops-pstore-2026-09-06.log`): Fire OS fallback OK. Recovery watch: empty **7–360s**, no PL/kaeru/gadget. Runner `FAILED hung`. Restore watch (`docs/lab/usb-watch-ramoops-restore-2026-09-06.log`): Fire OS **`1949:06b8` at t=108s** (~8 min after recovery start). TWRP flash OKAY.

Readout: bounce “pstore dump” `docs/lab/pstore-fos-2026-09-06-181440.txt` is a quoting bug (listed `/`, 288 B). Fire OS `ls /sys/fs/pstore` → **Permission denied** (pstore is mounted). TWRP later (`docs/lab/pstore-twrp-2026-09-06-1815.txt`): pstore **mounted, empty**. Cache `docs/lab/cache-kmsg-2026-09-06-ramoops.bin`: no `SUNSTONE-KMSG`. Fire OS ADB `SUNSTONE-SERIAL` transport_id 88.

**Read:** bounce still happens, later than 360s (~8 min vs §76 ~5 min). Amazon pstore address did not yield a console log after extra reboots. Unprivileged Fire OS ADB cannot read pstore; TWRP can, but the directory was empty. Do not re-flash ramoops. Do not `oem mem read`. Do not flash `vendor_boot` / `lk` / `preloader`.

## 78. Isolation: mtu3 clk_bulk_get swallow — 2026-09-06 18:22

One variable vs §77: mtu3 `devm_clk_bulk_get_optional` warn+continue (Amazon `ref_ck` topckgen **0xD5 / 213**, mainline `CLK_TOP_NR_CLK` 205). Packed SHA-256 `2c6549f039887a4b5407c57ab1e65546a1820c6479b3f27ea3437c2cd0b1bccc`. Watch **480s**. Recovery-only.

USB (`docs/lab/usb-watch-wdt-mtu3-clk-2026-09-06.log`): Fire OS fallback OK. Recovery watch: empty **7–480s**. Runner `FAILED hung`. Restore (`docs/lab/usb-watch-mtu3-clk-restore-2026-09-06.log`): **kaeru at t=74s** (~9 min after recovery), not Fire OS bounce. TWRP flash OKAY. Cache `docs/lab/cache-kmsg-2026-09-06-mtu3-clk.bin`: no `SUNSTONE-KMSG`. Fire OS ADB `SUNSTONE-SERIAL` transport_id 91.

**Read:** skipping mtu3 clk get did **not** produce `0525:`. WDT still wins after a long USB-dark window (kaeru this time, bounce last time). Next USB work is mapping Amazon `ref_ck` 213 or not calling `clk_bulk_prepare_enable` on `keep_bl_phy` — not the same swallow again. Do not flash `vendor_boot` / `lk` / `preloader`.

## 79. Isolation: keep_bl_phy skip IP reset + clk enable — 2026-09-06 19:10

One variable vs §78: `keep_bl_phy` skips `clk_bulk_prepare_enable`, `device_reset_optional`, and `ssusb_ip_sw_reset` (that reset also sets `SSUSB_IP_DEV_PDN`). Packed SHA-256 `6c02821e4b5a226362c7ebc3e2499862422660a8e17f81b0d5db775d96021f46`. Watch **480s**. Recovery-only.

USB (`docs/lab/usb-watch-wdt-keep-bl-phy-2026-09-06.log`): Fire OS fallback OK. Recovery watch: empty **7–480s**. Runner `FAILED hung`. Restore: **kaeru at t=81s** (~9 min after recovery). TWRP restored. Cache `docs/lab/cache-kmsg-2026-09-06-keep-bl-phy.bin`: no `SUNSTONE-KMSG`. Fire OS ADB `SUNSTONE-SERIAL` transport_id 94.

**Read:** skipping IP reset did **not** enumerate `0525:`. Same USB-dark + late kaeru as §78. Stop stacking 7.2.3 recovery extras. Host-side clock map, TWRP 5.10+TWRP ramdisk control, or UART pads. Do not flash `vendor_boot` / `lk` / `preloader`.

## 80. Isolation: TWRP 5.10 kernel + TWRP ramdisk — 2026-09-06 19:23

One variable vs §74: ramdisk (TWRP, not stock recovery). Same 5.10 kernel, same isolation extras. Packed `linux/boot-amazon510-twrprd.img` SHA-256 `4587c38dc82c9048c2c1848c0af9aaba2eabc830ebadfbac101830670200565d`. Recovery-only.

USB (`docs/lab/usb-watch-amazon510-twrprd-2026-09-06.log`): Fire OS fallback OK. Recovery: preloader 4–6s, `18d1:d001` **26s**, **TWRP USB `18d1:4ee2` at 36s**. ADB `recovery` `twrp_sunstone`. dmesg `docs/lab/dmesg-amazon510-twrprd-2026-09-06.txt` (542 KiB; ring starts ~10s). pstore empty. Official TWRP restored. Fire OS ADB transport_id 98.

**Read:** ramdisk was the miss in §74, not the 5.10 kernel. This kernel **does** bind `mtu3 112b1000.usb`, `mtk-tphy usb-phy0@11e30000`, gadget D+ pullup, and `mmcblk0`. TWRP userspace then presents `18d1:4ee2`. 7.2.3 never got that UDC. Do not re-flash 7.2.3 swallows. Use this dmesg as the working reference.

## 81. Host: Amazon USB clock map — 2026-09-06 20:10

No flash. Table: `docs/lab/amazon-usb-clock-map.md`. Tests: `linux/tests/test_amazon_usb_clock_map.py`.

Vendor Type-C `usb@112b1000` clocks vs mainline `CLK_TOP_NR_CLK` 205:

| Name | Amazon | Mainline | Action |
|---|---|---|---|
| `sys_ck` | pericfg_ao 5 | `CLK_PERI_AO_SSUSB_2P_BUS` | keep |
| `ref_ck` | topckgen **213** (`0xD5`) | `CLK_TOP_SSUSB_TOP_P2_REF` **201** | remap 213→201 |
| `mcu_ck` | pericfg_ao 6 | `CLK_PERI_AO_SSUSB_2P_XHCI` | keep |
| `dma_ck` | topckgen 129 | `CLK_TOP_UNIVPLL_192M_D16` | skip (not a USB gate) |
| tphy `ref` | topckgen **214** (`0xD6`) | `CLK_TOP_SSUSB_PHY_P2_REF` **202** | remap 214→202 |

Trailing `GATE_TOP0`+`GATE_TOP1` are Amazon = mainline **+12** (pogo 209/210, port3 215/216, PCIe phy 208 all fit). Mux/factor IDs 0–184 match. `clk_bulk_get` fails the whole set on 213, so §78’s swallow dropped the two good pericfg clocks too.

**Read:** do not flash `vendor_boot` to rewrite DT. Next isolation (ask first, one variable): alias 213/214 in mainline topckgen. Do not stack swallows.

## 82. Isolation: topckgen 213→201 / 214→202 alias — 2026-09-06 20:17

One variable vs §79: `clk_mt8188_topck_get` aliases Amazon Type-C indices onto mainline P2 REF (`CLK_TOP_SSUSB_TOP_P2_REF + 12`, `CLK_TOP_SSUSB_PHY_P2_REF + 12`). Patch `linux/patches/0007-clk-mt8188-amazon-ssusb-p2-ref-alias.patch`. `keep_bl_phy` still skips `clk_bulk_prepare_enable` and `ssusb_ip_sw_reset`. Packed SHA-256 `0121333e97ee1a83a6220969abe742c5b38febf9afdaa346d1d40eafc8a4e24d`. Watch **360s**. Recovery-only.

USB (`docs/lab/usb-watch-wdt-clk-alias-2026-09-06.log`): Fire OS fallback OK. Recovery: preloader 4–6s, empty **7–335s**, **Fire OS bounce `1949:06b8` at 336s**. No gadget, no kaeru. pstore dump `docs/lab/pstore-fos-2026-09-06-202328.txt` is the same `/` listing (288 B). TWRP restored. Cache from TWRP `docs/lab/cache-kmsg-2026-09-06-clk-alias.bin`: **no `SUNSTONE-KMSG`**. Fire OS ADB `SUNSTONE-SERIAL` transport_id 103.

**Read:** remapping the indices did **not** enumerate `0525:`. Bounce class matches §76 (~5 min), not §78/§79 late kaeru. Clocks can now resolve; `keep_bl_phy` still does not enable them. Next isolation (ask first, one variable): `clk_bulk_prepare_enable` under `keep_bl_phy`. Do **not** un-skip `ssusb_ip_sw_reset`. Do not flash `vendor_boot` / `lk` / `preloader`.

## 83. Isolation: keep_bl_phy clk_bulk_prepare_enable — 2026-09-06 20:50

One variable vs §82: `clk_bulk_prepare_enable` always (even with `keep_bl_phy`). `ssusb_ip_sw_reset` still skipped. Patch `linux/patches/0008-mtu3-sunstone-keep-bl-phy-clk-enable.patch`. Packed SHA-256 `e07fa778dcd58498c394d0c86c5544e34e0162f69f8bcbb2b0728f288ae5d26c`. Watch **360s**. Recovery-only.

USB (`docs/lab/usb-watch-wdt-clk-enable-2026-09-06.log`): Fire OS fallback OK. Recovery: preloader 4–6s, empty **7–360s**. **No gadget, no kaeru, no bounce** in window. Runner `FAILED hung`. Restore (`docs/lab/usb-watch-clk-enable-restore-2026-09-06.log`): **kaeru at t=18s of second wait** (~9 min after recovery start). TWRP restored. Cache `docs/lab/cache-kmsg-2026-09-06-clk-enable.bin`: **no `SUNSTONE-KMSG`**. Fire OS ADB transport_id 107.

Host `journalctl -k` (`docs/lab/host-dmesg-during-clk-enable.txt`): after last preloader disconnect (20:51:22) **silence on port 3-7**. No `0525:`, no `1d6b:0104`, no `-110` / device-descriptor timeout.

**Read:** enabling clocks under `keep_bl_phy` did **not** pull D+. Do not un-skip IP reset next. Do not re-flash 0008. Do not flash `vendor_boot` / `lk` / `preloader`.

## 84. Isolation: tphy clocks only (no analog) — 2026-09-06 21:08

One variable vs §83: `keep_bl_phy` calls `phy_init` so tphy `clk_bulk_prepare_enable` runs; `mtk_phy_init` returns after clocks for USB2 (no `u2_phy_instance_init`, §31 analog overwrite). `phy_power_on` and `ssusb_ip_sw_reset` still skipped. Patch `linux/patches/0009-tphy-sunstone-clk-only-keep-bl.patch`. Packed SHA-256 `34883eccb5914a77f745709fdc666d5c3789db897197686a0a77c4c9cca1321d`. Watch **360s**. Recovery-only.

USB (`docs/lab/usb-watch-wdt-tphy-clk-2026-09-06.log`): Fire OS fallback OK. Recovery: preloader 4–6s, empty **7–360s**. **No gadget, no kaeru**. Runner `FAILED hung`. Restore: **kaeru ~3.5 min after hung** (~9 min after recovery). TWRP restored. Cache `docs/lab/cache-kmsg-2026-09-06-tphy-clk.bin`: **no `SUNSTONE-KMSG`**. Fire OS ADB transport_id 111.

Host (`docs/lab/host-dmesg-during-tphy-clk.txt`): silence on 3-7 after last preloader (21:09:22). No `0525:`, no `1d6b:0104`, no `-110`.

**Read:** tphy clock ungate without analog did **not** pull D+. Same hung class as §83. Stop stacking 7.2.3 USB clock extras. Do not un-skip IP reset / analog init. UART pads still unknown. Do not flash `vendor_boot` / `lk` / `preloader`.

## 85. Host: UART0 SoC pins — 2026-09-06 21:35

No flash. Note: `docs/lab/sunstone-uart.md`. Tests: `linux/tests/test_sunstone_uart.py`.

dtbo3 `uart0_pin` `pinmux = <0x1F01 0x2001>` is GPIO **31** func 1 = `UTXD0` and GPIO **32** func 1 = `URXD0` (same as MT8188 EVB/Geralt). Fire OS already enables `ttyS0` @ `11001100` 115200. 1.8V class.

**Read:** SoC balls for UART0 are identified in the pinmux table, not on the PCB. Do not guess test points. Do not 3.3V. USB gadget is still the no-solder console path.

## 86. Isolation: TWRP 5.10 kernel + Linux ramdisk — 2026-09-06 22:25

One variable vs §80: ramdisk (busybox + vendor `modules.load.recovery` + configfs ACM, not TWRP). Same 5.10 kernel, same isolation extras (`ramoops 0x5EC10000`, `maxcpus=1 nosmp fw_devlink=off panic=0`). Packed `linux/boot-amazon510-linuxrd.img` SHA-256 `cb2f614bf1fe13690a00b86078ea459effaef7ec7ebd1edc8e2fdd8304cd7ea7` (26 MiB, under 48 MiB recovery). Tests: 52 OK. **Recovery-only**, TWRP restored.

USB (`docs/lab/usb-watch-amazon510-linuxrd-2026-09-06.log`): Fire OS fallback OK. Recovery: preloader 4–6s, empty **7–43s**, preloader **44s**, Fire OS **`1949:06b8` at 57s**. No gadget (`1d6b:0104` / `0525:`), no kaeru, no TWRP USB. pstore dump `docs/lab/pstore-fos-2026-09-06-222708.txt` is the same `/` listing (288 B). Official TWRP restored. Fire OS ADB `SUNSTONE-SERIAL` transport_id **114**.

**Read:** same bounce class and timing as §74 (5.10 + stock ramdisk, 57s). TWRP ramdisk is still the only userspace that keeps this kernel on the recovery slot with USB. Busybox + insmod of vendor recovery modules did **not** enumerate ACM. Do **not** re-flash linuxrd. Do not flash `boot` / `vendor_boot` / `lk` / `preloader`. Known-good console remains official TWRP (`adb reboot recovery`, no flash).

TWRP restore check (no flash) 22:29: `adb reboot recovery` → USB `18d1:4ee2` at **25s**, ADB `recovery` `twrp_sunstone`. Rebooted Fire OS. Watch: `docs/lab/usb-watch-twrp-verify-2026-09-06.log`. Transport_id **117**.

## 87. TWRP busybox chroot (no flash) — 2026-09-06 22:37

No partition write. `adb reboot recovery` into official TWRP. Kernel `5.10.43-android12-9-ge7a6aa0ea53f`, ADB `recovery` `twrp_sunstone`, uid 0. UDC `112b1000.usb`. `/data` 51 GiB free (userdata, not a flash).

Pushed host `linux/initramfs/bin/busybox` (static aarch64) to `/tmp/sunstone-root/bin`. `chroot /tmp/sunstone-root /bin/busybox uname -a` printed `Linux localhost 5.10.43-… aarch64 GNU/Linux` and `sunstone-chroot-ok`. Watch: `docs/lab/usb-watch-twrp-chroot-2026-09-06.log`.

Then ACM: TWRP init only rebuilds gadget on `sys.usb.config=mtp,adb`. `setprop sys.usb.config acm,adb` + on-device `echo none > UDC` (script `linux/twrp-add-acm.sh`) disconnected `18d1:4ee2` at 22:39:56 and **did not re-enumerate**. Host USB empty. Not kaeru, not Fire OS bounce. TWRP is still the recovery image; Fire OS is still on `boot`.

**Read:** Linux userspace on the working 5.10 kernel is a **tmpfs chroot under TWRP init**, not a replacement ramdisk. Do not write `UDC none` from a dying `adb shell` — TWRP will not restore `mtp,adb` if `sys.usb.config` is no longer that value. Next ACM try: add `functions/acm.gs0` **while UDC stays bound**, or a `setsid` script that rebinds before the adb session dies.

USB-dark ended without a flash: preloader, then Fire OS `1949:06b8` at 22:42, ADB transport_id **121**. TWRP remains on recovery.

Persisted the same busybox tree to **`/data/local/sunstone-root`** (userdata file copy, not a partition flash). `chroot` printed `sunstone-persist-ok` / `aarch64`. Left `sys.usb.config=mtp,adb` and UDC bound. Rebooted Fire OS. Transport_id **124**.

## 88. TWRP ACM serial console (no flash) — 2026-09-06 22:45

No partition write. Official TWRP. Kept `sys.usb.config=mtp,adb`.

`linux/twrp-add-acm.sh`: mkdir `functions/acm.gs0` **while UDC bound**. Creates `/dev/ttyGS0`. Linking `configs/b.1/f3` while bound is **EPERM**.

`linux/twrp-rebind-acm.sh` under `setsid`: `UDC none`, **sleep 1**, `ln -s …/acm.gs0 …/configs/b.1/f3`, write UDC back. Without the 1s settle, ln is still EPERM and bind fails; TWRP restores `18d1:4ee2` because config stayed `mtp,adb`. With settle: f3 linked, host **4 interfaces** (CDC ACM + MTP + ADB), `/dev/ttyACM0`, getty on `ttyGS0`. Host saw TWRP prompt `sunstone:/ #`. ADB stayed up (transport_id 129). Watch: `docs/lab/usb-watch-twrp-acm-bound-2026-09-06.log`.

Rebooted Fire OS. TWRP remains on recovery. ACM config is RAM-only; rerun the rebind script after `adb reboot recovery`.

**Read:** USB gadget console on the working 5.10 kernel exists. Do not change `sys.usb.config` away from `mtp,adb`. Do not skip the 1s after unbind. Do not unpack ALARM onto `/data` without asking.

## 89. ALARM rootfs on userdata (no flash) — 2026-09-06 22:54

No partition write. Official TWRP. Pushed upstream `linux/dl/ArchLinuxARM-aarch64-latest.tar.gz` (791 MiB, 33 MB/s) to `/data/local/ArchLinuxARM-aarch64-latest.tar.gz`. Extracted with persist busybox tar to **`/data/local/alarm`** (2.0 GiB). Not `linux/rootfs` (that tree has Phosh/omarchy-arm). Did **not** run `omarchy-arm/install.sh`.

`chroot /data/local/alarm /bin/bash`: `Linux localhost 5.10.43-… aarch64 GNU/Linux`, `NAME="Arch Linux ARM"`, `ID=archarm`, `alarm-chroot-ok`, `pacman-ok`, uid 0. Watch: `docs/lab/usb-watch-twrp-alarm-2026-09-06.log`. Script: `linux/twrp-push-alarm.sh`.

Rebooted Fire OS. TWRP on recovery. Transport_id **133**. `pacman-key --init` still needs network (Wi-Fi stays off).

**Read:** durable ALARM console rootfs is a userdata directory. Delete `/data/local/ArchLinuxARM-aarch64-latest.tar.gz` if space is tight. Do not install Omarchy until asked.

## 90. Offline pacman-key + ALARM ACM shell — 2026-09-06 22:58

No partition write. No Wi-Fi. TWRP ADB.

`./linux/twrp-alarm-chroot.sh`: bind proc/sys/dev, `pacman-key --init` then `--populate archlinuxarm`. Master key generated. Populate printed `/dev/fd/63: No such file or directory` once, then **locally signed 1 key** and `pacman-key-ok`. Watch: `docs/lab/usb-watch-twrp-pacman-key-2026-09-06.log`.

ACM: `setsid sh /data/local/twrp-rebind-acm.sh` (updated getty). `alarm agetty pid 612`, host 4 interfaces + `/dev/ttyACM0`. Process `-bash` on ttyGS0. Serial showed **`[root@localhost ~]#`**. Rebooted Fire OS. Transport_id **138**.

**Read:** ALARM root shell is on USB ACM. `pacman -Sy` still needs a network that is not Fire OS Wi-Fi (OTA). Next: USB ECM/NCM gadget, or ask before Wi-Fi. Do not run omarchy-arm.

## 91. USB net gadget on TWRP composite — 2026-09-06 23:04

No flash. No Fire OS Wi-Fi. Kept `mtp,adb`. Watch: `docs/lab/usb-watch-twrp-ecm-2026-09-06.log`.

| Try | Device | Host |
|---|---|---|
| ECM `f4` | `usb0` <lan-ip> NO-CARRIER | `cdc_ether` probe **-32** (EPIPE). No netdev. ADB stayed. |
| NCM `f4` | `usb1` <lan-ip> NO-CARRIER | `cdc_ncm bind() failure`. ADB stayed. |
| RNDIS `f4` | — | Host `can't set config #1, error -32` **reconnect loop**. ADB lost. |

Default rebind reverted to **ACM-only** (rm f4). On-device `/data/local/twrp-rebind-acm.sh` may still be the RNDIS copy until overwritten after ADB returns.

**Read:** this MTP+ADB+ACM composite does not host-enumerate a USB net function. Do not add f4 again. Do not enable Fire OS Wi-Fi. **Power-hold ~40s** to Fire OS (gadget loop is RAM-only; TWRP still on recovery). Then `adb push` the ACM-only script before running it.

## 92. ACM-only rebind restored — 2026-09-06 23:14

Fire OS ADB returned after the RNDIS loop (transport_id 143). TWRP: **pushed ACM-only script first** (`rndis.usb0` count 0). `setsid` rebind: f3=acm.gs0, **no f4**. Host 4 interfaces (MTP+ADB+ACM), `/dev/ttyACM0`, ADB recovery 146. Serial banner **`Arch Linux ARM 5.10.43-… (ttyGS0)`**. Watch: `docs/lab/usb-watch-twrp-acm-restore-2026-09-06.log`. Fire OS transport_id **147**.

**Read:** userdata rebind is ACM-only again. Do not add f4.

## 93. pacman -Sy via adb reverse (no Wi-Fi, no f4) — 2026-09-06 23:19

No flash. Host CONNECT+HTTP proxy `linux/twrp-adb-proxy.py` on **127.0.0.1:3128**. `TWRP_PROXY=1 ./linux/twrp-console.sh`: ACM `/dev/ttyACM0`, `adb reverse tcp:3128 tcp:3128`. Chroot `curl -x http://127.0.0.1:3128 -I https://archlinuxarm.org/` → **HTTP/2 200**.

ALARM mirrorlist is **http://** so the proxy also forwards GET/HEAD. Pacman 7.1 Landlock sandbox fails on 5.10; enabled `DisableSandboxFilesystem` and `DisableSandboxSyscalls` in `/data/local/alarm/etc/pacman.conf`. `pacman -Sy` downloaded **core/extra/alarm/aur** dbs (extra.db 10 MiB). Watch: `docs/lab/usb-watch-twrp-adb-proxy-2026-09-06.log`. Fire OS transport_id **151**.

**Read:** package installs go through host proxy + `adb reverse`, not Fire OS Wi-Fi and not USB ECM. Do not run omarchy-arm. Do not add f4.

## 94. omarchy-arm `install.sh --dry-run` — 2026-09-06 23:24

No flash. No Fire OS Wi-Fi. No f4. Pacman needed the chroot bind-mounted and `CheckSpace` / `DownloadUser` commented (5.10 has no Landlock; “not enough free disk space” was a false mount-point error; userdata has 48 GiB free). `sudo` installed. Overlay copied to `/home/alarm/omarchy-arm`.

As user `alarm`, `--profile generic-aarch64`: **Dry run complete. Nothing was changed.** Plan: 123 repo packages (includes hyprland, chromium, docker, sddm…), 3 AUR required, 8 AUR optional skipped, 13 no aarch64 build. Watch: `docs/lab/usb-watch-twrp-omarchy-dryrun-2026-09-06.log`. Fire OS transport_id **155**.

**Read:** a real `./install.sh` would pull Hyprland onto this Amazon 5.10 chroot (no working GPU compositor). Safer next: `--skip-packages` (copy `/usr/share/omarchy` only) or a trimmed package list. Do not add f4. Do not enable Fire OS Wi-Fi.

## 95. omarchy-arm `--skip-packages` — 2026-09-06 23:30

No flash. No Hyprland pacman. Userdata is `nosuid`; remounted `suid` for sudo, `chmod 750 /etc/sudoers.d`. `./install.sh --skip-packages --profile generic-aarch64 -y` as `alarm`: overlay at `/usr/share/omarchy`, **439** commands on PATH, `/etc/omarchy.conf`, skel + 150 defaults for alarm. `omarchy-apply-system` as root OK. `omarchy-provision-user` OK except missing `xdg-user-dirs-update`. CLI: **Omarchy command center**. Watch: `docs/lab/usb-watch-twrp-omarchy-skip-2026-09-06.log`. Remounted nosuid. Fire OS transport_id **159**.

**Read:** files-only Omarchy is in the ALARM chroot. Hyprland packages still not installed (no GPU compositor). Do not add f4. Do not enable Fire OS Wi-Fi.

## 96. trimmed console pacman (no Hyprland) — 2026-09-06 23:39

No flash. No Fire OS Wi-Fi. No f4. `TWRP_PROXY=1 ./linux/twrp-console.sh`: ACM `/dev/ttyACM0`, `adb reverse tcp:3128 tcp:3128`, TWRP transport_id **162**. `linux/twrp-alarm-pkg.sh` via host proxy: **39** packages (10 requested + deps), **43.94 MiB** download, **195.06 MiB** installed. `pacman -Q`: git 2.55.0-1, neovim 0.12.5-1, tmux 3.7_c-1, fzf 0.74.3-1, ripgrep 15.2.0-1, fd 10.5.0-3, bat 0.26.1-2, eza 0.23.5-2, jq 1.8.2-1, man-db 2.13.1-2. `alarm-console-pkg-ok`. `pacman -Qq hyprland chromium sddm networkmanager` empty. Gadget still **f3=acm.gs0**, **no f4**, `sys.usb.config=mtp,adb`. Watch: `docs/lab/usb-watch-twrp-alarm-pkg-2026-09-06.log`. Fire OS transport_id **163**.

**Read:** console toolchain is in the ALARM chroot. Do not run full `install.sh` (would pull Hyprland). Do not add f4. Do not enable Fire OS Wi-Fi.

## 97. alarm getty + CLI remainder — 2026-09-06 23:46

No flash. No Fire OS Wi-Fi. No f4. ACM getty now `--autologin alarm` (was root). Extra pacman via host proxy: xdg-user-dirs 0.20-1, starship 1.26.0-1, bash-completion 2.18.0-1, btop 1.4.7-1, zoxide 0.10.0-1, gum 2.0.0-1 (plus hicolor-icon-theme). `xdg-user-dirs-update` OK (Documents/Downloads/Music/Pictures/Videos). Host `/dev/ttyACM0` prompt **`[alarm@localhost ~]$`**. `omarchy-provision-user` still hits missing `hyprctl` / `update-desktop-database` (expected without a compositor). Gadget **f3=acm.gs0**, **no f4**, `sys.usb.config=mtp,adb`. Watch: `docs/lab/usb-watch-twrp-alarm-cli-2026-09-06.log`. Remounted nosuid. Fire OS transport_id **167**.

**Read:** serial console is the `alarm` user. Do not run full `install.sh`. Do not add f4. Do not enable Fire OS Wi-Fi.

## 98. host ACM attach + desktop-file-utils — 2026-09-06 23:51

No flash. No Fire OS Wi-Fi. No f4. `linux/twrp-serial.sh` → `screen /dev/ttyACM0 115200`. Pacman `desktop-file-utils` 0.28-1 (`update-desktop-database`). Fresh getty now shows starship **`~ ❯`**; `whoami` → **alarm**. Gadget **f3=acm.gs0**, **no f4**. Watch: `docs/lab/usb-watch-twrp-serial-2026-09-06.log`. Remounted nosuid. Fire OS transport_id **171**.

**Read:** attach with `./linux/twrp-console.sh` then `./linux/twrp-serial.sh`. Do not run full `install.sh`. Do not add f4. Do not enable Fire OS Wi-Fi.

## 99. TWRP DRM probe (read-only) — 2026-09-07 00:01

No flash. No Hyprland pacman. `linux/twrp-drm-probe.sh` on Amazon 5.10 TWRP:

| Item | Result |
|---|---|
| `/dev/dri/card0` | yes (`226:0`, `crw-rw-rw-`) |
| render node | **none** (no `renderD*`) |
| `/dev/fb*` / `/proc/fb` | **none** (no fbdev emulation) |
| DRM | `mediatek 1.0.0` on `1c01d000.vdosys_config` |
| Connector | `card0-DSI-1` **connected**, **enabled**, mode **1200x2000** |
| Panel module | `panel_nt36523b_wuxga_dsi_vdo` (plus unused ili9882t/ft8205) |
| Mali | `13000000.mali` **waiting_for_supplier**; no mali/panfrost module |
| GPU | `gpufreq` platform node; no render driver in recovery |

Dump: `docs/lab/drm-probe-twrp-2026-09-06.txt`. Watch: `docs/lab/usb-watch-twrp-drm-probe-2026-09-06.log`. Fire OS transport_id **174**.

**Read:** TWRP already has KMS `card0` for the NT36523B at 1200×2000. That is Amazon `mediatek-drm`, not Panfrost, and there is no render node. Hyprland still cannot run here. Do not `pacman -S hyprland`. Do not flash `boot`. Our 7.2.3 `sunstone.config` still has `# CONFIG_DRM is not set`.

## 100. TWRP dumb-buffer SETCRTC — 2026-09-07 00:08

No flash. No Hyprland. Static aarch64 `linux/kms-dumb` on Amazon 5.10 TWRP `/dev/dri/card0`:

| Step | Result |
|---|---|
| GETRESOURCES | 3 CRTCs, 1 connector, 2 encoders |
| GETCONNECTOR | id **32**, type DSI, **connected**, mode **1200×2000** clock 167112 |
| SET_MASTER | **EBUSY (16)** — TWRP already DRM master |
| CREATE_DUMB | handle=1 pitch=4800 size=9 600 000 (1200×2000×4) |
| ADDFB | fb_id=114 |
| SETCRTC | **EPERM (13)** |

Dump: `docs/lab/kms-dumb-twrp-2026-09-07.txt`. Watch: `docs/lab/usb-watch-twrp-kms-dumb-2026-09-07.log`. Fire OS transport_id **177**.

**Read:** Amazon KMS **does** accept dumb buffers. Recovery **owns the CRTC**, so userspace cannot pageflip. Same EPERM would hit Hyprland in this chroot. Do not kill TWRP to steal master. Do not `pacman -S hyprland`. Next compositor path is Linux as PID 1 (not recovery) with DRM, or wait for a kernel we can console.

## 101. who holds TWRP `card0` — 2026-09-07 00:14

No flash. No kill. `/proc/*/fd` on Amazon 5.10 TWRP:

| PID | Cmd | PPid | `card0` | Notes |
|---|---|---|---|---|
| 1 | `/system/bin/init second_stage` | 0 | no | Android init, not recovery |
| **420** | `/system/bin/recovery` | 1 | **yes** | TWRP UI / DRM master |
| **482** | `/system/bin/recovery` | 420 | **yes** | child, `ffs_epfile_io` (USB gadget) |
| 492 | `adbd` | 1 | no | ADB stays if 420 dies; **gadget ffs is 482** |

Dump: `docs/lab/drm-holders-twrp-2026-09-07.txt`. Watch: `docs/lab/usb-watch-twrp-drm-holders-2026-09-07.log`. Fire OS transport_id **180**.

**Read:** recovery is not PID 1, but killing it would take the USB FunctionFS child with it. Do not kill recovery. SETCRTC still EPERM until Linux is PID 1 (or a ramdisk that is not TWRP GUI). Do not `pacman -S hyprland`. Do not re-flash linuxrd (non-TWRP ramdisk bounced at 57s).

## 102. amazon510 kmsrd isolation — 2026-09-07 00:20

Recovery-only. TWRP 5.10 kernel + busybox ramdisk that `insmod`s `modules.load.recovery` (includes `mediatek-drm.ko`) then `/bin/kms-dumb`. SHA-256 `b08d6dd8e84f428f4502a5af7cc9e11acaadd488ee2e79e7cf0b4397bc1b2bd8`. Flash recovery OKAY. Fire OS fallback OK. `adb reboot recovery`: empty USB **7–43s**, preloader **44–46s**, Fire OS bounce **`1949:06b8` at 57s** — **same as linuxrd §86 / stock §74**. No gadget. TWRP restored. Fire OS transport_id **183**. Watch: `docs/lab/usb-watch-kmsrd-2026-09-07.log`.

Host cannot see glass. Operator (2026-09-07): **a flash on glass without the Amazon logo**; color not identified. That **interrupts LK splash** (the glass bar this unit uses). Not a color ID, not a stay-in-recovery.

**Read:** busybox ramdisk still cannot stay in recovery (USB bounce 57s). Do not re-flash kmsrd or linuxrd unless the next pack has a **distinct pattern** (not a solid field). Do not kill TWRP recovery. Next unique variable is **TWRP ramdisk without the GUI binary**, or a striped `kms-dumb` so the flash is identifiable. Do not `pacman -S hyprland`. Do not flash `boot`.

## 103. kmsrd stripes — 2026-09-07 00:25

One variable vs §102: `kms-dumb` paints **64px horizontal stripes** `0x00FF00FF` / `0x0000FF00` (magenta/green) instead of a solid field. SHA-256 `61253f8dcb2648906ef1c743db1874d995c360f887e9cb6a9ccce3ef852c6bb6`. Recovery-only. Fire OS fallback OK. `adb reboot recovery`: empty **7–43s**, preloader **44–46s**, bounce **`1949:06b8` at 57s** (same USB as §102). TWRP restored. Transport_id **186**. Watch: `docs/lab/usb-watch-kmsrd-stripe-2026-09-07.log`.

Host cannot see glass. **Look for bands**, not a logo and not a solid color.

**Read:** do not re-flash this SHA. Report whether stripes appeared. Do not `pacman -S hyprland`. Do not flash `boot`.

## 104. kmsrd quadrants + blink — 2026-09-07 00:31

One variable vs §103: four **quadrants** (red / green / blue / white) then **invert every 1s** for 40s. SHA-256 `524a517c636c2ef3b0428acd7f933365e54aee8011f309b71aac306276758311`. Recovery-only. Bounce **`1949:06b8` at 57s** again. TWRP restored. Transport_id **189**. Watch: `docs/lab/usb-watch-kmsrd-quad-2026-09-07.log`.

Host cannot see glass. Operator asked for a different pattern after an unreadable flash.

**Read:** do not re-flash this SHA. Report quadrants/blink vs another logo-less flash. Do not `pacman -S hyprland`. Do not flash `boot`.

## 105. glass was LK “RECOVERY mode”, not kms-dumb — 2026-09-07

Operator on the quadrant+blink boot: **no color blocks**. Tiny print **lower left: “RECOVERY mode”**.

That is **not** SETCRTC. TWRP GUI is a full screen, not corner text. RGBW quadrants were never seen. The earlier “flash without the Amazon logo” matches **LK’s recovery-boot watermark** (normal boots show the Amazon logo; `reboot recovery` shows “RECOVERY mode”), not Linux taking the panel.

USB bounce at 57s unchanged. Do **not** re-flash kmsrd/linuxrd (same ramdisk class, same bounce). Do not treat LK recovery text as compositor proof.

**Read:** kms-dumb did **not** own glass. Next unique variable is still **TWRP ramdisk without `/system/bin/recovery` GUI** (that ramdisk stays and already owns DRM). Do not `pacman -S hyprland`. Do not flash `boot`.

## 106. TWRP ramdisk, recovery binary = kms-dumb — 2026-09-07 00:39

One variable vs official TWRP: `/system/bin/recovery` replaced by static `kms-dumb` (RGBW quadrants, 1Hz invert). SHA-256 `c6063fe9cec67aa55f1edd892d597e02b15c29d92424a17389707ba2d9179d97`. Recovery-only. Fire OS fallback OK. `adb reboot recovery`: empty **7–25s**, then **`18d1:d001` from 26s through 90s** (no `18d1:4ee2` MTP, no Fire OS bounce at 57s). TWRP restored. Transport_id **192**. Watch: `docs/lab/usb-watch-twrpkms-2026-09-07.log`.

This ramdisk **stays** (unlike busybox kmsrd). USB is Google `d001`, not TWRP MTP. Glass: **ask** — quadrants/blink vs LK “RECOVERY mode”.

**Read:** do not re-flash this SHA until the operator reports glass. Do not `pacman -S hyprland`. Do not flash `boot`.

## 107. glass: RGBW blocks — 2026-09-07

Operator on §106 twrpkms: **saw all of the color blocks, not the Amazon logo.**

That is **SETCRTC on Amazon `mediatek-drm` `card0`** (dumb buffer, no Panfrost, no Hyprland). TWRP ramdisk without the GUI binary both **stays** and **owns the panel**. Busybox kmsrd (§102–§104) did not.

**Read:** do not re-flash twrpkms `c6063fe9…` unless the payload changes. Hyprland still needs a GPU/render node (Mali was `waiting_for_supplier` on TWRP). Do not `pacman -S hyprland` into the ALARM chroot expecting glass. Do not flash `boot`.

## 108. twrpkms via ALARM chroot starter — 2026-09-07 00:50

One variable vs §106: `init.recovery.service.rc` runs `start-kms.sh`, which `chroot /data/local/alarm /bin/kms-dumb` if present, else ramdisk `/system/bin/kms-dumb`. Infinite blink. Pushed `kms-dumb` to `/data/local/alarm/bin` from TWRP. SHA-256 `1033a190fc4cf62ae50fabaa6784effef8840af209ab1891663c202446c8b9b5`. USB **`18d1:d001` 26–90s**, no 57s bounce. TWRP restored. Transport_id **197**. Watch: `docs/lab/usb-watch-twrpkms-alarm-2026-09-07.log`.

Same RGBW pattern as §107, so glass **cannot** tell ALARM vs ramdisk fallback. **Ask** if blocks showed again.

**Read:** do not re-flash this SHA until the operator reports glass. Next pattern split (ALARM vs fallback) only if needed. Do not `pacman -S hyprland`. Do not flash `boot`.

## 109. glass: blocks again on ALARM starter — 2026-09-07

Operator on §108: **saw the color blocks again.** SETCRTC still works with `start-kms.sh`. ALARM chroot vs ramdisk fallback is **still not proven** (identical RGBW).

**Read:** next unique variable is a **different pattern inside the chroot** (e.g. ALARM=solid/other, ramdisk=RGBW) so glass names the path. Do not `pacman -S hyprland`. Do not flash `boot`. Do not re-flash kmsrd/linuxrd.

## 110. twrpkms split pattern (ALARM half vs ramdisk quad) — 2026-09-07 00:58

One variable vs §108: `kms-dumb` argv. ALARM chroot runs `kms-dumb half` (left red / right white, full height). Ramdisk fallback runs `kms-dumb quad` (RGBW quadrants). Packed SHA-256 `5ee6e6c8a6a244e350adab706120e51ee5a76c2f095ad84e9321a5799c81a09e`. ELF SHA-256 `5faddd2a521c0e9f0a13940d54caade55234d4859f6d2bb535c95de527dcd30b`. Recovery-only. Fire OS fallback OK. `adb reboot recovery`: empty **7–25s**, then **`18d1:d001` from 26s through 90s** (no `18d1:4ee2`, no Fire OS bounce at 57s). TWRP restored. Transport_id **202**. Watch: `docs/lab/usb-watch-twrpkms-split-2026-09-07.log`.

Glass is **not** proven from USB. **Ask:** two huge fields (ALARM chroot) vs four RGBW blocks (ramdisk fallback) vs Amazon logo vs tiny “RECOVERY mode”.

**Read:** do not re-flash this SHA until the operator reports glass. Do not `pacman -S hyprland`. Do not flash `boot`. Do not re-flash kmsrd/linuxrd/0007–0009.

## 111. glass: color blocks on split pattern — 2026-09-07

Operator on §110: **“color blocks.”** Same phrase as §107/§109 RGBW quadrants. They did **not** say two huge fields / two halves. Treat as **ramdisk `kms-dumb quad`** (four RGBW), not ALARM `half`, unless they correct.

SETCRTC still paints. ALARM **chroot did not** (or was indistinguishable and they meant the old 4-block look).

**Read:** next unique is **skip chroot** — `exec /data/local/alarm/bin/kms-dumb half` if that path is executable, else ramdisk `quad`. One variable: userdata binary without chroot. Do not re-flash SHA `5ee6e6c8…`. Do not `pacman -S hyprland`. Do not flash `boot`. Do not re-flash kmsrd/linuxrd.

## 112. twrpkms skip chroot (userdata kms-dumb half) — 2026-09-07 01:08

One variable vs §110: `start-kms.sh` `exec "$DEST/bin/kms-dumb" half` if executable (no chroot, no bind mounts), else ramdisk `kms-dumb quad`. Packed SHA-256 `f12ae47473a830b469adf6e4fadbc032a2f8899d43ff4f2bd826a999c2a17e95`. ELF unchanged `5faddd2a521c0e9f0a13940d54caade55234d4859f6d2bb535c95de527dcd30b`. Recovery-only. Fire OS fallback OK. `adb reboot recovery`: empty **7–24s**, then **`18d1:d001` from 25s through 90s** (no `18d1:4ee2`, no Fire OS bounce at 57s). TWRP restored. Transport_id **207**. Watch: `docs/lab/usb-watch-twrpkms-nochroot-2026-09-07.log`.

Glass is **not** proven from USB. **Ask:** two huge fields (userdata binary) vs four RGBW blocks (ramdisk fallback).

**Read:** do not re-flash this SHA until the operator reports glass. Do not `pacman -S hyprland`. Do not flash `boot`. Do not re-flash kmsrd/linuxrd/0007–0009.

## 113. glass: color blocks on skip-chroot — 2026-09-07

Operator on §112: **“color blocks.”** Same phrase as §107/§109/§111 RGBW quadrants, not two huge fields. Treat as **ramdisk `kms-dumb quad`**. Userdata `/data/local/alarm/bin/kms-dumb half` did **not** run.

Likely: twrpkms replaced `/system/bin/recovery` (the TWRP GUI that mounts `/data`). `start-kms.sh` waits for `card0` only, then `-x` fails and falls through to quad.

**Read:** next unique is **wait for the userdata binary** (same 30s loop as `card0`) before the `-x` check. Do not re-flash SHA `f12ae474…`. Do not `pacman -S hyprland`. Do not flash `boot`. Do not re-flash kmsrd/linuxrd.

## 114. tree copy Ubuntu → Omarchy; wait-for-userdata pack — 2026-09-07 13:25

Directory copied to this Omarchy 4.0.2 host (`buildhost`). No flash.

Integrity: undo-kit `SHA256SUMS` 17/17 OK. Checkpoint images match §113 (`twrpkms` was `f12ae474…`, TWRP `bf83f32f…`, ELF `5faddd2a…`, linuxrd `cb2f614b…`, kmsrd `524a517c…`, stockrd `c817ba80…`, ourkern `34883ecc…`). Amonet zip `a37350c0…`. 72 tests OK. No dangling project symlinks. No `.git`.

Host gaps (not tree damage): distro `adb` missing; use `tools/platform-tools/adb` 37.0.1. Tablet `1949:06b8` on usb **3-3**, ADB **unauthorized**. User not in `docker` group. No `plugdev`, no `51-amazon-adb.rules` (USB node already has `user:user:rw-`).

One variable vs §112: `start-kms.sh` waits 30s for **both** `card0` and `/data/local/alarm/bin/kms-dumb` before the `-x` check. Packed SHA-256 `225f926e8ea23bf213dc486c1c8e6920e8335e75cda6ecf013b9e3e3b172f89d`. **Not flashed.** Isolation runner now defaults `ADB` to vendored platform-tools.

**Read:** authorize RSA on glass, then `proceed` for `./linux/iso-twrpkms.sh`. Do not re-flash kmsrd/linuxrd/0007–0009. Do not `pacman -S hyprland`.

## 115. twrpkms wait-for-userdata isolation — 2026-09-07 13:32

One variable vs §112: `start-kms.sh` waits 30s for both `card0` and `/data/local/alarm/bin/kms-dumb` before the `-x` check. Packed SHA-256 `225f926e8ea23bf213dc486c1c8e6920e8335e75cda6ecf013b9e3e3b172f89d`. ELF unchanged `5faddd2a…`. Omarchy host; RSA authorized. Isolation recovery-only. Pushed `kms-dumb` to `/data/local/alarm/bin` from TWRP. Flash recovery OKAY. Fire OS fallback OK. `adb reboot recovery`: empty **7–25s**, then **`18d1:d001` from 26s through 90s** (no `18d1:4ee2`, no Fire OS bounce at 57s). TWRP restored. Fire OS transport_id **6**. Watch: `docs/lab/usb-watch-twrpkms-waitdata-2026-09-07.log`.

Glass is **not** proven from USB. **Ask:** two huge fields (userdata `half`) vs four RGBW blocks (ramdisk `quad`) vs Amazon logo vs tiny “RECOVERY mode”.

**Read:** do not re-flash this SHA until the operator reports glass. Do not `pacman -S hyprland`. Do not flash `boot`. Do not re-flash kmsrd/linuxrd/0007–0009.

## 116. replay wait-for-userdata (operator missed glass) — 2026-09-07 13:44

Same SHA `225f926e…` as §115. Operator asked to retest to watch glass. Isolation recovery-only. Push + flash OK. Fire OS fallback OK. `adb reboot recovery`: **`18d1:d001` 26–90s**, no 57s bounce. TWRP restored. Transport_id **11**. Watch: `docs/lab/usb-watch-twrpkms-waitdata-replay-2026-09-07.log`. First run kept as `usb-watch-twrpkms-waitdata-2026-09-07-first.log`.

**Ask:** two huge fields vs four RGBW blocks. Do not re-flash SHA `225f926e…` until they report.

## 117. glass: 4 color blocks on wait-for-userdata — 2026-09-07

Operator on §116 replay: **“I saw the 4 color blocks.”** Same as §107/§109/§111/§113 RGBW quadrants, not two huge fields. Treat as **ramdisk `kms-dumb quad`**. Userdata `/data/local/alarm/bin/kms-dumb half` still did **not** run after a 30s wait for that path.

Waiting does not mount `/data`. twrpkms replaced `/system/bin/recovery` (the TWRP GUI that mounts userdata). Fstab marks userdata `latemount` + `fileencryption=aes-256-xts:…`.

**Read:** last night’s stack is **not lost**: official TWRP + ALARM ACM (`§87–§98`) + Omarchy files-only (`§95`) + SETCRTC proof (`§107`). The §108–§117 loop only asked whether userdata can own glass without the TWRP GUI; answer so far is **no**. Next unique is **mount userdata in `start-kms.sh`**, or leave twrpkms and use `./linux/twrp-console.sh`. Do not re-flash SHA `225f926e…`. Do not `pacman -S hyprland`. Do not flash `boot`. Do not re-flash kmsrd/linuxrd.

## 118. B: official TWRP ACM console (no flash) — 2026-09-07 13:53

Operator chose **B**. No partition write. `PATH=tools/platform-tools:$PATH ./linux/twrp-console.sh`: TWRP USB `18d1:4ee2` at ~25s, ADB `recovery` `twrp_sunstone` transport_id **14**. Pushed ACM-only rebind. `sys.usb.config=mtp,adb`. `f3=acm.gs0`, **no f4**. On-device `alarm agetty pid 529`. Host `/dev/ttyACM0`. Prompt **`~ ❯`**. Watch: `docs/lab/usb-watch-twrp-console-2026-09-07.log`.

Omarchy host: no distro `adb` (use vendored). `screen` 5.0.2 installed. `ttyACM0` was `root:uucp`; `user` added to `uucp` + ACL `user:user:rw-` for this node.

**Read:** attach with `./linux/twrp-serial.sh`. Do not add f4. Do not enable Fire OS Wi-Fi. Do not `pacman -S hyprland`. Do not flash `boot`.

## 119. Mali probe on TWRP (read-only) — 2026-09-07 13:57

No flash. No `insmod`. Official TWRP ADB transport_id **14**. Dump: `docs/lab/mali-probe-twrp-2026-09-07.txt`.

| Item | Result |
|---|---|
| `/dev/dri` | `card0` only — **no `renderD*`**, no `/dev/mali*` |
| DRM | `mediatek 1.1.0` scanout; DSI connected, **disabled** (TWRP blanked LCM ~75s) |
| `13000000.mali` | compatible `mediatek,mali` + `arm,mali-valhall`; **no driver**; `waiting_for_supplier=0` |
| Supplier | `platform:ged` (`mediatek,ged`); **no driver**; link status dormant |
| `ged` supplier | `platform:gpufreq`; **no driver** |
| `mtk_gpufreq.ko` | `depends=mtk_gpu_hal` |
| Firmware | `/vendor/firmware/valhall-1691526.wa` present |
| Recovery load list | `mediatek-drm.ko` etc. **No** mali/ged/gpufreq |
| Vendor modules (not loaded) | `ged.ko` `mali_kbase.ko` `mtk_gpufreq.ko` `mtk_gpu_hal.ko` `mtk_gpu_qos.ko` |
| Ramdisk extra | `clk-mt8188-mfgcfg.ko` (not in modules.load.recovery) |
| kbase | MediaTek Valhall **r25p0** Midgard tree (proprietary), not Panfrost |

Fire OS dmesg (§5) **does** probe `mali 13000000.mali` as `mali0` (DDK r26p0) after `gpufreq`. Recovery never loads that stack. Hyprland wants a DRM render node; kbase is `/dev/mali0` + binary EGL, not Mesa/Panfrost.

**Read:** do not `insmod` ged/gpufreq/kbase on TWRP unless asked (USB/crash risk). Do not `pacman -S hyprland`. Console remains `./linux/twrp-serial.sh`.

## 120. GPU module vermagic vs TWRP kernel — 2026-09-07

No `insmod`. TWRP `uname -r` = **`5.10.43-android12-9-ge7a6aa0ea53f`**. Vendor `mali_kbase.ko` / `ged.ko` / `mtk_gpufreq.ko` / `mtk_gpu_hal.ko` vermagic = **`5.10.43-android12-9-g7ec28efd738a`** (Fire OS boot kernel). `clk-mt8188-mfgcfg.ko` on the recovery ramdisk matches TWRP (`ge7a6aa0ea53f`). `mali_kbase` `depends=mtk_gpufreq,sspm,mtk_tinysys_ipi,mtk_gpu_hal,ged,mtk_gpu_qos`.

**Read:** do not `insmod` Fire OS GPU modules into TWRP. Safest GPU observation is Fire OS (those modules’ kernel) or the existing unlock-day dmesg (`Probed as mali0`). Do not flash `boot`.

## 121. Fire OS Mali via GhostLock (no flash) — 2026-09-07 14:04

No partition flash. Reboot TWRP → Fire OS. `tools/ghostlock-temp-root.sh` attempt **1 of 8** → **ROOTED**. Matched **8.3.3.5 / RS8335.2972N / 0027716721796**. Preload SHA `e9016d8c…`. OTA packages disabled again. `svc wifi disable`. Dump: `docs/lab/mali-probe-fos-2026-09-07.txt`. Log: `docs/lab/ghostlock-mali-2026-09-07.log`. Transport_id **15**.

| Item | Result |
|---|---|
| Kernel | `5.10.43-android12-9-g7ec28efd738a` (matches vendor GPU `.ko` vermagic) |
| `ro.hardware.egl` | `mali` |
| `/dev/mali0` | **yes** `10,115` `system:graphics` |
| `/dev/dri` | `card0` only — **no `renderD*`** |
| DRM | same mediatek `card0` / DSI as TWRP |
| lsmod | `mali_kbase` (15 users), `ged`, `mtk_gpufreq`, `mtk_gpu_hal`, `mtk_gpu_qos`, `sspm` |
| Probe | `DDK r26p0-01eac0`, GPU `0x3 arch 9.0.9 r0p0`, **Probed as mali0**, later `load WA firmware` |
| Wi-Fi | `wifi_on=0` |

**Read:** GPU works on Fire OS as proprietary kbase `/dev/mali0`, not a Mesa render node. Same DRM scanout as TWRP. Hyprland still has nothing to bind. Temp root dies on reboot. Do not `insmod` these modules on TWRP (`ge7a6aa0ea53f`). Do not `pacman -S hyprland`. Do not flash `boot`.

## 122. Fire OS root dump (while GhostLock live) — 2026-09-07 14:08

No flash. No persistent `system`/`vendor` writes. `linux/fos-root-dump.sh` → `/data/local/tmp/fos-root-dump` → `docs/lab/fos-root-2026-09-07/` (**150 files, 1.4 MiB**). Index: `docs/lab/fos-root-2026-09-07/INDEX.md`. Did not pull `libGLES_mali.so`. Temp root still live after pull.

Includes: full `dmesg`/`getprop`/`lsmod`/`ikconfig`, `/dev` listing, mali/ged/gpufreq sysfs, live DT GPU nodes, 16-entry OPP table (950–390 MHz), `egl.cfg` (`0 1 mali`), hwcomposer/vulkan paths, DSI 1200×2000, OTA disabled, `wifi_on=0`.

**Read:** dump is the Fire OS GPU/display reference. Temp root dies on reboot. Do not flash `boot`. Do not `pacman -S hyprland`.

## 123. twrpacm: keep TWRP GUI, auto ACM — 2026-09-07 14:14

One variable vs official TWRP: ramdisk keeps `/system/bin/recovery`; adds `start-acm.sh` (UDC none, sleep 1, `f3=acm.gs0`, **rm f4**, ALARM `agetty alarm`). Packed SHA-256 `8a3f830ad556604b9ed12a1404c2073c8c0eadd97d98a899445d7d1af07b478a`. Kernel unchanged from TWRP. Recovery-only. Fire OS fallback OK. `adb reboot recovery`: brief `d001` 21–25s, then **`18d1:4ee2` + `/dev/ttyACM0` from 31s through 90s**. No 57s bounce. Official TWRP restored. Transport_id **20**. Watch: `docs/lab/usb-watch-twrpacm-2026-09-07.log`. 75 tests OK. GhostLock died on the reboot (expected).

**Ask glass:** TWRP UI vs color blocks vs Amazon logo. USB already says TWRP stayed. Do not re-flash this SHA until they report. Do not `pacman -S hyprland`. Do not add f4.

## 124. twrpacm left on recovery — 2026-09-07 14:18

Operator asked to leave SHA `8a3f830a…` on `recovery`. Flashed recovery OKAY. Fire OS fallback OK. `adb reboot recovery`: **`18d1:4ee2` + `/dev/ttyACM0` stable at 40s**. **Did not restore official TWRP.** Device left in that recovery, transport_id **24**. Watch: `docs/lab/usb-watch-twrpacm-leave-2026-09-07.log`. Undo-kit TWRP `bf83f32f…` still on disk.

**Read:** console is `./linux/twrp-serial.sh` (no host rebind). `adb reboot recovery` from Fire OS later. Restore official TWRP only if asked. Do not add f4. Do not `pacman -S hyprland`. Do not flash `boot`.

## 125. host DRM/Panfrost config (no flash, no Image yet) — 2026-09-07 14:25

Hyprland path, host-only. `linux/sunstone.config`: `CONFIG_DRM=y`, `CONFIG_DRM_MEDIATEK=y`, `CONFIG_DRM_PANFROST=y`, `CONFIG_MTK_MMSYS=y`, `CONFIG_MTK_IOMMU=y`, `CONFIG_PHY_MTK_MIPI_DSI=y`. DTS panel stays **disabled**. 7.2.3 Panfrost already has `GPU_MODEL(g57, 0x9093)` for MT8188. Tests: `linux.tests.test_sunstone_config`. **Do not flash.**

Docker build did **not** run: user `user` not in `docker` group; `pkexec usermod` timed out (no polkit approve). No host `aarch64-linux-gnu-gcc`.

**Read:** in a user terminal, `sudo usermod -aG docker user` then `sg docker -c './linux/build-sunstone.sh "Image dtbs"'`. Do not flash the Image. Do not `pacman -S hyprland`. twrpacm stays on recovery.

## 126. 7.2.3 Image with Panfrost + mediatek-drm (host only) — 2026-09-07 14:41

Docker `sunstone-kbuild` rebuilt. `./linux/build-sunstone.sh "Image dtbs"`. **Not flashed.**

| Item | Result |
|---|---|
| `CONFIG_DRM` / `PANFROST` / `DRM_MEDIATEK` / `MTK_MMSYS` / `MTK_CMDQ` / `MTK_IOMMU` | **y** (built-in) |
| vmlinux | `panfrost_probe`, `mtk_drm_bind`, `mtk_dsi_probe` |
| `Image` | 46373376 bytes (44.23 MiB), gzip -9 **13303991** |
| DTB | `linux/build/arch/arm64/boot/dts/mediatek/mt8188-amazon-sunstone.dtb` |
| DTS panel | still **disabled** |

78 tests OK. 7.2.3 USB still dark if flashed. Do not pack onto recovery yet.

**Read:** host artifact only. twrpacm stays on the tablet. Do not `pacman -S hyprland`. Do not flash `boot`.

## 127. 7.2.3 + TWRP ramdisk isolation — USB-dark hang — 2026-09-07 14:57

One variable vs amazon510 twrpkms: kernel = 7.2.3 DRM/Panfrost Image (`linux/boot-ourkern-twrpkms.img` SHA-256 `27cd5ae352eb573d848e609ebfd1b8049cda21bbf621fe96a4ee7e4f30a6e037`). Same TWRP ramdisk/start-kms. Recovery-only. Fire OS fallback OK. `adb reboot recovery`: empty USB **7–90s**, **no** `18d1:d001`, **no** gadget, **no** Fire OS bounce at 57s (`panic=0` hang). Restore `adb reboot bootloader` failed (no USB). Operator power-hold ~40s → Fire OS `1949:06b8`. Flashed **twrpacm** back to recovery. Fire OS transport_id **27**. Watch: `docs/lab/usb-watch-ourkern-twrpkms-2026-09-07.log`.

**Read:** TWRP ramdisk does **not** make 7.2.3 stay. Do not re-flash this SHA. Do not re-flash 0007–0009/linuxrd/kmsrd. twrpacm is on recovery again. Do not `pacman -S hyprland`. Do not flash `boot`.

## 128. pstore after 7.2.3 USB-dark — empty — 2026-09-07 15:03

No flash. GhostLock on the **current** Fire OS boot (no extra reboot). `/sys/fs/pstore` mounted, **empty**. Fire OS `ramoops.mem_address=0`. No `/dev/mem`. Cache 64×4k: **no** `SUNSTONE-KMSG`. Dump: `docs/lab/pstore-fos-2026-09-07-after-ourkern-twrpkms/`. iomem gap around `0x5EC10000` (our isolation ramoops) is not claimed by Fire OS.

**Read:** the hang left no log Fire OS can read. Do not `oem mem read` (USB dies). Do not re-flash `27cd5ae3…`. Temp root live until reboot.

## 129. Panfrost of_match Amazon mali (host only) — 2026-09-07 15:06

No flash. Recovery isolation uses Amazon vendor_boot FDT (`mali@13000000` compatible `mediatek,mali`, `arm,mali-valhall`), not `mt8188-amazon-sunstone.dts`. Patch `linux/patches/0010-panfrost-sunstone-amazon-mali-compatible.patch` maps those strings to `mediatek_mt8188_data`. `./linux/build-sunstone.sh "Image dtbs"` relinked `panfrost_drv.o`. Image 46373376. **Not flashed.**

**Read:** of_match alone is not enough. Amazon mali node has no clocks, no `mali-supply`, no power-domains; IRQs are `GPU`/`MMU`/`JOB`. Do not flash. Do not `pacman -S hyprland`.

## 130. Panfrost Amazon FDT probe fallbacks (host only) — 2026-09-07 15:18

No flash. One unique vs §129: probe must tolerate that FDT. Patch `linux/patches/0011-panfrost-sunstone-amazon-fdt-probe.patch`:

| Amazon mali node | 0011 |
|---|---|
| no clocks (gate is mfgcfg `CLK_MFGCFG_BG3D`) | `clk_from_mfgcfg`: `of_clk_get(mfgcfg, 0)` |
| no `mali-supply` (`ged-supply` instead) | `amazon_sunstone_mali_data.num_supplies = 0` |
| no power-domains (3 on `gpufreq`) | `pm_from_gpufreq`: attach those by index |
| interrupt-names `GPU MMU JOB EVENT PWR` | `panfrost_platform_irq_byname` tries uppercase |

vmlinux has `amazon_sunstone_mali_data`, `panfrost_platform_irq_byname`. Image 46373376, gzip -9 **13305036**. 84 tests OK. **Not flashed.**

**Read:** still no stay-alive 7.2.3 boot, so Panfrost is untested on glass. Do not pack onto recovery. Do not re-flash `27cd5ae3…`. twrpacm stays on recovery. Do not `pacman -S hyprland`. Do not flash `boot`.

## 131. pwrap of_match Amazon mt8188 (host only) — 2026-09-07 15:24

No flash. Amazon `pwrap@10024000` compatible is `mediatek,mt8188-pwrap`, `syscon` — **no** `mediatek,mt8195-pwrap` fallback. Mainline `mt8188.dtsi` lists both; the 7.2.3 driver only matches `mt8195-pwrap`. Isolation uses Amazon FDT, so PMIC never bound (vusb33 / vmmc stay missing). Patch `linux/patches/0012-pwrap-sunstone-mt8188-compatible.patch` maps `mediatek,mt8188-pwrap` → `pwrap_mt8195`. Probe still skips `pwrap_init` when bootloader set `INIT_DONE2`. `sunstone.config` pins `CONFIG_MTK_PMIC_WRAP=y`. Image 46373376, gzip -9 **13306559**. vmlinux has `mediatek,mt8188-pwrap`. 86 tests OK. **Not flashed.**

**Read:** still no stay-alive 7.2.3 boot. Do not pack onto recovery. Do not re-flash `27cd5ae3…` / 0007–0009 / kmsrd / linuxrd. twrpacm stays on recovery. Do not `pacman -S hyprland`. Do not flash `boot`.

## 132. Amazon clock syscons underscore of_match (host only) — 2026-09-07 15:26

No flash. Amazon vendor_boot names clock providers with **underscores**; 7.2.3 matches **hyphens**.

| Amazon FDT | Mainline driver | Consumers |
|---|---|---|
| `mediatek,mt8188-pericfg_ao` | `mediatek,mt8188-pericfg-ao` | Type-C mtu3 `sys_ck` / `mcu_ck` (pericfg_ao 5, 6) |
| `mediatek,mt8188-infracfg_ao` | `mediatek,mt8188-infracfg-ao` | pwrap `spi` / `wrap` |

Without this, `clk_bulk_get` on `usb@112b1000` fails the **whole** set and 0001 NULLs every clock — including the two good pericfg gates. Patch `linux/patches/0013-clk-sunstone-amazon-syscon-underscore.patch`. Image 46373376, gzip -9 **13304649**. vmlinux has both underscore strings. 88 tests OK. **Not flashed.**

**Read:** this is the first USB-path unique since 0009. Still do not pack onto recovery unless asked. Do not re-flash `27cd5ae3…` / 0007–0009. twrpacm stays on recovery. Do not `pacman -S hyprland`. Do not flash `boot`.

## 133. pack 0013 Image into ourkern-twrpkms (host only) — 2026-09-07 15:29

No flash. `./linux/mkboot-ourkern-twrpkms.sh` with current 7.2.3 Image (0010–0013). Same TWRP ramdisk/start-kms as §127.

| Item | Value |
|---|---|
| Pack | `linux/boot-ourkern-twrpkms.img` |
| SHA-256 | `3430d60d05c7a5cad94a34300edc8695643904beae2efa8aecd217b184d39609` |
| Size | 40292352 (under recovery 48 MiB) |
| Image.gz | 13304649 |
| Old pack | `27cd5ae3…` (§127 USB-dark) — **do not re-flash that SHA** |

One variable vs §127: kernel now has 0013 (pericfg_ao/infracfg_ao of_match) plus 0010–0012. **Not flashed.** 89 tests OK.

**Read:** isolation of this SHA is recovery-only and last time hung USB-dark (power-hold). Do not flash until asked. twrpacm stays on recovery. Do not `pacman -S hyprland`. Do not flash `boot`.

## 134. 0013 ourkern-twrpkms isolation — still USB-dark — 2026-09-07 15:33

One variable vs §127: kernel = 7.2.3 with 0013 (and 0010–0012). Pack SHA-256 `3430d60d05c7a5cad94a34300edc8695643904beae2efa8aecd217b184d39609`. Recovery-only. Fire OS fallback OK. `adb reboot recovery`: empty USB **7–90s**, **no** `18d1:d001`, **no** gadget, **no** 57s bounce (`panic=0` hang). Restore: `adb reboot bootloader` failed (no USB); preloader `0e8d:2000` at ~21s of restore wait (~111s after recovery). Flashed **twrpacm** OKAY. Fire OS `1949:06b8` transport_id **29**. No operator power-hold. Watch: `docs/lab/usb-watch-ourkern-twrpkms-0013-2026-09-07.log`. iso script now `timeout 30` on restore flash + `NEED_POWER_HOLD` if no fastboot.

**Read:** 0013 did **not** make 7.2.3 USB stay. Do not re-flash SHA `3430d60d…` or `27cd5ae3…`. Do not re-flash 0007–0009/linuxrd/kmsrd. twrpacm is on recovery. Do not `pacman -S hyprland`. Do not flash `boot`. Ask glass if they saw color blocks vs Amazon logo vs black.

## 135. first SUNSTONE-KMSG after 0013 hang — 2026-09-07 15:40

No flash. `adb reboot recovery` (twrpacm). Pulled cache 64×4k: **`SUNSTONE-KMSG` at offset 0** (MMC write landed). Dump: `docs/lab/cache-kmsg-2026-09-07-0013.bin` / `.txt` (~61 KiB of 7.2.3 printk). Kernel `7.2.3-dirty #53`. Device left in TWRP ADB `18d1:4ee2` transport_id **31**.

| Time | What |
|---|---|
| 14.45s | tphy: PHY clocks `-EPROBE_DEFER`; using bootloader state |
| 16.30s | `clk: failed to reparent top_usb_top_2p to univpll_d6_d2: -22` |
| 16.31s | `mtu3 112b1000.usb: ssusb0: keeping bootloader USB2 PHY` |
| 16.37s | `g_serial ready`; **`gadget (high-speed) pullup D+`** |
| 16.54s | MMC `vmmc/vqmmc missing (-517)`; cache still writes later |
| 17.30s | `sunstone-gserial: reprobe -16` (already registered) |
| 16.13s | panfrost: `gpufreq pd 0 attach failed: -2` |
| 27.66s | usb1 (pogo) still deferred: no extcon |
| 37–97s | `sunstone-kmsg: wrote ~60k to cache` (volname 179:24) |

Host USB watch was empty 7–90s. Software pulled D+; the wire did not enumerate (`0525:` never appeared). Assigned-clock parent `-22` is the next USB unique. Do not un-skip tphy analog. Do not re-flash `3430d60d…`.

**Read:** 0013 got MMC + mtu3 probe. Host still saw no gadget. Next unique is the USB mux reparent (`top_usb_top_2p` ← `univpll_d6_d2` EINVAL), host-only until asked to flash. Console: `./linux/twrp-serial.sh`. Do not `pacman -S hyprland`. Do not flash `boot`. Do not `oem mem read`.

## 136. tphy defer clocks (host only) — 2026-09-07 15:58

No flash. The mux `-22` is a **red herring**: Amazon 5.10 `clk-mt8188.ko` `usb_2p_parents` is the same four names as mainline (`clk26m`, `univpll_d5_d4`, `univpll_d6_d4`, `univpll_d5_d2`) — **no** `univpll_d6_d2`. Assigned-clocks would fail on Fire OS too; USB still works there because LK already set the mux.

SUNSTONE-KMSG unique: Type-C tphy at 14.45s got `-EPROBE_DEFER` for clocks, **swallowed it**, bound with NULL clocks, so 0007’s 214→202 remap never ran. Patch `linux/patches/0014-tphy-sunstone-defer-clocks.patch`: return `-EPROBE_DEFER` so tphy waits for topckgen. Analog still skipped (0009). Packed `linux/boot-ourkern-twrpkms.img` SHA-256 `914e71337bb9d0c16a6e0d235dea8f3a85ffaba75a098dc71f7d02da5aa3d4b9`. **Not flashed.**

**Read:** do not add `univpll_d6_d2` as a 5th USB mux parent (would write mux select 4). Do not un-skip tphy analog. Do not re-flash `3430d60d…` / `27cd5ae3…`. Isolation of `914e7133…` only if asked. Console: `./linux/twrp-serial.sh`. Do not `pacman -S hyprland`. Do not flash `boot`.

## 137. 0014 isolation — tphy deferred; host still empty — 2026-09-07 16:00

One variable vs §134: 0014 (tphy returns `-EPROBE_DEFER`). Pack SHA-256 `914e71337bb9d0c16a6e0d235dea8f3a85ffaba75a098dc71f7d02da5aa3d4b9`. Recovery-only. Fire OS fallback OK. `adb reboot recovery`: empty USB **7–90s**, no gadget, no bounce. twrpacm restored via delayed preloader (~111s). Cache kmsg `#54`: `docs/lab/cache-kmsg-2026-09-07-0014.txt`. Watch: `docs/lab/usb-watch-ourkern-twrpkms-0014-2026-09-07.log`. Device left in TWRP transport_id **36**.

| vs §135 (#53) | §137 (#54) |
|---|---|
| tphy: `PHY clocks unavailable (-517); using bootloader state` | **gone** — tphy did not bind without clocks |
| mtu3 keep_bl + D+ pullup | same, plus **`phy-0 unavailable (-517); using bootloader PHY`** |
| host `0525:` | still none |

0014 did what it said. mtu3 still swallowed phy `-EPROBE_DEFER` (0001) and pulled D+ with a NULL phy. Host still saw nothing. Do not re-flash `914e7133…`. Do not un-skip analog.

**Read:** next unique is mtu3 also returning `-EPROBE_DEFER` on phy get (instead of NULL phy), host-only until asked. Or leave keep_bl NULL-phy and look at D+ electrically. Console: `./linux/twrp-serial.sh`. Do not `pacman -S hyprland`. Do not flash `boot`.

## 138. mtu3 defer phy get (host only) — 2026-09-07 16:06

No flash. One variable vs 0001: `devm_of_phy_get_by_index` `-EPROBE_DEFER` now **returns** instead of NULLing phy-0. Other phy errors still warn+continue (keep_bl). Analog still skipped (0009). Patch `linux/patches/0015-mtu3-sunstone-defer-phy.patch`. Pack `linux/boot-ourkern-twrpkms.img` SHA-256 `469390e7c123670bb6df591765e2ca1bbcc2119ce1d7ef4333beef3abb4aba15`. **Not flashed.**

**Read:** isolation of `469390e7…` only if asked. Do not re-flash `914e7133…` / `3430d60d…`. Do not un-skip tphy analog. Console: `./linux/twrp-serial.sh`. Do not `pacman -S hyprland`. Do not flash `boot`.

## 139. 0015 isolation — phy chain waits; host still empty — 2026-09-07 16:07

One variable vs §137: 0015 (mtu3 returns phy `-EPROBE_DEFER`). Pack SHA-256 `469390e7c123670bb6df591765e2ca1bbcc2119ce1d7ef4333beef3abb4aba15`. Recovery-only. Fire OS fallback OK. USB empty **7–90s**. twrpacm restored. Cache kmsg `#55`: `docs/lab/cache-kmsg-2026-09-07-0015.txt`. Watch: `docs/lab/usb-watch-ourkern-twrpkms-0015-2026-09-07.log`. Device left in TWRP transport_id **41**.

| | §137 #54 | §139 #55 |
|---|---|---|
| tphy clocks `-517` swallow | gone | gone |
| mtu3 `phy-0 unavailable (-517)` | yes | **gone** |
| `g_serial: couldn't find an available UDC` | no | **16.35s** (mtu3 not up yet) |
| keep_bl + D+ pullup | 16.37s | **17.05s** |
| host `0525:` | none | none |

0015 did what it said: tphy got clocks, mtu3 got a phy, then D+ pullup. Host still saw nothing. Software gadget path is complete; remaining gap is the wire (analog still skipped). Do not re-flash `469390e7…`. Do not un-skip tphy analog unless they ask in writing.

**Read:** next unique is still analog/PHY line, which 0009 skipped on purpose (§31). Ask before touching that. Console: `./linux/twrp-serial.sh`. Do not `pacman -S hyprland`. Do not flash `boot`.

## 140. keep_bl phy_power_on VBUSVALID (host only) — 2026-09-07 16:15

No flash. Analog init still skipped (0009 / `u2_phy_instance_init`). One variable: `ssusb_phy_power_on` no longer returns early on `keep_bl_phy`. That path only sets OTG VBUS compare + `VBUSVALID`/`AVALID` (not PLL/xcvr init). MAC logged D+ pullup with session invalid; PHY may never have presented D+. Patch `linux/patches/0016-mtu3-sunstone-keep-bl-phy-power-on.patch`. Pack SHA-256 `7d813eca467b693dd93b71b4f418f438381b611fbc049ff3cca42f63e9838f2c`. **Not flashed.** IP reset still skipped.

**Read:** isolation of `7d813eca…` only if asked. Do not un-skip analog init. Do not re-flash `469390e7…`. Console: `./linux/twrp-serial.sh`. Do not `pacman -S hyprland`. Do not flash `boot`.

## 141. 0016 isolation — VBUSVALID; host still empty — 2026-09-07 16:18

One variable vs §139: 0016 (`phy_power_on` / VBUSVALID). Pack SHA-256 `7d813eca467b693dd93b71b4f418f438381b611fbc049ff3cca42f63e9838f2c`. Recovery-only. Fire OS fallback OK. USB empty **7–90s**. twrpacm restored. Cache kmsg `#56`: `docs/lab/cache-kmsg-2026-09-07-0016.txt`. Watch: `docs/lab/usb-watch-ourkern-twrpkms-0016-2026-09-07.log`. Device left in TWRP transport_id **46**.

Same as #55: no phy `-517`, keep_bl, D+ pullup at 17.05s, g_serial no-UDC then ready. Host never saw `0525:`. VBUSVALID did not put D+ on the wire. Analog init still skipped. Do not re-flash `7d813eca…`. Do not un-skip analog unless they ask in writing.

**Read:** software + session-valid still not enough. Remaining gap is analog init (0009). Console: `./linux/twrp-serial.sh`. Do not `pacman -S hyprland`. Do not flash `boot`.

## 142. clear FORCE_SUSPENDM/UART (host only) — 2026-09-07 16:24

No flash. Analog init (`u2_phy_instance_init`) still skipped. One variable: on USB2 `phy_init`, clear `P2C_FORCE_UART_EN | P2C_FORCE_SUSPENDM` only. If those bits stuck, MAC D+ pullup never reaches the wire. Patch `linux/patches/0017-tphy-sunstone-clear-force-suspendm.patch`. Pack SHA-256 `c27ea4b7b6d6f07cee3978cd6240e6078e0813ba950d8ac6712dab7caffab6f4`. **Not flashed.**

**Read:** isolation of `c27ea4b7…` only if asked. Do not un-skip analog init. Do not re-flash `7d813eca…`. Console: `./linux/twrp-serial.sh`. Do not `pacman -S hyprland`. Do not flash `boot`.

## 143. 0017 isolation — FORCE_SUSPENDM/UART clear; host still empty — 2026-09-07 16:31

One variable vs §141: 0017 (USB2 `phy_init` clears `P2C_FORCE_UART_EN | P2C_FORCE_SUSPENDM` only). Pack SHA-256 `c27ea4b7b6d6f07cee3978cd6240e6078e0813ba950d8ac6712dab7caffab6f4`. Recovery-only. Fire OS fallback OK. USB empty **7–90s**. twrpacm restored via delayed preloader (~20s). Cache kmsg `#57`: `docs/lab/cache-kmsg-2026-09-07-0017.txt`. Watch: `docs/lab/usb-watch-ourkern-twrpkms-0017-2026-09-07.log`. Device left in TWRP transport_id **52**.

| | §141 #56 | §143 #57 |
|---|---|---|
| tphy clocks `-517` swallow | gone | gone |
| mtu3 `phy-0 unavailable (-517)` | gone | gone |
| `g_serial: couldn't find an available UDC` | 16.34s | **16.35s** |
| keep_bl + D+ pullup | 17.05s | **17.06s** |
| irq | 264 | 264 |
| host `0525:` | none | none |

0017 did what it said (silent bit clear; no extra kmsg line). Host never saw `0525:`. FORCE_SUSPENDM/UART was not the wire gap. Analog init (`u2_phy_instance_init`) still skipped. Do not re-flash `c27ea4b7…`. Do not un-skip analog unless they ask in writing.

**Read:** remaining USB gap is analog init (0009 / §31). Do not un-skip unless they ask **in writing**. Console: `./linux/twrp-serial.sh`. Do not `pacman -S hyprland`. Do not flash `boot`. Do not re-flash `c27ea4b7…` / `7d813eca…`.

## 144. USB2 analog init (host only) — 2026-09-07 16:38

No flash. Operator asked **in writing** to un-skip analog init. One variable vs 0017: USB2 `phy_init` calls `u2_phy_instance_init` (PLL/xcvr/BC1.1/SQTH; includes FORCE_SUSPENDM/UART clear). Type 0 still clocks-only. IP reset still skipped. `dev_info` `sunstone: USB2 analog init` so cache kmsg can prove it ran. Patch `linux/patches/0018-tphy-sunstone-usb2-analog-init.patch`. Pack SHA-256 `bb948592276ad52db301362d4566cd6a677bab4cb859d1708cf54b01d2b5f696`. **Not flashed.** 92 tests OK.

**Read:** isolation of `bb948592…` only if asked. Do not re-flash `c27ea4b7…`. Do not un-skip IP reset. Console: `./linux/twrp-serial.sh`. Do not `pacman -S hyprland`. Do not flash `boot`.

## 145. 0018 isolation — USB gadget enumerates — 2026-09-07 16:50

One variable vs §143: 0018 (USB2 `u2_phy_instance_init`). Pack SHA-256 `bb948592276ad52db301362d4566cd6a677bab4cb859d1708cf54b01d2b5f696`. Recovery-only. Fire OS fallback OK (`1949:06b8` at 18s). `adb reboot recovery`: empty USB **7–28s**, then **`0525:a4a7` CDC ACM from 29s through 90s** (no `18d1:d001`, no Fire OS bounce at 57s). twrpacm restored via delayed preloader (~21s of restore wait). Fire OS then `adb reboot recovery`. Device left in TWRP ADB `18d1:4ee2` transport_id **57**. Watch: `docs/lab/usb-watch-ourkern-twrpkms-0018-2026-09-07.log`. Cache kmsg `#58`: `docs/lab/cache-kmsg-2026-09-07-0018.txt`. Host: `docs/lab/host-dmesg-0018-gadget.txt`.

| | §143 #57 | §145 #58 |
|---|---|---|
| analog init | skipped | **`mtk-tphy … sunstone: USB2 analog init` at 17.048s** |
| keep_bl + D+ pullup | 17.06s | 17.05s |
| host `0525:` | none | **`0525:a4a7` Gadget Serial v2.4** 16:47:47–16:49:07 |
| Manufacturer | — | `Linux 7.2.3-dirty with mtu3` |
| host `ttyACM0` | no | **yes** (`cdc_acm 3-3:2.0`) |
| panfrost | `gpufreq pd 0 attach failed: -2` | same `-2` |

0018 did what it said. Analog init was the wire gap. 7.2.3 USB gadget **stayed** for the 90s watch. Isolation still restored twrpacm (no getty on `ttyGS0` this ramdisk). Do not re-flash `bb948592…`. Do not un-skip IP reset.

Glass is **not** proven from USB. **Ask:** four RGBW blocks vs Amazon logo vs tiny “RECOVERY mode” vs black.

**Read:** console Linux on USB gadget is proven. Next unique is a **getty on `ttyGS0`** (host pack) or Panfrost `gpufreq` PD, or the Amazon 5.10 userdata-glass tangent. Isolation of a new SHA only if asked. Console: `./linux/twrp-serial.sh` (twrpacm). Do not `pacman -S hyprland`. Do not flash `boot`. Do not re-flash `bb948592…` / `c27ea4b7…`.

## 146. Panfrost PD: mt6359 regulators node + genpd defer (host only) — 2026-09-07 17:04

No flash. Operator picked Panfrost PD. §145 kmsg: `gpufreq pd 0 attach failed: -2` at 16.12s, then `power-controller … mfg0@0: failed to get power supply` still pending at 27s.

Root cause (one chain):

1. dtbo3 puts `domain-supply = <&mt6359_vproc2_reg>` on `mfg0`.
2. Mainline `mt6359-regulator` looks for PMIC child **`regulators`**. Amazon vendor_boot names it **`mt6359regulator`** (`compatible = "mediatek,mt6359-regulator"`). `buck_vproc2` never gets an `rdev->dev.of_node`, so `of_regulator_dev_lookup` returns `-EPROBE_DEFER` forever.
3. Panfrost `of_genpd_add_device` returns **`-ENOENT`** (not `-EPROBE_DEFER`) when scpsys has not registered. Probe is fatal; even a later genpd bind would not retry. Panfrost also runs **before** mt6359 (~16.12s vs ~16.16s).

Patches (both required for a live Panfrost attach; one isolation):

| Patch | What |
|---|---|
| `0019` | `of_get_compatible_child(..., "mediatek,mt6359-regulator")` if `"regulators"` missing; set `config.of_node` to `buck_*`. kmsg: `sunstone: mt6359 regulators from %pOF` |
| `0020` | `of_genpd_add_device` `-ENOENT` → `-EPROBE_DEFER` |

Packed `linux/boot-ourkern-twrpkms.img` SHA-256 `138b057394de7c8f739d9110358ea8cec104822f5c828bf49659e1f713bcb18d`. Size 40288256. vmlinux has `sunstone: mt6359 regulators from`. 95 tests OK. **Not flashed.** Do not re-flash `bb948592…`.

**Read:** isolation of `138b0573…` only if asked. Do not un-skip IP reset. Do not `pacman -S hyprland`. Do not flash `boot`. Console: `./linux/twrp-serial.sh`.

## 147. 0019+0020 isolation — mfg0 supply gone; vdec0 blocks scpsys — 2026-09-07 17:10

One variable vs §145: 0019+0020. Pack SHA-256 `138b057394de7c8f739d9110358ea8cec104822f5c828bf49659e1f713bcb18d`. Recovery-only. Fire OS fallback OK. `adb reboot recovery`: empty **7–28s**, then **`0525:a4a7` 29–90s** (gadget=1). twrpacm restored via delayed preloader (~20s). Device left in TWRP ADB `18d1:4ee2` transport_id **62**. Watch: `docs/lab/usb-watch-ourkern-twrpkms-0019-2026-09-07.log`. Cache kmsg `#59`: `docs/lab/cache-kmsg-2026-09-07-0019.txt`.

| | §145 #58 | §147 #59 |
|---|---|---|
| `sunstone: mt6359 regulators from` | no | **`/pwrap@10024000/mt6359/mt6359regulator` at 16.15s** |
| `gpufreq pd 0 attach failed: -2` | 16.12s | **gone** |
| panfrost fatal | yes | **gone** |
| `mfg0@0: failed to get power supply` | 27.67s | **gone** |
| power-controller pending | mfg0 supply | **`vdec0@22: failed to get child domain id`** |
| `13000000.mali` | fatal -2 | **deferred (reason unknown)** |
| host `0525:a4a7` | 29–90s | **29–90s** |

0019 and 0020 did what they said. scpsys still never registers genpd because Amazon `vdec0@22` (nested under vppsys0/vdosys0) fails `scpsys_add_one_domain` and aborts the whole power-controller. Mali waits. Do not re-flash `138b0573…`.

Glass is **not** proven from USB. **Ask:** four RGBW blocks vs Amazon logo vs tiny “RECOVERY mode” vs black.

**Read:** next unique is vdec0 (or skip non-MFG subdomain failure) so mfg genpd can bind. Isolation of a new SHA only if asked. Console: `./linux/twrp-serial.sh`. Do not `pacman -S hyprland`. Do not flash `boot`. Do not re-flash `138b0573…` / `bb948592…`.

## 148. skip non-MFG scpsys subdomain (host only) — 2026-09-07 17:58

No flash. One variable vs §147: if `scpsys_add_one_domain` fails on an mt8188 child with `reg` > `MT8188_POWER_DOMAIN_MFG4`, log and **continue** instead of `scpsys_domain_cleanup` (which dropped mfg0–4). Patch `linux/patches/0021-scpsys-sunstone-skip-non-mfg-subdomain.patch`. kmsg: `sunstone: skip subdomain %pOF (%d)`. Packed `linux/boot-ourkern-twrpkms.img` SHA-256 `6ed17b5315aaa75e5472c1fb24f6fa24c2fa99fe7d4a8ba4ab26b8f6e331333b`. Size 40292352. vmlinux has the skip string. 97 tests OK. **Not flashed.** Do not re-flash `138b0573…`.

**Read:** isolation of `6ed17b53…` only if asked. Do not un-skip IP reset. Do not `pacman -S hyprland`. Do not flash `boot`. Console: `./linux/twrp-serial.sh`.

## 149. 0021 isolation — scpsys bound; panfrost device_link — 2026-09-07 18:04

One variable vs §147: 0021 skip non-MFG subdomain. Pack SHA-256 `6ed17b5315aaa75e5472c1fb24f6fa24c2fa99fe7d4a8ba4ab26b8f6e331333b`. Recovery-only. Fire OS fallback OK. `adb reboot recovery`: **`0525:a4a7` 29–90s**. twrpacm restored. Device left in TWRP ADB `18d1:4ee2` transport_id **67**. Watch: `docs/lab/usb-watch-ourkern-twrpkms-0021-2026-09-07.log`. Cache kmsg `#60`: `docs/lab/cache-kmsg-2026-09-07-0021.txt`.

| | §147 #59 | §149 #60 |
|---|---|---|
| `sunstone: skip subdomain` | no | **5** (vdec0/cam_sub*/vdosys1/dip, `-517`/`-22`) |
| `vdec0@22: failed to get child domain id` pending | yes | **gone** |
| power-controller pending | yes | **gone** (bound) |
| `gpufreq pd 0 attach failed: -2` | no | no |
| panfrost | mali deferred | **`panfrost-pd.0: adding device link failed!`** then GPU init fatal |
| host `0525:a4a7` | 29–90s | **29–90s** |

0021 did what it said. mfg genpd stayed. Next unique is `device_link_add(..., DL_FLAG_RPM_ACTIVE)` failing on `panfrost-pd.0` (gpufreq PD index 0 = MFG2). Do not re-flash `6ed17b53…`.

Glass is **not** proven from USB. **Ask:** four RGBW blocks vs Amazon logo vs tiny “RECOVERY mode” vs black.

**Read:** next unique is panfrost device-link / RPM_ACTIVE (host pack). Isolation of a new SHA only if asked. Console: `./linux/twrp-serial.sh`. Do not `pacman -S hyprland`. Do not flash `boot`. Do not re-flash `6ed17b53…` / `138b0573…`.

## 150. 0022 host pack — drop DL_FLAG_RPM_ACTIVE — 2026-09-07 18:20

**One variable vs 0021:** in `panfrost_pm_domain_init_gpufreq`, drop `DL_FLAG_RPM_ACTIVE` from `device_link_add` (keep `DL_FLAG_PM_RUNTIME | DL_FLAG_STATELESS`). §149 kmsg: `platform panfrost-pd.0: adding device link failed!`.

**TDD:** `linux.tests.test_sunstone_config.test_panfrost_gpufreq_link_drops_rpm_active` — 16 tests OK.

**Patch:** `linux/patches/0022-panfrost-sunstone-drop-rpm-active-link.patch` (wired in `linux/build-sunstone.sh`).

**Artifacts:**
- `linux/boot-ourkern-twrpkms.img` SHA-256 `aca9e3f340ee14fdd228c92921e34194c0068ebffd38eab9b4237421eba55de5`
- `linux/Image.gz` SHA-256 `c4f03d0aadfeec58a6f349fa3fad498414e4aeec0f54e35d9b1deb1b82326d89`

**Not flashed.** Do not re-flash `6ed17b53…`. Next: Owner unlock → `./linux/iso-ourkern-twrpkms.sh`.

## 151. 0022 isolation — gadget stayed; glass unasked — 2026-09-07 18:28

**Flashed** recovery-only via `./linux/iso-ourkern-twrpkms.sh` (Owner unlock; Grok Build). Preflight SHA `aca9e3f340ee14fdd228c92921e34194c0068ebffd38eab9b4237421eba55de5` match.

**USB watch** `docs/lab/usb-watch-ourkern-twrpkms-2026-09-07.log`: bounce=0 d001=0 kaeru=0 gadget=1 — **`0525:a4a7` 29–90s**. twrpacm restore OK; Fire OS back as **device**.

**Glass:** Owner (via Build) = **Amazon logo**, not SETCRTC/blocks.

**Panfrost:** unknown until cache-kmsg pull. Do not re-flash `aca9e3f3…`.

## 152. 0022 cache-kmsg — device_link still fails — 2026-09-07 18:35

Pulled `docs/lab/cache-kmsg-2026-09-07-0022.bin` / `.txt` on twrpacm (Chief yes; no flash).

**Panfrost lines:**
```
<3>[   17.073069] platform panfrost-pd.0: adding device link failed!
<3>[   17.073910] panfrost 13000000.mali: Fatal error during GPU init
```

0022 (drop `DL_FLAG_RPM_ACTIVE`) did **not** clear the fail. Next unique: 0023 host pack — `pm_runtime_get` / power MFG2 before the link. Do not re-flash `aca9e3f3…`.

## 153. 0023 host pack — pm_runtime_get_sync before link — 2026-09-07 18:52

**One variable vs 0022:** `pm_runtime_get_sync(&vdev->dev)` before gpufreq `device_link_add` (power MFG2). §152: drop RPM_ACTIVE alone still failed.

**TDD:** `test_panfrost_gpufreq_pm_get_before_link` — sunstone_config + isolation_pack **83 OK**.

**Patch:** `linux/patches/0023-panfrost-sunstone-pm-get-before-link.patch`

**Artifacts:**
- `linux/boot-ourkern-twrpkms.img` SHA-256 `3d34b9cf9d761556b43deae1eb6950b1322384928a4dba38829f580abdd80813`
- `linux/Image.gz` SHA-256 `972e4e83e2cdf9f67092b8b42e1dfd45ff17ae6aea54c07f79226c0c92f0572a`

**Not flashed.** Do not re-flash `aca9e3f3…`. Next: Owner unlock → isolation.

## 154. 0023 isolation — gadget stayed; glass Amazon — 2026-09-07 18:58

**Flashed** recovery-only (Owner unlock; Grok Build). Preflight SHA `3d34b9cf9d761556b43deae1eb6950b1322384928a4dba38829f580abdd80813` match.

**USB watch** `docs/lab/usb-watch-ourkern-twrpkms-2026-09-07-0023.log`: bounce=0 d001=0 kaeru=0 gadget=1 — **`0525:a4a7` 29–90s**. twrpacm restore OK; Fire OS back as **device**.

**Glass:** Owner = **Amazon logo** (same as 0022; not SETCRTC/blocks).

**Next:** cache-kmsg `docs/lab/cache-kmsg-2026-09-07-0023.bin` — no 0024 until it lands. Do not re-flash `3d34b9cf…`.

## 155. 0023 cache-kmsg — device_link still fails — 2026-09-07 19:03

`docs/lab/cache-kmsg-2026-09-07-0023.bin` pulled (Grok Build). First `.txt` looked empty (NUL padding after magic); re-extracted payload — panfrost lines present:

```
<3>[   17.070293] platform panfrost-pd.0: adding device link failed!
<3>[   17.071144] panfrost 13000000.mali: Fatal error during GPU init
```

Same failure as §152/0022. `pm_runtime_get_sync` before link did **not** clear it. Do not re-flash `3d34b9cf…`. Next: Owner picks 0024 one-variable.

## 156. 0024 host pack — ACM getty on ttyGS0 — 2026-09-07 19:19

**Owner pick:** park Panfrost; ACM getty (`/workspace/os/DECISIONS/2026-09-07-0024-acm-getty.md`).

**One variable vs 0023:** `start-kms.sh` waits for `/dev/ttyGS0` then busybox getty (not kms-dumb). Kernel Image unchanged from 0023; ramdisk starter only.

**TDD:** `OurkernTwrpKms` + sunstone_config — green.

**Artifact:** `linux/boot-ourkern-twrpkms.img` SHA-256 `d0f42fd1d84751c47a27f0a3d672dc307c9861f7d304373c11c0ddce2383f20c`

**Not flashed.** Do not re-flash `3d34b9cf…`. Next: Owner unlock → isolation; prove shell on `ttyACM0`.

## 157. 0024 isolation — gadget stayed; host ACM EACCES — 2026-09-07 20:05

**Flashed** recovery-only via `./linux/iso-ourkern-twrpkms.sh` (Owner proceed). Preflight SHA `d0f42fd1d84751c47a27f0a3d672dc307c9861f7d304373c11c0ddce2383f20c` match. Restore twrpacm `8a3f830a…` OK.

**USB watch** `docs/lab/usb-watch-ourkern-twrpkms-2026-09-07-0024.log`: bounce=0 d001=0 kaeru=0 gadget=1 — **`0525:a4a7` 29–90s**. Host dmesg: `Gadget Serial v2.4` / `cdc_acm … ttyACM0`.

**ACM capture** `docs/lab/acm-getty-0024.log`: gadget at t=63s, `/dev/ttyACM0` `root:uucp`, **Permission denied**. This login is `groups=user,wheel` only; `/etc/group` lists `user` in `uucp` but the session was not in it. No shell proof on the host.

**Glass:** unasked.

**Do not re-flash** `d0f42fd1…`.

## 158. 0024 cache-kmsg — g_serial ready; no getty printk — 2026-09-07 20:06

Pulled `docs/lab/cache-kmsg-2026-09-07-0024.bin` / `.txt` on twrpacm (no flash).

```
<6>[   16.347465] UDC core: g_serial: couldn't find an available UDC
<3>[   17.065539] platform panfrost-pd.0: adding device link failed!
<3>[   17.066388] panfrost 13000000.mali: Fatal error during GPU init
<6>[   17.085125] g_serial gadget.0: Gadget Serial v2.4
<6>[   17.085742] g_serial gadget.0: g_serial ready
<6>[   17.086321] mtu3 112b1000.usb: gadget (high-speed) pullup D+
<3>[   17.336690] Error: Driver 'g_serial' is already registered, aborting...
```

No `ttyGS0` / `getty` / `0024: no ttyGS0` lines (starter does not printk). Panfrost still fails as 0021–0023. Do not re-flash `d0f42fd1…`.

**Next unique:** Owner picks. Not a re-flash of 0024. Candidates: 0025 starter printk + host `newgrp uucp`; Panfrost DTS overlay (Ciri-style domains on `mali@13000000`, drop `panfrost-pd`).

## 159. Host ACM udev + isolation runner speedup — 2026-09-07 20:19

No flash. Do not re-flash `d0f42fd1…`.

**udev:** `linux/udev/99-sunstone-acm.rules` installed to `/etc/udev/rules.d/` (`0525:a4a7` and `18d1:*` `ttyACM*` MODE 0666). `./linux/host-acm-udev.sh` (pkexec). Live `ttyACM0` `crw-rw-rw-` after `--sysname-match=ttyACM*`.

**Capture:** `linux/acm-getty-capture.sh` — `newgrp uucp` when the agent login lacks the group. Dry-run on twrpacm: node opened, silent (no isolation getty).

**iso-ourkern-twrpkms.sh:** leave watch on gadget+ACM node; restore twrpacm then `fastboot reboot recovery` + `pull-cache-kmsg.sh`; stay twrpacm. Fire OS fallback after isolation flash kept (boot-slot check). `OurkernTwrpKms` 5 tests OK.

## 160. 0025 host pack — copy gpufreq PDs onto mali, stock attach — 2026-09-07 20:25

**Owner pick:** Panfrost OF fixup (not 0025 printk). Isolation uses vendor_boot FDT, not `mt8188-amazon-sunstone.dts`. Do not flash `vendor_boot`.

**One variable vs 0024:** `panfrost_pm_domain_copy_gpufreq` copies `power-domains` from `mediatek,gpufreq` onto `mali@13000000`, adds `power-domain-names` `core0`/`core1`/`core2`, then stock `dev_pm_domain_attach_by_name`. Does **not** `platform_device_alloc("panfrost-pd")` / parent=mali. Ramdisk still 0024 ACM getty.

**TDD:** `test_panfrost_copies_gpufreq_pd_onto_mali_stock_attach` — sunstone_config + isolation_pack **85 OK**.

**Patch:** `linux/patches/0025-panfrost-sunstone-copy-gpufreq-pd-onto-mali.patch` (wired in `linux/build-sunstone.sh`).

**Artifacts:**
- `linux/boot-ourkern-twrpkms.img` SHA-256 `18a6235b828127b42edb5593925da26ccac4e419f96f85e6eb3318506d69d94e`
- `linux/Image.gz` SHA-256 `d5e0322ca904a48b83010ee84daa3620632c58b11d79636118babeea13996eda`

**Not flashed.** Do not re-flash `d0f42fd1…`. Next: Owner unlock → isolation. kmsg look for `copied gpufreq power-domains onto mali` and absence of `panfrost-pd.0: adding device link failed!`.

## 161. 0025 isolation — OF copy OK; genpd link still fails — 2026-09-07 20:32

**Flashed** recovery-only (Owner proceed). Preflight SHA `18a6235b828127b42edb5593925da26ccac4e419f96f85e6eb3318506d69d94e` match.

**USB watch** `docs/lab/usb-watch-ourkern-twrpkms-2026-09-07-0025.log`: bounce=0 d001=0 kaeru=0 gadget=1 — **`0525:a4a7` at 30s**. ACM capture opened `ttyACM0` 0666, **NO_BYTES**; left watch (early exit). Restore missed fastboot (`NEED_POWER_HOLD`). Kaeru `1949:06b0` shortly after; twrpacm restored; `fastboot reboot recovery` OK.

**ACM:** `docs/lab/acm-getty-0025.log` — node opened, silent.

**Glass:** unasked.

**Cache kmsg** `docs/lab/cache-kmsg-2026-09-07-0025.txt`:
```
<6>[   16.117085] panfrost 13000000.mali: sunstone: copied gpufreq power-domains onto mali (stock attach)
<3>[   16.118425] panfrost 13000000.mali: failed to get pm-domain core0(0): -517
… scpsys skip vdec/cam/img …
<3>[   18.071473] genpd genpd:2:13000000.mali: adding device link failed!
<3>[   18.072871] panfrost 13000000.mali: Fatal error during GPU init
```

No `panfrost-pd.0`. Copy unique **worked**. First attach `-517` (scpsys not up); retry uses stock genpd virt_dev then `device_link_add` fails (`RPM_ACTIVE` still on the stock path; 0022 only changed the old gpufreq path).

**Do not re-flash** `18a6235b…`. Next unique: drop `DL_FLAG_RPM_ACTIVE` on stock `panfrost_pm_domain_init` `device_link_add`.

## 162. 0026 host pack — stock attach drop RPM_ACTIVE — 2026-09-07 20:40

**One variable vs 0025:** stock `device_link_add` after `dev_pm_domain_attach_by_name` drops `DL_FLAG_RPM_ACTIVE` (keep `PM_RUNTIME|STATELESS`). §161: `genpd:2:13000000.mali` failed with RPM_ACTIVE still on that path.

**TDD:** `test_panfrost_stock_attach_drops_rpm_active` — sunstone_config + isolation_pack **86 OK**.

**Patch:** `linux/patches/0026-panfrost-sunstone-stock-drop-rpm-active.patch`

**Artifacts:**
- `linux/boot-ourkern-twrpkms.img` SHA-256 `bee04cb800331fd3c580a3211f5cf949bcafe475afb4665da40ef2c7d1b0c88a`
- `linux/Image.gz` SHA-256 `78e0354e27cbdcbd5305369dfa51a70962114ce3bde262fcde893b813857c373`

**Not flashed.** Do not re-flash `18a6235b…`. Recon ramdisk parked (second variable). Next: Owner unlock → isolation.

## 163. 0026 isolation — link OK; mfgcfg bg3d -ENOENT — 2026-09-07 20:58

**Flashed** recovery-only (Owner proceed). Preflight SHA `bee04cb800331fd3c580a3211f5cf949bcafe475afb4665da40ef2c7d1b0c88a` match.

**USB:** gadget=1 **`0525:a4a7` at 29s**. ACM 0666 opened, NO_BYTES; early watch; NEED_POWER_HOLD; kaeru then twrpacm restore OK.

**Cache kmsg** `docs/lab/cache-kmsg-2026-09-07-0026.txt`:
```
<6>[   16.116985] panfrost 13000000.mali: sunstone: copied gpufreq power-domains onto mali (stock attach)
<3>[   16.118323] panfrost 13000000.mali: failed to get pm-domain core0(0): -517
<3>[   17.074123] panfrost 13000000.mali: mfgcfg bg3d clock failed -2
<3>[   17.074909] panfrost 13000000.mali: clk init failed -2
<3>[   17.076123] panfrost 13000000.mali: Fatal error during GPU init
```

No `adding device link failed`. **0026 unique worked.** After scpsys, stock attach succeeded; `of_clk_get` on `mediatek,mt8188-mfgcfg` index 0 is `-ENOENT`.

**Do not re-flash** `bee04cb8…`. Next unique: mfgcfg bg3d `-ENOENT` → `-EPROBE_DEFER`.

## 164. 0027 host pack — mfgcfg bg3d -ENOENT defers — 2026-09-07 21:06

**One variable vs 0026:** Amazon `clk_from_mfgcfg` maps `of_clk_get(mfg, 0)` `-ENOENT` to `-EPROBE_DEFER` (silent on defer). §163: stock attach succeeded; bg3d was `-2`.

**TDD:** `test_panfrost_mfgcfg_bg3d_enoent_defers` — **87 OK**.

**Patch:** `linux/patches/0027-panfrost-sunstone-mfgcfg-clk-defer.patch`

**Artifacts:**
- `linux/boot-ourkern-twrpkms.img` SHA-256 `0a014c000cb06afaea540d36cec291ec1f59c520a111f66cf57f94819b258126`
- `linux/Image.gz` SHA-256 `16c8656968b291eff2b4837172d84ff813b9a77582614327bea4cc6d38cdb388`

**Not flashed.** Do not re-flash `bee04cb8…`. Next: Owner unlock → isolation. kmsg: no fatal `-2` on first bg3d miss; look for `using mfgcfg bg3d` after provider binds.

## 165. 0027 isolation — defer works; mfgcfg never binds — 2026-09-07 21:20

**Flashed** recovery-only. Preflight SHA `0a014c000cb06afaea540d36cec291ec1f59c520a111f66cf57f94819b258126` match.

**USB:** `0525:a4a7` at 29s. ACM NO_BYTES; NEED_POWER_HOLD; kaeru; twrpacm restore OK.

**Glass:** Owner **Amazon logo and “RECOVERY mode”** (LK watermark, not SETCRTC/blocks). Same class as §151/§154.

**Cache kmsg** `docs/lab/cache-kmsg-2026-09-07-0027.txt`:
```
copied gpufreq power-domains onto mali (stock attach)
failed to get pm-domain core0(0): -517
clk init failed -517
… repeats …
platform 13000000.mali: deferred probe pending: (reason unknown)
```

No `bg3d clock failed -2`. No `Fatal error during GPU init`. **0027 unique worked.** `CONFIG_COMMON_CLK_MT8188_MFGCFG=y` but no clk-mt8188-mfg probe line; `using mfgcfg bg3d` never appears.

**Do not re-flash** `0a014c00…`. Next unique: why mfgcfg clock provider never registers (parent `mfg_ck_fast_ref`).

## 166. 0028 host pack — mfgcfg BG3D via of_clk_get_from_provider — 2026-09-07 21:29

**One variable vs 0027:** `of_clk_get(mfg, 0)` treats mfgcfg as a **consumer** (`clocks=`). Amazon node has none → permanent `-ENOENT`. Use `of_clk_get_from_provider` + `CLK_MFGCFG_BG3D`. Missing provider is `-EPROBE_DEFER` (not a fake remap). `clk-mt8188-mfgcfg` is in the Image (`MFGCFG=y`).

**TDD:** `test_panfrost_mfgcfg_bg3d_from_provider` — **88 OK**.

**Patch:** `linux/patches/0028-panfrost-sunstone-mfgcfg-from-provider.patch`

**Artifacts:**
- `linux/boot-ourkern-twrpkms.img` SHA-256 `8c76772bd61e04a0b0fa8826fe001a81b3fc43e0e71c75bd19777a3c12daa6b1`
- `linux/Image.gz` SHA-256 `5a4d5de24f5a41db5b4331071cbeb060ef897c496ee55f082bafbd8352112dc0`

**Not flashed.** Do not re-flash `0a014c00…`. kmsg look for `using mfgcfg bg3d` / `clock rate =`.

## 167. 0028 isolation — BG3D clock OK; GPU reset timeout — 2026-09-07 21:36

**Flashed** recovery-only. Preflight SHA `8c76772bd61e04a0b0fa8826fe001a81b3fc43e0e71c75bd19777a3c12daa6b1` match.

**USB:** `0525:a4a7` at 29s. ACM NO_BYTES; NEED_POWER_HOLD; kaeru; twrpacm restore OK.

**Cache kmsg** `docs/lab/cache-kmsg-2026-09-07-0028.txt`:
```
using mfgcfg bg3d (Amazon mali node has no clocks)
clock rate = 390000000
gpu soft reset timed out, attempting hard reset
gpu hard reset timed out
Fatal error during GPU init
probe with driver panfrost failed with error -110
```

No `clk init failed`. Mali not in deferred-probe list. **0028 unique worked.** `-110` = `-ETIMEDOUT`. 390 MHz matches Fire OS idle OPP.

**Do not re-flash** `8c76772b…`. Next unique: GPU reset timeout (MFG0/MFG1 / mali-supply).

## 168. 0029 host pack — stock PD pm_runtime_get_sync — 2026-09-07 21:47

**One variable vs 0028:** 0026 dropped `DL_FLAG_RPM_ACTIVE` so `device_link_add` no longer resumes the PD. Attach succeeded; GPU MMIO stayed dead → soft/hard reset `-110`. Call `pm_runtime_get_sync` on each stock-attached PD (MFG2/3/4; parents MFG0/MFG1). Do not restore `RPM_ACTIVE`. `pm_runtime_put` on fini.

**TDD:** `test_panfrost_stock_pd_rpm_get_after_attach` — **105 OK**.

**Patch:** `linux/patches/0029-panfrost-sunstone-stock-pd-rpm-get.patch`

**Artifacts:**
- `linux/boot-ourkern-twrpkms.img` SHA-256 `ef871d3e66dfc0403fd7b7af0b318a732db5bdf976388bc478c13cc4447b596c`
- `linux/Image.gz` SHA-256 `8890008b60f8d97b7e854d55ebe3f540e0920b6a2ca0c0f6c7f0af9f63986473`

**Not flashed.** Do not re-flash `8c76772b…`. kmsg look for `powered stock PD` / no `gpu soft reset timed out`.

## 169. 0029 isolation — core0/core1 powered; core2 -110 — 2026-09-07 21:55

**Flashed** recovery-only. Preflight SHA `ef871d3e66dfc0403fd7b7af0b318a732db5bdf976388bc478c13cc4447b596c` match.

**USB:** `0525:a4a7` at 30s. ACM NO_BYTES; NEED_POWER_HOLD; kaeru; twrpacm restore OK.

**Cache kmsg** `docs/lab/cache-kmsg-2026-09-07-0029.txt`:
```
powered stock PD core0 via pm_runtime_get_sync
powered stock PD core1 via pm_runtime_get_sync
pm_runtime_get_sync on stock PD core2 failed: -110
Fatal error during GPU init
probe with driver panfrost failed with error -110
```

No GPU reset lines (failed in PD get, before clk/GPU init). **0029 unique worked.** core2 = MFG4; 1s timeout = `-ETIMEDOUT`.

**Do not re-flash** `ef871d3e…`. Next unique: MFG4/core2 power-on timeout (or `mali-supply`).

## 170. 0030 host pack — 2-core SKU, skip MFG4 — 2026-09-07 22:03

**One variable vs 0029:** Fire OS `/sys/.../gpuinfo` is **`Mali-G57 2 cores r0p0 0x9093`**. gpufreq still lists three PDs; MFG4 never ACKs. Attach only MFG2/MFG3 (`num_pm_domains = 2`, trim copied `power-domains`, names `core0`/`core1`). Not `mali-supply` this unique.

**TDD:** `test_panfrost_sunstone_two_core_skip_mfg4` — **106 OK**.

**Patch:** `linux/patches/0030-panfrost-sunstone-two-core-skip-mfg4.patch`

**Artifacts:**
- `linux/boot-ourkern-twrpkms.img` SHA-256 `0b2d170aadf1595b0858c26bcde837fbc0b1224c42c227046c4ead26d16c673e`
- `linux/Image.gz` SHA-256 `10f7ea4d5650422cc59903a4d91808a4a22cda70d45fae17ce5a2f277b1e9e97`

**Not flashed.** Do not re-flash `ef871d3e…`. kmsg look for `2-core SKU, skip MFG4` / powered core0+core1 / no core2 `-110`.

## 171. 0030 isolation — USB-dark; kmsg dump missed — 2026-09-07 22:19

**Flashed** recovery-only. Preflight SHA `0b2d170aadf1595b0858c26bcde837fbc0b1224c42c227046c4ead26d16c673e` match.

**USB:** dark after preloader (no `0525:a4a7` in 90s). ACM none. NEED_POWER_HOLD; Owner power-reset → Fire OS; restore twrpacm from kaeru OK.

**Cache kmsg** identical to 0029 (`7c7310fb…`, Linux `#67` 01:46 UTC). No `2-core SKU`. **0030 did not dump.** Unique unproven in kmsg.

0029 reached USB because probe died at core2 before GPU init. 0030 skipped MFG4 so probe continued with MFG2/3 on — hang, no gadget, no dump.

**Do not re-flash** `0b2d170a…`. Next unique: USB-dark hang after 2-core skip.

## 172. 0031 host pack — kmsg dump before GPU init — 2026-09-07 22:27

**One variable vs 0030:** observability. `sunstone_kmsg_dump_now()` immediately before `panfrost_gpu_init`. 0030 hung with leftover 0029 kmsg; late_initcall dump-try is *after* probe returns. MMC `mmcblk0` is up at 16.7s. Do not defer Panfrost this pack. Do not change WDT pet.

**TDD:** `test_panfrost_kmsg_dump_before_gpu_init` — **107 OK**.

**Patch:** `linux/patches/0031-panfrost-sunstone-kmsg-dump-before-gpu-init.patch`

**Artifacts:**
- `linux/boot-ourkern-twrpkms.img` SHA-256 `237ab551c86767c50ce604ed131a77178fca95b716e2712dda046d17a1a20918`
- `linux/Image.gz` SHA-256 `1a8d2dce13239cd8c25fb6fb17f009023f82906b2ddb47d4a1dd640ba9cc1b39`

**Not flashed.** Do not re-flash `0b2d170a…`. Isolation may USB-dark again; unique is a **new** cache kmsg (`kmsg dump before GPU init`, not leftover `#67`).

## 173. 0031 isolation — USB-dark; dump still leftover 0029 — 2026-09-07 22:45

**Flashed** recovery-only. Preflight SHA `237ab551c86767c50ce604ed131a77178fca95b716e2712dda046d17a1a20918` match. Recovery booted ~40s for dump window.

**USB:** dark. Power-hold → Fire OS; twrpacm restore OK.

**Cache kmsg** identical to 0029 (`7c7310fb…`, `#67` 01:46 UTC). No `kmsg dump before GPU init`. **Unique failed.** Hang is before the dump call (clk/ioremap with MFG on, not GPU reset).

**Do not re-flash** `237ab551…`. Next unique: dump after PD get, **before clk_init**.

## 174. Paused — 2026-09-07 22:48

Resume: `docs/CHECKPOINT.md` + `docs/lab/handoff-resume-2026-09-07-2248.md`. Device twrpacm. Next unique **0032** dump before `clk_init`. Do not re-flash `237ab551…`.

## 175. 0032 host pack — dump after PD get, bail before clk_init — 2026-09-08 15:28

**One variable vs 0031:** move dump to immediately after `panfrost_pm_domain_init` (PD `get_sync` on core0/core1), then `return -ENODEV` so probe never calls `panfrost_clk_init` / ioremap / `gpu_init`. 0031 dump sat after clk+ioremap; hang never reached it (§173 leftover 0029). Still skip MFG4. Do not defer Panfrost this pack. Do not change WDT pet.

**TDD:** `test_panfrost_kmsg_dump_before_clk_init` — **108 OK**.

**Patch:** `linux/patches/0032-panfrost-sunstone-kmsg-dump-before-clk-init.patch`

**Artifacts:**
- `linux/boot-ourkern-twrpkms.img` SHA-256 `4a87e7fae44e503637b0063a025b2bf101224156d95f28eeafe062f3ba2364e9`
- `linux/Image.gz` SHA-256 `a1176e180ebbe4595cd70485d3e6d31ec7414cec40ffca6889a87645f2115d70`

**Not flashed.** Do not re-flash `237ab551…`. Isolation unique is a **new** cache kmsg (`kmsg dump after PD get, before clk init` / `skip clk/GPU after PD dump`, not leftover `#67`). Bail should keep USB `0525:a4a7`; if dark, dump must still land.

## 176. 0032 isolation — gadget + dump landed — 2026-09-08 15:37

**Flashed** recovery-only via `./linux/iso-ourkern-twrpkms.sh`. Preflight SHA `4a87e7fae44e503637b0063a025b2bf101224156d95f28eeafe062f3ba2364e9` match. Restore image `8a3f830a…`.

**USB:** **`0525:a4a7` at 29s** (same class as 0029). ACM node opened; **NO_BYTES**. iso could not `adb reboot bootloader` from gadget; kaeru later; twrpacm restore OK. Device now recovery `18d1:4ee2` usb **3-3** transport_id **114**.

**Cache kmsg** SHA-256 `17b4ff554684213764188cfa409d5833b4b3428f7fec3a979780f49153f3802f` — Linux **`#70`**, not leftover `#67`. Unique strings present: `2-core SKU, skip MFG4`; core0/core1 `get_sync`; `kmsg dump after PD get, before clk init`; `wrote 51084 bytes`; `skip clk/GPU after PD dump`. Then analog init + `g_serial ready` + D+ pullup. late_initcall dump-try ran.

**0032 unique worked.** Hang was after PD get (clk/ioremap with cores on). Bail keeps USB.

**Do not re-flash** `4a87e7fa…`. Next: ACM getty printk (gadget up, capture silent). Panfrost stays bailed. Parked GPU: `clk_get` without `clk_prepare_enable`.

## 177. 0033 host pack — ACM getty printk — 2026-09-08 15:48

**One variable vs 0032:** `start-kms.sh` writes `sunstone: start-kms …` to `/dev/kmsg` (begin, ttyGS0 present / none, exec getty). 0024–0032 cache dumps had no userspace getty lines. Kernel Image unchanged (0032 dump-and-bail). Do not enter `clk_prepare_enable`.

**TDD:** `OurkernTwrpKms` starter strings — **108 OK**.

**Artifacts:**
- `linux/boot-ourkern-twrpkms.img` SHA-256 `ed6e9d2c673af01e9940ba25d90bda3dd1a32919f4c1d804f1a78193d2662f0c`
- `linux/Image.gz` SHA-256 `a1176e180ebbe4595cd70485d3e6d31ec7414cec40ffca6889a87645f2115d70` (same as 0032)

**Not flashed.** Do not re-flash `4a87e7fa…`. Isolation unique is kmsg `sunstone: start-kms begin` (not leftover `#70` dump-only).

## 178. 0033 isolation — gadget; starter printk missing — 2026-09-08 15:55

**Flashed** recovery-only. Preflight SHA `ed6e9d2c673af01e9940ba25d90bda3dd1a32919f4c1d804f1a78193d2662f0c` match.

**USB:** **`0525:a4a7` at 29s**. ACM **NO_BYTES**. kaeru then twrpacm restore OK. Device recovery `18d1:4ee2` usb **3-3** transport_id **118**.

**Cache kmsg** SHA-256 `264a34201c462e669eef7a0aeaa0f2c14307342746d142d2af1a90c2490e35e3` — Linux `#70` (same Image). Fresh dump (not leftover `17b4ff55…`). **No** `sunstone: start-kms`. GPU dump-and-bail + `g_serial ready` as 0032.

**Unique failed.** Starter never printed. Script did not run, or `/dev/kmsg` write failed.

**Do not re-flash** `ed6e9d2c…`. Next: kernel ttyGS0 printk, or prove init execs `start-kms.sh`.

## 179. 0034 host pack — kernel ttyGS0 printk — 2026-09-08 16:00

**One variable vs 0033:** after `sunstone_udc_kick()` in `sunstone_wdt_late`, `kern_path("/dev/ttyGS0")` and printk present/missing. 0033 ramdisk printk never landed. Panfrost stays dump-and-bail.

**TDD:** `EarlyWdtDisarm` + packed Image strings — **108 OK**.

**Artifacts:**
- `linux/boot-ourkern-twrpkms.img` SHA-256 `c7a3236f7daea4f2b528a6dd9bcc35043d108fbd3c2dc096b59ac6422e4fa0f2`
- `linux/Image.gz` SHA-256 `b2a62b0da9b60026e0b9dc23aa1899be759125db0d89bac0339703188bfa6004`

**Not flashed.** Do not re-flash `ed6e9d2c…`. Isolation unique is kmsg `ttyGS0 node present` or `no ttyGS0 node` (not leftover `#70` 0033 dump).

## 180. 0034 isolation — gadget; no /dev/ttyGS0 — 2026-09-08 16:07

**Flashed** recovery-only. Preflight SHA `c7a3236f7daea4f2b528a6dd9bcc35043d108fbd3c2dc096b59ac6422e4fa0f2` match.

**USB:** **`0525:a4a7` at 29s**. ACM **NO_BYTES**. kaeru then twrpacm restore OK. Device recovery usb **3-3** transport_id **122**.

**Cache kmsg** SHA-256 `6e2e816b07650e5ee8ba5461f68708f82d902baca01e58c5e3e486ceb372da2a` — Linux **`#71`**. Unique: `sunstone: no ttyGS0 node (-2)` after `g_serial ready` and `udc=none`. No start-kms.

**Unique worked.** Device-side `/dev/ttyGS0` is missing (`-ENOENT`). Host ACM does not need it. Getty cannot attach.

**Do not re-flash** `c7a3236f…`. Next: ttyGS major/register printk, or mknod once major is known.

## 181. 0035 host pack — ttyGS register printk — 2026-09-08 16:12

**One variable vs 0034:** `u_serial` `pr_info` after `tty_register_driver` (major) and after `tty_port_register_device` (dev name + major). 0034: `/dev/ttyGS0` `-ENOENT` after `g_serial ready`. Panfrost dump-and-bail.

**TDD:** `test_ttygs_register_printk_patch` — **109 OK**.

**Patch:** `linux/patches/0035-u-serial-sunstone-ttygs-register-printk.patch`

**Artifacts:**
- `linux/boot-ourkern-twrpkms.img` SHA-256 `1ab68aa1605b22b796a1ea8d36b2142d93fab4734f630aee402cdd95e538f991`
- `linux/Image.gz` SHA-256 `1bfe24f4966fe68a1b321cba7493f9f76b264775bbbb7771445522a5343bbbd9`

**Not flashed.** Do not re-flash `c7a3236f…`. Isolation unique is kmsg `ttyGS driver registered major=` (not leftover `#71`).

## 182. 0035 isolation — major 509; still no /dev/ttyGS0 — 2026-09-08 16:20

**Flashed** recovery-only. Preflight SHA `1ab68aa1605b22b796a1ea8d36b2142d93fab4734f630aee402cdd95e538f991` match.

**USB:** **`0525:a4a7` at 29s**. ACM **NO_BYTES**. kaeru then twrpacm restore OK. Device recovery usb **3-3** transport_id **126**.

**Cache kmsg** SHA-256 `a5cadd746bba53180f5dd57280de9b16d9eabb0ed664faf08e5da9a148d9f4af` — Linux **`#72`**. Unique: `ttyGS driver registered major=509 n=8`; `ttyGS0 device ttyGS0 major=509`; still `no ttyGS0 node (-2)`.

**Unique worked.** Class device exists; `/dev/ttyGS0` does not. Getty cannot attach.

**Do not re-flash** `1ab68aa1…`. Next: `mknod /dev/ttyGS0 c 509 0` from late_initcall.

## 183. 0036 host pack — mknod ttyGS0 c 509 0 — 2026-09-08 16:31

**One variable vs 0035:** after the existing `kern_path("/dev/ttyGS0")` in `sunstone_wdt_late`, `init_mknod("/dev/ttyGS0", S_IFCHR | 0666, new_encode_dev(MKDEV(509, 0)))`, then re-check. 0035: class device registered major **509**, `/dev` node `-ENOENT`. Panfrost dump-and-bail.

**TDD:** `test_late_mknod_ttygs0_c_509_0` + packed Image strings — **110 OK**.

**Artifacts:**
- `linux/boot-ourkern-twrpkms.img` SHA-256 `be9933d7c06ec9633a05425813ec91f0f79d1521935ff33e8004253715365542`
- `linux/Image.gz` SHA-256 `cc07e5cc6d3da54e5683db0855eb1aff06ecaf1e4b4581a8d326fc60928752ae`

**Not flashed.** Do not re-flash `1ab68aa1…`. Isolation unique is kmsg `mknod ttyGS0 c 509 0` (not leftover `#72`).

## 184. 0036 isolation — mknod OK; node present; ACM still silent — 2026-09-08 16:40

**Flashed** recovery-only. Preflight SHA `be9933d7c06ec9633a05425813ec91f0f79d1521935ff33e8004253715365542` match.

**USB:** **`0525:a4a7` at 29s**. ACM **NO_BYTES**. kaeru then twrpacm restore OK. Device recovery usb **3-3** transport_id **132**.

**Cache kmsg** SHA-256 `2e2556f9aaee300e5b49b2cc08d4e6a15cb6735f09ef592b150f4389253be341` — Linux **`#73`**. Unique: `sunstone: mknod ttyGS0 c 509 0 (0)` then `ttyGS0 node present after mknod`. First check still `no ttyGS0 node (-2)`. No `start-kms`.

**Unique worked.** Node created. Getty did not attach: ACM capture is at 29s; `late_initcall` busy-waits until `late-exit` **97s**, so init never reaches `start-kms.sh` during the dump window.

**Do not re-flash** `be9933d7…`. Next: return from late_initcall after mknod (drop 60s busywait).

## 185. 0037 host pack — late_initcall return after mknod — 2026-09-08 16:52

**One variable vs 0036:** `sunstone_wdt_late` returns after mknod + one cache dump. Drop the 60s `dump-try` busywait that blocked TWRP init until 97s. Panfrost dump-and-bail.

**TDD:** `test_late_returns_after_mknod_dump` — **112 OK**.

**Artifacts:**
- `linux/boot-ourkern-twrpkms.img` SHA-256 `a94c9932b47ae6b2a89312d105a54b2340a96ee65212670fd525adb96e69a80a`
- `linux/Image.gz` SHA-256 `574fc4b4a41872f5160d5d7d80fa6d673efa48701acb5ab3ba73531f09938a46`

Isolation unique is kmsg `late_initcall return after mknod` and `late-exit` near 17s (not leftover `#73` 97s). Also `start-kms begin` if init runs.

## 186. 0037 isolation — returned at 17s; kaeru 37s; no gadget — 2026-09-08 16:54

**Flashed** recovery-only. Preflight SHA `a94c9932b47ae6b2a89312d105a54b2340a96ee65212670fd525adb96e69a80a` match.

**USB:** empty 7–30s; preloader 31s; **kaeru at 37s**. No `0525:a4a7`. twrpacm restore OK. transport_id **136**.

**Cache kmsg** SHA-256 `087691af8f23d936b5c2566e04921993d562498a149455ce7e08d9e80caed230` — Linux **`#74`**. Unique: `late_initcall return after mknod`; `late-exit` at **17.38s**. mknod **0**; node present. No `start-kms` (dump before init). dump-try 20–100 in the file is leftover 0036 tail (new dump is shorter).

**Unique worked.** Returning unblocked init; WDT last pet 17s → reset ~31s. Gadget missing: TWRP `init.recovery.usb.rc` writes UDC none / mtp,adb.

**Do not re-flash** `a94c9932…`. Next: stub USB rc (keep g_serial).

## 187. 0038 host pack — skip TWRP USB rc — 2026-09-08 16:58

**One variable vs 0037:** stub `init.recovery.usb.rc` so TWRP does not write UDC none / mtp,adb. Kernel Image unchanged (0037 return-after-mknod).

**TDD:** mkboot + packed ramdisk `skip TWRP USB` — **112 OK**.

**Artifacts:**
- `linux/boot-ourkern-twrpkms.img` SHA-256 `f0332ca2dafe42de971a21ce7474d625064aa9a5a36c835086db0c9d2e67b872`
- `linux/Image.gz` SHA-256 `574fc4b4a41872f5160d5d7d80fa6d673efa48701acb5ab3ba73531f09938a46` (unchanged)

Isolation unique: gadget `0525:a4a7` (0037 was kaeru 37s, no gadget). Do not re-flash `a94c9932…`.

## 188. 0038 isolation — USB stub; still kaeru 37s — 2026-09-08 17:02

**Flashed** recovery-only. SHA `f0332ca2…`. **kaeru at 37s**. No gadget. twrpacm restore OK. transport_id **140**.

**Cache** `034a05b3…` `#74`. late-exit 17.38s. No start-kms.

**Unique failed to restore gadget.** `on boot` start-kms is after 15s userdata wait; WDT hits first.

**Do not re-flash** `f0332ca2…`. Next: start-kms `on init`.

## 189. 0039 host pack — start-kms on init — 2026-09-08 17:04

**One variable vs 0038:** `on init` / `start recovery` (service disabled oneshot). Kernel unchanged. USB stub kept.

**Tests:** 112 OK. SHA `205b7af5…`. Image.gz `574fc4b4…`.

Isolation unique: gadget or ACM vs kaeru 37s. Do not re-flash `f0332ca2…`.

## 190. 0039 isolation — on init; still kaeru 37s — 2026-09-08 17:05

**Flashed** `205b7af5…`. kaeru **37s**. No gadget. Cache `9077f67d…` `#74`. No start-kms in dump.

**Do not re-flash** `205b7af5…`. Next: yielding WDT pet thread (msleep, nosmp).

## 191. 0040 host pack + isolation — pet thread started; msleep never woke — 2026-09-08 17:09

**One variable:** `kthread_run` + `msleep(500)` after mknod. Tests 113 OK. SHA `98611849…` Image.gz `c801937f…` `#75`.

**Isolation:** kaeru **37s**. kmsg `wdt pet thread` at 17.38s then silence. msleep needs a tick.

**Do not re-flash** `98611849…`.

## 192. 0041 host pack — drop nosmp/maxcpus=1 — 2026-09-08 17:10

**One variable vs 0040:** cmdline without `maxcpus=1 nosmp`. Kernel unchanged. SHA `82bc4632…`. Tests 113 OK.

## 193. 0041–0043 isolation — CPU1 cannot pet TOPRGU — 2026-09-08 17:18

**0041** `82bc4632…`: 8 CPUs up; kaeru **35s**.  
**0042** `d994a308…` `#76`: thread **cpu=1** + mdelay; kaeru 35s.  
**0043** `199edaae…` `#77`: tight `cpu_relax` on CPU1; kaeru 35s. Cache `6e720d43…`.

**Finding:** only **CPU0** busywait (0036) keeps TOPRGU and enumerates `0525:a4a7`. CPU1 pets are ignored. No tick, so msleep never wakes.

**Do not re-flash** `199edaae…` / `d994a308…` / `82bc4632…`. Device twrpacm transport_id **160**.

**Next:** restore CPU0 60s busywait after mknod (gadget). Getty stays blocked.

## 194. 0044 host pack — clk_get without prepare_enable — 2026-09-08 22:47

**One variable vs 0043:** after PD dump, get BG3D (`of_clk_get_from_provider`), print rate, dump, bail **before** `clk_prepare_enable`. Do not ioremap / `gpu_init`. WDT thread unchanged.

**TDD:** `test_panfrost_clk_get_without_prepare_enable` — **114 OK**.

**Artifacts:**
- `linux/boot-ourkern-twrpkms.img` SHA-256 `0fb0665e27c3e6c2251737aed9e8fda7b109ac4c83328c8319cb74ccf2a5eb9c`
- `linux/Image.gz` SHA-256 `dd2b8ba0baf262e0414c89a02eda0849f05c2f840bd92ed54ced37c6b9d776a8`
- patch `linux/patches/0044-panfrost-sunstone-clk-get-without-enable.patch`

**Not flashed.** Isolation unique: kmsg `clk_get ok rate=` (not leftover `#77`). Hang in clk_get → leftover or PD dump only.

## 195. 0044 isolation — clk_get 390 MHz with cores on — 2026-09-08 22:52

**Flashed** recovery-only. SHA `0fb0665e…` match.

**USB:** kaeru **35s**. No gadget. twrpacm restore OK. transport_id **164**.

**Cache kmsg** SHA-256 `ce6de35029380cb57dd45bdb12d2795e4142102e483d02ea671f8bb2721422b9` — Linux **`#78`**. Unique: `clk_get ok rate=390000000, skip clk_prepare_enable`. `using mfgcfg bg3d`. PD core0/core1 powered. No hang.

**Unique worked.** clk_get with MFG2/3 on is safe. Hang is still enable/ioremap (0030).

**Do not re-flash** `0fb0665e…`. Next: `clk_prepare_enable`, dump, bail before ioremap.

## 196. 0045 host pack — clk_prepare_enable dump-and-bail — 2026-09-08 22:59

**One variable vs 0044:** `clk_prepare_enable` on BG3D, dump, `clk_disable_unprepare`, return `-ENODEV` before ioremap. 0030 hang. No bus clocks.

**TDD:** `test_panfrost_clk_prepare_enable_dump_bail` — **115 OK**.

**Artifacts:**
- `linux/boot-ourkern-twrpkms.img` SHA-256 `42238f6b3f9042eb37ac5b70d20cad1340f6395dd439fdc0c150a71be7f2fee0`
- `linux/Image.gz` SHA-256 `0a185e6b23bd3e849fa866d1bb0541965ddccc355e54fd791075939c1a232796`
- patch `linux/patches/0045-panfrost-sunstone-clk-prepare-enable-dump-bail.patch`

**Not flashed.** Isolation unique: `clk_prepare_enable ok` (not leftover `#78`). Hang → leftover `ce6de350…` or PD/`clk_get` dump only.

## 197. 0045 isolation — clk_prepare_enable OK with cores on — 2026-09-08 23:06

**Flashed** recovery-only. SHA `42238f6b…` match.

**USB:** kaeru **35s**. No gadget. twrpacm restore OK. transport_id **168**.

**Cache kmsg** SHA-256 `5815ac4f4230ec7d611952469a15bb489810b8e55e8aab974be29bb92cee42f9` — Linux **`#79`**. Unique: `clk_prepare_enable ok, skip ioremap`. Rate 390 MHz. No hang.

**Unique worked.** 0030 hang is not BG3D `clk_prepare_enable` alone. Next: ioremap, bail before `gpu_init`.

**Do not re-flash** `42238f6b…`.

## 198. 0046 host pack — ioremap dump-and-bail — 2026-09-09 04:18

**One variable vs 0045:** after `clk_prepare_enable` OK, `devm_platform_ioremap_resource` + `sunstone_kmsg_dump_now()` then bail **before `panfrost_gpu_init`** (marker `sunstone: ioremap ok, skip gpu_init`). 0045 bailed before ioremap.

**TDD:** `test_panfrost_ioremap_dump_bail` + sunstone_config / OurkernTwrpKms green.

**Patch:** `linux/patches/0046-panfrost-sunstone-ioremap-dump-bail.patch`

**Artifact:** `linux/boot-ourkern-twrpkms.img` SHA-256 `773cde2d4372e5ceca7f8a33c212dd8623dfcfc0c464a118c2860512f9ec386d` (kernel matches Image).

**Not flashed.** Do not re-flash `42238f6b…`. Next: Owner unlock → `./linux/iso-ourkern-twrpkms.sh` → pull cache-kmsg for ioremap line.

## 199. 0046 isolation — ioremap ok; USB kaeru@35s — 2026-09-09 04:26

**Flashed** recovery-only (Owner proceed; Grok Build). SHA `773cde2d4372e5ceca7f8a33c212dd8623dfcfc0c464a118c2860512f9ec386d` match. Did not re-flash `42238f6b…`.

**USB watch** `docs/lab/usb-watch-ourkern-twrpkms-2026-09-09-0046.log`: bounce=0 d001=0 gadget=0 **kaeru=1 @35s** (no `0525:a4a7` stay). twrpacm restore OK.

**Cache kmsg** `docs/lab/cache-kmsg-2026-09-09-0046.txt`:
```
panfrost 13000000.mali: sunstone: clk_prepare_enable ok
panfrost 13000000.mali: sunstone: ioremap ok, skip gpu_init
panfrost 13000000.mali: Fatal error during GPU init
```
(Fatal expected after bail.)

**Glass:** Owner = **Amazon logo and RECOVERY mode** (LK watermark; not SETCRTC).

**Next:** Owner picks one-var (MMIO dump sample vs USB-stay fork). Do not re-flash `773cde2d…`.


## 200. 0047 host pack — MMIO dump sample after ioremap — 2026-09-09 04:33

**One-var vs 0046:** after successful ioremap, `gpu_read` `GPU_ID` + `GPU_L2_FEATURES` / `GPU_CORE_FEATURES` / `GPU_TILER_FEATURES`, printk `sunstone: mmio GPU_ID=…`, then `mmio dump ok, skip gpu_init` + `sunstone_kmsg_dump_now` + bail `-ENODEV` before `panfrost_gpu_init`.

**TDD:** `test_panfrost_mmio_dump_sample` + sunstone_config / isolation_pack → 101 OK.

**Patch:** `linux/patches/0047-panfrost-sunstone-mmio-dump-sample.patch` (wired in `build-sunstone.sh`; PATCH46 guard uses `devm_platform_ioremap_resource`).

**Artifact:** `linux/boot-ourkern-twrpkms.img` SHA-256 `1b062657012a3dd2c18961b44cff81d19c23175185a22adb5cdcb8d604a1343d` (≠ 0046 `773cde2d4372e5ceca7f8a33c212dd8623dfcfc0c464a118c2860512f9ec386d`).

**Not flashed.** Do not re-flash `773cde2d…`. Next: Owner unlock → isolation → pull cache-kmsg for MMIO line.


## 201. 0047 isolation — MMIO live GPU_ID=0x90930000; USB kaeru@35s — 2026-09-09 04:52

**Flashed** recovery-only (Owner proceed; Grok Build). SHA `1b062657012a3dd2c18961b44cff81d19c23175185a22adb5cdcb8d604a1343d` match. Did not re-flash `773cde2d4372e5ceca7f8a33c212dd8623dfcfc0c464a118c2860512f9ec386d…`.

**USB watch** `docs/lab/usb-watch-ourkern-twrpkms-2026-09-09-0047.log`: bounce=0 d001=0 gadget=0 **kaeru=1 @35s** (no `0525:a4a7` stay). twrpacm restore OK.

**Cache kmsg** `docs/lab/cache-kmsg-2026-09-09-0047.txt` (+ `045008.bin`):
```
panfrost 13000000.mali: sunstone: clk_prepare_enable ok
panfrost 13000000.mali: sunstone: mmio GPU_ID=0x90930000 w1=0x08130206 w2=0x00000000 w3=0x00000809
panfrost 13000000.mali: sunstone: mmio dump ok, skip gpu_init
panfrost 13000000.mali: Fatal error during GPU init
```
(Fatal expected after bail.)

**GPU_ID** `0x90930000` **matches** Fire OS `gpuinfo` Mali-G57 `0x9093`.

**Glass:** Owner = **TWRP console the whole time** (ourkern window + after). Not Amazon/RECOVERY class.

**Next:** Owner **HOLD** — park lab. Candidates stay listed (GPU init one step vs USB-stay) until reopen. Do not build 0048. Do not re-flash `1b062657…`.


## 202. Owner HOLD — park Fire lab after 0047 — 2026-09-09 05:00

Owner: **HOLD / park**. Last glass locked: **TWRP console whole time**. CHECKPOINT pause = Owner hold. Next unique candidates remain (GPU init one step vs USB-stay) but **gated**. No 0048. No flash. Do not re-flash `1b062657…` / `773cde2d…`.

## What we have not done yet

- Magisk
- Working `fastboot boot` RAM-boot (command missing on this kaeru; not a host problem)
- Wi-Fi / Amazon account registration
- Linux as a **boot** slot / Omarchy overlay (ALARM chroot + ACM serial **do** run under TWRP 5.10; 7.2.3 USB gadget **does** enumerate as `0525:a4a7`; 0024 getty **not proven on host** — ACM `EACCES`)
- Public 8.3.3.5 stock zip from fireos-archive
- Porting `cmd_boot` onto sunstone kaeru — **off the table** (LK flash, hard-brick gate)

---

## Planned next (after unlock)

v1 unlock + undo kit is done. Next kernel-test gate is RAM-boot, which this kaeru does not have.

1. Keep Wi-Fi off. GhostLock again only if a root shell is needed.
2. Do **not** `fastboot flash boot` as a RAM-boot substitute.
3. **Hard brick gate (user, 2026-09-05):** do nothing that could hard-brick this unit. No homemade kaeru, no `flash lk`, no `preloader`/`boot0`/`tee*`/`mcupm`, no `oem ultraflash` / `relock` / `unlock_critical` / `mem write`, no `bootrom-step.sh` unless the device is already dead and they ask to recover. RAM-boot waits on **upstream** sunstone `cmd_boot` (we do not port/flash LK). TWRP-side work must not write `boot` / `lk` / `tee` / `preloader`.
4. Until a non-LK-flash RAM-boot exists, keep kernel/DTS work on the host. Do not flash an untested `Image`.

---

## Safety rules (article must include)

- **User gate 2026-09-05: nothing that could hard-brick this tablet.** Unlock already happened. Do not flash `lk` (including a rebuilt kaeru with `cmd_boot`), `preloader` / `boot0` / `boot1`, `tee*`, or `mcupm` for features. Do not run BROM unbrick unless the device is already dead and they ask.
- GhostLock is **temp** root. Do not write `system` / `vendor` (dm-verity brick). Do not experiment on `lk` / `tee` / `preloader` / `mcupm`.
- `fastboot boot` is RAM-only **when the bootloader implements it**. This sunstone kaeru does not. Flash `boot` only after a RAM-boot is boring. Never flash `boot` to work around `unknown command`.
- Do not run `fastboot oem ultraflash`, `oem ultraflash_en`, or `oem relock`.
- Do not pipe `fastboot getvar all` through `head` / `grep` (USB desync). Do not `oem mem write`. `oem mem read` only at addresses confirmed on *this* build.
- TrustZone (`tee1`/`tee2`) is not a Linux install target. Leave it.
- Factory reset turns OTA back on. Skip setup Wi-Fi after every wipe until root disables `com.amazon.device.software.ota` and `com.amazon.kindle.otter.oobe.forced.ota`.
- Official Omarchy ISO will not boot this SoC. Unlock is for custom Android / a future mainline port, not an afternoon ISO flash.

---

## Host PC notes

- **Now Omarchy 4.0.2** (`buildhost`), user `user` in `wheel` (no `plugdev`). Copied from Ubuntu 26.04.
- `adb` / `fastboot` are `tools/platform-tools/` **37.0.1** (Google zip). Distro `adb` is not installed.
- Ubuntu udev `/etc/udev/rules.d/51-amazon-adb.rules` was **not** copied. USB node currently has ACL `user:user:rw-`.
- Docker client present; user not in `docker` group.
- This agent cannot `sudo`; udev/docker-group changes need a user terminal.

## Artifacts in this repo

| Path | What |
|---|---|
| `docs/lab-log.md` | This file |
| `docs/lab/getprop-2026-09-05.txt` | Full `getprop` at first successful ADB |
| `docs/lab/by-name-2026-09-05.txt` | GPT names from `/dev/block/by-name` |
| `docs/lab/fastboot-oem-help.txt` | Live `fastboot oem help` |
| `docs/lab/fastboot-oem-kaeru-version.txt` | Live `oem kaeru-version` |
| `docs/lab/fastboot-boot-unknown.txt` | `fastboot boot` + LK dmesg proof |
| `tools/platform-tools/fastboot` | Host fastboot 37.0.1 |
