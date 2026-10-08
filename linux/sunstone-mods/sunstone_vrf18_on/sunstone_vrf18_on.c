// SPDX-License-Identifier: GPL-2.0
/*
 * sunstone_vrf18_on.c - turn the PMIC's VRF18 LDO on from the AP.
 *
 * VRF18 feeds the panel's pp1800 and the touch controller's vdd/vddl. LK
 * leaves it on after a warm reboot but off after a cold power-on, and its
 * regulator node has no constraints, so regulator_enable() is -EPERM.
 *
 * The PMIC is an MT6359P (HWCID 0x5930): VRF18 is CON0 0x1bac / MON 0x1bb0,
 * not the MT6359 0x1ba8 / 0x1baa.
 *
 *   insmod sunstone_vrf18_on.ko             # enable, verify via MON
 *   insmod sunstone_vrf18_on.ko enable=0    # report only
 *
 * Never read /sys/kernel/debug/regmap/10024000.pwrap/registers: walking
 * the whole map over pwrap hangs the tablet.
 */
#include <linux/module.h>
#include <linux/kernel.h>
#include <linux/platform_device.h>
#include <linux/regmap.h>
#include <linux/delay.h>
#include <linux/device.h>

#define PWRAP_DEV_NAME		"10024000.pwrap"
#define MT6359P_HWCID		0x0008
#define MT6359P_CHIP_VER	0x5930
#define MT6359P_LDO_VRF18_CON0	0x1bac
#define MT6359P_LDO_VRF18_MON	0x1bb0
#define VRF18_EN		BIT(0)
#define VRF18_DA_EN		BIT(0)

static bool enable = true;
module_param(enable, bool, 0444);
MODULE_PARM_DESC(enable, "set VRF18's enable bit (0 = report only)");

static int __init sunstone_vrf18_on_init(void)
{
	struct device *dev;
	struct regmap *map;
	unsigned int id, con, mon;
	int ret, i;

	dev = bus_find_device_by_name(&platform_bus_type, NULL, PWRAP_DEV_NAME);
	if (!dev) {
		pr_err("sunstone_vrf18_on: %s not found\n", PWRAP_DEV_NAME);
		return -ENODEV;
	}
	map = dev_get_regmap(dev, NULL);
	put_device(dev);
	if (!map) {
		pr_err("sunstone_vrf18_on: no regmap on %s\n", PWRAP_DEV_NAME);
		return -ENODEV;
	}

	ret = regmap_read(map, MT6359P_HWCID, &id);
	if (ret)
		return ret;
	if (id < MT6359P_CHIP_VER) {
		pr_err("sunstone_vrf18_on: HWCID 0x%04x is not an MT6359P, refusing\n", id);
		return -ENODEV;
	}

	ret = regmap_read(map, MT6359P_LDO_VRF18_CON0, &con);
	if (!ret)
		ret = regmap_read(map, MT6359P_LDO_VRF18_MON, &mon);
	if (ret)
		return ret;
	pr_info("sunstone_vrf18_on: HWCID 0x%04x VRF18 CON0 0x%04x MON 0x%04x (%s)\n",
		id, con, mon, (mon & VRF18_DA_EN) ? "on" : "off");

	if (!enable || (mon & VRF18_DA_EN))
		return 0;

	ret = regmap_update_bits(map, MT6359P_LDO_VRF18_CON0, VRF18_EN, VRF18_EN);
	if (ret)
		return ret;
	for (i = 0; i < 20; i++) {
		usleep_range(1000, 2000);
		ret = regmap_read(map, MT6359P_LDO_VRF18_MON, &mon);
		if (ret)
			return ret;
		if (mon & VRF18_DA_EN)
			break;
	}
	regmap_read(map, MT6359P_LDO_VRF18_CON0, &con);
	pr_info("sunstone_vrf18_on: after enable CON0 0x%04x MON 0x%04x (%s)\n",
		con, mon, (mon & VRF18_DA_EN) ? "on" : "STILL OFF");
	return (mon & VRF18_DA_EN) ? 0 : -EIO;
}

static void __exit sunstone_vrf18_on_exit(void)
{
}

module_init(sunstone_vrf18_on_init);
module_exit(sunstone_vrf18_on_exit);
MODULE_LICENSE("GPL");
MODULE_DESCRIPTION("Enable the MT6359P VRF18 LDO (panel/touch 1.8V) after a cold boot");
