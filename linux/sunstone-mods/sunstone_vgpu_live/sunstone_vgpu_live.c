// SPDX-License-Identifier: GPL-2.0
/*
 * Lab module: hold the GPU core rail ("mali" supply of the gpu node) at a given voltage as
 * an extra consumer, to test whether the MFG power domains come up at that voltage
 * (v2-AI: vgpu was left at 550 mV by the coupling at boot and panfrost's domain attach
 * failed). While loaded, the regulator core keeps the rail at >= uv whatever panfrost asks.
 *
 *   insmod sunstone_vgpu_live.ko uv=750000
 */
#include <linux/module.h>
#include <linux/of.h>
#include <linux/of_platform.h>
#include <linux/platform_device.h>
#include <linux/regulator/consumer.h>

static int uv = 750000;
module_param(uv, int, 0444);

static struct regulator *reg;

static int __init sunstone_vgpu_live_init(void)
{
	struct device_node *np = of_find_node_by_path("/soc/gpu@13000000");
	struct platform_device *pdev;
	int ret;

	if (!np)
		return -ENODEV;
	pdev = of_find_device_by_node(np);
	of_node_put(np);
	if (!pdev)
		return -ENODEV;
	reg = regulator_get(&pdev->dev, "mali");
	put_device(&pdev->dev);
	if (IS_ERR(reg))
		return PTR_ERR(reg);
	ret = regulator_set_voltage(reg, uv, uv);
	pr_info("sunstone_vgpu_live: set %d uV -> %d, now %d uV\n", uv, ret,
		regulator_get_voltage(reg));
	if (ret) {
		regulator_put(reg);
		return ret;
	}
	return 0;
}

static void __exit sunstone_vgpu_live_exit(void)
{
	regulator_put(reg);
	pr_info("sunstone_vgpu_live: released\n");
}

module_init(sunstone_vgpu_live_init);
module_exit(sunstone_vgpu_live_exit);
MODULE_LICENSE("GPL");
MODULE_DESCRIPTION("sunstone lab: hold the GPU core rail at a voltage");
