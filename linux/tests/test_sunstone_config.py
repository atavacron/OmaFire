#!/usr/bin/env python3
"""sunstone.config is host-only DRM/Panfrost for 7.2.3. Do not flash."""
from __future__ import annotations

import pathlib
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[2]
CFG = ROOT / "linux/sunstone.config"
BUILD = ROOT / "linux/build-sunstone.sh"
DTS = ROOT / "linux/arch/arm64/boot/dts/mediatek/mt8188-amazon-sunstone.dts"
PATCH10 = ROOT / "linux/patches/0010-panfrost-sunstone-amazon-mali-compatible.patch"
PATCH11 = ROOT / "linux/patches/0011-panfrost-sunstone-amazon-fdt-probe.patch"
PATCH12 = ROOT / "linux/patches/0012-pwrap-sunstone-mt8188-compatible.patch"
PATCH13 = ROOT / "linux/patches/0013-clk-sunstone-amazon-syscon-underscore.patch"
PATCH19 = ROOT / "linux/patches/0019-mt6359-sunstone-regulators-node.patch"
PATCH20 = ROOT / "linux/patches/0020-panfrost-sunstone-gpufreq-pd-defer.patch"
PATCH21 = ROOT / "linux/patches/0021-scpsys-sunstone-skip-non-mfg-subdomain.patch"
PATCH22 = ROOT / "linux/patches/0022-panfrost-sunstone-drop-rpm-active-link.patch"
PATCH23 = ROOT / "linux/patches/0023-panfrost-sunstone-pm-get-before-link.patch"
PATCH25 = ROOT / "linux/patches/0025-panfrost-sunstone-copy-gpufreq-pd-onto-mali.patch"
PATCH26 = ROOT / "linux/patches/0026-panfrost-sunstone-stock-drop-rpm-active.patch"
PATCH27 = ROOT / "linux/patches/0027-panfrost-sunstone-mfgcfg-clk-defer.patch"
PATCH28 = ROOT / "linux/patches/0028-panfrost-sunstone-mfgcfg-from-provider.patch"
PATCH29 = ROOT / "linux/patches/0029-panfrost-sunstone-stock-pd-rpm-get.patch"
PATCH30 = ROOT / "linux/patches/0030-panfrost-sunstone-two-core-skip-mfg4.patch"
PATCH31 = ROOT / "linux/patches/0031-panfrost-sunstone-kmsg-dump-before-gpu-init.patch"
PATCH32 = ROOT / "linux/patches/0032-panfrost-sunstone-kmsg-dump-before-clk-init.patch"
PATCH44 = ROOT / "linux/patches/0044-panfrost-sunstone-clk-get-without-enable.patch"
PATCH45 = ROOT / "linux/patches/0045-panfrost-sunstone-clk-prepare-enable-dump-bail.patch"
PATCH46 = ROOT / "linux/patches/0046-panfrost-sunstone-ioremap-dump-bail.patch"
PATCH47 = ROOT / "linux/patches/0047-panfrost-sunstone-mmio-dump-sample.patch"
AMAZON_MALI = ROOT / "docs/lab/fos-root-2026-09-07/raw/dt/mali@13000000/compatible.txt"
AMAZON_MALI_DIR = ROOT / "docs/lab/fos-root-2026-09-07/raw/dt/mali@13000000"
VENDOR_DTS = ROOT / "docs/lab/dtb/vendor_boot-fdt0-off3dd040.dtb.dts"


