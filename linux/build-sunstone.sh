#!/bin/bash
# Host-only sunstone kernel build. Never talks to the tablet.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
LINUX="$ROOT/linux"
UPSTREAM="$LINUX/upstream"
BUILD="$LINUX/build"
DTS_SRC="$LINUX/arch/arm64/boot/dts/mediatek/mt8188-amazon-sunstone.dts"
IMAGE="sunstone-kbuild"
KERNEL_REF="${KERNEL_REF:-v7.2.3}"
JOBS="${JOBS:-$(nproc)}"
TARGET="${1:-dtbs}"

if [[ ! -f "$DTS_SRC" ]]; then
    echo "missing board DTS: $DTS_SRC" >&2
    exit 1
fi

if [[ ! -d "$UPSTREAM/.git" ]]; then
    echo "cloning stable $KERNEL_REF (depth 1)..."
    git clone --depth 1 --branch "$KERNEL_REF" \
        https://git.kernel.org/pub/scm/linux/kernel/git/stable/linux.git \
        "$UPSTREAM"
fi

install -m 0644 "$DTS_SRC" \
    "$UPSTREAM/arch/arm64/boot/dts/mediatek/mt8188-amazon-sunstone.dts"

PATCH="$LINUX/patches/0001-mtu3-sunstone-force-ssusb0-peripheral.patch"
if [[ -f $PATCH ]] && ! grep -q 'still using eMMC vendor_boot can present ACM' \
        "$UPSTREAM/drivers/usb/mtu3/mtu3_plat.c"; then
    echo "==> apply $PATCH"
    patch -d "$UPSTREAM" -p1 --forward --reject-file=- < "$PATCH"
fi

PATCH2="$LINUX/patches/0002-rt1711h-sunstone-husb311-force-rd.patch"
if [[ -f $PATCH2 ]] && ! grep -q 'hynetek,husb311' \
        "$UPSTREAM/drivers/usb/typec/tcpm/tcpci_rt1711h.c"; then
    echo "==> apply $PATCH2"
    patch -d "$UPSTREAM" -p1 --forward --reject-file=- < "$PATCH2"
fi

PATCH3="$LINUX/patches/0003-tphy-sunstone-mt8188-bind.patch"
if [[ -f $PATCH3 ]] && ! grep -q 'mediatek,mt8188-tphy' \
        "$UPSTREAM/drivers/phy/mediatek/phy-mtk-tphy.c"; then
    echo "==> apply $PATCH3"
    patch -d "$UPSTREAM" -p1 --forward --reject-file=- < "$PATCH3"
fi

PATCH4="$LINUX/patches/0004-mmc-sunstone-mt8195-bind.patch"
if [[ -f $PATCH4 ]] && ! grep -q 'mediatek,mt8195-mmc' \
        "$UPSTREAM/drivers/mmc/host/mtk-sd.c"; then
    echo "==> apply $PATCH4"
    patch -d "$UPSTREAM" -p1 --forward --reject-file=- < "$PATCH4"
fi

PATCH33="$LINUX/patches/0033-mmc-sunstone-mt8188-sdio-wlan.patch"
if [[ -f $PATCH33 ]] && ! grep -q 'mediatek,mt8188-sdio' \
        "$UPSTREAM/drivers/mmc/host/mtk-sd.c"; then
    echo "==> apply $PATCH33"
    patch -d "$UPSTREAM" -p1 --forward --reject-file=- < "$PATCH33"
fi

PATCH34="$LINUX/patches/0034-mmc-pwrseq-simple-reset-gpio-fallback.patch"
if [[ -f $PATCH34 ]] && ! grep -q 'this board has no reset provider' \
        "$UPSTREAM/drivers/mmc/core/pwrseq_simple.c"; then
    echo "==> apply $PATCH34"
    patch -d "$UPSTREAM" -p1 --forward --reject-file=- < "$PATCH34"
fi

PATCH36="$LINUX/patches/0036-devlink-skip-unbindable-stub-suppliers.patch"
if [[ -f $PATCH36 ]] && ! grep -q 'can actually bind' \
        "$UPSTREAM/drivers/base/core.c"; then
    echo "==> apply $PATCH36"
    patch -d "$UPSTREAM" -p1 --forward --reject-file=- < "$PATCH36"
