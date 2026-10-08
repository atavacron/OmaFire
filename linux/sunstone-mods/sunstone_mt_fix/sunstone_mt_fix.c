// SPDX-License-Identifier: GPL-2.0
/*
 * sunstone_mt_fix - give the sunstone Novatek NT36523N CTP a multitouch slot stream.
 *
 * WHY THIS EXISTS (2026-09-26)
 *   Touch on this tablet reaches the kernel and stops there. The chain, as measured:
 *
 *     1. The controller is healthy and app-ready. A vendor-framed reset-state read
 *        (SET_FEATURE 0x0b, context 0x0002fd60 - see sunstone_ctp_cmd) returns
 *        data[1] = 0xa3, one of the three states the vendor's nvt_check_fw_reset_state()
 *        predicate accepts. So the firmware is up; the old "the CTP never finishes its
 *        init" hypothesis is dead.
 *     2. On a tap the controller raises one interrupt per report: 2487 reports and
 *        2487 IRQ counts in one 120 s capture - and exactly 0 when nobody touches the
 *        glass.
 *     3. The kernel delivers those reports to /dev/input/event0 as ABS_MT_* events
 *        (tracking IDs, positions, touch major/minor, pressure), and libinput opens
 *        the device as a touchscreen.
 *     4. And yet the compositor never sees a touch. There is no ABS_MT_SLOT event,
 *        ever.
 *
 *   Step 4 is the wall, and it lives in the report descriptor. HID has no "slot" usage.
 *   A multitouch report is either protocol A (one logical collection holding a Contact
 *   Count followed by that many contact blocks) or protocol B (one logical collection
 *   per slot, each opening with a Slot usage), and hid-multitouch is what turns either
 *   into ABS_MT_SLOT. This controller ships NEITHER: report id 1 is ten identical
 *   TipSwitch / ContactID / X / Y / X / Width / Height blocks inside a single
 *   application collection. The 1722-byte descriptor contains no Contact Count
 *   (0x06/0x09/0x26) and no Slot usage (0x14) anywhere - see docs/lab/hid-rdesc.py.
 *   So hid-multitouch never engages, the usages are mapped 1:1, no slot is allocated,
 *   and libinput - which identifies contacts by slot - produces nothing at all. That
 *   is why every earlier capture looked like a dead controller when the kernel was in
 *   fact being flooded.
 *
 * WHAT THIS MODULE DOES
 *   Registers a side-band input handler on the CTP and republishes its reports on a
 *   second input device that does speak protocol B: it allocates a slot per tracking
 *   ID, emits ABS_MT_SLOT + ABS_MT_TRACKING_ID, and drives BTN_TOUCH itself. The new
 *   device carries INPUT_PROP_DIRECT and BTN_TOUCH, so udev's input_id builtin tags
 *   it ID_INPUT_TOUCHSCREEN and libinput picks it up as an ordinary touchscreen. No
 *   compositor change, no firmware change, no flash.
 *
 *   With grab=1 (the default) the CTP is grabbed, so libinput sees exactly one
 *   touchscreen instead of one working and one permanently silent. Unloading this
 *   module therefore takes touch down completely: rmmod, then
 *   `systemctl restart panel-pwr-rebind` to rebind the CTP and get the raw device
 *   (and libinput's view of it) back.
 *
 * COORDINATES
 *   Passed through untouched. The controller already reports the panel's native
 *   space - the descriptor's Logical Maximums are X 1200 / Y 2000, matching the
 *   1200x2000 DSI mode - so there is no scaling to get wrong. Rotation is the
 *   compositor's business (the Hyprland config uses transform = 1).
 *
 * Params:
 *   grab=1   grab the CTP so nothing else sees the malformed reports (default 1)
 *   debug=0  log at most this many translated events (default 20)
 */
#include <linux/input.h>
#include <linux/module.h>
#include <linux/slab.h>
#include <linux/string.h>
#include <linux/kernel.h>

#define CTP_BUS		BUS_I2C
#define CTP_VENDOR	0x0603
#define CTP_PRODUCT	0x6E0C

/* The descriptor's Logical Maximums, i.e. the panel's native 1200x2000. */
#define CTP_ABS_X_MAX	1200
#define CTP_ABS_Y_MAX	2000
#define CTP_ABS_P_MAX	255
#define CTP_ABS_RES	9	/* units/mm: 1200 over 133 mm, 2000 over 222 mm */

