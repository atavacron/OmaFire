// SPDX-License-Identifier: GPL-2.0
/*
 * sunstone_battery - battery and USB-input status for the Amazon Fire Max 11 (sunstone)
 * from the Richtek RT9467 charger's ADC and status registers.
 *
 * The charger's settings stay as the bootloader left them: this driver never resets the
 * chip and never writes the charge current, the charge voltage or BC1.2 detection (the
 * mainline rt9467-charger resets the chip at probe, which drops LK's settings). It
 * only starts ADC conversions and owns the USB input current limit (CHG_CTRL3, IAICR),
 * which it keeps at the value userspace set even if the chip loses it.
 *
 * There is no fuel gauge yet (the MT6359P gauge is not described), so the battery
 * capacity is an estimate from the cell voltage: a 4.35 V Li-ion open-circuit voltage
 * table, corrected for the charge current, smoothed, and never moving against the
 * current's direction. Treat it as approximate, especially under load and near full.
 *
 * Bound by its own compatible, "amazon,sunstone-rt9467-monitor", at the charger's
 * address, so the mainline driver ("richtek,rt9467") can never bind to the chip.
 */

#include <linux/bitfield.h>
#include <linux/delay.h>
#include <linux/i2c.h>
#include <linux/module.h>
#include <linux/mutex.h>
#include <linux/of.h>
#include <linux/power_supply.h>
#include <linux/workqueue.h>

#define RT9467_REG_CHG_CTRL3	0x03	/* IAICR [7:2] (100 mA + n x 50 mA), ILIM_EN [0] */
#define RT9467_REG_CHG_CTRL7	0x07	/* ICHG [7:2] (read only here) */
#define RT9467_REG_CHG_ADC	0x11	/* ADC_IN_SEL [7:4], ADC_START [0] */
#define RT9467_REG_DEVICE_ID	0x40	/* vendor [7:4] = 9 for RT9467 */
#define RT9467_REG_CHG_STAT	0x42	/* CHG_STAT [7:6] */
#define RT9467_REG_ADC_DATA_H	0x44	/* big-endian 16-bit result at 0x44/0x45 */
#define RT9467_REG_CHG_STATC	0x50	/* PWR_RDY [7] */

#define RT9467_MASK_IAICR	GENMASK(7, 2)
#define RT9467_MASK_ILIM_EN	BIT(0)
#define RT9467_MASK_ICHG	GENMASK(7, 2)
#define RT9467_MASK_ADC_SEL	GENMASK(7, 4)
#define RT9467_MASK_ADC_START	BIT(0)
#define RT9467_MASK_CHG_STAT	GENMASK(7, 6)
#define RT9467_MASK_PWR_RDY	BIT(7)
#define RT9467_VENDOR_ID	9

/* ADC input selectors, as rt9467-charger.c (rt9467_get_adc_sel). */
#define ADC_VBUS_DIV5		1
#define ADC_VSYS		3
#define ADC_VBAT		4
#define ADC_IBUS		8
#define ADC_IBAT		9
#define ADC_CONV_MS		35

#define CHG_STAT_READY		0
#define CHG_STAT_CHARGING	1
#define CHG_STAT_DONE		2

#define IAICR_MIN_UA		100000
#define IAICR_STEP_UA		50000
#define IAICR_MAX_UA		3250000

#define POLL_MS			10000
#define VOLTAGE_MAX_UV		4350000	/* CV target LK sets (CHG_CTRL4 = 0x5a) */
#define VOLTAGE_MIN_UV		3400000
/* Cell plus path resistance for the charge-current correction (estimate). */
#define CELL_MOHM		150
/* Assumed sag while discharging (no discharge current is measured). */
#define DISCHARGE_SAG_UV	40000

struct ocv_point {
	int uv;
	int pct;
};

/* Typical 4.35 V (LiHV) graphite cell, open-circuit voltage at room temperature. */
static const struct ocv_point ocv_table[] = {
	{ 4330000, 100 }, { 4260000, 95 }, { 4190000, 90 }, { 4130000, 85 },
	{ 4075000, 80 }, { 4020000, 75 }, { 3970000, 70 }, { 3925000, 65 },
	{ 3885000, 60 }, { 3850000, 55 }, { 3820000, 50 }, { 3795000, 45 },
	{ 3775000, 40 }, { 3755000, 35 }, { 3740000, 30 }, { 3725000, 25 },
	{ 3705000, 20 }, { 3685000, 15 }, { 3660000, 10 }, { 3625000, 5 },
	{ 3550000, 2 }, { 3400000, 0 },
};

