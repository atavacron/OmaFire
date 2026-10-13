// SPDX-License-Identifier: GPL-2.0
/*
 * Lab module: add /firmware/optee { compatible = "linaro,optee-tz"; method = "smc"; } to the
 * running kernel's DT and create its platform device, so the built-in OP-TEE driver probes
 * and /dev/tee0 appears, before the node goes into mt8188-amazon-sunstone.dts. The OS behind
 * TF-A answers the OP-TEE fast calls (OP-TEE 3.14, dynamic shared memory; see
 * sunstone_optee_probe). Unloading destroys the device and reverts the changeset. Test only.
 *
 *   insmod sunstone_optee_live.ko
 */
#include <linux/module.h>
#include <linux/of.h>
#include <linux/of_platform.h>
#include <linux/platform_device.h>

static struct of_changeset cs;
static struct platform_device *pdev;
static bool created;

static int __init sunstone_optee_live_init(void)
{
	struct device_node *fw, *np;
	int ret;

	fw = of_find_node_by_path("/firmware");
	if (!fw)
		return -ENODEV;
	np = of_get_child_by_name(fw, "optee");
	if (np) {
		of_node_put(np);
		of_node_put(fw);
		return -EEXIST;
	}

	of_changeset_init(&cs);
	np = of_changeset_create_node(&cs, fw, "optee");
	ret = np ? 0 : -ENOMEM;
	if (!ret)
		ret = of_changeset_add_prop_string(&cs, np, "compatible", "linaro,optee-tz");
	if (!ret)
		ret = of_changeset_add_prop_string(&cs, np, "method", "smc");
	if (!ret)
		ret = of_changeset_apply(&cs);
	of_node_put(fw);
	if (ret)
		goto err_destroy;

	pdev = of_find_device_by_node(np);	/* created by the OF reconfig notifier? */
	if (pdev) {
		put_device(&pdev->dev);
	} else {
		pdev = of_platform_device_create(np, NULL, NULL);
		created = pdev;
	}
	if (!pdev) {
		ret = -EIO;
		goto err_revert;
	}
	pr_info("sunstone_optee_live: created %s (driver %s)\n", dev_name(&pdev->dev),
		pdev->dev.driver ? pdev->dev.driver->name : "none");
	return 0;

err_revert:
	of_changeset_revert(&cs);
err_destroy:
	of_changeset_destroy(&cs);
	return ret;
}

static void __exit sunstone_optee_live_exit(void)
{
	if (created)
		of_platform_device_destroy(&pdev->dev, NULL);
	of_changeset_revert(&cs);
	of_changeset_destroy(&cs);
}

module_init(sunstone_optee_live_init);
module_exit(sunstone_optee_live_exit);
MODULE_LICENSE("GPL");
MODULE_DESCRIPTION("sunstone lab: add the OP-TEE firmware node at runtime");
