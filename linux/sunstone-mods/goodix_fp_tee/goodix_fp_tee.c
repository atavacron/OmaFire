// SPDX-License-Identifier: GPL-2.0
/*
 * Goodix fingerprint sensor behind a TEE (Fire Max 11 "sunstone": the power-key sensor).
 *
 * The sensor's SPI bus belongs to the secure world: the Goodix trusted application in OP-TEE
 * (<uuid>) clocks the controller and talks to the sensor, and
 * the normal world only switches the sensor's power and reset lines and sees its interrupt.
 * Fire OS's gf_spi_tee.ko does the same (it ignores GF_IOC_ENABLE_SPI_CLK and imports no clock
 * API) and forwards the interrupt to its HAL over netlink.
 *
 * This driver keeps Goodix's ioctl numbers (GF_IOC_MAGIC 'g') for power, reset and the IRQ, and
 * replaces the netlink channel with read()/poll() on /dev/goodix_fp: each read() returns one
 * byte, GF_EVENT_IRQ, once the sensor has interrupted since the last read (interrupts that
 * arrive in between are coalesced; userspace then asks the TA what happened).
 *
 * DT:
 *	fingerprint {
 *		compatible = "goodix,fp-tee";
 *		interrupts-extended = <&pio 9 IRQ_TYPE_EDGE_RISING>;
 *		power-gpios = <&pio 113 GPIO_ACTIVE_HIGH>;
 *		reset-gpios = <&pio 117 GPIO_ACTIVE_LOW>;
 *		wakeup-source;
 *	};
 *
 * The sensor starts powered off with its IRQ disabled; userspace enables power, resets the
 * sensor and enables the IRQ before initializing the TA. Timings are Fire OS's: 10 ms after
 * power-on; reset asserted 5 ms, then 60 ms before the sensor is used.
 */
#include <linux/delay.h>
#include <linux/fs.h>
#include <linux/gpio/consumer.h>
#include <linux/interrupt.h>
#include <linux/miscdevice.h>
#include <linux/module.h>
#include <linux/mod_devicetable.h>
#include <linux/mutex.h>
#include <linux/platform_device.h>
#include <linux/poll.h>
#include <linux/pm_wakeup.h>
#include <linux/property.h>
#include <linux/spinlock.h>
#include <linux/uaccess.h>
#include <linux/wait.h>

#define GF_IOC_MAGIC		'g'
#define GF_IOC_INIT		_IOR(GF_IOC_MAGIC, 0, __u8)
#define GF_IOC_EXIT		_IO(GF_IOC_MAGIC, 1)
#define GF_IOC_RESET		_IO(GF_IOC_MAGIC, 2)
#define GF_IOC_ENABLE_IRQ	_IO(GF_IOC_MAGIC, 3)
#define GF_IOC_DISABLE_IRQ	_IO(GF_IOC_MAGIC, 4)
#define GF_IOC_ENABLE_SPI_CLK	_IOW(GF_IOC_MAGIC, 5, __u32)
#define GF_IOC_DISABLE_SPI_CLK	_IO(GF_IOC_MAGIC, 6)
#define GF_IOC_ENABLE_POWER	_IO(GF_IOC_MAGIC, 7)
#define GF_IOC_DISABLE_POWER	_IO(GF_IOC_MAGIC, 8)
#define GF_IOC_ENTER_SLEEP_MODE	_IO(GF_IOC_MAGIC, 10)

#define GF_EVENT_IRQ		1	/* Goodix's GF_NET_EVENT_IRQ */

struct gf_tee {
	struct device *dev;
	struct miscdevice misc;
	struct gpio_desc *power;
	struct gpio_desc *reset;
	int irq;

	struct mutex lock;		/* power, reset and irq_enabled */
	bool powered;
	bool irq_enabled;

	spinlock_t event_lock;
	wait_queue_head_t wait;
	bool pending;
	unsigned long irq_count;
};

static irqreturn_t gf_tee_irq(int irq, void *data)
{
	struct gf_tee *gf = data;
	unsigned long flags;

	spin_lock_irqsave(&gf->event_lock, flags);
	gf->pending = true;
	gf->irq_count++;
	spin_unlock_irqrestore(&gf->event_lock, flags);

	/* A touch on the power key may be what wakes the tablet; give userspace time to ask. */
	pm_wakeup_dev_event(gf->dev, 500, false);
	wake_up_interruptible(&gf->wait);
	return IRQ_HANDLED;
}

