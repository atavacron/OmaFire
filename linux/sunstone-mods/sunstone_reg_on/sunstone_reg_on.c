// SPDX-License-Identifier: GPL-2.0
/*
 * Lab module: hold named regulators enabled while loaded (looked up by regulator name, the
 * non-DT fallback of regulator_get). Used to find a rail that the Goodix fingerprint sensor
 * needs and that our kernel turns off as unused.
 *
 *   insmod sunstone_reg_on.ko names=VIBR,VCAMIO
 */
#include <linux/module.h>
#include <linux/regulator/consumer.h>

static char *names[8];
static int nnames;
module_param_array(names, charp, &nnames, 0444);
MODULE_PARM_DESC(names, "regulator names to enable");

static struct regulator *regs[8];

static int __init sunstone_reg_on_init(void)
{
	int i, ret;

	for (i = 0; i < nnames; i++) {
		regs[i] = regulator_get_optional(NULL, names[i]);
		if (IS_ERR(regs[i])) {
			pr_err("sunstone_reg_on: %s: %ld\n", names[i], PTR_ERR(regs[i]));
			regs[i] = NULL;
			continue;
		}
		ret = regulator_enable(regs[i]);
		if (ret) {
			pr_err("sunstone_reg_on: enable %s: %d\n", names[i], ret);
			regulator_put(regs[i]);
			regs[i] = NULL;
			continue;
		}
		pr_info("sunstone_reg_on: %s on (%d uV)\n", names[i], regulator_get_voltage(regs[i]));
	}
	return 0;
}

static void __exit sunstone_reg_on_exit(void)
{
	int i;

	for (i = 0; i < nnames; i++) {
		if (regs[i]) {
			regulator_disable(regs[i]);
			regulator_put(regs[i]);
		}
	}
}

module_init(sunstone_reg_on_init);
module_exit(sunstone_reg_on_exit);
MODULE_LICENSE("GPL");
MODULE_DESCRIPTION("sunstone lab: hold named regulators on");