struct sunstone_bat {
	struct i2c_client *client;
	struct device *dev;
	struct power_supply *usb;
	struct power_supply *bat;
	struct delayed_work work;
	struct mutex lock;		/* ADC sequence and cached values */

	/* Cached by the poll. */
	bool pwr_rdy;
	int chg_stat;
	int vbus_uv;
	int ibus_ua;
	int vsys_uv;
	int vbat_uv;
	int ibat_ua;
	int capacity;			/* -1 until the first estimate */
	int limit_ua;			/* the input limit userspace asked for, 0 = none */
};

static int rd(struct sunstone_bat *sb, u8 reg)
{
	return i2c_smbus_read_byte_data(sb->client, reg);
}

static int read_adc(struct sunstone_bat *sb, int sel, int *raw)
{
	u8 buf[2];
	int ret, i;

	ret = i2c_smbus_write_byte_data(sb->client, RT9467_REG_CHG_ADC, 0);
	if (ret)
		return ret;
	ret = i2c_smbus_write_byte_data(sb->client, RT9467_REG_CHG_ADC,
					FIELD_PREP(RT9467_MASK_ADC_SEL, sel) |
					RT9467_MASK_ADC_START);
	if (ret)
		return ret;
	msleep(ADC_CONV_MS);
	for (i = 0; i < 35; i++) {
		ret = rd(sb, RT9467_REG_CHG_ADC);
		if (ret < 0)
			return ret;
		if (!(ret & RT9467_MASK_ADC_START))
			break;
		usleep_range(1000, 1500);
	}
	if (ret & RT9467_MASK_ADC_START)
		return -ETIMEDOUT;
	ret = i2c_smbus_read_i2c_block_data(sb->client, RT9467_REG_ADC_DATA_H, 2, buf);
	if (ret < 0)
		return ret;
	if (ret != 2)
		return -EIO;
	*raw = (buf[0] << 8) | buf[1];
	return 0;
}

static int iaicr_ua(int reg)
{
	return IAICR_MIN_UA + FIELD_GET(RT9467_MASK_IAICR, reg) * IAICR_STEP_UA;
}

static int ocv_to_pct(int uv)
{
	int i;

	if (uv >= ocv_table[0].uv)
		return 100;
	for (i = 1; i < ARRAY_SIZE(ocv_table); i++) {
		const struct ocv_point *hi = &ocv_table[i - 1], *lo = &ocv_table[i];

		if (uv >= lo->uv)
			return lo->pct + (uv - lo->uv) * (hi->pct - lo->pct) /
				(hi->uv - lo->uv);
	}
	return 0;
}

static void update_capacity(struct sunstone_bat *sb)
{
	bool charging = sb->pwr_rdy && sb->chg_stat == CHG_STAT_CHARGING;
	int ocv, est, cap;

	if (charging)
		ocv = sb->vbat_uv - sb->ibat_ua / 1000 * CELL_MOHM;
	else if (sb->pwr_rdy)
		ocv = sb->vbat_uv;
	else
		ocv = sb->vbat_uv + DISCHARGE_SAG_UV;

	est = ocv_to_pct(ocv);
	if (sb->pwr_rdy && sb->chg_stat == CHG_STAT_DONE)
		est = 100;

	if (sb->capacity < 0) {
		sb->capacity = est;
		return;
	}
	/* Smooth (1/4 per poll), and do not move against the current's direction. */
	cap = sb->capacity + DIV_ROUND_CLOSEST(est - sb->capacity, 4);
	if (charging && cap < sb->capacity)
		cap = sb->capacity;
	if (!sb->pwr_rdy && cap > sb->capacity)
		cap = sb->capacity;
	sb->capacity = clamp(cap, 0, 100);
}

static int set_limit(struct sunstone_bat *sb, int ua)
{
	int reg, n, new;

	reg = rd(sb, RT9467_REG_CHG_CTRL3);
	if (reg < 0)
		return reg;
	n = (clamp(ua, IAICR_MIN_UA, IAICR_MAX_UA) - IAICR_MIN_UA) / IAICR_STEP_UA;
	/* Keep bit 1 as LK left it; clear ILIM_EN so IAICR (not the ILIM pin) applies. */
	new = FIELD_PREP(RT9467_MASK_IAICR, n) | (reg & BIT(1));
	if (new == reg)
		return 0;
	dev_info(sb->dev, "input limit %d -> %d mA\n", iaicr_ua(reg) / 1000,
		 iaicr_ua(new) / 1000);
	return i2c_smbus_write_byte_data(sb->client, RT9467_REG_CHG_CTRL3, new);
}