static void gf_tee_set_power(struct gf_tee *gf, bool on)
{
	if (gf->powered == on)
		return;
	if (on) {
		gpiod_set_value_cansleep(gf->power, 1);
		msleep(10);
	} else {
		gpiod_set_value_cansleep(gf->reset, 1);
		gpiod_set_value_cansleep(gf->power, 0);
	}
	gf->powered = on;
}

static void gf_tee_reset(struct gf_tee *gf)
{
	gpiod_set_value_cansleep(gf->reset, 1);
	usleep_range(5000, 6000);
	gpiod_set_value_cansleep(gf->reset, 0);
	msleep(60);
}

static void gf_tee_set_irq(struct gf_tee *gf, bool on)
{
	if (gf->irq_enabled == on)
		return;
	if (on) {
		enable_irq(gf->irq);
		if (device_may_wakeup(gf->dev))
			enable_irq_wake(gf->irq);
	} else {
		if (device_may_wakeup(gf->dev))
			disable_irq_wake(gf->irq);
		disable_irq(gf->irq);
	}
	gf->irq_enabled = on;
}

static struct gf_tee *to_gf(struct file *file)
{
	return container_of(file->private_data, struct gf_tee, misc);
}

static long gf_tee_ioctl(struct file *file, unsigned int cmd, unsigned long arg)
{
	struct gf_tee *gf = to_gf(file);
	long ret = 0;

	mutex_lock(&gf->lock);
	switch (cmd) {
	case GF_IOC_INIT:
		/* Fire OS returns its netlink route here; there is none. */
		ret = put_user((__u8)0, (__u8 __user *)arg);
		break;
	case GF_IOC_EXIT:
		gf_tee_set_irq(gf, false);
		break;
	case GF_IOC_RESET:
		if (gf->powered)
			gf_tee_reset(gf);
		else
			ret = -EIO;
		break;
	case GF_IOC_ENABLE_IRQ:
		gf_tee_set_irq(gf, true);
		break;
	case GF_IOC_DISABLE_IRQ:
		gf_tee_set_irq(gf, false);
		break;
	case GF_IOC_ENABLE_POWER:
		gf_tee_set_power(gf, true);
		break;
	case GF_IOC_DISABLE_POWER:
		gf_tee_set_irq(gf, false);
		gf_tee_set_power(gf, false);
		break;
	case GF_IOC_ENABLE_SPI_CLK:
	case GF_IOC_DISABLE_SPI_CLK:
	case GF_IOC_ENTER_SLEEP_MODE:
		/* The secure world clocks the SPI controller; sleep is a TA command. */
		break;
	default:
		ret = -ENOTTY;
		break;
	}
	mutex_unlock(&gf->lock);
	return ret;
}

static ssize_t gf_tee_read(struct file *file, char __user *buf, size_t count, loff_t *ppos)
{
	struct gf_tee *gf = to_gf(file);
	const u8 event = GF_EVENT_IRQ;
	unsigned long flags;
	bool got;
	int ret;

	if (!count)
		return 0;

	for (;;) {
		spin_lock_irqsave(&gf->event_lock, flags);
		got = gf->pending;
		gf->pending = false;
		spin_unlock_irqrestore(&gf->event_lock, flags);
		if (got)
			break;
		if (file->f_flags & O_NONBLOCK)
			return -EAGAIN;
		ret = wait_event_interruptible(gf->wait, READ_ONCE(gf->pending));
		if (ret)
			return ret;
	}

	if (copy_to_user(buf, &event, 1))
		return -EFAULT;
	return 1;
}

static __poll_t gf_tee_poll(struct file *file, poll_table *wait)
{
	struct gf_tee *gf = to_gf(file);

	poll_wait(file, &gf->wait, wait);
	return READ_ONCE(gf->pending) ? EPOLLIN | EPOLLRDNORM : 0;
}

