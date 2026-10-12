# Kernel #25

#24 (`../kernel-24/`, same k24.config) plus one driver patch, for hardware video decode:

- `0001-memory-mtk-smi-legacy-TF-A-IOMMU-SMC-layout.patch`: the SMI larb driver's per-port MMU
  enable goes through MTK_SIP_KERNEL_IOMMU_CONTROL (0xC2000514). Amazon's TF-A answers the
  mainline argument layout (cmd, larb, mask) with SMCCC_RET_NOT_SUPPORTED (-1) and only knows
  the vendor kernel's layout, a1 = (3 << 8) | larb, a2 = mask (found by disassembling the
  vendor mtk-smi.ko; probed live with `linux/sunstone-mods/sunstone_smc_probe`: 0 for every
  larb except 21 → -2 with VDEC off). The patch retries with the legacy layout on -1 and only
  warns if that fails too (falls through to LARB_NONSEC_CON). This is what lets the multimedia
  IOMMUs run on this firmware (checkpoint §49).
- `0002-media-mediatek-vcodec-mt8188-extended-VSI-for-the-geralt-SCP-firmware.patch`: the
  decoder uses the extended VSI with the geralt SCP firmware (which does not advertise it) and
  the firmware's `vdec_h264_slice_info_ext` layout (reserved after crc). Module-only change:
  linux-sunstone25-modules pkgrel 2 (tar `936f801b…`), Image unchanged. Checkpoint §49.
- `k25.config` = k24.config with `CONFIG_LOCALVERSION="-sunstone25"`; olddefconfig changed
  nothing else.

Build (same reproducible env as #24; the patch is applied in `_k20/src` on top of #24's tree):

    export KBUILD_BUILD_VERSION=1 KBUILD_BUILD_TIMESTAMP="Mon Oct 12 03:00:00 EDT 2026" \
           KBUILD_BUILD_USER=user KBUILD_BUILD_HOST=buildhost
    cp k25.config ../build25/.config
    make O=../build25 ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- -j$(nproc) Image modules
    make O=../build25 ... INSTALL_MOD_PATH=STAGE INSTALL_MOD_STRIP=1 modules_install
    # extra/: panel_sunstone, sunstone_battery, mc3416 built with M= against build25, --strip-debug

Image sha256 `d6413e58…`, `k25-Image.gz` = `gzip -9n`. Modules tar `c18a7bf1…` →
`linux-sunstone25-modules` 7.2.3-1 (packaging/linux-sunstone-modules, `_build=25`).
Boot image **v2-AK** = kernel #25 + initramfs-24 + DT with the VDO/VPP IOMMUs, larb21/23, the
video decoder, the SCP (core 0, DRAM at 0x50000000, VREQ pin).
