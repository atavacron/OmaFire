# Kernel #27

#25 (`../kernel-25/`, patches 0001 and 0002) plus one driver patch, for the fingerprint sensor:

- `0003-tee-optee-MediaTek-REE-clock-control.patch`: OP-TEE RPC 16, MediaTek's "REE clock control".
  The secure world asks the normal world to switch a named group of clocks before it uses
  them; Fire OS's vendor optee.ko answers it (`CONFIG_OPTEE_REE_CLK_CTRL`), mainline forwarded
  it to tee-supplicant, which rejected it, and the Goodix TA then reported
  `GF_ERROR_SENSOR_NOT_AVAILABLE`. Groups are the child nodes of the OP-TEE DT node with their
  clocks; enable/disable are reference-counted per group; unknown groups and clock failures
  return `TEEC_ERROR_NOT_SUPPORTED` as the vendor driver does. New file
  `drivers/tee/optee/clk_ctrl.c`, hooks in `rpc.c` (dispatch) and `smc_abi.c` (probe/remove).
  Details: `docs/FINGERPRINT.md`.
- `k27.config` = k25.config with `CONFIG_LOCALVERSION="-sunstone27"`.

The kernel-25 patches are copied here so this directory is complete.

Build (same reproducible env as #25; the patches are applied in `_k20/src`):

    export KBUILD_BUILD_VERSION=1 KBUILD_BUILD_TIMESTAMP="Mon Oct 12 03:00:00 EDT 2026" \
           KBUILD_BUILD_USER=user KBUILD_BUILD_HOST=buildhost
    cp k27.config ../build27/.config
    make O=../build27 ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- -j$(nproc) Image modules
    make O=../build27 ... INSTALL_MOD_PATH=../stage27 INSTALL_MOD_STRIP=1 modules_install
    # extra/: panel_sunstone, sunstone_battery, mc3416, goodix_fp_tee built with M= against
    # build27, strip --strip-debug
    tar --sort=name --mtime="2026-10-13 00:00:00 UTC" --owner=user --group=user \
        -C ../stage27/lib/modules -cf modules-7.2.3-sunstone27-dirty.tar 7.2.3-sunstone27-dirty

Image sha256 `864fb6a283c23e56…`, `k27-Image.gz` = `gzip -9n`. Modules tar `cab761d98752…` →
`linux-sunstone27-modules` 7.2.3-1 (packaging/linux-sunstone-modules, `_build=27`), installed on
the tablet next to #25's.

Boot image **v2-AM** (`linux/dtb-out/boot-v2-AM-fp-k27-p20.img`, sha256 `4c6f0291d4699079…`,
4239 pages) = kernel #27 + initramfs-24 + v2-AK's DT plus `/firmware/optee` (with the
`spi_fpr` clock group, `CLK_INFRA_AO_SPI4`) and the `fingerprint` node (`goodix,fp-tee`).
LK check PASS; kernel-view diff vs AK = exactly those two nodes. Staged as
`/root/lab/boot-v2AM.img`; fallback `/root/lab/boot-v2AK.img` (= p20 now, `e2308c92…`).
Not flashed yet.

After booting v2-AM, `sunstone_optee_live`, `sunstone_fp_live`, `sunstone_spiclk_live` and the lab
tee-supplicant are no longer needed: `/dev/tee0` comes from the DT, `goodix_fp_tee` loads from the
DT alias, and the kernel answers the clock requests.
