// SPDX-License-Identifier: GPL-2.0
/*
 * Lab module: set the GPU clock (the gpu node's "mfgcfg_bg3d", propagating through
 * mfg_ck_fast_ref to mfgpll) to a given rate on the running kernel, to test the DVFS clock
 * path before the OPP table is extended in the DT. Does not touch any regulator: pick only
 * rates whose table voltage is at or below what vproc2 already has (750 mV on this unit,
 * which covers every OPP of speed bin 6 up to 950 MHz). Unloading restores the old rate.
 *
 *   insmod sunstone_gpu_clk.ko rate=950000000
 */
#include <linux/module.h>
#include <linux/clk.h>
#include <linux/of.h>
#include <linux/platform_device.h>

static unsigned long rate = 950000000;
module_param(rate, ulong, 0444);
MODULE_PARM_DESC(rate, "GPU clock rate in Hz");

static struct clk *clk;
static unsigned long old_rate;

static int __init sunstone_gpu_clk_init(void)
{
	struct device_node *np;
	int ret;

	np = of_find_node_by_path("/soc/gpu@13000000");
	if (!np)
		return -ENODEV;
	clk = of_clk_get(np, 0);
	of_node_put(np);
	if (IS_ERR(clk))
		return PTR_ERR(clk);

	old_rate = clk_get_rate(clk);
	ret = clk_set_rate(clk, rate);
	pr_info("sunstone_gpu_clk: %lu -> %lu Hz (set_rate %d, now %lu)\n",
		old_rate, rate, ret, clk_get_rate(clk));
	if (ret) {
		clk_put(clk);
		return ret;
	}
	return 0;
}

static void __exit sunstone_gpu_clk_exit(void)
{
	int ret = clk_set_rate(clk, old_rate);

	pr_info("sunstone_gpu_clk: restore %lu Hz (%d, now %lu)\n", old_rate, ret,
		clk_get_rate(clk));
	clk_put(clk);
}

module_init(sunstone_gpu_clk_init);
module_exit(sunstone_gpu_clk_exit);
MODULE_LICENSE("GPL");
MODULE_DESCRIPTION("sunstone lab: set the GPU clock rate");
