# Kernel #23

#22 (`../kernel-22/`, same tree: ~/AI/_k20/src = v7.2.3 + the k21 patch) plus zram, so
Omarchy's zram-generator config (`zram-size = ram`, zstd) gets compressed swap in RAM.

- `zram.fragment`: CONFIG_ZRAM=m, CONFIG_ZSMALLOC=m, zstd + lzo backends, default zstd, and
  `CONFIG_LOCALVERSION="-sunstone23"`. olddefconfig added only CONFIG_ZSMALLOC_CHAIN_SIZE=8.
- `k23.config` = k22.config + the fragment (`merge_config.sh -m`, then olddefconfig).

zram is not a module-only change: CONFIG_ZSMALLOC changes built-in mm code
(`__free_frozen_pages`, `action_result`, `identify_page_state` change size), so #23 has its own
release, `7.2.3-sunstone23-dirty`, and module tree. #22 keeps its tree and stays bootable.

**Reproducible build** (two clean builds in separate directories gave the same Image):

    export KBUILD_BUILD_VERSION=1 KBUILD_BUILD_TIMESTAMP="Sun Oct 11 16:00:00 UTC 2026" \
           KBUILD_BUILD_USER=user KBUILD_BUILD_HOST=buildhost
    cp k23.config ../build23/.config
    make O=../build23 ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- -j$(nproc) Image modules
    make O=../build23 ... INSTALL_MOD_PATH=STAGE INSTALL_MOD_STRIP=1 modules_install
    # out-of-tree, into extra/ (strip --strip-debug): panel_sunstone, sunstone_battery
    make -C ../build23 M=linux/sunstone-mods/<mod> ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- modules

Image sha256 `9deb0efa415bf580…` (`gzip -9n` `b9f2fa9c7b604e5c…`), 2 min 40 s on the host.
(The shipped #22 Image `d13c9131…` does not reproduce: its build env was not recorded.)
Boot image **v2-Z** = v2-Y (same DT, ramdisk, cmdline) with this kernel:
`tools/stage-v2-dtb.sh v2Z-k23 k23-Image.gz <v2-Y ramdisk>` → `b9a4da3e…`.
