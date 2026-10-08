// SPDX-License-Identifier: GPL-2.0
/*
 * sunstone_mali_fix - give the vendor's Mali node the properties mainline panfrost expects.
 *
 * The Amazon Sunstone DT (MT8188) declares the GPU as:
 *
 *     /mali@13000000 { compatible = "mediatek,mali", "arm,mali-valhall"; ... }
 *
 * Neither string exists in the built kernel, whose CONFIG_DRM_PANFROST=y matches
 * "mediatek,mt8188-mali" / "arm,mali-valhall-jm" instead. So no driver has ever probed the node,
 * there is no /dev/dri/renderD128, EGL finds no render device, and Hyprland cannot create a
 * renderer ("CDRMRenderer(drm): no matching devices found").
 *
 * The vendor node is written for MediaTek's own GPU driver and therefore also lacks the
 * clocks/power-domains that panfrost requires. This module edits the *runtime* tree with the
 * changeset API - which, unlike a DTBO fragment, can REPLACE an existing property - using provider
 * phandles looked up by path at runtime, so nothing here depends on the live tree's phandle
 * numbering:
 *
 *     compatible          -> "mediatek,mt8188-mali", "arm,mali-valhall-jm"
 *     clocks              -> <&mfgcfg CLK_MFGCFG_BG3D=0>          (/syscon@13fbf000, mainline-compatible)
 *     power-domains       -> <&scpsys mfg2>, <mfg3>, <mfg4>      (/syscon@10006000)
 *     power-domain-names  -> "core0", "core1", "core2"
 *
 * After insmod, bind the driver (the module deliberately does not poke the bus itself):
 *
 *     echo 13000000.mali > /sys/bus/platform/drivers/panfrost/bind
 *     dmesg | grep -iE "panfrost|mali"; ls /dev/dri/
 *
 * Everything is runtime-only and reversible: rmmod reverts the tree.
 *
 * Params (no rebuild to retune):
 *   pd_base=2   index of the first GPU power domain in the scpsys provider (mainline MT8188: MFG2=2)
 *   pd_count=3  how many GPU power domains to declare
 *   dry=0       1 = log what would change, touch nothing
 */
#include <linux/module.h>
#include <linux/of.h>
#include <linux/slab.h>
#include <linux/string.h>

#define MALI_PATH   "/mali@13000000"
#define MFGCFG_PATH "/syscon@13fbf000"
#define SCPSYS_PATH "/syscon@10006000"

#define CLK_MFGCFG_BG3D 0	/* bindings/clock/mediatek,mt8188-clk.h:355 */
#define MAX_PD 8

static int pd_base = 2;		/* MT8188_POWER_DOMAIN_MFG2 */
static int pd_count = 3;	/* MFG2/MFG3/MFG4 */
static int dry;
module_param(pd_base, int, 0644);
module_param(pd_count, int, 0644);
module_param(dry, int, 0644);
MODULE_PARM_DESC(pd_base, "first GPU power-domain index in the scpsys provider (default 2)");
MODULE_PARM_DESC(pd_count, "number of GPU power domains to declare (default 3)");
MODULE_PARM_DESC(dry, "1 = log only, do not modify the live tree");

static struct of_changeset cs;
static bool applied;

/*
 * Device-tree properties are BIG-endian, and the kernel reads them with be32_to_cpu(). Writing
 * native-order u32s here produced "OF: /mali@13000000: could not find phandle -419430400" — the
 * phandle arrived byte-swapped, so every provider reference failed to resolve (and panfrost then
 * reported a power-domain parse error). Always store __be32.
 */
static struct property *mk_u32s(const char *name, const u32 *v, int n)
{
	struct property *p = kzalloc(sizeof(*p), GFP_KERNEL);
	__be32 *be;
	int i;

	if (!p)
		return NULL;
	be = kmalloc_array(n, sizeof(*be), GFP_KERNEL);
	if (!be) {
		kfree(p);
		return NULL;
	}
	for (i = 0; i < n; i++)
		be[i] = cpu_to_be32(v[i]);

	p->name = kstrdup(name, GFP_KERNEL);
	p->length = n * sizeof(*be);
	p->value = be;
	if (!p->name) {
		kfree(be);
		kfree(p);
		return NULL;
	}
	return p;
}

static struct property *mk_strs(const char *name, const char *const *s, int n)
{
	size_t len = 0;
	int i;
	struct property *p = kzalloc(sizeof(*p), GFP_KERNEL);

	if (!p)
		return NULL;
	for (i = 0; i < n; i++)
		len += strlen(s[i]) + 1;
	p->name = kstrdup(name, GFP_KERNEL);
	p->length = len;
	p->value = kzalloc(len, GFP_KERNEL);
	if (!p->name || !p->value) {
		kfree(p->name);
		kfree(p->value);
		kfree(p);
		return NULL;
	}
	for (i = 0, len = 0; i < n; i++) {
		strcpy((char *)p->value + len, s[i]);
		len += strlen(s[i]) + 1;
	}
	return p;
}