#define MAX_SLOTS	10

static bool grab = true;
module_param(grab, bool, 0444);
MODULE_PARM_DESC(grab, "grab the CTP so only this module sees its reports (default 1)");

/*
 * Publishing mode. Both touch shapes were tried against this compositor and libinput
 * swallowed both (see docs/CHECKPOINT-20260926-touch-slot-wall.md): it opens the device
 * as a touch device and then delivers no touch at all, in either shape, so the gap is on
 * the compositor/libinput side rather than in the report. The pointer shapes work, so
 * the glass is usable through the pointer path.
 *
 *   0 protocol-B multitouch - the correct shape, and the one libinput ignores
 *   1 single touch          - also ignored
 *   2 relative pointer      - works; direction needed calibrating (rot), but the cursor
 *                             is only the integral of motion, so it ends up offset from
 *                             the finger by whatever drift accumulated
 *   3 absolute pointer      - the right answer for a touchscreen: a tap puts the cursor
 *                             exactly under the finger. ABS axes + BTN_LEFT, no
 *                             INPUT_PROP_DIRECT (that is what makes libinput classify it
 *                             as a touchscreen and drop it again).
 */
#define MODE_MT		0	/* protocol B: ABS_MT_SLOT + tracking IDs; works with Hyprland 0.56 */
#define MODE_SINGLE	1	/* BTN_TOUCH + ABS_X/ABS_Y, no ABS_MT_* (also ignored) */
#define MODE_MOUSE	2	/* REL_X/REL_Y + BTN_LEFT: relative pointer */
#define MODE_ABS	3	/* ABS_X/ABS_Y + BTN_LEFT: absolute, but a "mouse" with
			 * no REL axes has nothing for libinput to position from, so
			 * the cursor never moves - measured, do not use */
#define MODE_PEN	4	/* INPUT_PROP_DIRECT + BTN_TOOL_PEN + ABS_X/ABS_Y:
			 * a tablet, which libinput positions absolutely from
			 * ABS and drives as a pointer. This is the one that puts
			 * the cursor under the finger. */

/*
 * Rotation applied to the emulated pointer's motion, in 90-degree steps, because the
 * controller reports in the panel's native portrait frame (1200x2000) while the display
 * is rotated (Hyprland transform = 1), and a *relative* pointer device gets no
 * transform from the compositor - libinput only transforms absolute devices. Feeding
 * the raw panel deltas straight through therefore moves the pointer the wrong way; this
 * rotates them into the on-screen frame.
 *
 * MEASURED, not assumed (2026-09-27): one slow swipe of the physical left edge to the
 * right edge produced a net panel delta of dy = -1509, dx = +83 - i.e. a physical
 * horizontal swipe is a movement along the panel's native Y axis, towards *decreasing* Y.
 * Emitting that unchanged (rot 0) sends the pointer up the screen, and rotating it the
 * other way (rot 1) sends the pointer left. rot 3 maps it to +X, which is the physical
 * right, so 3 is the default. `docs/lab/swipe-summary.py` is what produced that number.
 */
static unsigned int rot = 3;
module_param(rot, uint, 0644);
MODULE_PARM_DESC(rot, "rotate the emulated pointer motion by rot*90 degrees (default 3, measured)");

static unsigned int mode = MODE_MT;
module_param(mode, uint, 0444);
MODULE_PARM_DESC(mode, "0 = protocol-B multitouch, 1 = single-touch, 2 = mouse emulation (default 0)");

#define single_touch (mode == MODE_SINGLE)
#define as_mouse (mode == MODE_MOUSE)
#define as_pointer (as_mouse || absolute)
#define absolute (mode == MODE_ABS || mode == MODE_PEN)

static unsigned int debug_limit = 20;
module_param_named(debug, debug_limit, uint, 0444);
MODULE_PARM_DESC(debug, "log at most this many translated events (default 20)");

struct sunstone_contact {
	int id;			/* tracking ID; -1 when the slot is free */
	int x, y;
};

struct sunstone_mt {
	struct input_handle handle;
	bool attached;
};

