// SPDX-License-Identifier: GPL-2.0
/*
 * panel_pwr_nt36523b - Sunstone (MT8188) panel driver + CTP power sequence.
 *
 * Binds the vendor's panel node -- compatible "panel,nt36523b_wuxga_dsi_vdo", instantiated by
 * mtk-dsi as the mipi-dsi device 1c008000.disp_dsi0.2 -- and does two jobs:
 *
 *  1. Replays the power/reset order extracted from the vendor's own panel-nt36523b_wuxga_dsi_vdo.ko
 *     (docs/CHECKPOINT-20260914-touch-attempt3.md section 5c):
 *
 *         enable(0) -> [avdd/avee(0)] -> 1 ms -> pp1800 on -> 3-5 ms -> enable(1) -> 5 ms
 *           -> bias (i2c writes + avdd/avee) -> 12 ms
 *           -> reset pulse 1 -> 10 ms -> 0 -> 2 ms -> 1 -> 12 ms
 *
 *     The touch controller is fed by this rail: the vendor is explicit that "Touch poweron should
 *     NOT before LCM poweron", which is why replaying it is what makes hid-over-i2c 0603:6E0C
 *     enumerate at all. That half is proven and unchanged (section 5f).
 *
 *  2. Registers a drm_panel and attaches to the DSI host. With no drm_panel bound to the DSI output,
 *     mediatek-drm builds no card: no /dev/dri, sddm fails, no desktop (section 5h). This is that
 *     half.
 *
 * Nothing here is guessed panel data: the DCS init sequence comes from the vendor module's own init
 * tables, decoded by docs/lab/decode-vendor-lcm-init.py into panel_init_data.h, and the mode comes
 * from the vendor's 120-byte mode structs. The DSI transport parameters (4 lanes, RGB888, 8 bpc,
 * video+burst) are taken from upstream's panel-novatek-nt36523.c for the same-resolution single-DSI
 * module, since ours are not in the DT.
 *
 * Deliberately incremental, so a failure names the missing piece:
 *     pwr=1 drm=0   power only -- the proven touch path (section 5f)
 *     pwr=1 drm=1   + drm_panel registration + attach (the picture)
 *     seq=0|1       init variant: 0 = kd_hsd (default), 1 = tg_inx
 */
#include <linux/module.h>
#include <linux/of.h>
#include <linux/err.h>
#include <linux/delay.h>
#include <linux/gpio/consumer.h>
#include <linux/regulator/consumer.h>
#include <linux/i2c.h>
#include <drm/drm_connector.h>
#include <drm/drm_mipi_dsi.h>
#include <drm/drm_modes.h>
#include <drm/drm_panel.h>

#include "panel_init_data.h"

#define DRV_VERSION "2026-09-21.3"

static int pw_pp1800 = 1;
static int pw_enable = 1;
static int pw_bias = 1;
static int pw_ctp = 1;
static int pwr = 1;
static int drm = 1;
static int seq;
static int pw_leden = 1;
static int init_now;
module_param(pw_pp1800, int, 0644);
module_param(pw_enable, int, 0644);
module_param(pw_bias, int, 0644);
module_param(pw_ctp, int, 0644);
module_param(pwr, int, 0644);
module_param(drm, int, 0644);
module_param(seq, int, 0644);
module_param(pw_leden, int, 0644);
static int pw_bl = 1;
module_param(pw_bl, int, 0644);
module_param(init_now, int, 0644);
static int rd_dcs;
module_param(rd_dcs, int, 0644);
/* DSI transport sweep knobs -- see the transport block in panel_probe() */
static int lanes = 4;
static int fmt;		/* 0 = RGB888 */
static int clock;	/* 0 = table clock; kHz override for DSI hs_clk */
static int vdo_mode;	/* 0 = upstream's borrowed burst/non-cont/LPM */
module_param(lanes, int, 0644);
module_param(fmt, int, 0644);
module_param(clock, int, 0644);
module_param(vdo_mode, int, 0644);
MODULE_PARM_DESC(lanes, "DSI data lanes (default 4)");
MODULE_PARM_DESC(fmt, "pixel format: 0=RGB888, 1=RGB666_PACKED, 2=RGB666, 3=RGB565");
MODULE_PARM_DESC(clock, "mode clock kHz override (0=table). Vendor tg_inx pll_clk=538 *2 => 179333");
MODULE_PARM_DESC(vdo_mode,
	"0=burst+noncont+LPM (old), 1=burst+cont, 2=non-burst sync-pulse+cont, 3=non-burst sync-event+cont, 4=burst+noncont, 5=sync-pulse+noncont, 6=burst+LPM");
/* Standard DCS tail after the vendor blob: COLMOD 24bpp + full-window
 * column/page address (1200x2000). The blobs are manufacturer-page
 * register sets; they never issue DCS 0x3A/0x2A/0x2B, so a panel whose
 * reset default is not 24bpp/full-window would misinterpret every line
 * (periodic vertical bands + diagonal skew) while the framebuffer stays
 * perfect. Off by default; set dcs_tail=1 to probe. */
static int dcs_tail;
module_param(dcs_tail, int, 0644);
MODULE_PARM_DESC(dcs_tail, "append DCS tail after the blob (default 0); the MADCTL byte comes from madctl");
/* MADCTL value for the tail (-1 = skip the 0x36 write; default). Glass
 * photo 2026-09-19: content appears rotated 90° (titlebar points right),
 * so the panel scans transposed vs the framebuffer; sweep this to find
 * the un-rotated value. Standard bits: MY 0x80, MX 0x40, MV 0x20. */
static int madctl = -1;
module_param(madctl, int, 0644);
MODULE_PARM_DESC(madctl, "MADCTL 0x36 value for the tail (-1 = skip, default)");
/* WHERE that 0x36 write lands. The 2026-09-19 MADCTL sweep (0x00..0xc0) could not have
 * worked: the tail switched to the vendor page (ff 10, fb 01) before writing 0x36, and
 * inside a vendor page 0x36 is not MADCTL. This knob puts the write in the standard page.
 * MEASURED 2026-09-20 (arrow oracle): MADCTL 0x00 and 0x20 in the standard page both leave
 * the picture unchanged — the panel ignores scan-direction bits. Landscape therefore
 * cannot come from MADCTL; use the orientation= param (DRM panel-orientation property). */