fi

PATCH37="$LINUX/patches/0037-clk-mtk-pdev-name-suffix-match.patch"
if [[ -f $PATCH37 ]] && ! grep -q 'mtk_clk_desc_by_name' \
        "$UPSTREAM/drivers/clk/mediatek/clk-mtk.c"; then
    echo "==> apply $PATCH37"
    patch -d "$UPSTREAM" -p1 --forward --reject-file=- < "$PATCH37"
fi

PATCH38="$LINUX/patches/0038-drm-mtk-dsi-optional-hs-clock.patch"
if [[ -f $PATCH38 ]] && ! grep -q 'panel driver sets the rate' \
        "$UPSTREAM/drivers/gpu/drm/mediatek/mtk_dsi.c"; then
    echo "==> apply $PATCH38"
    patch -d "$UPSTREAM" -p1 --forward --reject-file=- < "$PATCH38"
fi

PATCH39="$LINUX/patches/0039-phy-mtk-mipi-dsi-mt8188-mt8195.patch"
if [[ -f $PATCH39 ]] && ! grep -q 'mediatek,mt8188-mipi-tx' \
        "$UPSTREAM/drivers/phy/mediatek/phy-mtk-mipi-dsi.c"; then
    echo "==> apply $PATCH39"
    patch -d "$UPSTREAM" -p1 --forward --reject-file=- < "$PATCH39"
fi

PATCH48="$LINUX/patches/0048-drm-mtk-amazon-mt8188-disp-compatibles.patch"
if [[ -f $PATCH48 ]] && ! grep -q 'mediatek,mt8188-disp-ovl' \
        "$UPSTREAM/drivers/gpu/drm/mediatek/mtk_disp_ovl.c"; then
    echo "==> apply $PATCH48"
    patch -d "$UPSTREAM" -p1 --forward --reject-file=- < "$PATCH48"
fi

PATCH49="$LINUX/patches/0049-clk-mt8188-amazon-imp-iic-wrap-compatibles.patch"
if [[ -f $PATCH49 ]] && ! grep -q 'mediatek,mt8188-imp_iic_wrap_c' \
        "$UPSTREAM/drivers/clk/mediatek/clk-mt8188-imp_iic_wrap.c"; then
    echo "==> apply $PATCH49"
    patch -d "$UPSTREAM" -p1 --forward --reject-file=- < "$PATCH49"
fi

PATCH5="$LINUX/patches/0005-gserial-sunstone-reprobe.patch"
if [[ -f $PATCH5 ]] && ! grep -q 'sunstone_gserial_reprobe' \
        "$UPSTREAM/drivers/usb/gadget/legacy/serial.c"; then
    echo "==> apply $PATCH5"
    patch -d "$UPSTREAM" -p1 --forward --reject-file=- < "$PATCH5"
fi

PATCH35="$LINUX/patches/0035-u-serial-sunstone-ttygs-register-printk.patch"
if [[ -f $PATCH35 ]] && ! grep -q 'sunstone: ttyGS driver registered' \
        "$UPSTREAM/drivers/usb/gadget/function/u_serial.c"; then
    echo "==> apply $PATCH35"
    patch -d "$UPSTREAM" -p1 --forward --reject-file=- < "$PATCH35"
fi

PATCH6="$LINUX/patches/0006-dd-sunstone-deferred-flush-sync.patch"
if [[ -f $PATCH6 ]] && ! grep -q 'sunstone_deferred_probe_flush_sync' \
        "$UPSTREAM/drivers/base/dd.c"; then
    echo "==> apply $PATCH6"
    patch -d "$UPSTREAM" -p1 --forward --reject-file=- < "$PATCH6"
fi

PATCH7="$LINUX/patches/0007-clk-mt8188-amazon-ssusb-p2-ref-alias.patch"
if [[ -f $PATCH7 ]] && ! grep -q 'clk_mt8188_topck_get' \
        "$UPSTREAM/drivers/clk/mediatek/clk-mt8188-topckgen.c"; then
    echo "==> apply $PATCH7"
    patch -d "$UPSTREAM" -p1 --forward --reject-file=- < "$PATCH7"
