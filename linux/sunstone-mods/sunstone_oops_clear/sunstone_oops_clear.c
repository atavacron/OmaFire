// SPDX-License-Identifier: GPL-2.0
/*
 * sunstone_oops_clear.c — unstick the fbdev console when oops_in_progress is left set.
 *
 * Symptom: every fbcon_init fails with
 *     fbcon_init: detected unhandled fb_set_par error, error code -16   (-EBUSY)
 * so the console never completes a mode set and the panel (whose plane does carry the
 * console's framebuffer, fb=62 "allocated by = [fbcon]") stays dark even with the
 * backlight on and crtc enable=1.
 *
 * drm_fb_helper_set_par() returns -EBUSY for exactly two reasons, and the first is:
 *     if (oops_in_progress)
 *             return -EBUSY;
 * This kernel took an oops at 18.7 s during boot (kobject_uevent_env <- kobject_synth_uevent
 * <- uevent_store, triggered by udevadm). If that left the counter non-zero, the fbdev path
 * is blocked for the rest of the boot. This module reports the value and, with clear=1,
 * zeroes it (safe: it only suppresses printk recursion and gates these fb paths, and no oops
 * is in progress by the time a human loads a module).
 *
 * After loading, rebind the fbcon so it retries the mode set:
 *     echo 0 > /sys/class/vtconsole/vtcon1/bind; echo 1 > /sys/class/vtconsole/vtcon1/bind
 */
#include <linux/module.h>
#include <linux/kernel.h>

extern int oops_in_progress;

static int clear = 1;
module_param(clear, int, 0644);
MODULE_PARM_DESC(clear, "zero oops_in_progress if it is set (default 1)");

static int old;

static int __init sunstone_oops_clear_init(void)
{
	old = READ_ONCE(oops_in_progress);
	pr_info("sunstone_oops_clear: oops_in_progress=%d\n", old);
	if (old && clear) {
		WRITE_ONCE(oops_in_progress, 0);
		pr_info("sunstone_oops_clear: cleared to %d -- rebind vtcon1 to let fbcon retry\n",
			READ_ONCE(oops_in_progress));
	} else if (!old) {
		pr_info("sunstone_oops_clear: not stuck; -EBUSY must come from the other path\n");
	}
	return 0;
}

static void __exit sunstone_oops_clear_exit(void)
{
	pr_info("sunstone_oops_clear: unloaded (was %d, left %d)\n", old, READ_ONCE(oops_in_progress));
}

module_init(sunstone_oops_clear_init);
module_exit(sunstone_oops_clear_exit);
MODULE_LICENSE("GPL");
MODULE_DESCRIPTION("Report/clear oops_in_progress so the fbdev console can set a mode");
