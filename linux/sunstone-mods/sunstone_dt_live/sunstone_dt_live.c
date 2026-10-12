// SPDX-License-Identifier: GPL-2.0
/*
 * Lab module: enable a disabled DT node on a running kernel and create its platform device,
 * to test a driver before the node is enabled in mt8188-amazon-sunstone.dts.
 *
 *   insmod sunstone_dt_live.ko path=/soc/performance-controller@11bc10
 *
 * Under a populated simple-bus (/soc) the OF reconfig notifier creates the device as soon as
 * the status changes; elsewhere (an MFD's children) it is created here, under the node's
 * parent device. Unloading reverts the changeset, which removes the device. Test only.
 */
#include <linux/module.h>
#include <linux/of.h>
#include <linux/of_platform.h>
#include <linux/platform_device.h>

static char *path;
module_param(path, charp, 0444);
MODULE_PARM_DESC(path, "full path of the DT node to enable");

static struct of_changeset cs;
static struct platform_device *pdev;
static bool created;
static struct device_node *np;

static int __init sunstone_dt_live_init(void)
{
	struct platform_device *parent = NULL;
	struct device_node *pnp;
	int ret;

	if (!path)
		return -EINVAL;
	np = of_find_node_by_path(path);
	if (!np)
		return -ENODEV;

	pnp = of_get_parent(np);
	if (pnp) {
		parent = of_find_device_by_node(pnp);
		of_node_put(pnp);
	}

	of_changeset_init(&cs);
	ret = of_changeset_update_prop_string(&cs, np, "status", "okay");
	if (!ret)
		ret = of_changeset_apply(&cs);
	if (ret) {
		of_changeset_destroy(&cs);
		goto err;
	}

	pdev = of_find_device_by_node(np);	/* created by the notifier? */
	if (pdev) {
		put_device(&pdev->dev);
	} else {
		pdev = of_platform_device_create(np, NULL, parent ? &parent->dev : NULL);
		created = pdev;
	}
	if (!pdev) {
		of_changeset_revert(&cs);
		of_changeset_destroy(&cs);
		ret = -EIO;
		goto err;
	}
	pr_info("sunstone_dt_live: created %s\n", dev_name(&pdev->dev));
	ret = 0;
err:
	if (parent)
		put_device(&parent->dev);
	if (ret)
		of_node_put(np);
	return ret;
}

static void __exit sunstone_dt_live_exit(void)
{
	if (created)
		of_platform_device_destroy(&pdev->dev, NULL);
	of_changeset_revert(&cs);
	of_changeset_destroy(&cs);
	of_node_put(np);
}

module_init(sunstone_dt_live_init);
module_exit(sunstone_dt_live_exit);
MODULE_LICENSE("GPL");
MODULE_DESCRIPTION("sunstone lab: enable a DT node at runtime and create its device");
