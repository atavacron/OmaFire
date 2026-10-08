// SPDX-License-Identifier: GPL-2.0
/*
 * sunstone_bl_i2c.c — find and enable this unit's I2C backlight controller.
 *
 * The panel's I2C bus (i2c@11282000) declares three LED-backlight chips:
 *     lp8556@2c (TI), mp3314@28 (MPS), sy7758@2e
 * and the vendor's backlight_i2c.ko matches all three (of:N*T*Clp8556, …mp3314, …sy7758)
 * with per-chip power-on tables. The DT covers several LED variants; the PWM variant
 * (mediatek,pwm-leds on disp_pwm0) is provably running on this unit yet the panel stays
 * black, so the LED string must be powered by one of these chips instead.
 *
 * The on-settings below are the vendor's own tables, read out of backlight_i2c.ko's .data:
 *     lp8556_bled_on_settings[12]  (also sy7758's, byte-identical)
 *     mp3314_bled_on_settings[18]
 * as (reg,val) byte pairs in the order the vendor applies them.
 *
 * Params:
 *   bl_apply=1   write the on-settings for whichever chip answers
 *   bl_probe=1   probe every candidate first and log the result per chip
 *   bl_reg/bl_val  optional extra single register write (-1 = skip)
 *   bl_chip      force a chip (0=auto, 1=lp8556@0x2c, 2=mp3314@0x28, 3=sy7758@0x2e)
 */
#include <linux/module.h>
#include <linux/kernel.h>
#include <linux/i2c.h>
#include <linux/of.h>
#include <linux/err.h>

struct bl_chip {
	const char *compat;
	const char *label;
	const u8 *seq;
	unsigned int n;		/* pairs */
};

/* vendor backlight_i2c.ko .data @0x150 / @0x16e (identical) and @0x15c */
static const u8 seq_lp8556[] = {
	0x01, 0x80, 0x16, 0x0f, 0xa0, 0x13, 0xa1, 0x5e, 0xa2, 0x28, 0xa9, 0x80,
};
static const u8 seq_mp3314[] = {
	0x02, 0x99, 0x03, 0x4f, 0x04, 0x20, 0x06, 0x13, 0x07, 0x5e,
	0x08, 0xa3, 0x0e, 0x5e, 0x0f, 0x25, 0x10, 0x40,
};

static const struct bl_chip chips[] = {
	{ "lp8556", "lp8556@0x2c", seq_lp8556, ARRAY_SIZE(seq_lp8556) / 2 },
	{ "mp3314", "mp3314@0x28", seq_mp3314, ARRAY_SIZE(seq_mp3314) / 2 },
	{ "sy7758", "sy7758@0x2e", seq_lp8556, ARRAY_SIZE(seq_lp8556) / 2 },
};

static int bl_apply = 1;
static int bl_probe = 1;
static int bl_reg = -1;
static int bl_val;
static int bl_chip;
module_param(bl_apply, int, 0644);
module_param(bl_probe, int, 0644);
module_param(bl_reg, int, 0644);
module_param(bl_val, int, 0644);
module_param(bl_chip, int, 0644);
MODULE_PARM_DESC(bl_apply, "write the chip's vendor on-settings (default 1)");
MODULE_PARM_DESC(bl_probe, "probe every candidate chip first (default 1)");
MODULE_PARM_DESC(bl_chip, "0=auto, 1=lp8556, 2=mp3314, 3=sy7758");

static struct i2c_client *chip_client(const struct bl_chip *c)
{
	struct device_node *np;
	struct i2c_client *cli;

	np = of_find_compatible_node(NULL, NULL, c->compat);
	if (!np)
		return NULL;
	/* the OF core instantiates a client for every i2c child node, so find that one
	 * (creating our own returns -EBUSY instead) */
	cli = of_find_i2c_device_by_node(np);
	of_node_put(np);
	return cli;
}

static int __init sunstone_bl_i2c_init(void)
{
	int found = -1, i, j, rc, acked = 0;

	for (i = 0; i < ARRAY_SIZE(chips); i++) {
		const struct bl_chip *c = &chips[i];
		struct i2c_client *cli;

		if (bl_chip && bl_chip != i + 1)
			continue;
		cli = chip_client(c);
		if (!cli) {
			pr_info("sunstone_bl_i2c: %-12s no i2c client (not in DT)\n", c->label);
			continue;
		}
		if (bl_probe) {
			rc = i2c_smbus_read_byte_data(cli, c->seq[0]);
			pr_info("sunstone_bl_i2c: %-12s addr=0x%02x probe reg 0x%02x -> %d%s\n",
				c->label, cli->addr, c->seq[0], rc,
				rc >= 0 ? " (ACK)" : "");
			if (rc < 0)
				continue;		/* no chip at this address */
		}
		acked++;
		if (found < 0)
			found = i;
	}

	if (bl_chip && !acked)
		pr_err("sunstone_bl_i2c: forced chip %d did not answer\n", bl_chip);
	if (!bl_probe && !bl_chip)
		pr_info("sunstone_bl_i2c: probe disabled; using the first declared chip\n");

	/* apply to every chip that answered (there should be exactly one populated) */
	for (i = 0; i < ARRAY_SIZE(chips); i++) {
		const struct bl_chip *c = &chips[i];
		struct i2c_client *cli;
		int wrote = 0, failed = 0;

		if (bl_chip && bl_chip != i + 1)
			continue;
		cli = chip_client(c);
		if (!cli)
			continue;
		if (bl_probe && i2c_smbus_read_byte_data(cli, c->seq[0]) < 0)
			continue;
		if (!bl_apply)
			break;
		for (j = 0; j < c->n; j++) {
			rc = i2c_smbus_write_byte_data(cli, c->seq[2 * j], c->seq[2 * j + 1]);
			if (rc < 0) {
				failed++;
				if (failed <= 3)
					pr_err("sunstone_bl_i2c: %s write 0x%02x=0x%02x failed: %d\n",
					       c->label, c->seq[2 * j], c->seq[2 * j + 1], rc);
			} else {
				wrote++;
			}
		}
		if (bl_reg >= 0) {
			rc = i2c_smbus_write_byte_data(cli, bl_reg, bl_val);
			pr_info("sunstone_bl_i2c: %s extra write 0x%02x=0x%02x -> %d\n",
				c->label, bl_reg, bl_val, rc);
		}
		pr_info("sunstone_bl_i2c: %s on-settings: %d wrote, %d failed\n",
			c->label, wrote, failed);
		break;			/* one populated chip */
	}

	if (found < 0 && !bl_chip)
		pr_err("sunstone_bl_i2c: no candidate chip answered — nothing to enable\n");
	return 0;
}

static void __exit sunstone_bl_i2c_exit(void)
{
	pr_info("sunstone_bl_i2c: unloaded (registers left as written)\n");
}

module_init(sunstone_bl_i2c_init);
module_exit(sunstone_bl_i2c_exit);
MODULE_LICENSE("GPL");
MODULE_DESCRIPTION("Probe + enable the sunstone I2C LED-backlight controller (lp8556/mp3314/sy7758)");