static int madctl_where;
module_param(madctl_where, int, 0644);
MODULE_PARM_DESC(madctl_where,
	"0 = vendor page (after ff 10/fb 01, previous behaviour), 1 = standard page (before the page switch), 2 = after an explicit ff 00 page reset");
/* DRM "panel orientation" published from get_modes so wlroots/labwc rotate on start.
 * The panel is portrait-native 1200x2000 and ignores MADCTL MV (arrow oracle 2026-09-20);
 * a landscape desktop is a compositor transform. -1 = unset (default, portrait desktop).
 * Values match enum drm_panel_orientation: 0=normal, 1=bottom-up, 2=left-up (90 CCW),
 * 3=right-up (90 CW). Must be set before drm_dev_register (get_modes during bind is fine). */
static int orientation = -1;
module_param(orientation, int, 0644);
MODULE_PARM_DESC(orientation,
	"DRM panel orientation: -1=unset (default), 0=normal, 1=bottom-up, 2=left-up, 3=right-up");
static const char *madctl_where_name(void)
{
	switch (madctl_where) {
	case 1: return "standard page";
	case 2: return "after ff 00";
	default: return "vendor page";
	}
}
MODULE_PARM_DESC(pw_pp1800, "enable the pp1800 (VRF18) regulator (default 1)");
MODULE_PARM_DESC(pw_enable, "drive the 'enable' panel control line (default 1)");
MODULE_PARM_DESC(pw_bias, "also drive avdd/avee and program the bias IC (default 1)");
MODULE_PARM_DESC(pw_ctp, "pulse ctp-rst after power-up (default 1)");
MODULE_PARM_DESC(pwr, "run the power sequence at all (default 1)");
MODULE_PARM_DESC(drm, "register the drm_panel and attach to DSI (default 1; 0 = power only)");
MODULE_PARM_DESC(seq, "init sequence variant: 0 = kd_hsd (default), 1 = tg_inx");
/* Explicit vendor LCM variant. The Android driver picks between four LCD variants at runtime by
 * reading the panel's ID (`get_lcm_id`); mainline DCS reads never answer on this unit, so the
 * variant has to be chosen here. Default is 0 because that is the variant this panel needs: on
 * 2026-09-21 replaying variant 1 (`tg_inx`) left faint 2-4-row lines over the whole picture, and
 * switching to variant 0 removed them on the same reference pattern, where variant 1 was still
 * showing them minutes earlier. -1 restores the historical `seq` behaviour (1 -> tg_inx). */
static int variant = 0;
module_param(variant, int, 0644);
MODULE_PARM_DESC(variant,
	"vendor LCM variant: 0 = nt36523n_tg_inx (default, this panel), 1 = tg_inx, 2 = nt36523n_kd_hsd, 3 = kd_hsd, -1 = follow seq");
MODULE_PARM_DESC(pw_leden, "drive leden (backlight LED enable) high after init (default 1)");
MODULE_PARM_DESC(pw_bl, "replay the backlight chip's vendor on-settings on every enable (default 1)");
MODULE_PARM_DESC(rd_dcs, "read back the panel's DCS identity/state registers on every enable and log them (default 0)");
MODULE_PARM_DESC(init_now, "at probe time, send only the first N DCS init entries (0 = off)");

/* Vendor mode structs (decoded): u32 clock in kHz, then u16 h/v timing fields. */
static const struct drm_display_mode kd_hsd_mode = {
	.clock = 166604,
	.hdisplay = 1200, .hsync_start = 1238, .hsync_end = 1242, .htotal = 1280, .hskew = 0,
	.vdisplay = 2000, .vsync_start = 2030, .vsync_end = 2034, .vtotal = 2176, .vscan = 0,
	.width_mm = 143, .height_mm = 235,
	.type = DRM_MODE_TYPE_DRIVER | DRM_MODE_TYPE_PREFERRED,
};

/* Glass orientation still under test (MADCTL sweep live): portrait
 * 1200x2000 entry restored because the 2000x1200 stream goes dark --
 * rotation is currently probed via madctl against the portrait stream
 * that demonstrably displays. Landscape entry kept in comment. */
static const struct drm_display_mode tg_inx_mode = {
	/* vendor tg_inx (decoded). j606f porch 58/2/60+26/2/93 caused L/R jitter — reverted. */
	.clock = 168432,
	.hdisplay = 1200, .hsync_start = 1240, .hsync_end = 1248, .htotal = 1276, .hskew = 0,
	.vdisplay = 2000, .vsync_start = 2026, .vsync_end = 2027, .vtotal = 2200, .vscan = 0,
	.width_mm = 143, .height_mm = 235,
	.type = DRM_MODE_TYPE_DRIVER | DRM_MODE_TYPE_PREFERRED,
};
/* landscape (dark, kept for reference): h 2000/2026/2034/2200, v 1200/1240/1248/1276, mm 235x143 */

/* The vendor driver does NOT hardcode one LCD variant. `lcm_power_manager` (panel.dis @0x36c) picks
 * its init table through a switch on a one-byte .data variable the symbol table names `vendor_id`,
 * and `panel_get_modes` picks the matching mode struct; `get_lcm_id` fills vendor_id at runtime from
 * a DCS read of the panel's ID ("[nt36523] %s, vendor id = 0x%x"). Four tables exist:
 *
 *   idx 0 nt36523n_tg_inx   341 writes  clock 167112  h 1200/1234/1242/1266  v 2000/2030/2031/2200
 *   idx 1 tg_inx            337 writes  clock 168432  h 1200/1240/1248/1276  v 2000/2026/2027/2200
 *   idx 2 nt36523n_kd_hsd   363 writes  clock 167116  (no own mode struct; kd_hsd_mode is used)
 *   idx 3 kd_hsd            347 writes  clock 166604  h 1200/1238/1242/1280  v 2000/2030/2034/2176
 *
 * and vendor_id defaults to 0xff (-1), which lands on the same table as "not our panel" (nt36523n
 * kd_hsd). Mainline DCS *reads* never answer on this unit, so the ID check cannot be reproduced here:
 * the variant has to be chosen, and `variant=` is that choice. Default behaviour is unchanged
 * (`seq` still selects tg_inx / kd_hsd).
 */