fi

PATCH8="$LINUX/patches/0008-mtu3-sunstone-keep-bl-phy-clk-enable.patch"
if [[ -f $PATCH8 ]] && ! grep -q 'keep_bl_phy still skips IP reset' \
        "$UPSTREAM/drivers/usb/mtu3/mtu3_plat.c"; then
    echo "==> apply $PATCH8"
    patch -d "$UPSTREAM" -p1 --forward --reject-file=- < "$PATCH8"
fi

PATCH9="$LINUX/patches/0009-tphy-sunstone-clk-only-keep-bl.patch"
if [[ -f $PATCH9 ]] && ! grep -qE 'tphy clocks only|sunstone: USB2 analog init' \
        "$UPSTREAM/drivers/phy/mediatek/phy-mtk-tphy.c"; then
    echo "==> apply $PATCH9"
    patch -d "$UPSTREAM" -p1 --forward --reject-file=- < "$PATCH9"
fi

PATCH10="$LINUX/patches/0010-panfrost-sunstone-amazon-mali-compatible.patch"
if [[ -f $PATCH10 ]] && ! grep -q '"mediatek,mali"' \
        "$UPSTREAM/drivers/gpu/drm/panfrost/panfrost_drv.c"; then
    echo "==> apply $PATCH10"
    patch -d "$UPSTREAM" -p1 --forward --reject-file=- < "$PATCH10"
fi

PATCH11="$LINUX/patches/0011-panfrost-sunstone-amazon-fdt-probe.patch"
if [[ -f $PATCH11 ]] && ! grep -q 'amazon_sunstone_mali_data' \
        "$UPSTREAM/drivers/gpu/drm/panfrost/panfrost_drv.c"; then
    echo "==> apply $PATCH11"
    patch -d "$UPSTREAM" -p1 --forward --reject-file=- < "$PATCH11"
fi

PATCH12="$LINUX/patches/0012-pwrap-sunstone-mt8188-compatible.patch"
if [[ -f $PATCH12 ]] && ! grep -q '"mediatek,mt8188-pwrap"' \
        "$UPSTREAM/drivers/soc/mediatek/mtk-pmic-wrap.c"; then
    echo "==> apply $PATCH12"
    patch -d "$UPSTREAM" -p1 --forward --reject-file=- < "$PATCH12"
fi

PATCH13="$LINUX/patches/0013-clk-sunstone-amazon-syscon-underscore.patch"
if [[ -f $PATCH13 ]] && ! grep -q '"mediatek,mt8188-pericfg_ao"' \
        "$UPSTREAM/drivers/clk/mediatek/clk-mt8188-peri_ao.c"; then
    echo "==> apply $PATCH13"
    patch -d "$UPSTREAM" -p1 --forward --reject-file=- < "$PATCH13"
fi

PATCH14="$LINUX/patches/0014-tphy-sunstone-defer-clocks.patch"
if [[ -f $PATCH14 ]] && ! grep -q '214→202 remap never ran' \
        "$UPSTREAM/drivers/phy/mediatek/phy-mtk-tphy.c"; then
    echo "==> apply $PATCH14"
    patch -d "$UPSTREAM" -p1 --forward --reject-file=- < "$PATCH14"
fi

PATCH15="$LINUX/patches/0015-mtu3-sunstone-defer-phy.patch"
if [[ -f $PATCH15 ]] && ! grep -q 'SUNSTONE-KMSG phy-0 -517' \
        "$UPSTREAM/drivers/usb/mtu3/mtu3_plat.c"; then
    echo "==> apply $PATCH15"
    patch -d "$UPSTREAM" -p1 --forward --reject-file=- < "$PATCH15"
fi

PATCH16="$LINUX/patches/0016-mtu3-sunstone-keep-bl-phy-power-on.patch"
if [[ -f $PATCH16 ]] && ! grep -q 'power_on only sets VBUSVALID' \
        "$UPSTREAM/drivers/usb/mtu3/mtu3_plat.c"; then
    echo "==> apply $PATCH16"
    patch -d "$UPSTREAM" -p1 --forward --reject-file=- < "$PATCH16"
