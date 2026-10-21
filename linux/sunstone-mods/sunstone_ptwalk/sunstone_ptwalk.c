// SPDX-License-Identifier: GPL-2.0
/*
 * Lab module: walk the MM IOMMU page table from the CPU side for one IOVA, the way the
 * hardware would (ARM v7s short descriptors with MediaTek's 34-bit extension), and print
 * the L1 descriptor, the L2 table address and the L2 PTE. ptbase is the raw value of
 * REG_MMU_PT_BASE_ADDR (bits 2:0 = PA[34:32]).
 *
 *   insmod sunstone_ptwalk.ko ptbase=0x34b0001 iova=0x1fb7fd000
 */
#include <linux/module.h>
#include <linux/io.h>

static unsigned long ptbase;
module_param(ptbase, ulong, 0444);
static unsigned long iova;
module_param(iova, ulong, 0444);
static int scan;
module_param(scan, int, 0444);
MODULE_PARM_DESC(scan, "1: also report the contiguous mapped extent around iova (within its 1 MB L1 window and the neighbours)");

static u32 l2pte(u32 *l1, phys_addr_t *l2cache, u32 **l2map, unsigned long va)
{
	u32 l1d = l1[va >> 20];
	phys_addr_t l2pa;

	if ((l1d & 3) != 1)
		return 0;
	l2pa = (l1d & 0xfffffc00) | ((u64)!!(l1d & BIT(9)) << 32) | ((u64)!!(l1d & BIT(4)) << 33) |
	       ((u64)!!(l1d & BIT(5)) << 34);
	if (*l2cache != l2pa) {
		if (*l2map)
			memunmap(*l2map);
		*l2map = memremap(l2pa, 1024, MEMREMAP_WB);
		*l2cache = l2pa;
	}
	return *l2map ? (*l2map)[(va >> 12) & 0xff] : 0;
}

static int __init walk_init(void)
{
	phys_addr_t l1pa = (ptbase & ~0x7fUL) | ((u64)(ptbase & 0x7) << 32);
	u32 *l1, l1d, *l2, l2d;
	phys_addr_t l2pa, pa;
	unsigned int idx1 = iova >> 20;		/* 34-bit IOVA: up to 16384 L1 entries */
	unsigned int idx2 = (iova >> 12) & 0xff;

	l1 = memremap(l1pa, 16384 * 4, MEMREMAP_WB);
	if (!l1)
		return -ENOMEM;
	l1d = l1[idx1];
	if (scan) {
		phys_addr_t l2c = 0; u32 *l2m = NULL; unsigned long lo = iova, hi = iova;
		/* find the mapped run just below iova (the buffer the master overran) */
		while (lo > 0x1000 && !(l2pte(l1, &l2c, &l2m, lo - 0x1000) & 3))
			lo -= 0x1000;	/* skip the unmapped gap first */
		hi = lo;
		while (lo > 0x1000 && (l2pte(l1, &l2c, &l2m, lo - 0x1000) & 3))
			lo -= 0x1000;
		pr_info("ptwalk: mapped run below iova: [%#lx, %#lx) = %lu KB; gap to iova %lu KB\n",
			lo, hi, (hi - lo) >> 10, (iova - hi) >> 10);
		if (l2m)
			memunmap(l2m);
	}
	/* MTK ext: L1 table descriptor bits 1:0 = 01, L2 base = [31:10], PA[32..34] in bits 9,4,5 */
	l2pa = (l1d & 0xfffffc00) | ((u64)!!(l1d & BIT(9)) << 32) | ((u64)!!(l1d & BIT(4)) << 33) |
	       ((u64)!!(l1d & BIT(5)) << 34);
	pr_info("ptwalk: L1 @%pa idx %u desc %#x -> type %u, L2 table PA %pa\n",
		&l1pa, idx1, l1d, l1d & 3, &l2pa);
	memunmap(l1);
	if ((l1d & 3) != 1)
		return -EAGAIN;
	l2 = memremap(l2pa, 1024, MEMREMAP_WB);
	if (!l2)
		return -ENOMEM;
	l2d = l2[idx2];
	pa = (l2d & 0xfffff000) | ((u64)!!(l2d & BIT(9)) << 32) | ((u64)!!(l2d & BIT(4)) << 33) |
	     ((u64)!!(l2d & BIT(5)) << 34);
	pr_info("ptwalk: L2 idx %u pte %#x -> type %u, PA %pa\n", idx2, l2d, l2d & 3, &pa);
	memunmap(l2);
	return -EAGAIN;
}
module_init(walk_init);
MODULE_LICENSE("GPL");
MODULE_DESCRIPTION("sunstone lab: CPU-side walk of the MTK IOMMU page table");