static void poll(struct sunstone_bat *sb)
{
	bool was_rdy = sb->pwr_rdy, first = sb->capacity < 0;
	int old_stat = sb->chg_stat, old_cap = sb->capacity;
	int statc, stat, ctrl3, ctrl7, raw, ichg;

	mutex_lock(&sb->lock);
	statc = rd(sb, RT9467_REG_CHG_STATC);
	stat = rd(sb, RT9467_REG_CHG_STAT);
	if (statc < 0 || stat < 0)
		goto out;
	sb->pwr_rdy = statc & RT9467_MASK_PWR_RDY;
	sb->chg_stat = FIELD_GET(RT9467_MASK_CHG_STAT, stat);

	if (sb->limit_ua && sb->pwr_rdy)
		set_limit(sb, sb->limit_ua);

	ctrl3 = rd(sb, RT9467_REG_CHG_CTRL3);
	ctrl7 = rd(sb, RT9467_REG_CHG_CTRL7);
	if (ctrl3 < 0 || ctrl7 < 0)
		goto out;
	ichg = 100000 + FIELD_GET(RT9467_MASK_ICHG, ctrl7) * 100000;

	if (!read_adc(sb, ADC_VBAT, &raw))
		sb->vbat_uv = raw * 5000;
	if (!read_adc(sb, ADC_VSYS, &raw))
		sb->vsys_uv = raw * 5000;
	if (sb->pwr_rdy) {
		if (!read_adc(sb, ADC_VBUS_DIV5, &raw))
			sb->vbus_uv = raw * 25000;
		/* IBUS/IBAT scales follow the MOS turn-on ratio (rt9467_get_adc). */
		if (!read_adc(sb, ADC_IBUS, &raw))
			sb->ibus_ua = raw * (iaicr_ua(ctrl3) < 400000 ? 29480 : 50000);
		if (!read_adc(sb, ADC_IBAT, &raw))
			sb->ibat_ua = raw * (ichg <= 400000 ? 28500 :
					     ichg <= 800000 ? 31500 : 50000);
	} else {
		sb->vbus_uv = 0;
		sb->ibus_ua = 0;
		sb->ibat_ua = 0;
	}
	update_capacity(sb);
out:
	mutex_unlock(&sb->lock);

	if (first || was_rdy != sb->pwr_rdy || old_stat != sb->chg_stat ||
	    old_cap != sb->capacity) {
		power_supply_changed(sb->usb);
		power_supply_changed(sb->bat);
	}
}

static void poll_work(struct work_struct *work)
{
	struct sunstone_bat *sb = container_of(to_delayed_work(work),
					       struct sunstone_bat, work);

	poll(sb);
	schedule_delayed_work(&sb->work, msecs_to_jiffies(POLL_MS));
}

static int bat_status(struct sunstone_bat *sb)
{
	if (!sb->pwr_rdy)
		return POWER_SUPPLY_STATUS_DISCHARGING;
	switch (sb->chg_stat) {
	case CHG_STAT_CHARGING:
		return POWER_SUPPLY_STATUS_CHARGING;
	case CHG_STAT_DONE:
		return POWER_SUPPLY_STATUS_FULL;
	case CHG_STAT_READY:
		return sb->capacity >= 99 ? POWER_SUPPLY_STATUS_FULL :
					    POWER_SUPPLY_STATUS_NOT_CHARGING;
	default:
		return POWER_SUPPLY_STATUS_NOT_CHARGING;	/* charger fault */
	}
}

static int bat_level(int cap)
{
	if (cap >= 98)
		return POWER_SUPPLY_CAPACITY_LEVEL_FULL;
	if (cap >= 30)
		return POWER_SUPPLY_CAPACITY_LEVEL_NORMAL;
	if (cap >= 10)
		return POWER_SUPPLY_CAPACITY_LEVEL_LOW;
	return POWER_SUPPLY_CAPACITY_LEVEL_CRITICAL;
}