static const struct drm_display_mode nt36523n_tg_inx_mode = {
	/* vendor `nt36523n_tg_inx_mode` (decoded): clock 167112 kHz, htotal 1266, vtotal 2200 */
	.clock = 167112,
	.hdisplay = 1200, .hsync_start = 1234, .hsync_end = 1242, .htotal = 1266, .hskew = 0,
	.vdisplay = 2000, .vsync_start = 2030, .vsync_end = 2031, .vtotal = 2200, .vscan = 0,
	.width_mm = 143, .height_mm = 235,
	.type = DRM_MODE_TYPE_DRIVER | DRM_MODE_TYPE_PREFERRED,
};

static const u8 *lcm_blob(unsigned int v);
static const u8 *lcm_len(unsigned int v);
static const u8 *lcm_delay(unsigned int v);
static unsigned int lcm_n(unsigned int v);
static const struct drm_display_mode *lcm_mode(unsigned int v);

/* Which variant is loaded; -1 = follow `seq` (0 -> kd_hsd, 1 -> tg_inx), i.e. the old behaviour. */
static unsigned int lcm_pick(void)
{
	if (variant >= 0 && variant < 4)
		return (unsigned int)variant;
	return seq == 1 ? 1 : 3;
}
static const char *lcm_name(unsigned int v)
{
	static const char *names[] = { "nt36523n_tg_inx", "tg_inx", "nt36523n_kd_hsd", "kd_hsd" };

	return names[v < 4 ? v : 3];
}
static const u8 *lcm_blob(unsigned int v)
{
	switch (v) {
	case 0: return nt36523n_tg_inx_blob;
	case 1: return tg_inx_blob;
	case 2: return nt36523n_kd_hsd_blob;
	default: return kd_hsd_blob;
	}
}
static const u8 *lcm_len(unsigned int v)
{
	switch (v) {
	case 0: return nt36523n_tg_inx_len;
	case 1: return tg_inx_len;
	case 2: return nt36523n_kd_hsd_len;
	default: return kd_hsd_len;
	}
}
static const u8 *lcm_delay(unsigned int v)
{
	switch (v) {
	case 0: return nt36523n_tg_inx_delay;
	case 1: return tg_inx_delay;
	case 2: return nt36523n_kd_hsd_delay;
	default: return kd_hsd_delay;
	}
}
static unsigned int lcm_n(unsigned int v)
{
	switch (v) {
	case 0: return NT36523N_TG_INX_N;
	case 1: return TG_INX_N;
	case 2: return NT36523N_KD_HSD_N;
	default: return KD_HSD_N;
	}
}
static const struct drm_display_mode *lcm_mode(unsigned int v)
{
	switch (v) {
	case 0: return &nt36523n_tg_inx_mode;
	case 1: return &tg_inx_mode;
	/* the vendor module has no separate nt36523n_kd_hsd mode struct, so that variant uses kd_hsd's */
	default: return &kd_hsd_mode;
	}
}

/* Per-compatible behaviour: only our SKU owns the panel hardware. */
struct sku {
	bool owns_power;
};

static const struct sku sku_ours = { .owns_power = true };
static const struct sku sku_other = { .owns_power = false };

struct panel_pwr {
	struct device *dev;
	struct mipi_dsi_device *dsi;
	struct drm_panel panel;
	const struct sku *sku;
	/* backlight on-settings have to be replayed from process context: the I2C transfers
	 * cannot sleep in the atomic commit path that calls panel_prepare() */
	struct delayed_work bl_work;

	struct regulator *pp1800;
	struct gpio_desc *enable;
	struct gpio_desc *ctp_rst;
	struct gpio_desc *avdd;
	struct gpio_desc *avee;
	struct gpio_desc *leden;

	struct i2c_client *bias;      /* lcm_bias (TPS65132) @0x3e on i2c@11282000 */
	bool powered;
};

static inline struct panel_pwr *to_panel_pwr(struct drm_panel *panel)
{
	return container_of(panel, struct panel_pwr, panel);
}

static const char *seq_name(void)
{
	return seq == 1 ? "tg_inx" : "kd_hsd";
}

/*
 * Log a line's state as the consumer sees it (logical) and as the pin really is (raw).
 * The _cansleep variants are mandatory here: these lines come from gpiolib-shared's proxy
 * chip, whose ->can_sleep is set, and the plain getters WARN_ON() for such chips
 * (drivers/gpio/gpiolib.c:3629) -- one backtrace per call, ~6 per load.
 */
static void dump_line(struct device *dev, const char *name, struct gpio_desc *g)
{
	if (!g) {
		dev_info(dev, "    %-8s --absent--\n", name);
		return;
	}
	dev_info(dev, "    %-8s logical=%d raw=%d\n", name,
		 gpiod_get_value_cansleep(g), gpiod_get_raw_value_cansleep(g));
}

static void set_line(struct device *dev, const char *name, struct gpio_desc *g, int v)
{
	if (!g) {
		dev_info(dev, "    %-8s --skip (absent) set %d\n", name, v);
		return;
	}
	gpiod_set_value_cansleep(g, v);
	dev_info(dev, "    %-8s set %d -> logical=%d raw=%d\n", name, v,
		 gpiod_get_value_cansleep(g), gpiod_get_raw_value_cansleep(g));
}

/* ---------------------------------------------------------------------------------------------
 * Bias IC (TPS65132, compatible "lcm_bias", fixed i2c address 0x3e)
 *
 * The vendor's bias_i2c.ko exports bias_on()/bias_off(), backed by bias_write_byte(), and carries
 * two {reg,val} setting tables: bias_tps65132_settings = {0x02,0x82},{0x03,0x5b} and
 * bias_sy7758_lp8556_settings. Register semantics come from mainline's own tps65132-regulator.c
 * (in this tree): 0x00 VPOS, 0x01 VNEG, 0x03 APPS/active-discharge, 0xFF control. bias_on() also
 * toggles the two panel rails (avdd/avee, gpio130/129) with 5 ms and 6-7 ms settles.
 * ------------------------------------------------------------------------------------------- */
static struct i2c_client *bias_client_get(struct device *dev)
{
	struct device_node *np;
	struct i2c_client *cli;

	np = of_find_compatible_node(NULL, NULL, "lcm_bias");
	if (!np) {
		dev_info(dev, "  bias: no lcm_bias node in the DT\n");
		return NULL;
	}
	/* The kernel already instantiates an i2c client for every child of an i2c bus node, so find
	 * that one. Creating our own fails with -EBUSY (it did: "Failed to register i2c client
	 * lcm_bias at 0x3e (-16)"), because the address is taken by the client the OF core made. */
	cli = of_find_i2c_device_by_node(np);
	of_node_put(np);
	if (!cli) {
		dev_info(dev, "  bias: the lcm_bias node has no i2c client\n");
		return NULL;
	}
	dev_info(dev, "  bias: client at 0x%02x\n", cli->addr);
	return cli;
}