static int __init mali_fix_init(void)
{
	static const char *const compats[] = { "mediatek,mt8188-mali", "arm,mali-valhall-jm" };
	struct device_node *mali, *mfgcfg, *scpsys;
	struct property *prop;
	const char *names[MAX_PD] = { };
	u32 clocks[2], *pds;
	int i, ret = 0;

	pd_count = clamp(pd_count, 1, (int)ARRAY_SIZE(names));

	mali = of_find_node_by_path(MALI_PATH);
	if (!mali) {
		pr_err("sunstone_mali_fix: no %s in the live tree\n", MALI_PATH);
		return -ENODEV;
	}
	mfgcfg = of_find_node_by_path(MFGCFG_PATH);
	scpsys = of_find_node_by_path(SCPSYS_PATH);
	if (!mfgcfg || !scpsys) {
		pr_err("sunstone_mali_fix: providers missing (mfgcfg=%pOF scpsys=%pOF)\n",
		       mfgcfg, scpsys);
		of_node_put(mali);
		of_node_put(mfgcfg);
		of_node_put(scpsys);
		return -ENODEV;
	}

	pr_info("sunstone_mali_fix: mali=%pOF clocks=%pOF scpsys=%pOF pd_base=%d pd_count=%d dry=%d\n",
		mali, mfgcfg, scpsys, pd_base, pd_count, dry);

	clocks[0] = mfgcfg->phandle;
	clocks[1] = CLK_MFGCFG_BG3D;

	pds = kcalloc(pd_count * 2, sizeof(u32), GFP_KERNEL);
	if (!pds) {
		ret = -ENOMEM;
		goto out;
	}
	for (i = 0; i < pd_count; i++) {
		pds[i * 2] = scpsys->phandle;
		pds[i * 2 + 1] = pd_base + i;
	}

	of_changeset_init(&cs);

	prop = mk_strs("compatible", compats, ARRAY_SIZE(compats));
	if (!prop || of_changeset_update_property(&cs, mali, prop)) {
		pr_err("sunstone_mali_fix: cannot stage compatible\n");
		ret = -ENOMEM;
		goto out;
	}
	prop = mk_u32s("clocks", clocks, 2);
	if (!prop || of_changeset_update_property(&cs, mali, prop)) {
		pr_err("sunstone_mali_fix: cannot stage clocks\n");
		ret = -ENOMEM;
		goto out;
	}
	prop = mk_u32s("power-domains", pds, pd_count * 2);
	if (!prop || of_changeset_update_property(&cs, mali, prop)) {
		pr_err("sunstone_mali_fix: cannot stage power-domains\n");
		ret = -ENOMEM;
		goto out;
	}
	for (i = 0; i < pd_count; i++) {
		names[i] = kasprintf(GFP_KERNEL, "core%d", i);
		if (!names[i]) {
			ret = -ENOMEM;
			goto out;
		}
	}
	prop = mk_strs("power-domain-names", names, pd_count);
	if (!prop || of_changeset_update_property(&cs, mali, prop)) {
		pr_err("sunstone_mali_fix: cannot stage power-domain-names\n");
		ret = -ENOMEM;
		goto out;
	}

	if (dry) {
		pr_info("sunstone_mali_fix: dry run; not applying\n");
		of_changeset_destroy(&cs);
		ret = 0;
		goto out;
	}

	ret = of_changeset_apply(&cs);
	if (ret) {
		pr_err("sunstone_mali_fix: of_changeset_apply failed: %d\n", ret);
		of_changeset_destroy(&cs);
		goto out;
	}
	applied = true;
	pr_info("sunstone_mali_fix: applied -- bind it now:\n");
	pr_info("sunstone_mali_fix:   echo 13000000.mali > /sys/bus/platform/drivers/panfrost/bind\n");

out:
	for (i = 0; i < MAX_PD; i++)
		kfree(names[i]);
	kfree(pds);
	of_node_put(mali);
	of_node_put(mfgcfg);
	of_node_put(scpsys);
	return ret;
}

static void __exit mali_fix_exit(void)
{
	if (applied) {
		of_changeset_revert(&cs);
		of_changeset_destroy(&cs);
		applied = false;
		pr_info("sunstone_mali_fix: reverted\n");
	}
}

module_init(mali_fix_init);
module_exit(mali_fix_exit);
MODULE_LICENSE("GPL");
MODULE_DESCRIPTION("Give the Sunstone Mali node the compatible/clocks/power-domains mainline panfrost needs");
