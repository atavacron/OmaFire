// SPDX-License-Identifier: GPL-2.0
/*
 * sunstone_gpufreq_stub - satisfy the vendor /gpufreq node so the GPU power domains can come up.
 *
 * Why this exists: with sunstone_mali_fix.ko applied, panfrost finally matches the Sunstone Mali node
 * and reaches its probe - and then stops here:
 *
 *     panfrost 13000000.mali: failed to get pm-domain core0(0): -110     (-ETIMEDOUT)
 *
 * The GPU domains (genpd: mfg0 -> mfg1 -> mfg2/mfg3/mfg4, all "off-0") will not power on. On the
 * vendor stack that power-up is sequenced by /gpufreq (compatible "mediatek,gpufreq"), which is also
 * the node the power controller is waiting for
 * ("sync_state() pending due to ...gpufreq"). Mainline has no such driver, so nothing ever turns the
 * GPU's rails on. This stub stands in for it: it binds that node, enables
 *     vgpu-supply  (mt6359 VGPU11)
 *     vsram_gpu-supply
 * and does nothing else - no clock parenting, no DVFS, no register pokes. Binding it also resolves
 * the device-link dependency, and the driver core attaches the node's own power-domains.
 *
 * Then retry panfrost:
 *     insmod sunstone_gpufreq_stub.ko
 *     echo 13000000.mali > /sys/bus/platform/drivers/panfrost/bind
 *     ls /dev/dri/            # success = renderD128 appears
 *
 * Runtime-only: the regulator refs are devm-managed, so rmmod needs no unwind of its own.
 */
#include <linux/module.h>
#include <linux/of.h>
#include <linux/platform_device.h>
#include <linux/regulator/consumer.h>

static int gpufreq_stub_probe(struct platform_device *pdev)
{
	static const char *const supplies[] = { "vgpu", "vsram_gpu" };
	struct device *dev = &pdev->dev;
	const char *name;
	struct regulator *r;
	int i, uv, ret;

	dev_info(dev, "binding as a stand-in for the vendor gpufreq driver\n");

	for (i = 0; i < ARRAY_SIZE(supplies); i++) {
		name = supplies[i];
		r = devm_regulator_get(dev, name);
		if (IS_ERR(r)) {
			dev_warn(dev, "%s-supply unavailable (%ld) - continuing\n",
				 name, PTR_ERR(r));
			continue;
		}
		uv = regulator_get_voltage(r);
		ret = regulator_enable(r);
		dev_info(dev, "%s-supply: %d uV, enable -> %d\n", name, uv, ret);
		if (ret)
			return ret;
	}

	dev_info(dev, "GPU rails up -- now: echo 13000000.mali > /sys/bus/platform/drivers/panfrost/bind\n");
	return 0;
}

static const struct of_device_id gpufreq_stub_ids[] = {
	{ .compatible = "mediatek,gpufreq" },
	{ }
};
MODULE_DEVICE_TABLE(of, gpufreq_stub_ids);

static struct platform_driver gpufreq_stub_driver = {
	.probe = gpufreq_stub_probe,
	.driver = {
		.name = "sunstone-gpufreq-stub",
		.of_match_table = gpufreq_stub_ids,
	},
};
module_platform_driver(gpufreq_stub_driver);

MODULE_LICENSE("GPL");
MODULE_DESCRIPTION("Stand-in for the vendor mediatek,gpufreq node: brings the GPU rails up so panfrost's power domains can enable");