static int panel_bias_on(struct panel_pwr *p)
{
	/* the vendor's own bias_tps65132_settings pairs */
	static const u8 settings[][2] = { { 0x02, 0x82 }, { 0x03, 0x5b } };
	struct device *dev = p->dev;
	unsigned int i;
	int ret, fails = 0;

	/* Enable the rails first. Writes issued while avdd/avee are still low NACK,
	 * and the chip stays at 0x00. With the rails up, 0x02=0x82 and 0x03=0x5b stick. */
	if (pw_bias) {
		set_line(dev, "avdd", p->avdd, 1);
		usleep_range(5000, 5001);
		set_line(dev, "avee", p->avee, 1);
		usleep_range(6000, 7000);
	}
	if (p->bias) {
		for (i = 0; i < ARRAY_SIZE(settings); i++) {
			ret = i2c_smbus_write_byte_data(p->bias, settings[i][0], settings[i][1]);
			dev_info(dev, "    bias reg 0x%02x <- 0x%02x: %s\n", settings[i][0],
				 settings[i][1], ret ? "FAILED" : "ok");
			if (ret)
				fails++;
		}
	}
	/* an I2C failure must not stop the picture from being attempted: the DSI side is
	 * independent, and a black screen with a card is a much better diagnostic than no card */
	return fails ? -EIO : 0;
}

static int panel_bias_off(struct panel_pwr *p)
{
	if (pw_bias) {
		set_line(p->dev, "avdd", p->avdd, 0);
		set_line(p->dev, "avee", p->avee, 0);
	}
	return 0;
}

/* ---------------------------------------------------------------------------------------------
 * Power / reset replay (the proven touch path, unchanged)
 * ------------------------------------------------------------------------------------------- */
static int panel_pwr_run(struct panel_pwr *p)
{
	struct device *dev = p->dev;
	int ret;

	dev_info(dev, "== 1. control lines low\n");
	if (pw_enable)
		set_line(dev, "enable", p->enable, 0);
	if (pw_bias) {
		set_line(dev, "avdd", p->avdd, 0);
		set_line(dev, "avee", p->avee, 0);
	}
	usleep_range(1000, 1500);

	dev_info(dev, "== 2. pp1800 on (vendor: regulator_enable(pp1800))\n");
	if (pw_pp1800) {
		if (!p->pp1800) {
			dev_err(dev, "    pp1800 unavailable -- cannot power the panel\n");
			return -ENODEV;
		}
		ret = regulator_enable(p->pp1800);
		if (ret) {
			dev_err(dev, "    Enable pp1800 fail, %d\n", ret);
			return ret;
		}
		dev_info(dev, "    pp1800 enabled (is_enabled=%d)\n",
			 regulator_is_enabled(p->pp1800));
	}
	usleep_range(3000, 5000);

	dev_info(dev, "== 3. control line high\n");
	if (pw_enable)
		set_line(dev, "enable", p->enable, 1);
	usleep_range(5000, 5001);

	dev_info(dev, "== 4. bias (vendor: bias_on())\n");
	panel_bias_on(p);
	usleep_range(12000, 12001);

	dev_info(dev, "== 5. reset pulse (vendor: 1 -> 10 ms -> 0 -> 2 ms -> 1 -> 12 ms)\n");
	if (pw_ctp && p->ctp_rst) {
		set_line(dev, "ctp-rst", p->ctp_rst, 1);
		usleep_range(10000, 10001);
		set_line(dev, "ctp-rst", p->ctp_rst, 0);
		usleep_range(2000, 2001);
		set_line(dev, "ctp-rst", p->ctp_rst, 1);
		usleep_range(12000, 12001);
	} else {
		dev_info(dev, "    skipped (pw_ctp=%d)\n", pw_ctp);
	}

	dev_info(dev, "== final state\n");
	if (p->pp1800)
		dev_info(dev, "    pp1800  is_enabled=%d\n", regulator_is_enabled(p->pp1800));
	dump_line(dev, "enable", p->enable);
	dump_line(dev, "ctp-rst", p->ctp_rst);
	dump_line(dev, "avdd", p->avdd);
	dump_line(dev, "avee", p->avee);
	dump_line(dev, "leden", p->leden);
	p->powered = true;
	return 0;
}

static void panel_pwr_off(struct panel_pwr *p)
{
	if (!p->powered)
		return;
	panel_bias_off(p);
	if (pw_ctp && p->ctp_rst)
		gpiod_set_value_cansleep(p->ctp_rst, 0);
	if (p->enable)
		gpiod_set_value_cansleep(p->enable, 0);
	if (p->pp1800)
		regulator_disable(p->pp1800);
	p->powered = false;
	dev_info(p->dev, "  panel powered down\n");
}

/* ---------------------------------------------------------------------------------------------
 * DCS init sequence
 * ------------------------------------------------------------------------------------------- */