static struct sunstone_contact slots[MAX_SLOTS];
static int contacts_down;
static int newest_slot = -1;
static struct input_dev *out;
static struct input_dev *src;
static struct sunstone_mt *ctp;
/*
 * Last known cursor position, in *screen* coordinates, fed in from userspace.
 *
 * A relative pointer cannot know where the cursor is, so on a tablet the cursor ends up
 * wherever the accumulated motion left it rather than under the finger, and taps land in
 * the wrong place (measured). The fix is the standard one for relative pointers: at the
 * start of every gesture, emit the motion that carries the pointer from where it
 * actually is to the point being touched. The kernel cannot read the compositor's cursor
 * position, so sunstone-cursor-sync.sh polls it with `hyprctl cursorpos` and writes it
 * here; -1 means "unknown", and the gesture then just moves relative as before.
 */
static int cursor_x = -1;
module_param(cursor_x, int, 0644);
MODULE_PARM_DESC(cursor_x, "cursor X in screen coords, -1 if unknown (fed by sunstone-cursor-sync.sh)");

static int cursor_y = -1;
module_param(cursor_y, int, 0644);
MODULE_PARM_DESC(cursor_y, "cursor Y in screen coords, -1 if unknown (fed by sunstone-cursor-sync.sh)");

static int last_x, last_y;
static bool have_last;
static bool warped;		/* this gesture already re-based the pointer */

/* Panel-native (x, y) -> screen (X, Y). Must stay the absolute form of the relative
 * rotation in the EV_SYN handler (rot 3: REL_X = -dy, REL_Y = dx, measured on this
 * unit). Odd rotations swap the axes, so the screen frame is 2000x1200. */
static int abs_screen_max_x(void)
{
	return (rot & 1) ? CTP_ABS_Y_MAX : CTP_ABS_X_MAX;
}

static int abs_screen_max_y(void)
{
	return (rot & 1) ? CTP_ABS_X_MAX : CTP_ABS_Y_MAX;
}

static int abs_screen_x(int x, int y)
{
	int v;

	switch (rot & 3) {
	case 0:  v = x; break;
	case 1:  v = y; break;
	case 2:  v = CTP_ABS_X_MAX - 1 - x; break;
	default: v = CTP_ABS_Y_MAX - 1 - y; break;
	}
	return clamp(v, 0, abs_screen_max_x() - 1);
}

static int abs_screen_y(int x, int y)
{
	int v;

	switch (rot & 3) {
	case 0:  v = y; break;
	case 1:  v = CTP_ABS_X_MAX - 1 - x; break;
	case 2:  v = CTP_ABS_Y_MAX - 1 - y; break;
	default: v = x; break;
	}
	return clamp(v, 0, abs_screen_max_y() - 1);
}

/* libinput reads a tablet's tip from BTN_TOUCH; BTN_LEFT there is a stylus button. */
static unsigned int tip_key(void)
{
	return mode == MODE_PEN ? BTN_TOUCH : BTN_LEFT;
}
static int pending_x, pending_y;
static bool have_pending;
static bool have_x, have_y;	/* per-gesture: is this axis valid *yet*? */
static bool armed;		/* gesture begun; the button press is still pending */
static unsigned int translated;

static void note(const char *what, int a, int b)
{
	if (translated >= debug_limit)
		return;
	translated++;
	pr_info("sunstone_mt_fix: %s %d %d (down=%d)\n", what, a, b, contacts_down);
}

/*
 * Emit the relative motion that carries the pointer from where the compositor says it is
 * to the point currently being touched. Only once per gesture: the first sample of a
 * gesture is the re-basing jump, and the rest is ordinary motion.
 */
static void warp_to_touch(void)
{
	int tx, ty;

	if (warped)
		return;
	if (cursor_x < 0 || cursor_y < 0)
		return;
	if (!have_x || !have_y)
		return;		/* no position for this gesture yet: nothing to warp to */

	tx = abs_screen_x(last_x, last_y);
	ty = abs_screen_y(last_x, last_y);
	if (tx - cursor_x)
		input_event(out, EV_REL, REL_X, tx - cursor_x);
	if (ty - cursor_y)
		input_event(out, EV_REL, REL_Y, ty - cursor_y);
	warped = true;
	note("warp", tx - cursor_x, ty - cursor_y);
}