fi

PATCH17="$LINUX/patches/0017-tphy-sunstone-clear-force-suspendm.patch"
if [[ -f $PATCH17 ]] && ! grep -qE 'FORCE_SUSPENDM/UART stuck|sunstone: USB2 analog init' \
        "$UPSTREAM/drivers/phy/mediatek/phy-mtk-tphy.c"; then
    echo "==> apply $PATCH17"
    patch -d "$UPSTREAM" -p1 --forward --reject-file=- < "$PATCH17"
fi

PATCH18="$LINUX/patches/0018-tphy-sunstone-usb2-analog-init.patch"
if [[ -f $PATCH18 ]] && ! grep -q 'sunstone: USB2 analog init' \
        "$UPSTREAM/drivers/phy/mediatek/phy-mtk-tphy.c"; then
    echo "==> apply $PATCH18"
    patch -d "$UPSTREAM" -p1 --forward --reject-file=- < "$PATCH18"
fi

PATCH19="$LINUX/patches/0019-mt6359-sunstone-regulators-node.patch"
if [[ -f $PATCH19 ]] && ! grep -q 'sunstone: mt6359 regulators from' \
        "$UPSTREAM/drivers/regulator/mt6359-regulator.c"; then
    echo "==> apply $PATCH19"
    patch -d "$UPSTREAM" -p1 --forward --reject-file=- < "$PATCH19"
fi

PATCH20="$LINUX/patches/0020-panfrost-sunstone-gpufreq-pd-defer.patch"
if [[ -f $PATCH20 ]] && ! grep -q 'Provider not registered yet: -ENOENT' \
        "$UPSTREAM/drivers/gpu/drm/panfrost/panfrost_device.c" && \
   grep -q 'panfrost_pm_domain_init_gpufreq' \
        "$UPSTREAM/drivers/gpu/drm/panfrost/panfrost_device.c"; then
    echo "==> apply $PATCH20"
    patch -d "$UPSTREAM" -p1 --forward --reject-file=- < "$PATCH20"
fi

PATCH21="$LINUX/patches/0021-scpsys-sunstone-skip-non-mfg-subdomain.patch"
if [[ -f $PATCH21 ]] && ! grep -q 'sunstone: skip subdomain' \
        "$UPSTREAM/drivers/pmdomain/mediatek/mtk-pm-domains.c"; then
    echo "==> apply $PATCH21"
    patch -d "$UPSTREAM" -p1 --forward --reject-file=- < "$PATCH21"
fi

PATCH22="$LINUX/patches/0022-panfrost-sunstone-drop-rpm-active-link.patch"
if [[ -f $PATCH22 ]] && ! grep -q 'sunstone: drop DL_FLAG_RPM_ACTIVE' \
        "$UPSTREAM/drivers/gpu/drm/panfrost/panfrost_device.c" && \
   grep -q 'panfrost_pm_domain_init_gpufreq' \
        "$UPSTREAM/drivers/gpu/drm/panfrost/panfrost_device.c"; then
    echo "==> apply $PATCH22"
    patch -d "$UPSTREAM" -p1 --forward --reject-file=- < "$PATCH22"
fi

PATCH23="$LINUX/patches/0023-panfrost-sunstone-pm-get-before-link.patch"
if [[ -f $PATCH23 ]] && ! grep -q 'sunstone: pm_runtime_get_sync before device_link_add' \
        "$UPSTREAM/drivers/gpu/drm/panfrost/panfrost_device.c" && \
   grep -q 'panfrost_pm_domain_init_gpufreq' \
        "$UPSTREAM/drivers/gpu/drm/panfrost/panfrost_device.c"; then
    echo "==> apply $PATCH23"
    patch -d "$UPSTREAM" -p1 --forward --reject-file=- < "$PATCH23"
fi

PATCH25="$LINUX/patches/0025-panfrost-sunstone-copy-gpufreq-pd-onto-mali.patch"
if [[ -f $PATCH25 ]] && ! grep -q 'sunstone: copied gpufreq power-domains onto mali' \
        "$UPSTREAM/drivers/gpu/drm/panfrost/panfrost_device.c"; then
    echo "==> apply $PATCH25"
    patch -d "$UPSTREAM" -p1 --forward --reject-file=- < "$PATCH25"