static int panel_send_init(struct panel_pwr *p, const char *name, const u8 *blob, const u8 *lens,
			   const u8 *delays, unsigned int n)
{
	struct device *dev = p->dev;
	unsigned int i, off = 0;
	int ret, fails = 0, first_err = 0, settled = 0, retried = 0;

	for (i = 0; i < n; i++) {
		u8 cmd;
		int attempt;

		if (lens[i] == 0 || lens[i] > KD_HSD_BYTES) {
			dev_err(dev, "  init: entry %u has a bogus length %u\n", i, lens[i]);
			return -EINVAL;
		}
		cmd = blob[off];
		/* The first write after a cold power-on can time out (-ETIME) while the link comes up.
		 * Skipping it is fatal when it is a 0xff page select: every later write then lands in
		 * the wrong page and the panel stays black with the backlight on. */
		for (attempt = 0; attempt < 3; attempt++) {
			ret = mipi_dsi_dcs_write(p->dsi, cmd, &blob[off + 1], lens[i] - 1);
			if (ret >= 0)
				break;
			retried++;
			msleep(20);
		}
		if (ret < 0) {
			fails++;
			if (fails == 1)
				first_err = ret;
			if (fails <= 3)
				dev_err(dev, "  init: write %u (cmd 0x%02x, %u bytes) failed: %d\n",
					i, blob[off], lens[i], ret);
			/* Fail fast. Measured on this hardware with the DSI pipeline down: 349
			 * rejected writes took 179 s, i.e. ~0.5 s each. Grinding through the rest
			 * of the sequence after several consecutive failures buys nothing and
			 * stalls the modeset (or a probe). */
			if (fails >= 5) {
				dev_err(dev, "  init: %u consecutive failures, aborting at entry %u/%u\n",
					fails, i, n);
				break;
			}
		} else {
			fails = 0;
		}
		off += lens[i];
		/* The vendor's table interleaves msleep() entries (type 1) with the writes: tg_inx has
		 * 100 ms after SLEEP OUT (0x11) and 5 ms after DISPLAY ON (0x29). A first pass decoded
		 * those two as writes, so the panel got no settling time and was sent the delay bytes as
		 * bogus DCS commands (0x64, 0x05) instead. MIPI requires >= 5 ms after 0x11. */
		if (!ret && delays[i]) {
			msleep(delays[i]);
			settled += delays[i];
		}
	}
	dev_info(dev, "  init %s: %u writes (%u bytes), %u failed, %d retried, %d ms settle\n",
		 name, n, off, fails, retried, settled);
	return fails ? first_err : 0;
}

/* ---------------------------------------------------------------------------------------------
 * drm_panel
 * --------------------------------------------------------------------------------------------- */
/* --------------------------------------------------------------------- backlight chip
 * The LED string is powered by an I2C controller (lp8556@0x2c on this unit; mp3314/sy7758
 * belong to the other SKUs). Its registers do NOT survive a panel power cycle: measured,
 * reg 0x01 read back 0 after the panel was disabled and re-enabled, so leden (gpio-144) was
 * high while the backlight stayed dark. The vendor's bled_on_settings are therefore replayed
 * on every enable instead of once at module load. Values from backlight_i2c.ko .data @0x150. */
static const u8 bl_on[][2] = {
	{ 0x01, 0x80 }, { 0x16, 0x0f }, { 0xa0, 0x13 },
	{ 0xa1, 0x5e }, { 0xa2, 0x28 }, { 0xa9, 0x80 },
};

static void panel_bl_on(struct panel_pwr *p)
{
	struct device_node *np;
	struct i2c_client *cli;
	int i, wrote = 0, failed = 0;

	np = of_find_compatible_node(NULL, NULL, "lp8556");
	if (!np) {
		dev_info(p->dev, "    backlight: no lp8556 node in the DT\n");
		return;
	}
	cli = of_find_i2c_device_by_node(np);
	of_node_put(np);
	if (!cli) {
		dev_info(p->dev, "    backlight: lp8556 node has no i2c client\n");
		return;
	}
	for (i = 0; i < ARRAY_SIZE(bl_on); i++) {
		int rc = i2c_smbus_write_byte_data(cli, bl_on[i][0], bl_on[i][1]);

		if (rc < 0)
			failed++;
		else
			wrote++;
	}
	dev_info(p->dev, "    backlight: lp8556 %d wrote, %d failed\n", wrote, failed);
}

/* Panel identity / state read-back. mipi_dsi_dcs_read() sleeps inside the DSI host's
 * transfer path (wait_event on CMD_DONE/LPRX_RD_RDY), so it can only run from process
 * context -- the same work item that replays the backlight. Purpose: settle from the
 * machine, not from the glass, whether the panel answers on the link and WHICH panel it
 * is -- 0x04 returns ID1..ID3, 0x0a returns the power mode (0x0c = normal, 0x08 = sleep),
 * 0x0b self-diagnostic, 0x0c..0x0f signal/self-test/error registers. */
static const u8 rd_regs[] = { 0x04, 0x0a, 0x0b, 0x0c, 0x0d, 0x0e, 0x0f, 0x05, 0x06, 0x07, 0x08, 0x09 };

static void panel_dcs_read_all(struct panel_pwr *p)
{
	u8 buf[8];
	int i, n;

	for (i = 0; i < ARRAY_SIZE(rd_regs); i++) {
		memset(buf, 0, sizeof(buf));
		n = mipi_dsi_dcs_read(p->dsi, rd_regs[i], buf, sizeof(buf));
		if (n < 0)
			dev_info(p->dev, "  dcsread 0x%02x: err %d\n", rd_regs[i], n);
		else
			dev_info(p->dev, "  dcsread 0x%02x: %d bytes %*ph\n",
				 rd_regs[i], n, n, buf);
	}
}

/* Runs in process context, so the I2C transfers above may sleep. The same writes issued
 * directly from panel_prepare() fail (measured: "0 wrote, 6 failed") because the DRM commit
 * path is atomic -- which is also why they succeed from a plain standalone module. */
static void panel_bl_work(struct work_struct *work)
{
	struct panel_pwr *p = container_of(work, struct panel_pwr, bl_work.work);

	dev_info(p->dev, "    backlight: work ran (pw_bl=%d)\n", pw_bl);
	if (pw_bl)
		panel_bl_on(p);
	if (rd_dcs)
		panel_dcs_read_all(p);
}

/* The module can be reloaded at any moment, so a pending work item must never outlive it. */
static void panel_bl_work_cancel(void *data)
{
	struct panel_pwr *p = data;

	cancel_delayed_work_sync(&p->bl_work);
}

/* One place for the 0x36 write so madctl_where can move it between DCS pages. */
static int panel_tail_madctl(struct panel_pwr *p)
{
	u8 v = madctl & 0xff;
	int tr = mipi_dsi_dcs_write(p->dsi, 0x36, &v, 1);

	dev_info(p->dev, "  dcs_tail: MADCTL 0x%02x (%s) -> %d\n", v, madctl_where_name(), tr);
	return tr;
}

