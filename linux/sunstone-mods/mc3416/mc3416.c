// SPDX-License-Identifier: GPL-2.0
/*
 * mCube MC3416 3-axis accelerometer (16-bit, I2C).
 *
 * Register map as used by Amazon's Fire Max 11 vendor driver (mc34xx.ko) and checked on the
 * chip: CHIP_ID 0x18 = 0xa0, MODE 0x07 (0x43 standby, 0x41 wake; configuration is written in
 * standby), INTR_CTRL 0x06, RATE 0x08, X/Y/Z 0x0d-0x12 (little endian, signed), RANGE 0x20
 * (0 = +-2 g, 16384 LSB/g: |g| measured 16068-16203 at rest).
 *
 * Polled only (no interrupt): the chip is woken by runtime PM on a read and put back in
 * standby after a second of no reads.
 */

#include <linux/delay.h>
#include <linux/i2c.h>
#include <linux/iio/iio.h>
#include <linux/module.h>
#include <linux/mutex.h>
#include <linux/pm_runtime.h>
#include <linux/property.h>

#define MC3416_REG_INTR_CTRL	0x06
#define MC3416_REG_MODE		0x07
#define MC3416_REG_RATE		0x08
#define MC3416_REG_XOUT_L	0x0d
#define MC3416_REG_CHIP_ID	0x18
#define MC3416_REG_RANGE	0x20

#define MC3416_CHIP_ID		0xa0
#define MC3416_MODE_WAKE	0x41
#define MC3416_MODE_STANDBY	0x43
#define MC3416_RATE		0x09	/* as the vendor driver's default */
#define MC3416_RANGE_2G		0x00
#define MC3416_WAKE_MS		20	/* first sample after wake */
#define MC3416_AUTOSUSPEND_MS	1000

struct mc3416 {
	struct i2c_client *client;
	struct mutex lock;		/* mode changes and reads */
	struct iio_mount_matrix orientation;
};

static const struct iio_mount_matrix *
mc3416_get_mount_matrix(const struct iio_dev *indio_dev,
			const struct iio_chan_spec *chan)
{
	struct mc3416 *data = iio_priv(indio_dev);

	return &data->orientation;
}

static const struct iio_chan_spec_ext_info mc3416_ext_info[] = {
	IIO_MOUNT_MATRIX(IIO_SHARED_BY_DIR, mc3416_get_mount_matrix),
	{ }
};

#define MC3416_CHANNEL(axis, idx) {					\
	.type = IIO_ACCEL,						\
	.modified = 1,							\
	.channel2 = IIO_MOD_##axis,					\
	.address = idx,							\
	.info_mask_separate = BIT(IIO_CHAN_INFO_RAW),			\
	.info_mask_shared_by_type = BIT(IIO_CHAN_INFO_SCALE),		\
	.ext_info = mc3416_ext_info,					\
}

static const struct iio_chan_spec mc3416_channels[] = {
	MC3416_CHANNEL(X, 0),
	MC3416_CHANNEL(Y, 1),
	MC3416_CHANNEL(Z, 2),
};

static int mc3416_set_mode(struct mc3416 *data, u8 mode)
{
	return i2c_smbus_write_byte_data(data->client, MC3416_REG_MODE, mode);
}

static int mc3416_read_axis(struct mc3416 *data, int axis, int *val)
{
	__le16 buf[3];
	int ret;

	ret = i2c_smbus_read_i2c_block_data(data->client, MC3416_REG_XOUT_L,
					    sizeof(buf), (u8 *)buf);
	if (ret < 0)
		return ret;
	if (ret != sizeof(buf))
		return -EIO;
	*val = (s16)le16_to_cpu(buf[axis]);
	return 0;
}

static int mc3416_read_raw(struct iio_dev *indio_dev,
			   struct iio_chan_spec const *chan,
			   int *val, int *val2, long mask)
{
	struct mc3416 *data = iio_priv(indio_dev);
	struct device *dev = &data->client->dev;
	int ret;

	switch (mask) {
	case IIO_CHAN_INFO_RAW:
		ret = pm_runtime_resume_and_get(dev);
		if (ret)
			return ret;
		mutex_lock(&data->lock);
		ret = mc3416_read_axis(data, chan->address, val);
		mutex_unlock(&data->lock);
		pm_runtime_put_autosuspend(dev);
		return ret ? ret : IIO_VAL_INT;
	case IIO_CHAN_INFO_SCALE:
		/* 9.80665 m/s^2 / 16384 LSB */
		*val = 0;
		*val2 = 598550;
		return IIO_VAL_INT_PLUS_NANO;
	default:
		return -EINVAL;
	}
}

