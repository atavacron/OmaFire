# Host-only sunstone kernel

Does **not** flash the tablet. Builds Linux **7.2.3** `Image` + `mt8188-amazon-sunstone.dtb` in Docker.

```
./linux/build-sunstone.sh dtbs    # board DTB only (fast after first config)
./linux/build-sunstone.sh Image   # ARM64 kernel
```

| Path | What |
|---|---|
| `arch/arm64/boot/dts/mediatek/mt8188-amazon-sunstone.dts` | Board file (git) |
| `sunstone.config` | kconfig fragment on top of `defconfig` |
| `upstream/` | stable clone, gitignored |
| `build/arch/arm64/boot/Image` | uncompressed ARM64 Image |
| `build/arch/arm64/boot/dts/mediatek/mt8188-amazon-sunstone.dtb` | board DTB |

RAM-boot is still blocked (this kaeru has no `fastboot boot`). Do not `flash boot`.

## Console rootfs (Arch Linux ARM)

Omarchy is Arch. Base is ALARM, not Debian. Overlay later: `tools/omarchy-arm` ([alexisraitano-myffu/omarchy-arm](https://github.com/alexisraitano-myffu/omarchy-arm) `arm64` branch). Do **not** run `./install.sh` until a console actually boots.

```
./linux/mkrootfs.sh
```

| Path | What |
|---|---|
| `linux/rootfs/` | Arch Linux ARM aarch64 (`ID=archarm`), hostname `sunstone`, serial getty on ttyS0/console/ttyGS0 |
| `linux/initramfs.cpio.gz` | ~2.4 MiB busybox ramdisk for later `fastboot boot` |
| `linux/dl/ArchLinuxARM-aarch64-latest.tar.gz` | upstream tarball (gitignored) |

ALARM defaults: `root`/`root`, `alarm`/`alarm`. First on-device pacman needs `pacman-key --init && pacman-key --populate archlinuxarm` (must run on aarch64).

## Phosh overlay

```
./linux/mkphosh.sh
```

Installs ALARM extra `phosh` 0.57 + `phoc` + `gnome-console` (`kgx`) + `mesa` into `linux/rootfs/` via QEMU aarch64 chroot. Enables `sunstone-phosh.service` (user `alarm`, tty1). Serial getty on ttyS0 stays. Does **not** run `omarchy-arm/install.sh`.