class SunstoneDrmPanfrost(unittest.TestCase):
    def test_fragment_enables_mediatek_drm_and_panfrost(self):
        text = CFG.read_text(encoding="utf-8")
        self.assertIn("CONFIG_DRM=y", text)
        self.assertNotIn("# CONFIG_DRM is not set", text)
        self.assertIn("CONFIG_DRM_PANFROST=y", text)
        self.assertIn("CONFIG_DRM_MEDIATEK=y", text)
        self.assertIn("CONFIG_MTK_CMDQ=y", text)
        self.assertIn("CONFIG_MTK_MMSYS=y", text)
        self.assertIn("CONFIG_MTK_IOMMU=y", text)
        self.assertIn("CONFIG_PHY_MTK_MIPI_DSI=y", text)
        self.assertNotIn("flash boot", text)
        self.assertNotIn("flash lk", text)

    def test_build_script_is_host_only(self):
        text = BUILD.read_text(encoding="utf-8")
        self.assertIn("sunstone.config", text)
        self.assertIn("Never talks to the tablet", text)
        self.assertNotIn("adb", text)
        self.assertNotIn("fastboot", text)
        self.assertNotIn("flash", text)

    def test_dts_panel_stays_disabled(self):
        text = DTS.read_text(encoding="utf-8")
        self.assertIn('status = "disabled"; /* enable after USB/UART shell exists */', text)
        self.assertIn("&gpu {", text)
        self.assertIn('status = "okay"', text)

    def test_panfrost_matches_amazon_vendor_boot_mali(self):
        self.assertTrue(PATCH10.is_file(), "missing 0010 panfrost amazon compatible patch")
        text = PATCH10.read_text(encoding="utf-8")
        self.assertIn('"mediatek,mali"', text)
        self.assertIn('"arm,mali-valhall"', text)
        self.assertIn("mediatek_mt8188_data", text)
        build = BUILD.read_text(encoding="utf-8")
        self.assertIn("0010-panfrost-sunstone-amazon-mali-compatible.patch", build)
        if AMAZON_MALI.is_file():
            amazon = AMAZON_MALI.read_text(encoding="utf-8")
            self.assertIn("mediatek,mali", amazon)
            self.assertIn("arm,mali-valhall", amazon)

    def test_amazon_mali_node_lacks_panfrost_resources(self):
        """Recovery isolation uses this FDT. 0010 of_match is not enough."""
        names = {p.name for p in AMAZON_MALI_DIR.iterdir()}
        self.assertNotIn("clocks.txt", names)
        self.assertNotIn("clock-names.txt", names)
        self.assertNotIn("mali-supply.txt", names)
        self.assertNotIn("power-domains.txt", names)
        self.assertIn("ged-supply.txt", names)
        irqs = (AMAZON_MALI_DIR / "interrupt-names.txt").read_text(encoding="utf-8")
        self.assertIn("GPU", irqs)
        self.assertIn("MMU", irqs)
        self.assertIn("JOB", irqs)
        if VENDOR_DTS.is_file():
            dts = VENDOR_DTS.read_text(encoding="utf-8", errors="replace")
            start = dts.index("mali@13000000 {")
            end = dts.index("};", start)
            node = dts[start:end]
            self.assertIn('interrupt-names = "GPU", "MMU", "JOB"', node)
            self.assertNotIn("clocks =", node)
            self.assertIn("ged-supply", node)

    def test_panfrost_amazon_fdt_probe_fallbacks(self):
        self.assertTrue(PATCH11.is_file(), "missing 0011 panfrost Amazon FDT probe patch")
        text = PATCH11.read_text(encoding="utf-8")
        self.assertIn("amazon_sunstone_mali_data", text)
        self.assertIn("clk_from_mfgcfg", text)
        self.assertIn("pm_from_gpufreq", text)
        self.assertIn("mediatek,mt8188-mfgcfg", text)
        self.assertIn("mediatek,gpufreq", text)
        self.assertIn('"GPU"', text)
        self.assertIn('"MMU"', text)
        self.assertIn('"JOB"', text)
        self.assertIn(".num_supplies = 0", text)
        build = BUILD.read_text(encoding="utf-8")
        self.assertIn("0011-panfrost-sunstone-amazon-fdt-probe.patch", build)
        self.assertIn("amazon_sunstone_mali_data", build)

    def test_amazon_pwrap_lacks_mt8195_fallback(self):
        """Mainline mt8188.dtsi has mt8195-pwrap; Amazon vendor_boot does not."""
        self.assertTrue(VENDOR_DTS.is_file())
        dts = VENDOR_DTS.read_text(encoding="utf-8", errors="replace")
        start = dts.index("pwrap@10024000 {")
        end = dts.index("mt6359 {", start)
        node = dts[start:end]
        self.assertIn('compatible = "mediatek,mt8188-pwrap", "syscon"', node)
        self.assertNotIn("mt8195-pwrap", node)

    def test_pwrap_matches_amazon_vendor_boot(self):
        self.assertTrue(PATCH12.is_file(), "missing 0012 pwrap amazon compatible patch")
        text = PATCH12.read_text(encoding="utf-8")
        self.assertIn('"mediatek,mt8188-pwrap"', text)
        self.assertIn("pwrap_mt8195", text)
        build = BUILD.read_text(encoding="utf-8")
        self.assertIn("0012-pwrap-sunstone-mt8188-compatible.patch", build)
        cfg = CFG.read_text(encoding="utf-8")
        self.assertIn("CONFIG_MTK_PMIC_WRAP=y", cfg)

    def test_amazon_clk_syscons_use_underscores(self):
        """Type-C sys_ck/mcu_ck are pericfg_ao; pwrap spi/wrap are infracfg_ao."""
        dts = VENDOR_DTS.read_text(encoding="utf-8", errors="replace")
        self.assertIn('compatible = "mediatek,mt8188-infracfg_ao"', dts)
        self.assertIn('compatible = "mediatek,mt8188-pericfg_ao"', dts)
        self.assertNotIn('compatible = "mediatek,mt8188-infracfg-ao"', dts)
        self.assertNotIn('compatible = "mediatek,mt8188-pericfg-ao"', dts)

    def test_clk_matches_amazon_underscore_syscons(self):
        self.assertTrue(PATCH13.is_file(), "missing 0013 clk amazon underscore patch")
        text = PATCH13.read_text(encoding="utf-8")
        self.assertIn('"mediatek,mt8188-infracfg_ao"', text)
        self.assertIn('"mediatek,mt8188-pericfg_ao"', text)
        self.assertIn("infra_ao_desc", text)
        self.assertIn("peri_ao_desc", text)
        build = BUILD.read_text(encoding="utf-8")
        self.assertIn("0013-clk-sunstone-amazon-syscon-underscore.patch", build)

    def test_amazon_mt6359_regulators_node_is_not_regulators(self):
        """Mainline looks for child 'regulators'; Amazon named it mt6359regulator."""
        dts = VENDOR_DTS.read_text(encoding="utf-8", errors="replace")
        start = dts.index("mt6359regulator {")
        node = dts[start : start + 200]
        self.assertIn('compatible = "mediatek,mt6359-regulator"', node)
        self.assertIn("buck_vproc2 {", dts)
        self.assertIn('regulator-name = "vproc2"', dts)
        # container is not the mainline name
        pmic = dts[dts.index("pwrap@10024000 {") : dts.index("mt6359regulator {")]
        self.assertNotIn("\n            regulators {", pmic)

    def test_mt6359_regulators_amazon_container_fallback(self):
        self.assertTrue(PATCH19.is_file(), "missing 0019 mt6359 regulators node patch")
        text = PATCH19.read_text(encoding="utf-8")
        self.assertIn("mediatek,mt6359-regulator", text)
        self.assertIn("sunstone: mt6359 regulators from", text)
        self.assertIn("of_get_compatible_child", text)
        build = BUILD.read_text(encoding="utf-8")
        self.assertIn("0019-mt6359-sunstone-regulators-node.patch", build)

    def test_panfrost_gpufreq_pd_enoent_defers(self):
        """of_genpd_add_device -ENOENT is fatal today; panfrost probes before genpd."""
        self.assertTrue(PATCH20.is_file(), "missing 0020 panfrost gpufreq pd defer patch")
        text = PATCH20.read_text(encoding="utf-8")
        self.assertIn("-ENOENT", text)
        self.assertIn("-EPROBE_DEFER", text)
        self.assertIn("of_genpd_add_device", text)
        build = BUILD.read_text(encoding="utf-8")
        self.assertIn("0020-panfrost-sunstone-gpufreq-pd-defer.patch", build)

    def test_amazon_vdec0_is_nested_under_vdosys0(self):
        dts = VENDOR_DTS.read_text(encoding="utf-8", errors="replace")
        start = dts.index("vdec0@22 {")
        node = dts[start : start + 280]
        self.assertIn("reg = <0x16>", node)
        self.assertIn('clock-names = "vdec0-0"', node)

    def test_scpsys_skips_non_mfg_subdomain(self):
        """vdec0 add_one_domain failure must not cleanup mfg genpd."""
        self.assertTrue(PATCH21.is_file(), "missing 0021 scpsys skip non-MFG patch")
        text = PATCH21.read_text(encoding="utf-8")
        self.assertIn("sunstone: skip subdomain", text)
        self.assertIn("mediatek,mt8188-power-controller", text)
        self.assertIn("MT8188_POWER_DOMAIN_MFG4", text)
        self.assertIn("scpsys_add_subdomain", text)
        build = BUILD.read_text(encoding="utf-8")
        self.assertIn("0021-scpsys-sunstone-skip-non-mfg-subdomain.patch", build)

    def test_panfrost_gpufreq_link_drops_rpm_active(self):
        """0021: panfrost-pd.0 device_link_add failed with DL_FLAG_RPM_ACTIVE."""
        self.assertTrue(PATCH22.is_file(), "missing 0022 panfrost drop RPM_ACTIVE patch")
        ptext = PATCH22.read_text(encoding="utf-8")
        self.assertIn("sunstone: drop DL_FLAG_RPM_ACTIVE", ptext)
        self.assertIn("device_link_add", ptext)
        self.assertIn("DL_FLAG_PM_RUNTIME", ptext)
        self.assertIn("DL_FLAG_STATELESS", ptext)
        self.assertIn("-", ptext)  # unified diff removes RPM_ACTIVE line
        self.assertRegex(ptext, r"(?m)^-.*DL_FLAG_RPM_ACTIVE")
        self.assertRegex(ptext, r"(?m)^\+.*DL_FLAG_STATELESS\);")
        build = BUILD.read_text(encoding="utf-8")
        self.assertIn("0022-panfrost-sunstone-drop-rpm-active-link.patch", build)

    def test_panfrost_gpufreq_pm_get_before_link(self):
        """0022 insufficient: power MFG via pm_runtime_get_sync before device_link_add."""
        self.assertTrue(PATCH23.is_file(), "missing 0023 panfrost pm_get before link patch")
        ptext = PATCH23.read_text(encoding="utf-8")
        self.assertIn("sunstone: pm_runtime_get_sync before device_link_add", ptext)
        self.assertIn("pm_runtime_get_sync", ptext)
        self.assertIn("device_link_add", ptext)
        build = BUILD.read_text(encoding="utf-8")
        self.assertIn("0023-panfrost-sunstone-pm-get-before-link.patch", build)

    def test_panfrost_copies_gpufreq_pd_onto_mali_stock_attach(self):
        """0025: vendor FDT keeps PDs on gpufreq; copy onto mali, drop panfrost-pd parent."""
        self.assertTrue(PATCH25.is_file(), "missing 0025 panfrost copy gpufreq PD onto mali")
        ptext = PATCH25.read_text(encoding="utf-8")
        self.assertIn("sunstone: copied gpufreq power-domains onto mali", ptext)
        self.assertIn("power-domain-names", ptext)
        self.assertIn("core0", ptext)
        self.assertIn("mediatek_pm_domains", ptext)
        self.assertNotIn("vdev->dev.parent", ptext)
        self.assertRegex(ptext, r"(?m)^-.*return panfrost_pm_domain_init_gpufreq")
        src = (ROOT / "linux/upstream/drivers/gpu/drm/panfrost/panfrost_device.c").read_text(
            encoding="utf-8"
        )
        self.assertIn("dev_pm_domain_attach_by_name", src)
        self.assertIn("panfrost_pm_domain_copy_gpufreq", src)
        self.assertNotRegex(src, r"(?m)^\treturn panfrost_pm_domain_init_gpufreq")
        build = BUILD.read_text(encoding="utf-8")
        self.assertIn("0025-panfrost-sunstone-copy-gpufreq-pd-onto-mali.patch", build)

    def test_panfrost_stock_attach_drops_rpm_active(self):
        """0025: genpd:2:13000000.mali device_link_add failed; stock path still had RPM_ACTIVE."""
        self.assertTrue(PATCH26.is_file(), "missing 0026 panfrost stock drop RPM_ACTIVE")
        ptext = PATCH26.read_text(encoding="utf-8")
        self.assertIn("sunstone: drop DL_FLAG_RPM_ACTIVE on stock attach", ptext)
        self.assertIn("panfrost_pm_domain_init", ptext)
        self.assertRegex(ptext, r"(?m)^-.*DL_FLAG_RPM_ACTIVE")
        self.assertRegex(ptext, r"(?m)^\+.*DL_FLAG_STATELESS")
        src = (ROOT / "linux/upstream/drivers/gpu/drm/panfrost/panfrost_device.c").read_text(
            encoding="utf-8"
        )
        # stock attach loop must not pass RPM_ACTIVE
        attach = src[src.index("dev_pm_domain_attach_by_name") :]
        attach = attach[: attach.index("return 0")]
        self.assertIn("DL_FLAG_PM_RUNTIME | DL_FLAG_STATELESS);", attach)
        self.assertNotIn("DL_FLAG_STATELESS | DL_FLAG_RPM_ACTIVE", attach)
        build = BUILD.read_text(encoding="utf-8")
        self.assertIn("0026-panfrost-sunstone-stock-drop-rpm-active.patch", build)

    def test_panfrost_mfgcfg_bg3d_enoent_defers(self):
        """0026: mfgcfg bg3d of_clk_get returned -ENOENT after stock attach succeeded."""
        self.assertTrue(PATCH27.is_file(), "missing 0027 panfrost mfgcfg clk defer")
        ptext = PATCH27.read_text(encoding="utf-8")
        self.assertIn("mfgcfg bg3d", ptext)
        self.assertIn("-ENOENT", ptext)
        self.assertIn("-EPROBE_DEFER", ptext)
        self.assertIn("of_clk_get", ptext)
        src = (ROOT / "linux/upstream/drivers/gpu/drm/panfrost/panfrost_device.c").read_text(
            encoding="utf-8"
        )
        clk = src[src.index("clk_from_mfgcfg") :]
        clk = clk[: clk.index("clock rate")]
        self.assertIn("if (err == -ENOENT)", clk)
        self.assertIn("err = -EPROBE_DEFER", clk)
        build = BUILD.read_text(encoding="utf-8")
        self.assertIn("0027-panfrost-sunstone-mfgcfg-clk-defer.patch", build)

    def test_panfrost_mfgcfg_bg3d_from_provider(self):
        """0027: of_clk_get(mfg, 0) is a consumer lookup; Amazon mfgcfg has no clocks=."""
        self.assertTrue(PATCH28.is_file(), "missing 0028 panfrost mfgcfg from provider")
        ptext = PATCH28.read_text(encoding="utf-8")
        self.assertIn("of_clk_get_from_provider", ptext)
        self.assertIn("CLK_MFGCFG_BG3D", ptext)
        self.assertRegex(ptext, r"(?m)^-.*of_clk_get\(mfg, 0\)")
        src = (ROOT / "linux/upstream/drivers/gpu/drm/panfrost/panfrost_device.c").read_text(
            encoding="utf-8"
        )
        clk = src[src.index("clk_from_mfgcfg") :]
        clk = clk[: clk.index("clock rate")]
        self.assertIn("of_clk_get_from_provider", clk)
        self.assertNotIn("of_clk_get(mfg, 0)", clk)
        build = BUILD.read_text(encoding="utf-8")
        self.assertIn("0028-panfrost-sunstone-mfgcfg-from-provider.patch", build)

    def test_panfrost_stock_pd_rpm_get_after_attach(self):
        """0028: GPU reset -110; 0026 dropped RPM_ACTIVE so MFG2/3/4 stay off."""
        self.assertTrue(PATCH29.is_file(), "missing 0029 panfrost stock PD rpm get")
        ptext = PATCH29.read_text(encoding="utf-8")
        self.assertIn("sunstone: powered stock PD", ptext)
        self.assertIn("pm_runtime_get_sync", ptext)
        self.assertIn("panfrost_pm_domain_init", ptext)
        self.assertNotRegex(ptext, r"(?m)^\+.*DL_FLAG_RPM_ACTIVE")
        src = (ROOT / "linux/upstream/drivers/gpu/drm/panfrost/panfrost_device.c").read_text(
            encoding="utf-8"
        )
        attach = src[src.index("dev_pm_domain_attach_by_name") :]
        attach = attach[: attach.index("return 0")]
        self.assertIn("pm_runtime_get_sync", attach)
        self.assertLess(attach.index("pm_runtime_get_sync"), attach.index("device_link_add"))
        self.assertIn("DL_FLAG_PM_RUNTIME | DL_FLAG_STATELESS);", attach)
        self.assertNotIn("DL_FLAG_STATELESS | DL_FLAG_RPM_ACTIVE", attach)
        fini = src[src.index("static void panfrost_pm_domain_fini") :]
        fini = fini[: fini.index("panfrost_pm_domain_init_gpufreq")]
        self.assertIn("pm_runtime_put", fini)
        build = BUILD.read_text(encoding="utf-8")
        self.assertIn("0029-panfrost-sunstone-stock-pd-rpm-get.patch", build)

    def test_panfrost_sunstone_two_core_skip_mfg4(self):
        """0029: core2/MFG4 get_sync -110. Fire OS gpuinfo: Mali-G57 2 cores."""
        self.assertTrue(PATCH30.is_file(), "missing 0030 panfrost 2-core skip MFG4")
        ptext = PATCH30.read_text(encoding="utf-8")
        self.assertIn("sunstone: 2-core SKU", ptext)
        self.assertIn("skip MFG4", ptext)
        self.assertRegex(ptext, r"(?m)^-.*num_pm_domains = 3")
        self.assertRegex(ptext, r"(?m)^\+.*num_pm_domains = 2")
        self.assertRegex(ptext, r'(?m)^-.*core0\\0core1\\0core2')
        self.assertRegex(ptext, r'(?m)^\+.*core0\\0core1"')
        src = (ROOT / "linux/upstream/drivers/gpu/drm/panfrost/panfrost_device.c").read_text(
            encoding="utf-8"
        )
        names = src[
            src.index("static int sunstone_add_pd_names") : src.index(
                "static int panfrost_pm_domain_copy_gpufreq"
            )
        ]
        self.assertIn(r"core0\0core1", names)
        self.assertNotIn("core2", names)
        copy = src[
            src.index("static int panfrost_pm_domain_copy_gpufreq") : src.index(
                "static int panfrost_pm_domain_init("
            )
        ]
        self.assertIn("sunstone: 2-core SKU", copy)
        drv = (ROOT / "linux/upstream/drivers/gpu/drm/panfrost/panfrost_drv.c").read_text(
            encoding="utf-8"
        )
        amazon = drv[drv.index("amazon_sunstone_mali_data") : drv.index("mediatek_mt8192_data")]
        self.assertIn(".num_pm_domains = 2", amazon)
        self.assertNotIn(".num_pm_domains = 3", amazon)
        build = BUILD.read_text(encoding="utf-8")
        self.assertIn("0030-panfrost-sunstone-two-core-skip-mfg4.patch", build)

    def test_panfrost_kmsg_dump_before_gpu_init(self):
        """0030: USB-dark, leftover 0029 kmsg. Dump cache before GPU MMIO/reset."""
        self.assertTrue(PATCH31.is_file(), "missing 0031 panfrost kmsg dump before GPU init")
        ptext = PATCH31.read_text(encoding="utf-8")
        self.assertIn("sunstone: kmsg dump before GPU init", ptext)
        self.assertIn("sunstone_kmsg_dump_now", ptext)
        self.assertRegex(ptext, r"(?m)^\+.*sunstone_kmsg_dump_now")
        src = (ROOT / "linux/upstream/drivers/gpu/drm/panfrost/panfrost_device.c").read_text(
            encoding="utf-8"
        )
        init = src[src.index("int panfrost_device_init") :]
        dump_at = init.index("sunstone_kmsg_dump_now")
        gpu_at = init.index("panfrost_gpu_init")
        self.assertLess(dump_at, gpu_at)
        build = BUILD.read_text(encoding="utf-8")
        self.assertIn("0031-panfrost-sunstone-kmsg-dump-before-gpu-init.patch", build)

    def test_panfrost_kmsg_dump_before_clk_init(self):
        """0031 dump never ran (hang in clk/ioremap). Dump after PD get, then clk_get."""
        self.assertTrue(PATCH32.is_file(), "missing 0032 panfrost kmsg dump before clk init")
        ptext = PATCH32.read_text(encoding="utf-8")
        self.assertIn("sunstone: kmsg dump after PD get, before clk init", ptext)
        self.assertIn("sunstone_kmsg_dump_now", ptext)
        src = (ROOT / "linux/upstream/drivers/gpu/drm/panfrost/panfrost_device.c").read_text(
            encoding="utf-8"
        )
        init = src[src.index("int panfrost_device_init") :]
        pd_at = init.index("panfrost_pm_domain_init")
        dump_at = init.index("sunstone_kmsg_dump_now")
        clk_at = init.index("panfrost_clk_init")
        self.assertLess(pd_at, dump_at)
        self.assertLess(dump_at, clk_at)
        self.assertNotIn("sunstone: kmsg dump before GPU init", init)
        build = BUILD.read_text(encoding="utf-8")
        self.assertIn("0032-panfrost-sunstone-kmsg-dump-before-clk-init.patch", build)

    def test_panfrost_clk_get_without_prepare_enable(self):
        """0044 pack: get BG3D, do not enable. Source now 0045; keep the patch file."""
        self.assertTrue(PATCH44.is_file(), "missing 0044 panfrost clk_get without enable")
        ptext = PATCH44.read_text(encoding="utf-8")
        self.assertIn("skip clk_prepare_enable", ptext)
        self.assertIn("clk_get ok rate=", ptext)
        build = BUILD.read_text(encoding="utf-8")
        self.assertIn("0044-panfrost-sunstone-clk-get-without-enable.patch", build)

    def test_panfrost_clk_prepare_enable_dump_bail(self):
        """0045 pack: enable BG3D, bail before ioremap. Source now 0046; keep the patch file."""
        self.assertTrue(PATCH45.is_file(), "missing 0045 panfrost clk_prepare_enable dump bail")
        ptext = PATCH45.read_text(encoding="utf-8")
        self.assertIn("clk_prepare_enable ok", ptext)
        self.assertIn("skip ioremap", ptext)
        build = BUILD.read_text(encoding="utf-8")
        self.assertIn("0045-panfrost-sunstone-clk-prepare-enable-dump-bail.patch", build)

    def test_panfrost_ioremap_dump_bail(self):
        """0045 enable OK. Map GPU MMIO, dump, bail before gpu_init."""
        self.assertTrue(PATCH46.is_file(), "missing 0046 panfrost ioremap dump bail")
        ptext = PATCH46.read_text(encoding="utf-8")
        self.assertIn("ioremap ok", ptext)
        self.assertIn("skip gpu_init", ptext)
        src = (ROOT / "linux/upstream/drivers/gpu/drm/panfrost/panfrost_device.c").read_text(
            encoding="utf-8"
        )
        clk = src[src.index("static int panfrost_clk_init") : src.index("static void panfrost_clk_fini")]
        self.assertIn("clk_prepare_enable ok", clk)
        self.assertNotIn("skip ioremap", clk)
        self.assertNotIn("return -ENODEV", clk)
        init = src[src.index("int panfrost_device_init") :]
        clk_call = init.index("panfrost_clk_init(pfdev)")
        iomem = init.index("devm_platform_ioremap_resource")
        skip = init.index("skip gpu_init")
        gpu = init.index("panfrost_gpu_init")
        self.assertLess(clk_call, iomem)
        self.assertLess(iomem, skip)
        self.assertLess(skip, gpu)
        between = init[skip:gpu]
        self.assertIn("sunstone_kmsg_dump_now", between)
        self.assertIn("err = -ENODEV", between)
        build = BUILD.read_text(encoding="utf-8")
        self.assertIn("0046-panfrost-sunstone-ioremap-dump-bail.patch", build)

    def test_panfrost_mmio_dump_sample(self):
        """0047: after ioremap, print GPU_ID/first words then bail before gpu_init."""
        self.assertTrue(PATCH47.is_file(), "missing 0047 panfrost mmio dump sample")
        ptext = PATCH47.read_text(encoding="utf-8")
        self.assertIn("sunstone: mmio GPU_ID=", ptext)
        self.assertIn("mmio dump ok, skip gpu_init", ptext)
        self.assertIn("GPU_ID", ptext)
        src = (ROOT / "linux/upstream/drivers/gpu/drm/panfrost/panfrost_device.c").read_text(
            encoding="utf-8"
        )
        init = src[src.index("int panfrost_device_init") :]
        iomem = init.index("devm_platform_ioremap_resource")
        mmio = init.index("mmio GPU_ID=")
        skip = init.index("mmio dump ok, skip gpu_init")
        gpu = init.index("panfrost_gpu_init")
        self.assertLess(iomem, mmio)
        self.assertLess(mmio, skip)
        self.assertLess(skip, gpu)
        between = init[mmio:gpu]
        self.assertIn("sunstone_kmsg_dump_now", between)
        self.assertIn("err = -ENODEV", between)
        build = BUILD.read_text(encoding="utf-8")
        self.assertIn("0047-panfrost-sunstone-mmio-dump-sample.patch", build)