static const struct iio_info mc3416_info = {
	.read_raw = mc3416_read_raw,
};

static int mc3416_init(struct mc3416 *data)
{
	int ret;

	ret = mc3416_set_mode(data, MC3416_MODE_STANDBY);
	if (ret)
		return ret;
	ret = i2c_smbus_write_byte_data(data->client, MC3416_REG_INTR_CTRL, 0);
	if (ret)
		return ret;
	ret = i2c_smbus_write_byte_data(data->client, MC3416_REG_RATE, MC3416_RATE);
	if (ret)
		return ret;
	return i2c_smbus_write_byte_data(data->client, MC3416_REG_RANGE, MC3416_RANGE_2G);
}

static void mc3416_standby(void *arg)
{
	struct mc3416 *data = arg;

	mc3416_set_mode(data, MC3416_MODE_STANDBY);
}

static int mc3416_probe(struct i2c_client *client)
{
	struct device *dev = &client->dev;
	struct iio_dev *indio_dev;
	struct mc3416 *data;
	int ret;

	ret = i2c_smbus_read_byte_data(client, MC3416_REG_CHIP_ID);
	if (ret < 0)
		return dev_err_probe(dev, ret, "cannot read the chip ID\n");
	if (ret != MC3416_CHIP_ID)
		return dev_err_probe(dev, -ENODEV, "unknown chip ID 0x%02x\n", ret);

	indio_dev = devm_iio_device_alloc(dev, sizeof(*data));
	if (!indio_dev)
		return -ENOMEM;
	data = iio_priv(indio_dev);
	data->client = client;
	i2c_set_clientdata(client, indio_dev);
	ret = devm_mutex_init(dev, &data->lock);
	if (ret)
		return ret;

	ret = iio_read_mount_matrix(dev, &data->orientation);
	if (ret)
		return ret;

	ret = mc3416_init(data);
	if (ret)
		return dev_err_probe(dev, ret, "cannot configure the chip\n");
	ret = devm_add_action_or_reset(dev, mc3416_standby, data);
	if (ret)
		return ret;

	indio_dev->name = "mc3416";
	indio_dev->info = &mc3416_info;
	indio_dev->modes = INDIO_DIRECT_MODE;
	indio_dev->channels = mc3416_channels;
	indio_dev->num_channels = ARRAY_SIZE(mc3416_channels);

	pm_runtime_set_autosuspend_delay(dev, MC3416_AUTOSUSPEND_MS);
	pm_runtime_use_autosuspend(dev);
	ret = devm_pm_runtime_enable(dev);	/* starts suspended: the chip is in standby */
	if (ret)
		return ret;

	return devm_iio_device_register(dev, indio_dev);
}

static int mc3416_runtime_suspend(struct device *dev)
{
	struct mc3416 *data = iio_priv(dev_get_drvdata(dev));

	return mc3416_set_mode(data, MC3416_MODE_STANDBY);
}

static int mc3416_runtime_resume(struct device *dev)
{
	struct mc3416 *data = iio_priv(dev_get_drvdata(dev));
	int ret;

	ret = mc3416_set_mode(data, MC3416_MODE_WAKE);
	if (ret)
		return ret;
	msleep(MC3416_WAKE_MS);
	return 0;
}

static DEFINE_RUNTIME_DEV_PM_OPS(mc3416_pm_ops, mc3416_runtime_suspend,
				 mc3416_runtime_resume, NULL);

static const struct of_device_id mc3416_of_match[] = {
	{ .compatible = "mcube,mc3416" },
	{ }
};
MODULE_DEVICE_TABLE(of, mc3416_of_match);

static const struct i2c_device_id mc3416_id[] = {
	{ "mc3416" },
	{ }
};
MODULE_DEVICE_TABLE(i2c, mc3416_id);

static struct i2c_driver mc3416_driver = {
	.driver = {
		.name = "mc3416",
		.of_match_table = mc3416_of_match,
		.pm = pm_ptr(&mc3416_pm_ops),
	},
	.probe = mc3416_probe,
	.id_table = mc3416_id,
};
module_i2c_driver(mc3416_driver);

MODULE_DESCRIPTION("mCube MC3416 3-axis accelerometer");
MODULE_LICENSE("GPL");
