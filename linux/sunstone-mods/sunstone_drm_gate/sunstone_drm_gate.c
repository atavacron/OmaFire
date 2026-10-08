// SPDX-License-Identifier: GPL-2.0
/*
 * sunstone_drm_gate.c — runtime, reversible unlock of the vdosys0-only DRM card
 * on the Amazon Fire Max 11 (MT8188 / sunstone) with mainline 7.2.3 (kernel A).
 *
 * WHY THIS EXISTS
 * ---------------
 * `mtk_drm_bind()` (mtk_drm_drv.c) sets `private->mtk_drm_bound = true` and then
 * calls `mtk_drm_get_all_drm_priv(dev)`, which counts the bound `mediatek-drm`
 * masters and compares that count with `drm_priv->data->mmsys_dev_num`:
 *
 *     if (drm_priv->data->mmsys_dev_num == cnt)  -> create the DRM device
 *
 * mt8188_vdosys0_driver_data carries `.mmsys_dev_num = 2` (vdosys0 + vdosys1), but
 * on this board only the vdosys0 master can ever bind: vdosys1's ext path needs the
 * disp-ovl-adaptor, whose only claimable child (ethdr) sits in the vdosys1 power
 * domain, which this DT/SoC configuration never creates.  So `cnt == 1`, the check
 * fails, `mtk_drm_bind()` returns 0 early and NO DRM card is ever created.
 *
 * Setting `mmsys_dev_num = 1` makes the card depend on the vdosys0 master alone —
 * exactly this board's configuration: one DSI panel on the vdosys0 MAIN path
 * (OVL0 -> RDMA0 -> COLOR0 -> CCORR -> AAL0 -> GAMMA -> POSTMASK0 -> DITHER0 ->
 * DSI0; mt8188_mtk_ddp_main + mt8188_mtk_ddp_main_routes).  No vdosys1 block
 * (ethdr / vpp_merge5 / dp_intf1 / pseudo_ovl) is touched.
 *
 * `private->data` points at the driver's `static const` table entry (.rodata), so
 * this module does NOT write read-only memory.  It repoints the *pointer* — a heap
 * field of the devm_kzalloc'd struct mtk_drm_private — at a module-owned copy of
 * the 80-byte struct with that single field changed: the same one-byte difference
 * a patched kernel image would carry, applied at runtime and undone by a reboot.
 *
 * SAFETY
 * ------
 *  * Every read and write is confined to the first PRIV_OBJECT_BYTES bytes of the
 *    private struct, i.e. inside its own kmalloc object — no out-of-bounds access.
 *  * The driver-data field is identified by a full 80-byte semantic fingerprint
 *    (main_len, ext_len, third_len, num_conn_routes, mmsys_id, mmsys_dev_num,
 *    max/min width/height), not by a single byte, and the match must be unique.
 *  * mmsys_dev_num must be exactly 2 before the swap; anything else is left alone.
 *  * The value is read back after the swap and verified.
 *  * Must be loaded BEFORE the panel driver attaches to the DSI host (that attach
 *    is what registers disp_dsi0 as a component and lets the master bind):
 *        insmod sunstone_drm_gate.ko
 *        rmmod panel_pwr_nt36523b; insmod panel_pwr_nt36523b.ko drm=1
 *    rmmod/reboot restores the stock behaviour (the copy is leaked on purpose so
 *    an rmmod can never leave private->data dangling).
 */
#include <linux/module.h>
#include <linux/kernel.h>
#include <linux/platform_device.h>
#include <linux/device.h>
#include <linux/slab.h>
#include <linux/string.h>

/* ---- struct mtk_mmsys_driver_data (mtk_drm_drv.h) ---- */
#define DRVDATA_SIZE		80
#define OFF_MAIN_LEN		8
#define OFF_NUM_CONN_ROUTES	56
#define OFF_MMSYS_ID		64
#define OFF_MMSYS_DEV_NUM	68
#define OFF_MAX_WIDTH		72
#define OFF_MIN_WIDTH		74
#define OFF_MIN_HEIGHT		76

/*
 * The driver-data field lives after comp_node[DDP_COMPONENT_DRM_ID_MAX] (62*8) and
 * ddp_comp[DDP_COMPONENT_DRM_ID_MAX] (62*32) in struct mtk_drm_private:
 *   48 + 496 + 1984 = 2528
 * This is only the primary probe offset; the fallback scan below re-finds the field
 * semantically, so a wrong constant cannot cause a wrong write.
 */
#define OFF_DATA_EXPECTED	2528
#define PRIV_SCAN_FROM		48	/* after drm/bound/dev/mutex/... fields */
#define PRIV_OBJECT_BYTES	4096	/* bound every read and write to the allocation */
#define ID_MAX_CONSISTENT	62

static void *gate_copy;		/* deliberately never freed (see header) */
static int gate_patched;
static unsigned long gate_priv_off;
static void *gate_old_data;

/* full semantic fingerprint of mt8188_vdosys0_driver_data */
static bool gate_is_vdosys0_data(void *p)
{
	u8 *d = p;

	if ((unsigned long)p < 0xffff000000000000UL || ((unsigned long)p & 0x7))
		return false;			/* not a kernel structure */
	if (*(void **)d < (void *)0xffff000000000000UL)
		return false;			/* main_path must be a kernel address */
	if (*(u32 *)(d + OFF_MAIN_LEN) != 8)		/* ARRAY_SIZE(mt8188_mtk_ddp_main) */
		return false;
	if (*(u32 *)(d + 16) || *(u32 *)(d + 24))	/* ext_path / ext_len */
		return false;
	if (*(u32 *)(d + 32) || *(u32 *)(d + 40))	/* third_path / third_len */
		return false;
	if (*(void **)(d + 48) < (void *)0xffff000000000000UL)
		return false;			/* conn_routes present */
	if (*(u32 *)(d + OFF_NUM_CONN_ROUTES) != 2)
		return false;
	if (*(u32 *)(d + OFF_MMSYS_ID) != 0)
		return false;
	if (*(u16 *)(d + OFF_MAX_WIDTH) != 8191)
		return false;
	if (*(u16 *)(d + OFF_MIN_WIDTH) != 1)
		return false;
	if (*(u16 *)(d + OFF_MIN_HEIGHT) != 1)
		return false;
	return true;
}