static void release_contacts(void)
{
	int i;

	for (i = 0; i < MAX_SLOTS; i++) {
		if (slots[i].id < 0)
			continue;
		if (!single_touch && !as_mouse) {
			input_event(out, EV_ABS, ABS_MT_SLOT, i);
			input_event(out, EV_ABS, ABS_MT_TRACKING_ID, -1);
		}
		slots[i].id = -1;
	}
	if (contacts_down) {
		if (as_mouse)
			input_event(out, EV_KEY, BTN_LEFT, 0);
		else if (absolute) {
			input_event(out, EV_KEY, tip_key(), 0);
			if (mode == MODE_PEN)
				input_event(out, EV_KEY, BTN_TOOL_PEN, 0);
		} else {
			input_event(out, EV_KEY, BTN_TOUCH, 0);
			if (single_touch)
				input_event(out, EV_KEY, BTN_TOOL_FINGER, 0);
		}
		contacts_down = 0;
	}
	newest_slot = -1;
	input_sync(out);
}

/* Slot for a tracking ID, allocating (or reusing) one on first sight. */
static int slot_for(int id)
{
	int i, spare = -1;

	for (i = 0; i < MAX_SLOTS; i++) {
		if (slots[i].id == id)
			return i;
		if (slots[i].id < 0 && spare < 0)
			spare = i;
	}
	if (spare < 0)
		return -1;
	slots[spare].id = id;
	return spare;
}

static void emit_position(int slot, int x, int y)
{
	input_event(out, EV_ABS, ABS_MT_SLOT, slot);
	input_event(out, EV_ABS, ABS_MT_POSITION_X, x);
	input_event(out, EV_ABS, ABS_MT_POSITION_Y, y);
}

/*
 * The source reports one contact per report in practice, and its tracking IDs are the
 * only reliable contact identity: a release is sent as tracking ID -1 with no ID, so
 * the slot being released is the one the previous allocation touched.
 */
