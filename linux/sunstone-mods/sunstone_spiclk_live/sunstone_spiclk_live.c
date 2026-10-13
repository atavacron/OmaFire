// SPDX-License-Identifier: GPL-2.0
/*
 * Lab module: keep MT8188 SPI controller clocks (infra_ao_spiN, which pull in top_spi) enabled
 * while loaded. Fire OS boots with clk_ignore_unused, so the clocks of SPI controllers that only
 * the secure world uses (the Goodix fingerprint TA's) stay on; our kernel gates them as unused.
 * Used to find which controller the fingerprint sits on before its clock goes into the DT.
 *
 *   insmod sunstone_spiclk_live.ko mask=0x3f	# bit N = infra_ao_spiN
 */
#include <linux/clk.h>
#include <linux/clk-provider.h>
#include <linux/module.h>
#include <linux/of.h>
#include <dt-bindings/clock/mediatek,mt8188-clk.h>

static uint mask = 0x3f;
module_param(mask, uint, 0444);
MODULE_PARM_DESC(mask, "bit N enables infra_ao_spiN (0-5)");

static const unsigned int ids[] = {
	CLK_INFRA_AO_SPI0, CLK_INFRA_AO_SPI1, CLK_INFRA_AO_SPI2,
	CLK_INFRA_AO_SPI3, CLK_INFRA_AO_SPI4, CLK_INFRA_AO_SPI5,
};
static struct clk *clks[ARRAY_SIZE(ids)];

static int __init sunstone_spiclk_live_init(void)
{
	struct of_phandle_args args = { .args_count = 1 };
	int i, ret;

	args.np = of_find_compatible_node(NULL, NULL, "mediatek,mt8188-infracfg-ao");
	if (!args.np)
		return -ENODEV;
	for (i = 0; i < ARRAY_SIZE(ids); i++) {
		if (!(mask & BIT(i)))
			continue;
		args.args[0] = ids[i];
		clks[i] = of_clk_get_from_provider(&args);
		if (IS_ERR(clks[i])) {
			ret = PTR_ERR(clks[i]);
			clks[i] = NULL;
			pr_err("sunstone_spiclk_live: spi%d clock: %d\n", i, ret);
			continue;
		}
		ret = clk_prepare_enable(clks[i]);
		if (ret) {
			clk_put(clks[i]);
			clks[i] = NULL;
			pr_err("sunstone_spiclk_live: spi%d enable: %d\n", i, ret);
			continue;
		}
		pr_info("sunstone_spiclk_live: %s on (%lu Hz)\n", __clk_get_name(clks[i]),
			clk_get_rate(clks[i]));
	}
	of_node_put(args.np);
	return 0;
}

static void __exit sunstone_spiclk_live_exit(void)
{
	int i;

	for (i = 0; i < ARRAY_SIZE(ids); i++) {
		if (clks[i]) {
			clk_disable_unprepare(clks[i]);
			clk_put(clks[i]);
		}
	}
}

module_init(sunstone_spiclk_live_init);
module_exit(sunstone_spiclk_live_exit);
MODULE_LICENSE("GPL");
MODULE_DESCRIPTION("sunstone lab: keep SPI controller clocks on");
