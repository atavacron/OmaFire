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
 * Battery current and temperature come from the MT6359P PMIC through the mainline
 * mt6359-auxadc driver (optional "ibat" and "temp" IIO channels): the current is the
 * fuel gauge's reading taken by an impedance (IMP) measurement, a signed 16-bit value
 * at 610.352 uA per LSB with Amazon's 5 mOhm sense resistor (vendor R_FG_VALUE 5,
 * CAR_TUNE_VALUE 100), so it is measured in both directions. The coulomb counter is
 * not used, so the capacity is still an estimate from the cell voltage: Amazon's own
 * 25 C open-circuit voltage curve (vendor battery profile, Q_MAX 6500 mAh), corrected
 * for the measured current, smoothed, and never moving against the current's
 * direction. Without the IIO channels only the charge current (RT9467 IBAT) is known.
 *
 * Bound by its own compatible, "amazon,sunstone-rt9467-monitor", at the charger's
 * address, so the mainline driver ("richtek,rt9467") can never bind to the chip.
 */

#include <linux/bitfield.h>
#include <linux/delay.h>
#include <linux/i2c.h>
#include <linux/iio/consumer.h>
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
#define VOLTAGE_MIN_UV		3400000	/* vendor SHUTDOWN_GAUGE0_VOLTAGE */
#define CHARGE_FULL_UAH		6500000	/* vendor Q_MAX at 25 C, both cell vendors */
/*
 * Cell plus path resistance for the current correction: the vendor profile gives the
 * cell ~77 mOhm at 25 C, plus FG_METER_RESISTANCE 75 mOhm.
 */
#define CELL_MOHM		150
/* Assumed sag while discharging when no discharge current is measured. */
#define DISCHARGE_SAG_UV	40000

/* MT6359P fuel gauge current (FGADC_R_CON0) and battery NTC, from the vendor gauge. */
#define FG_NA_PER_LSB		610352
#define FG_SAMPLES		4
/* Net discharge on USB power: the input limit does not cover the load. */
#define FG_DISCHARGE_UA		(-50000)
#define NTC_PULLUP_OHM		61900	/* RBAT_PULL_UP_R */
#define NTC_PULLUP_MV		2800	/* RBAT_PULL_UP_VOLT */
#define BAT_TEMP_MV_FS		4500	/* 12-bit BAT_TEMP channel, ratio 5/2 of 1.8 V */

struct ocv_point {
	int uv;
	int pct;
};

/*
 * Open-circuit voltage at 25 C from the vendor battery profile (battery0_profile_1_t1,
 * "ATL_4V3"; the "LWN_4V3" cell is within 2 mV), with 0 % at Q_MAX = 6500 mAh.
 */
static const struct ocv_point ocv_table[] = {
	{ 4315000, 100 }, { 4266000, 95 }, { 4215000, 90 }, { 4166000, 85 },
	{ 4118000, 80 }, { 4073000, 75 }, { 4032000, 70 }, { 3992000, 65 },
	{ 3942000, 60 }, { 3899000, 55 }, { 3872000, 50 }, { 3849000, 45 },
	{ 3831000, 40 }, { 3815000, 35 }, { 3801000, 30 }, { 3781000, 25 },
	{ 3761000, 20 }, { 3742000, 15 }, { 3715000, 10 }, { 3697000, 5 },
	{ 3677000, 0 },
};

struct ntc_point {
	int dc;		/* 0.1 C */
	int ohm;
};

/* The vendor gauge's 47 kOhm NTC table. */
static const struct ntc_point ntc_table[] = {
	{ -400, 1747920 }, { -350, 1245428 }, { -300, 898485 }, { -250, 655802 },
	{ -200, 483954 }, { -150, 360850 }, { -100, 271697 }, { -50, 206463 },
	{ 0, 158214 }, { 50, 122259 }, { 100, 95227 }, { 150, 74730 },
	{ 200, 59065 }, { 250, 47000 }, { 300, 37643 }, { 350, 30334 },
	{ 400, 24591 }, { 450, 20048 }, { 500, 16433 }, { 550, 13539 },
	{ 600, 11210 },
};

struct sunstone_bat {
	struct i2c_client *client;
	struct device *dev;
	struct power_supply *usb;
	struct power_supply *bat;
	struct power_supply_desc bat_desc;
	struct delayed_work work;
	struct mutex lock;		/* ADC sequence and cached values */
	struct iio_channel *fg_chan;	/* PMIC fuel gauge current, optional */
	struct iio_channel *temp_chan;	/* PMIC battery NTC, optional */