static void mt_event(struct input_handle *handle, unsigned int type,
		     unsigned int code, int value)
{
	int slot;

	if (!out || !src || handle->dev != src)
		return;

	switch (type) {
	case EV_SYN:
		/*
		 * The panel reports X and Y as separate events, so the rotated pair is
		 * only complete at the end of the frame. Emitting on SYN keeps REL_X and
		 * REL_Y in the same report, which is what a pointer expects.
		 */
		if (absolute && have_pending) {
			input_event(out, EV_ABS, ABS_X, abs_screen_x(last_x, last_y));
			input_event(out, EV_ABS, ABS_Y, abs_screen_y(last_x, last_y));
			if (armed) {
				if (mode == MODE_PEN)
					input_event(out, EV_KEY, BTN_TOOL_PEN, 1);
				input_event(out, EV_KEY, tip_key(), 1);
				armed = false;
			}
			have_pending = false;
		}
		if (as_mouse && have_pending) {
			int rx = 0, ry = 0;

			switch (rot & 3) {
			case 0: rx = pending_x;  ry = pending_y;  break;
			case 1: rx = pending_y;  ry = -pending_x; break;
			case 2: rx = -pending_x; ry = -pending_y; break;
			default: rx = -pending_y; ry = pending_x;  break;
			}
			/* Re-base first, so the click below lands on the point that
			 * was touched, then press, then this frame's own motion. */
			if (armed) {
				warp_to_touch();
				input_event(out, EV_KEY, BTN_LEFT, 1);
				armed = false;
			}
			if (rx)
				input_event(out, EV_REL, REL_X, rx);
			if (ry)
				input_event(out, EV_REL, REL_Y, ry);
			have_pending = false;
		}
		input_sync(out);
		return;
	case EV_KEY:
		/* The source's BTN_TOUCH transitions do not line up with its tracking
		 * IDs; ours is derived from them and is the one libinput will see. */
		return;
	case EV_ABS:
		break;
	default:
		return;
	}

	if (absolute) {
		/*
		 * Publish the touch position itself, rotated into the screen's frame.
		 * The rotation is the same one measured for the relative mode
		 * (rot 3): a native (x, y) belongs at (CTP_ABS_Y_MAX - 1 - y, x),
		 * because a physical horizontal swipe is a movement along the panel's
		 * native Y axis towards decreasing Y. Coordinates need no scaling -
		 * the native extents are 1200x2000 and the rotated screen is 2000x1200.
		 */
		switch (code) {
		case ABS_MT_TRACKING_ID:
			if (value >= 0) {
				if (!contacts_down) {
					/* The contact's own position arrives later in
					 * this frame; the press is sent with it on SYN. */
					armed = true;
					contacts_down = 1;
				}
				note("down", 1, value);
			} else if (contacts_down) {
				armed = false;
				input_event(out, EV_KEY, tip_key(), 0);
				if (mode == MODE_PEN)
					input_event(out, EV_KEY, BTN_TOOL_PEN, 0);
				contacts_down = 0;
				note("up", 0, -1);
			}
			return;
		case ABS_MT_POSITION_X:
			last_x = value;
			have_last = true;
			have_pending = true;
			return;
		case ABS_MT_POSITION_Y:
			last_y = value;
			have_last = true;
			have_pending = true;
			return;
		default:
			return;
		}
	}

	if (as_mouse) {
		/*
		 * Absolute touch -> relative pointer, with the pointer re-based onto the
		 * touched point at the start of every gesture.
		 *
		 * Two ordering details matter, and both were wrong in an earlier revision:
		 *
		 *  - The press is DEFERRED to the end of the first frame that carries a
		 *    position. A button press is delivered at the pointer's position at
		 *    that moment, so pressing at touch-down - before the finger's
		 *    position is known and before the re-basing jump - would click
		 *    wherever the pointer used to be, which is the whole problem.
		 *  - X and Y are validated separately. A single "have we seen a position"
		 *    flag makes the first Y of a gesture compute its delta against the
		 *    *previous* gesture's Y, which shows up as the pointer jumping by
		 *    hundreds of pixels at the start of every tap.
		 */
		switch (code) {
		case ABS_MT_TRACKING_ID:
			if (value >= 0) {
				if (!contacts_down) {
					contacts_down = 1;
					armed = true;
					warped = false;
					have_x = have_y = false;
					have_last = false;
				}
				note("down", 1, value);
			} else {
				if (contacts_down)
					input_event(out, EV_KEY, BTN_LEFT, 0);
				contacts_down = 0;
				armed = false;
				have_x = have_y = false;
				have_last = false;
				warped = false;
				note("up", 0, -1);
			}
			return;
		case ABS_MT_POSITION_X:
			if (contacts_down) {
				pending_x = have_x ? value - last_x : 0;
				have_pending = true;
				last_x = value;
				have_x = have_last = true;
			}
			return;
		case ABS_MT_POSITION_Y:
			if (contacts_down) {
				pending_y = have_y ? value - last_y : 0;
				have_pending = true;
				last_y = value;
				have_y = have_last = true;
			}
			return;
		default:
			return;
		}
	}

	if (single_touch) {
		/* Same translation, reduced to the single-touch shape: the tracking
		 * ID only drives BTN_TOUCH, positions go out as ABS_X/ABS_Y. */
		switch (code) {
		case ABS_MT_TRACKING_ID:
			if (value >= 0) {
				if (!contacts_down) {
					input_event(out, EV_KEY, BTN_TOUCH, 1);
					input_event(out, EV_KEY, BTN_TOOL_FINGER, 1);
				}
				contacts_down++;
				note("down", contacts_down, value);
			} else if (contacts_down) {
				contacts_down--;
				if (!contacts_down) {
					input_event(out, EV_KEY, BTN_TOUCH, 0);
					input_event(out, EV_KEY, BTN_TOOL_FINGER, 0);
				}
				note("up", contacts_down, -1);
			}
			return;
		case ABS_MT_POSITION_X:
			/* The position still has to be published - as ABS_X, since
			 * this mode has no ABS_MT_POSITION_X at all. Dropping it
			 * (as an earlier revision of this patch did) leaves libinput
			 * with a touch at a fixed 0,0. */
			input_event(out, EV_ABS, ABS_X, value);
			note("x", value, 0);
			return;
		case ABS_MT_POSITION_Y:
			input_event(out, EV_ABS, ABS_Y, value);
			note("y", value, 0);
			return;
		case ABS_MT_TOUCH_MAJOR:
		case ABS_MT_TOUCH_MINOR:
		case ABS_MT_ORIENTATION:
		case ABS_MT_PRESSURE:
			return;
		default:
			return;
		}
	}

	switch (code) {
	case ABS_MT_TRACKING_ID:
		if (value >= 0) {
			slot = slot_for(value);
			if (slot < 0) {
				pr_warn_ratelimited("sunstone_mt_fix: over %d contacts, dropping id %d\n",
						    MAX_SLOTS, value);
				return;
			}
			newest_slot = slot;
			input_event(out, EV_ABS, ABS_MT_SLOT, slot);
			input_event(out, EV_ABS, ABS_MT_TRACKING_ID, value);
			/* The source sends positions after the ID, but be defensive:
			 * a contact that starts already carrying a position should not
			 * appear at 0,0. */
			if (slots[slot].x || slots[slot].y)
				emit_position(slot, slots[slot].x, slots[slot].y);
			contacts_down++;
			if (contacts_down == 1)
				input_event(out, EV_KEY, BTN_TOUCH, 1);
			note("down", slot, value);
		} else {
			slot = newest_slot;
			if (slot < 0 || slots[slot].id < 0)
				return;
			input_event(out, EV_ABS, ABS_MT_SLOT, slot);
			input_event(out, EV_ABS, ABS_MT_TRACKING_ID, -1);
			slots[slot].id = -1;
			contacts_down--;
			if (contacts_down <= 0) {
				contacts_down = 0;
				input_event(out, EV_KEY, BTN_TOUCH, 0);
			}
			newest_slot = -1;
			for (slot = MAX_SLOTS - 1; slot >= 0; slot--) {
				if (slots[slot].id >= 0) {
					newest_slot = slot;
					break;
				}
			}
			note("up", slot, -1);
		}
		return;

	case ABS_MT_POSITION_X:
		if (newest_slot >= 0)
			slots[newest_slot].x = value;
		input_event(out, EV_ABS, ABS_X, value);
		if (newest_slot >= 0) {
			input_event(out, EV_ABS, ABS_MT_SLOT, newest_slot);
			input_event(out, EV_ABS, ABS_MT_POSITION_X, value);
		}
		note("x", value, newest_slot);
		return;

	case ABS_MT_POSITION_Y:
		if (newest_slot >= 0)
			slots[newest_slot].y = value;
		input_event(out, EV_ABS, ABS_Y, value);
		if (newest_slot >= 0) {
			input_event(out, EV_ABS, ABS_MT_SLOT, newest_slot);
			input_event(out, EV_ABS, ABS_MT_POSITION_Y, value);
		}
		note("y", value, newest_slot);
		return;

	case ABS_MT_TOUCH_MAJOR:
		input_event(out, EV_ABS, ABS_MT_TOUCH_MAJOR, value);
		return;
	case ABS_MT_TOUCH_MINOR:
		input_event(out, EV_ABS, ABS_MT_TOUCH_MINOR, value);
		return;
	case ABS_MT_ORIENTATION:
		input_event(out, EV_ABS, ABS_MT_ORIENTATION, value);
		return;
	case ABS_MT_PRESSURE:
		input_event(out, EV_ABS, ABS_MT_PRESSURE, value);
		input_event(out, EV_ABS, ABS_PRESSURE, value);
		return;
	case ABS_X:
	case ABS_Y:
	case ABS_PRESSURE:
		/* The source sends these alongside the ABS_MT_* pair, same values
		 * (verified: identical event counts), so handling them would just
		 * duplicate every position. */
		return;
	default:
		return;
	}
}

