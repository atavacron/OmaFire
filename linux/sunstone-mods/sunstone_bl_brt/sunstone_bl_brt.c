// SPDX-License-Identifier: GPL-2.0
#include <linux/module.h>
#include <linux/i2c.h>
#include <linux/of.h>

static int __init sunstone_bl_brt_init(void)
{
	struct device_node *np;
	struct i2c_client *cli;
	int ret;

	pr_info("sunstone_bl_brt: start\n");
	np = of_find_compatible_node(NULL, NULL, "lp8556");
	if (!np)
		return -ENODEV;
	cli = of_find_i2c_device_by_node(np);
	of_node_put(np);
	if (!cli)
		return -ENODEV;
	/* LP8556 reg 0x00 = brightness; POR default is 0 (dark) and our
	 * 6-write on-table never touches it. Set full. */
	ret = i2c_smbus_write_byte_data(cli, 0x00, 0xff);
	pr_info("sunstone_bl_brt: write 0x00 <- 0xff -> %d\n", ret);
	ret = i2c_smbus_read_byte_data(cli, 0x00);
	pr_info("sunstone_bl_brt: re-read 0x00 -> %d (0x%x)\n", ret, ret);
	ret = i2c_smbus_read_byte_data(cli, 0x01);
	pr_info("sunstone_bl_brt: re-read 0x01 -> %d (0x%x)\n", ret, ret);
	put_device(&cli->dev);
	pr_info("sunstone_bl_brt: done\n");
	return 0;
}

static void __exit sunstone_bl_brt_exit(void)
{
	pr_info("sunstone_bl_brt: exit\n");
}

module_init(sunstone_bl_brt_init);
module_exit(sunstone_bl_brt_exit);
MODULE_LICENSE("GPL");
MODULE_DESCRIPTION("Set LP8556 brightness (test)");