static const struct file_operations gf_tee_fops = {
	.owner = THIS_MODULE,
	.open = nonseekable_open,
	.read = gf_tee_read,
	.poll = gf_tee_poll,
	.unlocked_ioctl = gf_tee_ioctl,
	.compat_ioctl = compat_ptr_ioctl,
};

static ssize_t irq_count_show(struct device *dev, struct device_attribute *attr, char *buf)
{
	struct gf_tee *gf = dev_get_drvdata(dev);

	return sysfs_emit(buf, "%lu\n", READ_ONCE(gf->irq_count));
}
static DEVICE_ATTR_RO(irq_count);

static ssize_t state_show(struct device *dev, struct device_attribute *attr, char *buf)
{
	struct gf_tee *gf = dev_get_drvdata(dev);
	bool line = false;
	int ret;

	ret = irq_get_irqchip_state(gf->irq, IRQCHIP_STATE_LINE_LEVEL, &line);
	return sysfs_emit(buf, "power=%d irq=%d line=%d\n", gf->powered, gf->irq_enabled,
			  ret ? -1 : line);
}
static DEVICE_ATTR_RO(state);

static struct attribute *gf_tee_attrs[] = {
	&dev_attr_irq_count.attr,
	&dev_attr_state.attr,
	NULL,
};
ATTRIBUTE_GROUPS(gf_tee);

static int gf_tee_probe(struct platform_device *pdev)
{
	struct device *dev = &pdev->dev;
	struct gf_tee *gf;
	int ret;

	gf = devm_kzalloc(dev, sizeof(*gf), GFP_KERNEL);
	if (!gf)
		return -ENOMEM;
	gf->dev = dev;
	mutex_init(&gf->lock);
	spin_lock_init(&gf->event_lock);
	init_waitqueue_head(&gf->wait);
	platform_set_drvdata(pdev, gf);

	/* Powered off and held in reset until userspace asks for it. */
	gf->power = devm_gpiod_get(dev, "power", GPIOD_OUT_LOW);
	if (IS_ERR(gf->power))
		return dev_err_probe(dev, PTR_ERR(gf->power), "power gpio\n");
	gf->reset = devm_gpiod_get(dev, "reset", GPIOD_OUT_HIGH);
	if (IS_ERR(gf->reset))
		return dev_err_probe(dev, PTR_ERR(gf->reset), "reset gpio\n");

	gf->irq = platform_get_irq(pdev, 0);
	if (gf->irq < 0)
		return gf->irq;
	ret = devm_request_irq(dev, gf->irq, gf_tee_irq, IRQF_NO_AUTOEN, "goodix_fp", gf);
	if (ret)
		return dev_err_probe(dev, ret, "irq %d\n", gf->irq);

	device_init_wakeup(dev, device_property_read_bool(dev, "wakeup-source"));

	gf->misc.minor = MISC_DYNAMIC_MINOR;
	gf->misc.name = "goodix_fp";
	gf->misc.fops = &gf_tee_fops;
	gf->misc.parent = dev;
	ret = misc_register(&gf->misc);
	if (ret)
		return dev_err_probe(dev, ret, "misc device\n");

	dev_info(dev, "irq %d, /dev/goodix_fp\n", gf->irq);
	return 0;
}

static void gf_tee_remove(struct platform_device *pdev)
{
	struct gf_tee *gf = platform_get_drvdata(pdev);

	misc_deregister(&gf->misc);
	mutex_lock(&gf->lock);
	gf_tee_set_irq(gf, false);
	gf_tee_set_power(gf, false);
	mutex_unlock(&gf->lock);
	device_init_wakeup(&pdev->dev, false);
}

static const struct of_device_id gf_tee_of_match[] = {
	{ .compatible = "goodix,fp-tee" },
	{ }
};
MODULE_DEVICE_TABLE(of, gf_tee_of_match);

static struct platform_driver gf_tee_driver = {
	.probe = gf_tee_probe,
	.remove = gf_tee_remove,
	.driver = {
		.name = "goodix-fp-tee",
		.of_match_table = gf_tee_of_match,
		.dev_groups = gf_tee_groups,
	},
};
module_platform_driver(gf_tee_driver);

MODULE_DESCRIPTION("Goodix fingerprint sensor behind a TEE: power, reset and IRQ");
MODULE_LICENSE("GPL");