	/* Cached by the poll. */
	bool pwr_rdy;
	int chg_stat;
	int vbus_uv;
	int ibus_ua;
	int vsys_uv;
	int vbat_uv;
	int ibat_ua;			/* RT9467 charge current */
	int fg_ua;			/* PMIC battery current, + = charging */
	int fg_avg_ua;
	int temp_dc;			/* 0.1 C, INT_MIN if unknown */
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

static int read_fg(struct sunstone_bat *sb, int *ua)
{
	int i, raw, ret;
	s64 sum = 0;

	for (i = 0; i < FG_SAMPLES; i++) {
		ret = iio_read_channel_raw(sb->fg_chan, &raw);
		if (ret < 0)
			return ret;
		sum += (s16)raw;
	}
	*ua = div_s64(sum * FG_NA_PER_LSB, FG_SAMPLES * 1000);
	return 0;
}

static int ntc_to_dc(int ohm)
{
	int i;

	if (ohm >= ntc_table[0].ohm)
		return ntc_table[0].dc;
	for (i = 1; i < ARRAY_SIZE(ntc_table); i++) {
		const struct ntc_point *c = &ntc_table[i - 1], *h = &ntc_table[i];

		if (ohm >= h->ohm)
			return c->dc + (c->ohm - ohm) * (h->dc - c->dc) / (c->ohm - h->ohm);
	}
	return ntc_table[ARRAY_SIZE(ntc_table) - 1].dc;
}

static int read_temp(struct sunstone_bat *sb, int *dc)
{
	int raw, mv, ret;

	ret = iio_read_channel_raw(sb->temp_chan, &raw);
	if (ret < 0)
		return ret;
	mv = raw * BAT_TEMP_MV_FS / 4096;
	if (mv <= 0 || mv >= NTC_PULLUP_MV)
		return -ERANGE;		/* NTC open or shorted */
	*dc = ntc_to_dc(NTC_PULLUP_OHM * mv / (NTC_PULLUP_MV - mv));
	return 0;
}

static void update_capacity(struct sunstone_bat *sb)
{
	bool charging = sb->pwr_rdy && sb->chg_stat == CHG_STAT_CHARGING;
	int ocv, est, cap, step;

	if (sb->fg_chan)
		ocv = sb->vbat_uv - sb->fg_avg_ua / 1000 * CELL_MOHM;
	else if (charging)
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
	/*
	 * Smooth (1/4 per poll, at least 1% so the last step closes: rounding alone leaves
	 * a full battery at 99%), and do not move against the current's direction.
	 */
	step = DIV_ROUND_CLOSEST(est - sb->capacity, 4);
	if (!step && est != sb->capacity)
		step = est > sb->capacity ? 1 : -1;
	cap = sb->capacity + step;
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

static int bat_status(struct sunstone_bat *sb)
{
	if (!sb->pwr_rdy)
		return POWER_SUPPLY_STATUS_DISCHARGING;
	if (sb->fg_chan && sb->fg_avg_ua < FG_DISCHARGE_UA)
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

static void poll(struct sunstone_bat *sb)
{
	bool was_rdy = sb->pwr_rdy, first = sb->capacity < 0;
	int old_stat = bat_status(sb), old_cap = sb->capacity;
	int statc, stat, ctrl3, ctrl7, raw, ichg, ua, dc;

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
	if (sb->fg_chan && !read_fg(sb, &ua)) {
		/* The IMP reading is a snapshot: average it over about a minute. */
		sb->fg_avg_ua = first ? ua : sb->fg_avg_ua + (ua - sb->fg_avg_ua) / 4;
		sb->fg_ua = ua;
	}
	if (sb->temp_chan && !read_temp(sb, &dc))
		sb->temp_dc = dc;
	update_capacity(sb);
out:
	mutex_unlock(&sb->lock);

	if (first || was_rdy != sb->pwr_rdy || old_stat != bat_status(sb) ||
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
	POWER_SUPPLY_PROP_CURRENT_AVG,
	POWER_SUPPLY_PROP_CHARGE_FULL_DESIGN,
	POWER_SUPPLY_PROP_CHARGE_FULL,
	POWER_SUPPLY_PROP_CHARGE_NOW,
	POWER_SUPPLY_PROP_CAPACITY,
	POWER_SUPPLY_PROP_CAPACITY_LEVEL,
	POWER_SUPPLY_PROP_TEMP,		/* last: listed only with the NTC channel */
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
	case POWER_SUPPLY_PROP_CURRENT_AVG:
		if (sb->fg_chan)
			val->intval = psp == POWER_SUPPLY_PROP_CURRENT_NOW ?
				      sb->fg_ua : sb->fg_avg_ua;
		else	/* only the charge current is known; 0 while discharging */
			val->intval = sb->pwr_rdy && sb->chg_stat == CHG_STAT_CHARGING ?
				      sb->ibat_ua : 0;
		break;
	case POWER_SUPPLY_PROP_CHARGE_FULL_DESIGN:
	case POWER_SUPPLY_PROP_CHARGE_FULL:
		val->intval = CHARGE_FULL_UAH;
		break;
	case POWER_SUPPLY_PROP_CHARGE_NOW:
		if (sb->capacity < 0)
			ret = -ENODATA;
		else
			val->intval = CHARGE_FULL_UAH / 100 * sb->capacity;
		break;
	case POWER_SUPPLY_PROP_TEMP:
		if (sb->temp_dc == INT_MIN)
			ret = -ENODATA;
		else
			val->intval = sb->temp_dc;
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

/*
 * "BAT0", as on a laptop: Omarchy and other desktops find the battery by that name (upower's
 * battery_BAT0, /sys/class/power_supply/BAT*), and it had no status bar or low-battery warning
 * as "battery".
 */
static char *usb_supplied_to[] = { "BAT0" };

static const struct power_supply_desc usb_desc = {
	.name = "usb",
	.type = POWER_SUPPLY_TYPE_USB,
	.properties = usb_props,
	.num_properties = ARRAY_SIZE(usb_props),
	.get_property = usb_get,
	.set_property = usb_set,
	.property_is_writeable = usb_writeable,
};

static const struct power_supply_desc bat_desc_tmpl = {
	.name = "BAT0",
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
	sb->temp_dc = INT_MIN;
	i2c_set_clientdata(client, sb);

	/* PMIC channels are optional: without them only the charge current is known. */
	sb->fg_chan = devm_iio_channel_get(dev, "ibat");
	if (IS_ERR(sb->fg_chan)) {
		if (PTR_ERR(sb->fg_chan) == -EPROBE_DEFER)
			return -EPROBE_DEFER;
		sb->fg_chan = NULL;
	}
	sb->temp_chan = devm_iio_channel_get(dev, "temp");
	if (IS_ERR(sb->temp_chan)) {
		if (PTR_ERR(sb->temp_chan) == -EPROBE_DEFER)
			return -EPROBE_DEFER;
		sb->temp_chan = NULL;
	}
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
	/* Without TEMP the core registers no thermal zone that could only fail. */
	sb->bat_desc = bat_desc_tmpl;
	if (!sb->temp_chan)
		sb->bat_desc.num_properties--;
	sb->bat = devm_power_supply_register(dev, &sb->bat_desc, &cfg);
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
	if (sb->fg_chan)
		dev_info(dev, "PMIC gauge: IBAT %d mA, temperature %s\n", sb->fg_ua / 1000,
			 sb->temp_dc == INT_MIN ? "unknown" : "measured");
	return 0;
}

/*
 * The poll reads the charger over i2c-1, which suspends with the system: without these the
 * work fired mid-suspend ("i2c i2c-1: Transfer while suspended"). Resume polls at once, as
 * the charger state and VBAT have moved while asleep.
 */
static int sunstone_bat_suspend(struct device *dev)
{
	struct sunstone_bat *sb = dev_get_drvdata(dev);

	cancel_delayed_work_sync(&sb->work);
	return 0;
}

static int sunstone_bat_resume(struct device *dev)
{
	struct sunstone_bat *sb = dev_get_drvdata(dev);

	schedule_delayed_work(&sb->work, 0);
	return 0;
}

static DEFINE_SIMPLE_DEV_PM_OPS(sunstone_bat_pm, sunstone_bat_suspend, sunstone_bat_resume);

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
		.pm = pm_sleep_ptr(&sunstone_bat_pm),
	},
	.probe = sunstone_bat_probe,
	.id_table = sunstone_bat_id,
};
module_i2c_driver(sunstone_bat_driver);

MODULE_DESCRIPTION("Fire Max 11: battery/USB status from the RT9467 charger and the MT6359P PMIC");
MODULE_LICENSE("GPL");