static int panel_prepare(struct drm_panel *panel)
{
	struct panel_pwr *p = to_panel_pwr(panel);
	int ret;

	dev_info(p->dev, "prepare: %s, seq=%s variant=%s(%u)\n", drm ? "drm" : "no-drm", seq_name(),
		 lcm_name(lcm_pick()), lcm_pick());
	if (pwr && p->sku->owns_power) {
		ret = panel_pwr_run(p);
		if (ret)
			return ret;
	}
	/* The vendor's four LCD variants (see lcm_pick()); `seq` stays as an alias for the historical
	 * two-variant behaviour so older command lines keep working. */
	{
		unsigned int v = lcm_pick();

		ret = panel_send_init(p, lcm_name(v), lcm_blob(v), lcm_len(v), lcm_delay(v), lcm_n(v));
	}
	if (dcs_tail) {
	/* Tail values track the portrait stream under test. */
		static const u8 pg_ff[] = { 0x10 };
		static const u8 pg_fb[] = { 0x01 };
		static const u8 pg_std[] = { 0x00 };
		static const u8 colmod[] = { 0x77 };
		static const u8 col[] = { 0x00, 0x00, 0x04, 0xAF };
		static const u8 page[] = { 0x00, 0x00, 0x07, 0xCF };
		int tr;

		/* madctl_where=1: the standard page is the one we are in before the switch below. */
		if (madctl >= 0 && madctl_where == 1)
			panel_tail_madctl(p);

		tr = mipi_dsi_dcs_write(p->dsi, 0xff, pg_ff, sizeof(pg_ff));
		dev_info(p->dev, "  dcs_tail: page ff 10 -> %d\n", tr);
		tr = mipi_dsi_dcs_write(p->dsi, 0xfb, pg_fb, sizeof(pg_fb));
		dev_info(p->dev, "  dcs_tail: page fb 01 -> %d\n", tr);
		if (madctl >= 0 && madctl_where == 2) {
			/* leave the vendor page, write MADCTL in the standard page, come back so the
			 * rest of the tail lands in the same page as before. */
			tr = mipi_dsi_dcs_write(p->dsi, 0xff, pg_std, sizeof(pg_std));
			dev_info(p->dev, "  dcs_tail: page ff 00 -> %d\n", tr);
			panel_tail_madctl(p);
			tr = mipi_dsi_dcs_write(p->dsi, 0xff, pg_ff, sizeof(pg_ff));
			dev_info(p->dev, "  dcs_tail: re-enter ff 10 -> %d\n", tr);
			tr = mipi_dsi_dcs_write(p->dsi, 0xfb, pg_fb, sizeof(pg_fb));
			dev_info(p->dev, "  dcs_tail: re-enter fb 01 -> %d\n", tr);
		} else if (madctl >= 0 && madctl_where == 0) {
			panel_tail_madctl(p);
		}
		tr = mipi_dsi_dcs_write(p->dsi, 0x3a, colmod, sizeof(colmod));
		dev_info(p->dev, "  dcs_tail: COLMOD 0x77 -> %d\n", tr);
		tr = mipi_dsi_dcs_write(p->dsi, 0x2a, col, sizeof(col));
		dev_info(p->dev, "  dcs_tail: 2A full-width -> %d\n", tr);
		tr = mipi_dsi_dcs_write(p->dsi, 0x2b, page, sizeof(page));
		dev_info(p->dev, "  dcs_tail: 2B full-height -> %d\n", tr);
	}

	/* LED enable last, so the backlight cannot flash before the panel has been initialised.
	 * NOT gated on owns_power: drm attaches the connector to the FIRST panel device that
	 * attached to the DSI host (measured: 1c008000.disp_dsi0.0 -> the ft8205 SKU node),
	 * so this node's prepare is the one that runs and it must still raise the shared
	 * leden line -- otherwise gpio-144 stays low and the backlight never lights. */
	if (pw_leden) {
		usleep_range(10000, 10001);
		set_line(p->dev, "leden", p->leden, 1);
	}

	/* The backlight chip's registers do not survive a panel power cycle (measured: reg 0x01
	 * came back 0 after a disable/enable while leden stayed high and the screen stayed dark),
	 * so the vendor's on-settings are replayed on EVERY enable. Deferred to a work item,
	 * because the I2C transfers cannot sleep in this atomic commit path. */
	/* mod_delayed_work(), not schedule_delayed_work(): prepare() runs twice in quick
	 * succession (the fbdev init commit, then the first client modeset) and queueing an
	 * already-pending delayed work trips WARN_ON in __queue_delayed_work (workqueue.c:2559). */
	if (p->sku->owns_power)
		mod_delayed_work(system_wq, &p->bl_work, msecs_to_jiffies(120));
	/* loud, but not fatal to the card: a panel that answers DSI with errors is still a card the
	 * desktop can probe, and the failure list above is the diagnostic */
	return ret;
}

static int panel_enable(struct drm_panel *panel)
{
	dev_info(to_panel_pwr(panel)->dev, "enable (display already on from the init tail)\n");
	return 0;
}

static int panel_disable(struct drm_panel *panel)
{
	struct panel_pwr *p = to_panel_pwr(panel);

	dev_info(p->dev, "disable: display off\n");
	return mipi_dsi_dcs_set_display_off(p->dsi);
}

static int panel_unprepare(struct drm_panel *panel)
{
	struct panel_pwr *p = to_panel_pwr(panel);

	dev_info(p->dev, "unprepare: sleep in\n");
	mipi_dsi_dcs_enter_sleep_mode(p->dsi);
	panel_pwr_off(p);
	return 0;
}

static int panel_get_modes(struct drm_panel *panel, struct drm_connector *connector)
{
	struct panel_pwr *p = to_panel_pwr(panel);
	const struct drm_display_mode *m = lcm_mode(lcm_pick());
	struct drm_display_mode *mode = drm_mode_duplicate(connector->dev, m);
	int or;

	if (!mode)
		return 0;
	if (clock > 0)
		mode->clock = clock;
	drm_mode_set_name(mode);
	drm_mode_probed_add(connector, mode);
	connector->display_info.width_mm = m->width_mm;
	connector->display_info.height_mm = m->height_mm;
	if (orientation >= DRM_MODE_PANEL_ORIENTATION_NORMAL &&
	    orientation <= DRM_MODE_PANEL_ORIENTATION_RIGHT_UP) {
		or = drm_connector_set_panel_orientation(connector, orientation);
		dev_info(p->dev, "panel orientation %d -> %d\n", orientation, or);
	}
	return 1;
}

static enum drm_panel_orientation panel_get_orientation(struct drm_panel *panel)
{
	if (orientation >= DRM_MODE_PANEL_ORIENTATION_NORMAL &&
	    orientation <= DRM_MODE_PANEL_ORIENTATION_RIGHT_UP)
		return orientation;
	return DRM_MODE_PANEL_ORIENTATION_UNKNOWN;
}

