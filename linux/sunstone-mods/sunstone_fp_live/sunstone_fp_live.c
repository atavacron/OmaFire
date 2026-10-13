// SPDX-License-Identifier: GPL-2.0
/*
 * Lab module: add the fingerprint node for goodix_fp_tee to the running kernel's DT and create
 * its platform device, before the node goes into mt8188-amazon-sunstone.dts:
 *
 *	fingerprint {
 *		compatible = "goodix,fp-tee";
 *		interrupts-extended = <&pio 9 IRQ_TYPE_EDGE_RISING>;
 *		power-gpios = <&pio 113 GPIO_ACTIVE_HIGH>;
 *		reset-gpios = <&pio 117 GPIO_ACTIVE_LOW>;
 *		wakeup-source;
 *	};
 *
 * Pins and trigger are the vendor DT's mediatek,goodix-fp node (pinctrl states fingerprint_irq,
 * power_high/low, reset_high/low; interrupts = <9 IRQ_TYPE_EDGE_RISING>). Unloading destroys
 * the device and reverts the changeset. Test only.
 *
 *   insmod goodix_fp_tee.ko; insmod sunstone_fp_live.ko
 */
#include <dt-bindings/gpio/gpio.h>
#include <dt-bindings/interrupt-controller/irq.h>
#include <linux/module.h>
#include <linux/of.h>
#include <linux/of_platform.h>
#include <linux/platform_device.h>

static struct of_changeset cs;
static struct platform_device *pdev;
static bool created;

static int __init sunstone_fp_live_init(void)
{
	struct device_node *root, *pio, *np;
	u32 irq[3], power[3], reset[3];
	int ret;

	pio = of_find_compatible_node(NULL, NULL, "mediatek,mt8188-pinctrl");
	if (!pio || !pio->phandle) {
		of_node_put(pio);
		return -ENODEV;
	}
	irq[0] = power[0] = reset[0] = pio->phandle;
	of_node_put(pio);
	irq[1] = 9;
	irq[2] = IRQ_TYPE_EDGE_RISING;
	power[1] = 113;
	power[2] = GPIO_ACTIVE_HIGH;
	reset[1] = 117;
	reset[2] = GPIO_ACTIVE_LOW;

	root = of_find_node_by_path("/");
	np = of_get_child_by_name(root, "fingerprint");
	if (np) {
		of_node_put(np);
		of_node_put(root);
		return -EEXIST;
	}

	of_changeset_init(&cs);
	np = of_changeset_create_node(&cs, root, "fingerprint");
	ret = np ? 0 : -ENOMEM;
	if (!ret)
		ret = of_changeset_add_prop_string(&cs, np, "compatible", "goodix,fp-tee");
	if (!ret)
		ret = of_changeset_add_prop_u32_array(&cs, np, "interrupts-extended", irq, 3);
	if (!ret)
		ret = of_changeset_add_prop_u32_array(&cs, np, "power-gpios", power, 3);
	if (!ret)
		ret = of_changeset_add_prop_u32_array(&cs, np, "reset-gpios", reset, 3);
	if (!ret)
		ret = of_changeset_add_prop_bool(&cs, np, "wakeup-source");
	if (!ret)
		ret = of_changeset_apply(&cs);
	of_node_put(root);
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
	pr_info("sunstone_fp_live: created %s (driver %s)\n", dev_name(&pdev->dev),
		pdev->dev.driver ? pdev->dev.driver->name : "none");
	return 0;

err_revert:
	of_changeset_revert(&cs);
err_destroy:
	of_changeset_destroy(&cs);
	return ret;
}

static void __exit sunstone_fp_live_exit(void)
{
	if (created)
		of_platform_device_destroy(&pdev->dev, NULL);
	of_changeset_revert(&cs);
	of_changeset_destroy(&cs);
}

module_init(sunstone_fp_live_init);
module_exit(sunstone_fp_live_exit);
MODULE_LICENSE("GPL");
MODULE_DESCRIPTION("sunstone lab: add the Goodix fingerprint node at runtime");