fi

PATCH26="$LINUX/patches/0026-panfrost-sunstone-stock-drop-rpm-active.patch"
if [[ -f $PATCH26 ]] && ! grep -q 'sunstone: drop DL_FLAG_RPM_ACTIVE on stock attach' \
        "$UPSTREAM/drivers/gpu/drm/panfrost/panfrost_device.c"; then
    echo "==> apply $PATCH26"
    patch -d "$UPSTREAM" -p1 --forward --reject-file=- < "$PATCH26"
fi

PATCH27="$LINUX/patches/0027-panfrost-sunstone-mfgcfg-clk-defer.patch"
if [[ -f $PATCH27 ]] && ! grep -q 'sunstone: mfgcfg clock provider not up yet' \
        "$UPSTREAM/drivers/gpu/drm/panfrost/panfrost_device.c"; then
    echo "==> apply $PATCH27"
    patch -d "$UPSTREAM" -p1 --forward --reject-file=- < "$PATCH27"
fi

PATCH28="$LINUX/patches/0028-panfrost-sunstone-mfgcfg-from-provider.patch"
if [[ -f $PATCH28 ]] && ! grep -q 'of_clk_get_from_provider' \
        "$UPSTREAM/drivers/gpu/drm/panfrost/panfrost_device.c"; then
    echo "==> apply $PATCH28"
    patch -d "$UPSTREAM" -p1 --forward --reject-file=- < "$PATCH28"
fi

PATCH29="$LINUX/patches/0029-panfrost-sunstone-stock-pd-rpm-get.patch"
if [[ -f $PATCH29 ]] && ! grep -q 'sunstone: powered stock PD' \
        "$UPSTREAM/drivers/gpu/drm/panfrost/panfrost_device.c"; then
    echo "==> apply $PATCH29"
    patch -d "$UPSTREAM" -p1 --forward --reject-file=- < "$PATCH29"
fi

PATCH30="$LINUX/patches/0030-panfrost-sunstone-two-core-skip-mfg4.patch"
if [[ -f $PATCH30 ]] && ! grep -q 'sunstone: 2-core SKU' \
        "$UPSTREAM/drivers/gpu/drm/panfrost/panfrost_device.c"; then
    echo "==> apply $PATCH30"
    patch -d "$UPSTREAM" -p1 --forward --reject-file=- < "$PATCH30"
fi

PATCH31="$LINUX/patches/0031-panfrost-sunstone-kmsg-dump-before-gpu-init.patch"
if [[ -f $PATCH31 ]] && ! grep -q 'sunstone: kmsg dump before GPU init' \
        "$UPSTREAM/drivers/gpu/drm/panfrost/panfrost_device.c" \
        && ! grep -q 'sunstone: kmsg dump after PD get, before clk init' \
        "$UPSTREAM/drivers/gpu/drm/panfrost/panfrost_device.c"; then
    echo "==> apply $PATCH31"
    patch -d "$UPSTREAM" -p1 --forward --reject-file=- < "$PATCH31"
fi

PATCH32="$LINUX/patches/0032-panfrost-sunstone-kmsg-dump-before-clk-init.patch"
if [[ -f $PATCH32 ]] && ! grep -q 'sunstone: kmsg dump after PD get, before clk init' \
        "$UPSTREAM/drivers/gpu/drm/panfrost/panfrost_device.c"; then
    echo "==> apply $PATCH32"
    patch -d "$UPSTREAM" -p1 --forward --reject-file=- < "$PATCH32"
fi

PATCH44="$LINUX/patches/0044-panfrost-sunstone-clk-get-without-enable.patch"
if [[ -f $PATCH44 ]] && ! grep -q 'clk_get ok rate=' \
    "$UPSTREAM/drivers/gpu/drm/panfrost/panfrost_device.c" && \
   grep -q 'sunstone: skip clk/GPU after PD dump' \
    "$UPSTREAM/drivers/gpu/drm/panfrost/panfrost_device.c"; then
    # Source already at 0032 state (has 0032 bail but not 0044 print) — skip
    echo "==> skip $PATCH44 (already at 0032 bail point)"