static const enum power_supply_property bat_props[] = {
	POWER_SUPPLY_PROP_STATUS,
	POWER_SUPPLY_PROP_PRESENT,
	POWER_SUPPLY_PROP_TECHNOLOGY,
	POWER_SUPPLY_PROP_SCOPE,
	POWER_SUPPLY_PROP_VOLTAGE_NOW,
	POWER_SUPPLY_PROP_VOLTAGE_MAX_DESIGN,
	POWER_SUPPLY_PROP_VOLTAGE_MIN_DESIGN,
	POWER_SUPPLY_PROP_CURRENT_NOW,
	POWER_SUPPLY_PROP_CAPACITY,
	POWER_SUPPLY_PROP_CAPACITY_LEVEL,
};

static int bat_get(struct power_supply *psy, enum power_supply_property psp,
		   union power_supply_propval *val)
{
	struct sunstone_bat *sb = power_supply_get_drvdata(psy);
	int ret = 0;

	mutex_lock(&sb->lock);
	switch (psp) {
	case POWER_SUPPLY_PROP_STATUS:
		val->intval = bat_status(sb);
		break;
	case POWER_SUPPLY_PROP_PRESENT:
		val->intval = 1;
		break;
	case POWER_SUPPLY_PROP_TECHNOLOGY:
		val->intval = POWER_SUPPLY_TECHNOLOGY_LION;
		break;
	case POWER_SUPPLY_PROP_SCOPE:
		val->intval = POWER_SUPPLY_SCOPE_SYSTEM;
		break;
	case POWER_SUPPLY_PROP_VOLTAGE_NOW:
		val->intval = sb->vbat_uv;
		break;
	case POWER_SUPPLY_PROP_VOLTAGE_MAX_DESIGN:
		val->intval = VOLTAGE_MAX_UV;
		break;
	case POWER_SUPPLY_PROP_VOLTAGE_MIN_DESIGN:
		val->intval = VOLTAGE_MIN_UV;
		break;
	case POWER_SUPPLY_PROP_CURRENT_NOW:
		/* Only the charge current is measured; 0 while discharging. */
		val->intval = sb->pwr_rdy && sb->chg_stat == CHG_STAT_CHARGING ?
			      sb->ibat_ua : 0;
		break;
	case POWER_SUPPLY_PROP_CAPACITY:
		if (sb->capacity < 0)
			ret = -ENODATA;
		else
			val->intval = sb->capacity;
		break;
	case POWER_SUPPLY_PROP_CAPACITY_LEVEL:
		val->intval = sb->capacity < 0 ? POWER_SUPPLY_CAPACITY_LEVEL_UNKNOWN :
						 bat_level(sb->capacity);
		break;
	default:
		ret = -EINVAL;
	}
	mutex_unlock(&sb->lock);
	return ret;
}

static const enum power_supply_property usb_props[] = {
	POWER_SUPPLY_PROP_ONLINE,
	POWER_SUPPLY_PROP_VOLTAGE_NOW,
	POWER_SUPPLY_PROP_CURRENT_NOW,
	POWER_SUPPLY_PROP_INPUT_CURRENT_LIMIT,
};

static int usb_get(struct power_supply *psy, enum power_supply_property psp,
		   union power_supply_propval *val)
{
	struct sunstone_bat *sb = power_supply_get_drvdata(psy);
	int ret = 0, reg;

	mutex_lock(&sb->lock);
	switch (psp) {
	case POWER_SUPPLY_PROP_ONLINE:
		val->intval = sb->pwr_rdy;
		break;
	case POWER_SUPPLY_PROP_VOLTAGE_NOW:
		val->intval = sb->vbus_uv;
		break;
	case POWER_SUPPLY_PROP_CURRENT_NOW:
		val->intval = sb->ibus_ua;
		break;
	case POWER_SUPPLY_PROP_INPUT_CURRENT_LIMIT:
		reg = rd(sb, RT9467_REG_CHG_CTRL3);
		if (reg < 0)
			ret = reg;
		else
			val->intval = iaicr_ua(reg);
		break;
	default:
		ret = -EINVAL;
	}
	mutex_unlock(&sb->lock);
	return ret;
}

static int usb_set(struct power_supply *psy, enum power_supply_property psp,
		   const union power_supply_propval *val)
{
	struct sunstone_bat *sb = power_supply_get_drvdata(psy);
	int ret;

	if (psp != POWER_SUPPLY_PROP_INPUT_CURRENT_LIMIT)
		return -EINVAL;
	if (val->intval < IAICR_MIN_UA || val->intval > IAICR_MAX_UA)
		return -EINVAL;
	mutex_lock(&sb->lock);
	ret = set_limit(sb, val->intval);
	if (!ret)
		sb->limit_ua = val->intval;
	mutex_unlock(&sb->lock);
	return ret;
}

