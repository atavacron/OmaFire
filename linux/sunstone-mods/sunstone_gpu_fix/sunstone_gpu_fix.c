// SPDX-License-Identifier: GPL-2.0
/*
 * sunstone_gpu_fix.c — runtime OF overlay giving the OEM mali@13000000
 * node the clocks + power-domains panfrost needs (vendor GED/gpufreq
 * managed these outside DT).
 *
 * Adds/replaces on /mali@13000000:
 *   interrupt-names   lowercased (panfrost byname lookups are case-sensitive)
 *   clocks            <mfgcfg 0>  = mfgcfg_bg3d (subsys_bg3d)
 *   power-domains     mfg2/3/4 of mediatek,mt8188-power-controller
 *   power-domain-names core0/1/2 (panfrost mediatek_pm_domains order)
 *
 * Same proven mechanism as sunstone_pwr_fix (of_overlay_fdt_apply).
 * Reboot reverts.
 */
#include <linux/module.h>
#include <linux/kernel.h>
#include <linux/of.h>
#include <linux/err.h>

#include "sunstone_gpu_fix_blob.h"

static int ovcs_id;

static int __init sunstone_gpu_fix_init(void)
{
	int ret = of_overlay_fdt_apply(gpu_fix_overlay,
				      sizeof(gpu_fix_overlay), &ovcs_id, NULL);

	if (ret)
		return ret;
	pr_info("sunstone_gpu_fix: overlay applied (ovcs_id=%d): mali clocks=mfgcfg_bg3d, power-domains=mfg2/3/4, irq names lowercased\n",
		ovcs_id);
	return 0;
}

static void __exit sunstone_gpu_fix_exit(void)
{
	if (ovcs_id) {
		of_overlay_remove(&ovcs_id);
		pr_info("sunstone_gpu_fix: overlay removed\n");
	}
}

module_init(sunstone_gpu_fix_init);
module_exit(sunstone_gpu_fix_exit);
MODULE_LICENSE("GPL");
MODULE_DESCRIPTION("Runtime OF overlay: clocks/power-domains/irq-names for the sunstone mali node");