elif [[ -f $PATCH44 ]] && ! grep -q 'clk_get ok rate=' \
    "$UPSTREAM/drivers/gpu/drm/panfrost/panfrost_device.c"; then
    echo "==> apply $PATCH44"
    patch -d "$UPSTREAM" -p1 --forward --reject-file=- < "$PATCH44"
fi

PATCH45="$LINUX/patches/0045-panfrost-sunstone-clk-prepare-enable-dump-bail.patch"
if [[ -f $PATCH45 ]] && ! grep -q 'clk_prepare_enable ok' \
    "$UPSTREAM/drivers/gpu/drm/panfrost/panfrost_device.c" && \
   grep -q 'sunstone: skip clk/GPU after PD dump' \
    "$UPSTREAM/drivers/gpu/drm/panfrost/panfrost_device.c"; then
    echo "==> skip $PATCH45 (already at 0032 bail point)"
elif [[ -f $PATCH45 ]] && ! grep -q 'clk_prepare_enable ok' \
    "$UPSTREAM/drivers/gpu/drm/panfrost/panfrost_device.c"; then
    echo "==> apply $PATCH45"
    patch -d "$UPSTREAM" -p1 --forward --reject-file=- < "$PATCH45"
fi

PATCH46="$LINUX/patches/0046-panfrost-sunstone-ioremap-dump-bail.patch"
if [[ -f $PATCH46 ]] && ! grep -q 'devm_platform_ioremap_resource' \
    "$UPSTREAM/drivers/gpu/drm/panfrost/panfrost_device.c" && \
   grep -q 'sunstone: skip clk/GPU after PD dump' \
    "$UPSTREAM/drivers/gpu/drm/panfrost/panfrost_device.c"; then
    echo "==> skip $PATCH46 (already at 0032 bail point)"
elif [[ -f $PATCH46 ]] && ! grep -q 'devm_platform_ioremap_resource' \
    "$UPSTREAM/drivers/gpu/drm/panfrost/panfrost_device.c"; then
    echo "==> apply $PATCH46"
    patch -d "$UPSTREAM" -p1 --forward --reject-file=- < "$PATCH46"
fi

PATCH47="$LINUX/patches/0047-panfrost-sunstone-mmio-dump-sample.patch"
if [[ -f $PATCH47 ]] && ! grep -q 'mmio dump ok, skip gpu_init' \
    "$UPSTREAM/drivers/gpu/drm/panfrost/panfrost_device.c" && \
   grep -q 'sunstone: skip clk/GPU after PD dump' \
    "$UPSTREAM/drivers/gpu/drm/panfrost/panfrost_device.c"; then
    echo "==> skip $PATCH47 (already at 0032 bail point)"
elif [[ -f $PATCH47 ]] && ! grep -q 'mmio dump ok, skip gpu_init' \
    "$UPSTREAM/drivers/gpu/drm/panfrost/panfrost_device.c"; then
    echo "==> apply $PATCH47"
    patch -d "$UPSTREAM" -p1 --forward --reject-file=- < "$PATCH47"
fi

MAKEFILE="$UPSTREAM/arch/arm64/boot/dts/mediatek/Makefile"
if ! grep -q 'mt8188-amazon-sunstone.dtb' "$MAKEFILE"; then
    printf '\ndtb-$(CONFIG_ARCH_MEDIATEK) += mt8188-amazon-sunstone.dtb\n' >> "$MAKEFILE"
fi

SPLASH_C="$LINUX/sunstone-splash.c"
if [[ -f $SPLASH_C ]]; then
    install -m 0644 "$SPLASH_C" "$UPSTREAM/drivers/firmware/sunstone-splash.c"
    FWMAKE="$UPSTREAM/drivers/firmware/Makefile"
    if ! grep -q 'sunstone-splash' "$FWMAKE"; then
        printf '\nobj-y += sunstone-splash.o\n' >> "$FWMAKE"
    fi
fi