static int usb_writeable(struct power_supply *psy, enum power_supply_property psp)
{
	return psp == POWER_SUPPLY_PROP_INPUT_CURRENT_LIMIT;
}

static char *usb_supplied_to[] = { "battery" };

static const struct power_supply_desc usb_desc = {
	.name = "usb",
	.type = POWER_SUPPLY_TYPE_USB,
	.properties = usb_props,
	.num_properties = ARRAY_SIZE(usb_props),
	.get_property = usb_get,
	.set_property = usb_set,
	.property_is_writeable = usb_writeable,
};

static const struct power_supply_desc bat_desc = {
	.name = "battery",
	.type = POWER_SUPPLY_TYPE_BATTERY,
	.properties = bat_props,
	.num_properties = ARRAY_SIZE(bat_props),
	.get_property = bat_get,
};

static void cancel_poll(void *data)
{
	struct sunstone_bat *sb = data;

	cancel_delayed_work_sync(&sb->work);
}

static int sunstone_bat_probe(struct i2c_client *client)
{
	struct power_supply_config cfg = {};
	struct device *dev = &client->dev;
	struct sunstone_bat *sb;
	int id, ret;

	id = i2c_smbus_read_byte_data(client, RT9467_REG_DEVICE_ID);
	if (id < 0)
		return dev_err_probe(dev, id, "cannot read the charger\n");
	if (FIELD_GET(GENMASK(7, 4), id) != RT9467_VENDOR_ID)
		return dev_err_probe(dev, -ENODEV, "not an RT9467 (id 0x%02x)\n", id);

	sb = devm_kzalloc(dev, sizeof(*sb), GFP_KERNEL);
	if (!sb)
		return -ENOMEM;
	sb->client = client;
	sb->dev = dev;
	sb->capacity = -1;
	sb->chg_stat = -1;
	ret = devm_mutex_init(dev, &sb->lock);
	if (ret)
		return ret;
	INIT_DELAYED_WORK(&sb->work, poll_work);

	cfg.drv_data = sb;
	cfg.fwnode = dev_fwnode(dev);
	cfg.supplied_to = usb_supplied_to;
	cfg.num_supplicants = ARRAY_SIZE(usb_supplied_to);
	sb->usb = devm_power_supply_register(dev, &usb_desc, &cfg);
	if (IS_ERR(sb->usb))
		return dev_err_probe(dev, PTR_ERR(sb->usb), "usb supply\n");

	cfg.supplied_to = NULL;
	cfg.num_supplicants = 0;
	sb->bat = devm_power_supply_register(dev, &bat_desc, &cfg);
	if (IS_ERR(sb->bat))
		return dev_err_probe(dev, PTR_ERR(sb->bat), "battery supply\n");

	ret = devm_add_action_or_reset(dev, cancel_poll, sb);
	if (ret)
		return ret;
	poll(sb);
	schedule_delayed_work(&sb->work, msecs_to_jiffies(POLL_MS));

	dev_info(dev, "RT9467 (id 0x%02x): VBAT %d mV, %s, capacity ~%d%% (voltage estimate)\n",
		 id, sb->vbat_uv / 1000, sb->pwr_rdy ? "USB present" : "on battery",
		 sb->capacity);
	return 0;
}

static const struct of_device_id sunstone_bat_of_match[] = {
	{ .compatible = "amazon,sunstone-rt9467-monitor" },
	{ }
};
MODULE_DEVICE_TABLE(of, sunstone_bat_of_match);

/* Also bindable by name, e.g. "echo sunstone-battery 0x5b > .../i2c-1/new_device". */
static const struct i2c_device_id sunstone_bat_id[] = {
	{ "sunstone-battery" },
	{ }
};
MODULE_DEVICE_TABLE(i2c, sunstone_bat_id);

static struct i2c_driver sunstone_bat_driver = {
	.driver = {
		.name = "sunstone-battery",
		.of_match_table = sunstone_bat_of_match,
	},
	.probe = sunstone_bat_probe,
	.id_table = sunstone_bat_id,
};
module_i2c_driver(sunstone_bat_driver);

MODULE_DESCRIPTION("Fire Max 11: battery/USB status from the RT9467 charger ADC");
MODULE_LICENSE("GPL");