static const struct drm_panel_funcs panel_funcs = {
	.prepare = panel_prepare,
	.enable = panel_enable,
	.disable = panel_disable,
	.unprepare = panel_unprepare,
	.get_modes = panel_get_modes,
	.get_orientation = panel_get_orientation,
};

/* ---------------------------------------------------------------------------------------------
 * probe / remove
 * --------------------------------------------------------------------------------------------- */
static struct gpio_desc *opt_line(struct device *dev, const char *name, int flags)
{
	struct gpio_desc *g = devm_gpiod_get_optional(dev, name, flags);

	if (IS_ERR(g)) {
		dev_info(dev, "  %-8s request failed: %ld\n", name, PTR_ERR(g));
		return NULL;
	}
	dev_info(dev, "  %-8s %s\n", name, g ? "acquired" : "--absent--");
	return g;
}

static int panel_pwr_probe(struct mipi_dsi_device *dsi)
{
	struct device *dev = &dsi->dev;
	struct panel_pwr *p;
	int ret;

	dev_info(dev, "panel_pwr_nt36523b %s: probe (%s)\n", DRV_VERSION, dev_name(dev));
	/* This kernel's DRM API differs from the older shape: devm_drm_panel_alloc() sizes,
	 * allocates *and* initialises the embedded drm_panel in one step (there is no
	 * drm_panel_init() any more, and drm_panel_add() returns void). Same idiom as upstream's
	 * panel-novatek-nt36523.c, which builds against this tree. */
	p = devm_drm_panel_alloc(dev, struct panel_pwr, panel, &panel_funcs,
				 DRM_MODE_CONNECTOR_DSI);
	if (IS_ERR(p))
		return PTR_ERR(p);
	p->dev = dev;
	p->dsi = dsi;
	p->sku = of_device_get_match_data(dev);
	if (!p->sku)
		p->sku = &sku_ours;   /* unknown match data: keep the proven behaviour */

	/* Before the not-our-SKU exit: drm can bind that node, and its prepare() queues bl_work. */
	INIT_DELAYED_WORK(&p->bl_work, panel_bl_work);
	if (devm_add_action_or_reset(dev, panel_bl_work_cancel, p))
		return -ENOMEM;

	if (!p->sku->owns_power) {
		dev_info(dev, "  not our SKU: binding only so the DSI host's graph resolves\n");
		goto attach;
	}

	p->pp1800 = devm_regulator_get_optional(dev, "pp1800");
	if (IS_ERR(p->pp1800)) {
		dev_info(dev, "  %-8s not available: %ld\n", "pp1800", PTR_ERR(p->pp1800));
		p->pp1800 = NULL;
	} else {
		dev_info(dev, "  %-8s acquired\n", "pp1800");
	}

	p->enable = opt_line(dev, "enable", GPIOD_OUT_LOW);
	p->ctp_rst = opt_line(dev, "ctp-rst", GPIOD_OUT_LOW);
	p->avdd = opt_line(dev, "avdd", GPIOD_OUT_LOW);
	p->avee = opt_line(dev, "avee", GPIOD_OUT_LOW);
	p->leden = opt_line(dev, "leden", GPIOD_OUT_LOW);

	p->bias = bias_client_get(dev);
	dev_set_drvdata(dev, p);

	dev_info(dev, "  params: pwr=%d drm=%d pp1800=%d enable=%d bias=%d ctp=%d seq=%d\n",
		 pwr, drm, pw_pp1800, pw_enable, pw_bias, pw_ctp, seq);

	if (pwr && p->sku->owns_power) {
		ret = panel_pwr_run(p);
		if (ret)
			return ret;
	}

	/* The DRM connector attaches to whichever panel node attached to the DSI host FIRST
	 * (measured: 1c008000.disp_dsi0.0 -- a SKU node whose DT entry has no leden line at all,
	 * so its prepare cannot raise it, and gpio-144 stayed low / the backlight stayed dark).
	 * The shared LED-enable line can therefore only be driven from the node that declares
	 * it: this one. */
	if (pw_leden && p->leden) {
		usleep_range(10000, 10001);
		set_line(dev, "leden", p->leden, 1);
	}

	/* Probe is process context, so the backlight replay works from here (it cannot from the
	 * atomic prepare path -- measured "0 wrote, 6 failed" there vs 6/0 from a standalone
	 * module). Scheduled, not called, so the chip is configured after the panel is up. */
	schedule_delayed_work(&p->bl_work, msecs_to_jiffies(150));

	/* Diagnostic knob, in the same spirit as the other params: exercise the real DCS init path
	 * at probe time so it can be proven before any card exists. Without this, panel_prepare()
	 * only runs on the first modeset and the write path stays unverified (and a NACKing panel
	 * would then be discovered later, mixed in with whatever else a modeset does). */
	if (init_now > 0 && p->sku->owns_power) {
		unsigned int lim;

		dev_info(dev, "init_now=%d: sending only the first %d DCS entries\n", init_now, init_now);
		{
			unsigned int v = lcm_pick();

			lim = init_now < lcm_n(v) ? (unsigned int)init_now : lcm_n(v);
			panel_send_init(p, lcm_name(v), lcm_blob(v), lcm_len(v), lcm_delay(v), lim);
		}
	}

attach:
	if (!drm) {
		dev_info(dev, "drm=0: power only; retrigger the touch probe from userspace\n");
		return 0;
	}

	/* Transport parameters. These were previously borrowed wholesale from upstream's
	 * same-resolution single-DSI nt36523 module because our DT does not carry them -- but
	 * they are *this panel's* wiring, and the vendor's own params struct
	 * (ext_kd_hsd_params in panel.ko) starts with pll_clk = 533, i.e. a bursty
	 * ~1066 Mbps/lane link, not the ~1000 that mode_clock*24/4 implies. A wrong transport
	 * config looks exactly like what we see on the glass: colour-shifted and streaky.
	 * So make it sweepable at load time instead of rebuilt each time. */
	dsi->lanes = lanes;
	switch (fmt) {
	case 1:  dsi->format = MIPI_DSI_FMT_RGB666_PACKED; break;
	case 2:  dsi->format = MIPI_DSI_FMT_RGB666; break;
	case 3:  dsi->format = MIPI_DSI_FMT_RGB565; break;
	default: dsi->format = MIPI_DSI_FMT_RGB888; break;
	}
	switch (vdo_mode) {
	case 1:		/* burst, continuous clock */
		dsi->mode_flags = MIPI_DSI_MODE_VIDEO | MIPI_DSI_MODE_VIDEO_BURST;
		break;
	case 2:		/* non-burst, sync pulse, continuous clock */
		dsi->mode_flags = MIPI_DSI_MODE_VIDEO | MIPI_DSI_MODE_VIDEO_SYNC_PULSE;
		break;
	case 3:		/* non-burst, sync event, continuous clock */
		dsi->mode_flags = MIPI_DSI_MODE_VIDEO;
		break;
	case 4:		/* burst + non-continuous clock, no LPM */
		dsi->mode_flags = MIPI_DSI_MODE_VIDEO | MIPI_DSI_MODE_VIDEO_BURST |
				  MIPI_DSI_CLOCK_NON_CONTINUOUS;
		break;
	case 5:		/* non-burst sync pulse + non-continuous clock */
		dsi->mode_flags = MIPI_DSI_MODE_VIDEO | MIPI_DSI_MODE_VIDEO_SYNC_PULSE |
				  MIPI_DSI_CLOCK_NON_CONTINUOUS;
		break;
	case 6:		/* burst + LPM (latest upstream nt36523 style), continuous clock */
		dsi->mode_flags = MIPI_DSI_MODE_VIDEO | MIPI_DSI_MODE_VIDEO_BURST |
				  MIPI_DSI_MODE_LPM;
		break;
	default:	/* 0: what upstream's module used (previous behaviour) */
		dsi->mode_flags = MIPI_DSI_MODE_VIDEO | MIPI_DSI_MODE_VIDEO_BURST |
				  MIPI_DSI_CLOCK_NON_CONTINUOUS | MIPI_DSI_MODE_LPM;
		break;
	}
	dev_info(dev, "  transport: lanes=%d fmt=%d vdo_mode=%d clock=%d flags=0x%lx\n",
		 dsi->lanes, fmt, vdo_mode, clock ? clock : (seq == 1 ? 168432 : 166604),
		 dsi->mode_flags);

	p->panel.prepare_prev_first = true;

	/* the panel has no backlight phandle in the DT (it has leden-gpios instead), so this is
	 * expected to fail; we drive the LED enable ourselves below */
	ret = drm_panel_of_backlight(&p->panel);
	if (ret)
		dev_info(dev, "  no backlight node (%d) -- leden is driven directly\n", ret);

	/* devm_drm_panel_add(), not drm_panel_add(): the panel is devm-allocated, and hand-managing
	 * the registry had a lifetime hole — a panel could stay on DRM's global list after its
	 * memory was freed, which made the next load's of_drm_find_panel() (reached through
	 * mtk_dsi_host_attach) walk a freed entry and oops. The devres variant removes it at the
	 * right moment, before the allocation goes away. */
	ret = devm_drm_panel_add(dev, &p->panel);
	if (ret) {
		dev_err(dev, "devm_drm_panel_add failed: %d\n", ret);
		return ret;
	}
	ret = devm_mipi_dsi_attach(dev, dsi);
	if (ret) {
		dev_err(dev, "mipi_dsi_attach failed: %d\n", ret);
		/* Do NOT fail the probe: a failing probe tears the devres down and drops the panel
		 * rail, which takes the touch controller with it (that is exactly what happened on
		 * the first attempt -- power bounced and i2c_hid_of started reporting incomplete
		 * reports). Staying bound with the panel powered keeps touch alive while the DRM
		 * side is worked on. The panel is left registered; devres removes it on unload. */
		dev_err(dev, "  keeping the panel powered so touch survives; no card this attempt\n");
		return 0;
	}
	dev_info(dev, "attached to %s -- mediatek-drm should now build a card\n", dev_name(dev));
	return 0;
}