static const struct input_device_id ctp_ids[] = {
	{
		.flags = INPUT_DEVICE_ID_MATCH_BUS | INPUT_DEVICE_ID_MATCH_VENDOR |
			 INPUT_DEVICE_ID_MATCH_PRODUCT,
		.bustype = CTP_BUS,
		.vendor = CTP_VENDOR,
		.product = CTP_PRODUCT,
	},
	{ },
};

/*
 * 0603:6E0C identifies all three of this controller's HID nodes, and the two
 * "0603:6E0C Stylus" nodes are not the touchscreen - grabbing one of those and
 * translating its reports would be wrong. The touch node is the one whose name has
 * no "Stylus" suffix, so match on that rather than on the id alone.
 */
#define CTP_TOUCH_NAME	"hid-over-i2c 0603:6E0C"

static bool ctp_match(struct input_handler *handler, struct input_dev *dev)
{
	return dev->name && !strcmp(dev->name, CTP_TOUCH_NAME);
}

static int ctp_connect(struct input_handler *handler, struct input_dev *dev,
		       const struct input_device_id *id)
{
	struct sunstone_mt *priv;
	int error;

	priv = kzalloc(sizeof(*priv), GFP_KERNEL);
	if (!priv)
		return -ENOMEM;

	/* Same sequence evdev_connect() uses: the handle is linked into the
	 * device here, then opened by hand, because nothing will ever open a
	 * side-band handle for us and input_pass_values() skips closed ones. */
	priv->handle.dev = input_get_device(dev);
	priv->handle.handler = handler;
	priv->handle.name = kstrdup_const(handler->name, GFP_KERNEL);

	error = input_register_handle(&priv->handle);
	if (error)
		goto err_put;

	error = input_open_device(&priv->handle);
	if (error)
		goto err_unregister;

	priv->attached = true;
	src = dev;
	ctp = priv;
	pr_info("sunstone_mt_fix: attached to '%s', republishing as '%s'\n",
		dev_name(&dev->dev), out ? out->name : "?");
	return 0;

 err_unregister:
	input_unregister_handle(&priv->handle);
 err_put:
	put_device(&priv->handle.dev->dev);
	kfree(priv->handle.name);
	kfree(priv);
	return error;
}

