// SPDX-License-Identifier: GPL-2.0-only
/*
 * mtk_devinfo_nvmem - minimal nvmem provider for the MediaTek "devinfo"
 * efuse block (MT8188 sunstone, /efuse@11f20000, 4 KiB @ 0x11f20000).
 *
 * Mainline's drivers/nvmem/mtk-efuse.c matches mediatek,{mt8173,mt8186,efuse}
 * but NOT mediatek,devinfo, so the supplier device never binds on the OEM
 * device tree. Everything consuming its cells then defers forever with a
 * silent -EPROBE_DEFER — notably lvts_thermal, whose calibration lives in
 * cell data1 (offset 0x1bc, width 0x40): /sys/class/thermal stays empty with
 * no dmesg line at all.
 *
 * This is mtk-efuse.c's probe minus the socinfo side device: byte reads over
 * ioremap'd MMIO and add_legacy_fixed_of_cells so the DT child nodes
 * (data1, calib@cc, gpu_efuse*, ...) become nvmem cells. External module:
 *   make -C linux/build M=$PWD ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- modules
 * Deploy: extra/ + depmod — OF alias (of:N*T*Cmediatek,devinfo) then
 * autoloads it at boot, unblocking the defer chain with no unit file.
 */
#include <linux/device.h>
#include <linux/module.h>
#include <linux/io.h>
#include <linux/nvmem-provider.h>
#include <linux/platform_device.h>
#include <linux/resource.h>

struct mtk_devinfo_priv {
	void __iomem *base;
};

static int mtk_devinfo_reg_read(void *context, unsigned int reg, void *_val,
				size_t bytes)
{
	struct mtk_devinfo_priv *priv = context;
	u8 *val = _val;
	size_t i;

	for (i = 0; i < bytes; i++)
		val[i] = readb(priv->base + reg + i);

	return 0;
}

static int mtk_devinfo_probe(struct platform_device *pdev)
{
	struct device *dev = &pdev->dev;
	struct mtk_devinfo_priv *priv;
	struct nvmem_config econfig = {};
	struct resource *res;
	struct nvmem_device *nvmem;

	priv = devm_kzalloc(dev, sizeof(*priv), GFP_KERNEL);
	if (!priv)
		return -ENOMEM;

	priv->base = devm_platform_get_and_ioremap_resource(pdev, 0, &res);
	if (IS_ERR(priv->base))
		return PTR_ERR(priv->base);

	econfig.dev = dev;
	econfig.priv = priv;
	econfig.add_legacy_fixed_of_cells = true;
	econfig.stride = 1;
	econfig.word_size = 1;
	econfig.reg_read = mtk_devinfo_reg_read;
	econfig.size = resource_size(res);

	nvmem = devm_nvmem_register(dev, &econfig);
	if (IS_ERR(nvmem))
		return PTR_ERR(nvmem);

	dev_info(dev, "devinfo nvmem provider registered (%pa, %pa)\n",
		 &res->start, &res->end);
	return 0;
}

static const struct of_device_id mtk_devinfo_of_match[] = {
	{ .compatible = "mediatek,devinfo" },
	{ /* sentinel */ },
};
MODULE_DEVICE_TABLE(of, mtk_devinfo_of_match);

static struct platform_driver mtk_devinfo_driver = {
	.probe = mtk_devinfo_probe,
	.driver = {
		.name = "mtk-devinfo-nvmem",
		.of_match_table = mtk_devinfo_of_match,
	},
};
module_platform_driver(mtk_devinfo_driver);

MODULE_AUTHOR("sunstone bring-up");
MODULE_DESCRIPTION("Minimal nvmem provider for the MediaTek devinfo efuse");
MODULE_LICENSE("GPL v2");
