// SPDX-License-Identifier: GPL-2.0
/*
 * Lab module: create the MT6359 AUXADC device on a running kernel without a new DT.
 *
 * Our DT leaves the PMIC's "adc" child disabled, so the MFD core never created the
 * device. This sets status = "okay" with an OF changeset and creates the platform
 * device under the PMIC, so the mainline mt6359-auxadc driver can bind. Unloading
 * destroys the device and reverts the changeset. Test only: the durable form is
 * status = "okay" in mt8188-amazon-sunstone.dts.
 *
 * It also wires the battery monitor (charger-monitor@5b) to the ADC the way the DT
 * will: io-channels = <&pmic_adc MT6359_AUXADC_IBAT>, <&pmic_adc MT6359_AUXADC_BAT_TEMP>,
 * io-channel-names = "ibat", "temp". The live adc node has no phandle (nothing in the
 * DTB references it), so it is given an unused one. Rebind sunstone-battery afterwards.
 */
#include <linux/module.h>
#include <linux/of.h>
#include <linux/of_platform.h>
#include <linux/platform_device.h>
#include <dt-bindings/iio/adc/mediatek,mt6359-auxadc.h>

#define LAB_PHANDLE	0x7fff0001

static struct of_changeset cs;
static struct platform_device *adc_pdev;
static struct device_node *adc_np, *mon_np;

static int __init sunstone_adc_live_init(void)
{
	struct platform_device *pmic;
	struct device_node *pmic_np;
	int ret;

	pmic_np = of_find_compatible_node(NULL, NULL, "mediatek,mt6359");
	if (!pmic_np)
		return -ENODEV;

	adc_np = of_get_compatible_child(pmic_np, "mediatek,mt6359-auxadc");
	pmic = of_find_device_by_node(pmic_np);
	of_node_put(pmic_np);
	if (!adc_np || !pmic) {
		ret = -ENODEV;
		goto err;
	}

	mon_np = of_find_compatible_node(NULL, NULL, "amazon,sunstone-rt9467-monitor");
	if (!mon_np || adc_np->phandle) {
		ret = -EINVAL;
		goto err;
	}
	adc_np->phandle = LAB_PHANDLE;

	of_changeset_init(&cs);
	ret = of_changeset_update_prop_string(&cs, adc_np, "status", "okay");
	if (!ret)
		ret = of_changeset_add_prop_u32_array(&cs, mon_np, "io-channels",
						      (u32 []){ LAB_PHANDLE, MT6359_AUXADC_IBAT,
						      LAB_PHANDLE, MT6359_AUXADC_BAT_TEMP }, 4);
	if (!ret)
		ret = of_changeset_add_prop_string_array(&cs, mon_np, "io-channel-names",
							 (const char *[]){ "ibat", "temp" }, 2);
	if (!ret)
		ret = of_changeset_apply(&cs);
	if (ret) {
		of_changeset_destroy(&cs);
		goto err;
	}

	adc_pdev = of_platform_device_create(adc_np, NULL, &pmic->dev);
	if (!adc_pdev) {
		of_changeset_revert(&cs);
		of_changeset_destroy(&cs);
		ret = -EIO;
		goto err;
	}
	put_device(&pmic->dev);
	pr_info("sunstone_adc_live: created %s under %s\n",
		dev_name(&adc_pdev->dev), dev_name(&pmic->dev));
	return 0;

err:
	if (adc_np)
		adc_np->phandle = 0;
	of_node_put(mon_np);
	if (pmic)
		put_device(&pmic->dev);
	of_node_put(adc_np);
	return ret;
}

static void __exit sunstone_adc_live_exit(void)
{
	of_platform_device_destroy(&adc_pdev->dev, NULL);
	of_changeset_revert(&cs);
	of_changeset_destroy(&cs);
	adc_np->phandle = 0;
	of_node_put(mon_np);
	of_node_put(adc_np);
}

module_init(sunstone_adc_live_init);
module_exit(sunstone_adc_live_exit);
MODULE_LICENSE("GPL");
MODULE_DESCRIPTION("sunstone lab: create the MT6359 AUXADC device at runtime");