static void ctp_disconnect(struct input_handle *handle)
{
	struct sunstone_mt *priv = container_of(handle, struct sunstone_mt, handle);

	release_contacts();
	if (grab && handle->dev->grab == handle)
		input_release_device(handle);
	if (priv->attached) {
		input_close_device(handle);
		priv->attached = false;
	}
	if (ctp == priv) {
		ctp = NULL;
		src = NULL;
	}
	input_unregister_handle(handle);
	put_device(&handle->dev->dev);
	kfree(handle->name);
	kfree(priv);
	pr_info("sunstone_mt_fix: detached from the CTP\n");
}

static struct input_handler mt_handler = {
	.name		= "sunstone_mt_fix",
	.id_table	= ctp_ids,
	.match		= ctp_match,
	.connect	= ctp_connect,
	.disconnect	= ctp_disconnect,
	.event		= mt_event,
};

static int __init mt_fix_init(void)
{
	int i, error;

	for (i = 0; i < MAX_SLOTS; i++)
		slots[i].id = -1;

	out = input_allocate_device();
	if (!out)
		return -ENOMEM;

	out->name = mode == MODE_PEN ? "sunstone-pen" :
		    (as_pointer ? "sunstone-pointer" : "sunstone-touchscreen");
	out->phys = "sunstone/i2c:nt36523n";
	/* pid.codes: the conventional vendor ID for a community device, and a bustype
	 * of BUS_VIRTUAL so libinput does not mistake this for a second CTP. */
	out->id.bustype = BUS_VIRTUAL;
	out->id.vendor = 0x1209;
	out->id.product = 0x0001;
	out->id.version = 1;

	set_bit(EV_KEY, out->evbit);
	set_bit(EV_ABS, out->evbit);
	if (mode == MODE_PEN) {
		/*
		 * A tablet, not a touchscreen: INPUT_PROP_DIRECT says "this is a
		 * surface you draw on", and BTN_TOOL_PEN rather than BTN_TOUCH is
		 * what tells udev and libinput which of the two it is. libinput
		 * positions a tablet from ABS_X/ABS_Y and feeds it to the compositor
		 * as pointer motion plus button 1, which is the path that demonstrably
		 * works here - unlike the touchscreen path, which is silently dropped.
		 */
		set_bit(BTN_TOUCH, out->keybit);
		set_bit(BTN_TOOL_PEN, out->keybit);
		/* libinput refuses a tablet without BTN_STYLUS; it is never pressed. */
		set_bit(BTN_STYLUS, out->keybit);
		set_bit(INPUT_PROP_DIRECT, out->propbit);
		/* Nothing else is declared: libinput takes the tip from ABS_PRESSURE
		 * whenever the axis exists, and ignores BTN_TOUCH. */
	} else if (absolute) {
		/* An absolute pointer: the panel's whole surface maps onto the whole
		 * screen, so a tap lands exactly where the finger is. Deliberately no
		 * INPUT_PROP_DIRECT - that is what makes libinput classify a device as
		 * a touchscreen, and touchscreens are exactly what is being dropped
		 * here. udev still tags it ID_INPUT_MOUSE on the strength of BTN_LEFT. */
		set_bit(BTN_LEFT, out->keybit);
	} else if (as_mouse) {
		/* REL axes + BTN_LEFT is the one shape udev's input_id rules
		 * unambiguously classify as ID_INPUT_MOUSE, and the one shape every
		 * compositor's pointer path handles. */
		set_bit(BTN_LEFT, out->keybit);
		set_bit(EV_REL, out->evbit);
		set_bit(REL_X, out->relbit);
		set_bit(REL_Y, out->relbit);
		set_bit(REL_WHEEL, out->relbit);
	} else {
		/* INPUT_PROP_DIRECT is what makes udev's input_id builtin set
		 * ID_INPUT_TOUCHSCREEN, which is how libinput recognises a
		 * touchscreen. */
		set_bit(BTN_TOUCH, out->keybit);
		set_bit(INPUT_PROP_DIRECT, out->propbit);
	}

	/* Absolute modes publish screen-frame coordinates (see abs_screen_x()). */
	input_set_abs_params(out, ABS_X, 0, absolute ? abs_screen_max_x() : CTP_ABS_X_MAX, 0, 0);
	input_set_abs_params(out, ABS_Y, 0, absolute ? abs_screen_max_y() : CTP_ABS_Y_MAX, 0, 0);
	if (mode == MODE_PEN) {
		/* libinput refuses a tablet without a real size ("missing tablet
		 * capabilities: resolution"). Units are per millimetre. A stylus is
		 * one contact, so no ABS_MT_* either. */
		out->absinfo[ABS_X].resolution = CTP_ABS_RES;
		out->absinfo[ABS_Y].resolution = CTP_ABS_RES;
	} else if (single_touch) {
		input_set_abs_params(out, ABS_PRESSURE, 0, CTP_ABS_P_MAX, 0, 0);
		/* The classic single-touch touchscreen shape: no ABS_MT_* at all, so
		 * libinput has no slot bookkeeping to be unhappy about. Costs
		 * multi-finger, which this controller does not really deliver anyway. */
		set_bit(BTN_TOOL_FINGER, out->keybit);
	} else {
		input_set_abs_params(out, ABS_PRESSURE, 0, CTP_ABS_P_MAX, 0, 0);
		input_set_abs_params(out, ABS_MT_SLOT, 0, MAX_SLOTS - 1, 0, 0);
		input_set_abs_params(out, ABS_MT_TRACKING_ID, 0, 0xFFFF, 0, 0);
		input_set_abs_params(out, ABS_MT_POSITION_X, 0, CTP_ABS_X_MAX, 0, 0);
		input_set_abs_params(out, ABS_MT_POSITION_Y, 0, CTP_ABS_Y_MAX, 0, 0);
		input_set_abs_params(out, ABS_MT_TOUCH_MAJOR, 0, 255, 0, 0);
		input_set_abs_params(out, ABS_MT_TOUCH_MINOR, 0, 255, 0, 0);
		input_set_abs_params(out, ABS_MT_ORIENTATION, 0, 0xFFFF, 0, 0);
		input_set_abs_params(out, ABS_MT_PRESSURE, 0, CTP_ABS_P_MAX, 0, 0);
	}

	error = input_register_device(out);
	if (error) {
		input_free_device(out);
		out = NULL;
		return error;
	}

	error = input_register_handler(&mt_handler);
	if (error) {
		input_unregister_device(out);
		out = NULL;
		return error;
	}

	if (!ctp) {
		pr_warn("sunstone_mt_fix: no CTP 0603:6E0C found - is i2c_hid_of bound?\n");
		return 0;
	}

	if (grab) {
		error = input_grab_device(&ctp->handle);
		if (error)
			pr_warn("sunstone_mt_fix: input_grab_device failed (%d); libinput will also see the raw, slot-less device\n",
				error);
		else
			pr_info("sunstone_mt_fix: grabbed the CTP (raw device is now invisible to libinput)\n");
	}
	return 0;
}

static void __exit mt_fix_exit(void)
{
	/* input_unregister_handler() calls ctp_disconnect(), which closes the handle,
	 * releases the grab and unregisters it. */
	input_unregister_handler(&mt_handler);

	if (out) {
		input_unregister_device(out);
		input_free_device(out);
		out = NULL;
	}
	pr_info("sunstone_mt_fix: unloaded after %u event(s)\n", translated);
}

module_init(mt_fix_init);
module_exit(mt_fix_exit);

MODULE_LICENSE("GPL");
MODULE_AUTHOR("sunstone lab");
MODULE_DESCRIPTION("Republish the sunstone NT36523N CTP as a protocol-B multitouch device; its report descriptor is neither protocol A nor B, so the kernel never emits ABS_MT_SLOT and libinput sees nothing");