static void panel_pwr_remove(struct mipi_dsi_device *dsi)
{
	struct device *dev = &dsi->dev;
	struct panel_pwr *p = dev_get_drvdata(dev);

	dev_info(dev, "panel_pwr_nt36523b: remove\n");
	if (!p)
		return;
	/* no drm_panel_remove() here: devm_drm_panel_add() registered a devres action that removes it
	 * at the right point in the teardown, before the panel's memory is freed */
	if (p->bias)
		put_device(&p->bias->dev);
	/*
	 * Always power down. The regulator is devm-managed, so it *will* be put when we unbind, and
	 * the core warns if it is still enabled ("Docs say you must disable before calling
	 * regulator_put()", core.c:2674). The old pw_hold "leave it powered" idea could not work
	 * anyway: putting VRF18 drops the rail no matter what we do to the control lines.
	 */
	panel_pwr_off(p);
}

static const struct of_device_id panel_pwr_of_match[] = {
	/* Our SKU: this is the node whose hardware we drive. */
	{ .compatible = "panel,nt36523b_wuxga_dsi_vdo", .data = &sku_ours },
	/*
	 * The other two SKUs the DT declares as status=okay. They must have a driver or the DSI
	 * host can never attach: mtk_dsi_host_attach() (drivers/gpu/drm/mediatek/mtk_dsi.c:998)
	 * resolves its next bridge from the host's port 1 and returns -EPROBE_DEFER when that
	 * endpoint's node has no driver -- which is exactly the "-517" we hit. These bind without
	 * touching any hardware (no gpios, no regulators, no power sequence): the panel physically
	 * present is ours, and driving their resources would just contend for the same shared lines.
	 */
	{ .compatible = "panel,ft8205_wuxga_dsi_vdo", .data = &sku_other },
	{ .compatible = "panel,ili9882t_wuxga_dsi_vdo", .data = &sku_other },
	{}
};
MODULE_DEVICE_TABLE(of, panel_pwr_of_match);

static struct mipi_dsi_driver panel_pwr_dsi_driver = {
	.probe = panel_pwr_probe,
	.remove = panel_pwr_remove,
	.driver = {
		.name = "panel_pwr_nt36523b",
		.of_match_table = panel_pwr_of_match,
	},
};
module_mipi_dsi_driver(panel_pwr_dsi_driver);

MODULE_AUTHOR("sunstone bring-up");
MODULE_DESCRIPTION("MT8188 sunstone panel driver (NT36523B SKU): power replay + drm_panel");
MODULE_LICENSE("GPL v2");
MODULE_VERSION(DRV_VERSION);