KMSG_C="$LINUX/sunstone-kmsg-cache.c"
if [[ -f $KMSG_C ]]; then
    install -m 0644 "$KMSG_C" "$UPSTREAM/drivers/firmware/sunstone-kmsg-cache.c"
    FWMAKE="$UPSTREAM/drivers/firmware/Makefile"
    if ! grep -q 'sunstone-kmsg-cache' "$FWMAKE"; then
        printf '\nobj-y += sunstone-kmsg-cache.o\n' >> "$FWMAKE"
    fi
fi

LED_C="$LINUX/sunstone-led.c"
if [[ -f $LED_C ]]; then
    install -m 0644 "$LED_C" "$UPSTREAM/drivers/firmware/sunstone-led.c"
    FWMAKE="$UPSTREAM/drivers/firmware/Makefile"
    if ! grep -q 'sunstone-led' "$FWMAKE"; then
        printf '\nobj-y += sunstone-led.o\n' >> "$FWMAKE"
    fi
fi

mkdir -p "$BUILD"

if [[ "${HOSTTOOLCHAIN:-0}" = "1" ]]; then
    # Host toolchain, no container.
    #
    # WHY THIS MODE EXISTS: the sunstone-kbuild image carries Ubuntu 24.04's
    # aarch64-linux-gnu-gcc 13.3, but the kernel the tablet is running was built
    # with the host's gcc 16.1.0. olddefconfig probes the *compiler*, so the gcc 13
    # build silently flips CONFIG_ symbols that change STRUCT LAYOUT
    # (STACKPROTECTOR_PER_TASK, ARM64_MTE, ARM64_SME, CC_HAVE_SHADOW_CALL_STACK,
    # CC_HAS_COUNTED_BY, ARM64_ERRATUM_4193714). A kernel built that way is not
    # ABI-compatible with the sunstone modules already deployed in
    # /lib/modules/7.2.3-dirty/extra (panfrost_sunstone, sunstone_pwr_fix,
    # panel_pwr_nt36523b, sunstone_mt_fix, ...), so a gcc-13 kernel would load
    # none of them -- no GPU, no panel, no touch. Always build with gcc 16.1.0.
    echo "=== HOSTTOOLCHAIN=1: $(aarch64-linux-gnu-gcc --version | head -1) ==="
    echo "target=$TARGET  O=$BUILD  jobs=$JOBS"
    # Same reason the container path sets TMPDIR=/build: gcc's assembler probe
    # (scripts/as-version.sh) compiles to a temp file, and a full /tmp makes
    # kconfig abort with "unknown assembler invoked", which looks like a
    # toolchain problem but is not one.
    export TMPDIR="${TMPDIR:-$BUILD}"
    cd "$UPSTREAM"
    "$UPSTREAM/scripts/kconfig/merge_config.sh" -m -O "$BUILD" \
        "$BUILD/.config" "$LINUX/sunstone.config"
    make ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- O="$BUILD" olddefconfig
    make ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- O="$BUILD" -j"$JOBS" "$TARGET"
else

if ! docker image inspect "$IMAGE" >/dev/null 2>&1; then
    docker build -t "$IMAGE" "$LINUX"
fi

docker run --rm \
    -u "$(id -u):$(id -g)" \
    -e HOME=/tmp \
    -v "$UPSTREAM:/src:ro" \
    -v "$BUILD:/build" \
    -v "$LINUX/sunstone.config:/config/sunstone.config:ro" \
    -w /src \
    "$IMAGE" \
    bash -c "
        set -euo pipefail
        export TMPDIR=/build
        if [[ ! -f /build/.config ]]; then
            make ARCH=arm64 O=/build defconfig
        fi
        (cd /build && /src/scripts/kconfig/merge_config.sh -m -O /build /build/.config /config/sunstone.config)
        make ARCH=arm64 O=/build olddefconfig
        make ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- O=/build -j$JOBS $TARGET
    " </dev/null

fi

echo
echo "artifacts under $BUILD/arch/arm64/boot/"
ls -l "$BUILD/arch/arm64/boot/Image" \
    "$BUILD/arch/arm64/boot/dts/mediatek/mt8188-amazon-sunstone.dtb" 2>/dev/null || true
