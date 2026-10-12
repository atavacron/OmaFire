// SPDX-License-Identifier: GPL-2.0
/*
 * Lab module: add the MT6359 RTC as an MFD cell of the running PMIC, with the register
 * window and the RTC interrupt the mt6397-rtc driver expects, to test the driver before
 * the DT node is enabled in mt8188-amazon-sunstone.dts. The MFD core skipped the cell at
 * boot because the node is status = "disabled"; sunstone_dt_live cannot help here since a
 * bare platform device has no resources (probe fails with -EINVAL).
 *
 * Not unloadable (the cell stays until reboot). Test only.
 */
#include <linux/module.h>
#include <linux/of.h>
#include <linux/platform_device.h>
#include <linux/mfd/core.h>
#include <linux/mfd/mt6397/core.h>
#include <linux/mfd/mt6358/core.h>
#include <linux/mfd/mt6358/registers.h>

#define MT6358_RTC_BASE	0x0588	/* drivers/mfd/mt6397-core.c */
#define MT6358_RTC_SIZE	0x3c

static const struct resource rtc_resources[] = {
	DEFINE_RES_MEM(MT6358_RTC_BASE, MT6358_RTC_SIZE),
	DEFINE_RES_IRQ(MT6358_IRQ_RTC),
};

static const struct mfd_cell rtc_cell = {
	.name = "mt6359-rtc",
	.num_resources = ARRAY_SIZE(rtc_resources),
	.resources = rtc_resources,
	.of_compatible = "mediatek,mt6358-rtc",
};

static struct of_changeset cs;

static int __init sunstone_rtc_live_init(void)
{
	struct device *dev;
	struct mt6397_chip *chip;
	struct device_node *np;
	int ret;

	dev = bus_find_device_by_name(&platform_bus_type, NULL, "10024000.pwrap:pmic");
	if (!dev)
		return -ENODEV;
	chip = dev_get_drvdata(dev);
	if (!chip || !chip->irq_domain) {
		put_device(dev);
		return -ENXIO;
	}

	np = of_get_child_by_name(dev->of_node, "rtc");
	if (!np) {
		put_device(dev);
		return -ENOENT;
	}
	of_changeset_init(&cs);
	ret = of_changeset_update_prop_string(&cs, np, "status", "okay");
	if (!ret)
		ret = of_changeset_apply(&cs);
	of_node_put(np);
	if (ret) {
		put_device(dev);
		return ret;
	}

	ret = mfd_add_devices(dev, PLATFORM_DEVID_NONE, &rtc_cell, 1, NULL, 0,
			      chip->irq_domain);
	pr_info("sunstone_rtc_live: mfd_add_devices = %d\n", ret);
	put_device(dev);
	return ret;
}
module_init(sunstone_rtc_live_init);

MODULE_LICENSE("GPL");
MODULE_DESCRIPTION("sunstone lab: add the MT6359 RTC MFD cell live");