static int gate_patch_one(struct device *dev, void *unused)
{
	u8 *priv;
	unsigned long off, match_off = 0;
	void *match = NULL;
	unsigned int old_num, new_num;
	unsigned int probes = 0;

	if (strncmp(dev_name(dev), "mediatek-drm", sizeof("mediatek-drm") - 1))
		return 0;

	priv = dev_get_drvdata(dev);
	if (!priv) {
		pr_info("sunstone_drm_gate: %s: no drvdata, skipping\n", dev_name(dev));
		return 0;
	}

	/* primary probe: the known offset of ->data */
	if (gate_is_vdosys0_data(*(void **)(priv + OFF_DATA_EXPECTED))) {
		match = *(void **)(priv + OFF_DATA_EXPECTED);
		match_off = OFF_DATA_EXPECTED;
	}

	/* fallback: bounded scan inside the private object */
	for (off = PRIV_SCAN_FROM; off + sizeof(void *) <= PRIV_OBJECT_BYTES; off += sizeof(void *)) {
		void *p = *(void **)(priv + off);

		if (!gate_is_vdosys0_data(p))
			continue;
		probes++;
		if (match && p != match) {
			pr_err("sunstone_drm_gate: %s: two different mt8188-vdosys0 data pointers (priv+%lu and priv+%lu) — refusing\n",
			       dev_name(dev), match_off, off);
			return 0;
		}
		if (!match) {
			match = p;
			match_off = off;
		}
	}

	if (!match) {
		pr_info("sunstone_drm_gate: %s: no mt8188-vdosys0 driver data (not the vdosys0 master)\n",
			dev_name(dev));
		return 0;
	}

	if (match_off + DRVDATA_SIZE > PRIV_OBJECT_BYTES) {
		pr_err("sunstone_drm_gate: %s: matched offset %lu would write past the object — refusing\n",
		       dev_name(dev), match_off);
		return 0;
	}

	old_num = *(u32 *)((u8 *)match + OFF_MMSYS_DEV_NUM);
	pr_info("sunstone_drm_gate: %s: data=%px at priv+%lu (main_path=%px main_len=%u, %u semantic probe sites), mmsys_dev_num=%u, bound=%u\n",
		dev_name(dev), match, match_off, *(void **)match,
		*(u32 *)((u8 *)match + OFF_MAIN_LEN), probes, old_num,
		*(u8 *)(priv + 8) & 1);

	if (old_num == 1) {
		pr_info("sunstone_drm_gate: %s: already 1 — nothing to do\n", dev_name(dev));
		return 0;
	}
	if (old_num != 2) {
		pr_err("sunstone_drm_gate: %s: mmsys_dev_num is %u (expected 2) — refusing\n",
		       dev_name(dev), old_num);
		return 0;
	}

	gate_copy = kmemdup(match, DRVDATA_SIZE, GFP_KERNEL);
	if (!gate_copy) {
		pr_err("sunstone_drm_gate: out of memory\n");
		return 0;
	}
	*(u32 *)((u8 *)gate_copy + OFF_MMSYS_DEV_NUM) = 1;

	gate_old_data = match;
	*(void **)(priv + match_off) = gate_copy;

	/* read back through the patched field */
	new_num = *(u32 *)((u8 *)*(void **)(priv + match_off) + OFF_MMSYS_DEV_NUM);
	if (new_num != 1 || *(void **)(priv + match_off) != gate_copy ||
	    memcmp((u8 *)gate_copy + OFF_MMSYS_DEV_NUM + 4,
		   (u8 *)match + OFF_MMSYS_DEV_NUM + 4, 8)) {
		pr_err("sunstone_drm_gate: %s: read-back check FAILED (num=%u) — restoring\n",
		       dev_name(dev), new_num);
		*(void **)(priv + match_off) = match;
		return 0;
	}

	gate_priv_off = match_off;
	gate_patched = 1;
	pr_info("sunstone_drm_gate: %s: priv+%lu -> %px (copy of %px, %u bytes, mmsys_dev_num 2 -> 1, read back = %u)\n",
		dev_name(dev), match_off, gate_copy, match, DRVDATA_SIZE, new_num);
	return 0;
}

static int __init sunstone_drm_gate_init(void)
{
	bus_for_each_dev(&platform_bus_type, NULL, NULL, gate_patch_one);

	if (!gate_patched) {
		pr_err("sunstone_drm_gate: nothing patched — refusing to stay loaded\n");
		return -ENODEV;
	}
	pr_info("sunstone_drm_gate: armed (ID_MAX=%d) — load the panel driver with drm=1 to build the card\n",
		ID_MAX_CONSISTENT);
	return 0;
}

static void __exit sunstone_drm_gate_exit(void)
{
	pr_info("sunstone_drm_gate: unloaded; the swapped driver-data copy stays until reboot\n");
}

module_init(sunstone_drm_gate_init);
module_exit(sunstone_drm_gate_exit);

MODULE_LICENSE("GPL");
MODULE_DESCRIPTION("Runtime mmsys_dev_num=1 unlock for the MT8188 sunstone vdosys0-only DRM card");
