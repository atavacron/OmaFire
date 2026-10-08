// SPDX-License-Identifier: GPL-2.0
/*
 * sunstone_logdump - read-only snapshot of RAM log regions left by earlier boot stages.
 *
 * At load time copies LK's log_store (0x13ffc0000, 256 KiB) and the pstore carve-out
 * (0x5ec10000, 0xe0000) into vmalloc buffers and exposes them as debugfs blobs:
 *   /sys/kernel/debug/sunstone_logdump/{log_store,pstore}
 * Nothing is written to either region. Addresses are parameters so other regions can
 * be read the same way (e.g. atf-log 0x5ebfa000 0x15000).
 */
#include <linux/module.h>
#include <linux/io.h>
#include <linux/vmalloc.h>
#include <linux/debugfs.h>
#include <linux/mm.h>
#include <linux/string.h>
#include <linux/sched.h>

static unsigned long ls_addr = 0x13ffc0000UL, ls_size = 0x40000;
static unsigned long ps_addr = 0x5ec10000UL, ps_size = 0xe0000;
static unsigned long x_addr, x_size;
module_param(ls_addr, ulong, 0444);
module_param(ls_size, ulong, 0444);
module_param(ps_addr, ulong, 0444);
module_param(ps_size, ulong, 0444);
module_param(x_addr, ulong, 0444);
module_param(x_size, ulong, 0444);
/* scan=1: search linear-mapped RAM for LK's own log text and report physical hits */
static bool scan;
module_param(scan, bool, 0444);
static char *needle = "lk log_store_init start";
module_param(needle, charp, 0444);

struct region {
	const char *name;
	unsigned long *addr, *size;
	struct debugfs_blob_wrapper blob;
};

static struct region regions[] = {
	{ "log_store", &ls_addr, &ls_size },
	{ "pstore", &ps_addr, &ps_size },
	{ "extra", &x_addr, &x_size },
};

static struct dentry *dir;

static int snap(struct region *r)
{
	void *src, *dst;

	if (!*r->addr || !*r->size || *r->size > SZ_16M)
		return -EINVAL;
	src = memremap(*r->addr, *r->size, MEMREMAP_WB);
	if (!src) {
		pr_err("sunstone_logdump: %s: memremap %#lx+%#lx failed\n",
		       r->name, *r->addr, *r->size);
		return -ENOMEM;
	}
	dst = vmalloc(*r->size);
	if (!dst) {
		memunmap(src);
		return -ENOMEM;
	}
	memcpy(dst, src, *r->size);
	memunmap(src);
	r->blob.data = dst;
	r->blob.size = *r->size;
	debugfs_create_blob(r->name, 0400, dir, &r->blob);
	pr_info("sunstone_logdump: %s: %#lx bytes from %#lx\n", r->name, *r->size, *r->addr);
	return 0;
}

static void scan_ram(void)
{
	unsigned long pfn, hits = 0, pages = 0;
	size_t nl = strlen(needle);

	for (pfn = PHYS_PFN(0x40000000UL); pfn < PHYS_PFN(0x140000000UL); pfn++) {
		const char *va;
		const char *p;

		if (!pfn_valid(pfn) || !pfn_is_map_memory(pfn))
			continue;
		va = page_address(pfn_to_page(pfn));
		pages++;
		/* needle may straddle a page edge; accept the small miss, LK writes it once */
		for (p = va; p + nl <= va + PAGE_SIZE; p++) {
			p = memchr(p, needle[0], va + PAGE_SIZE - nl + 1 - p);
			if (!p)
				break;
			if (!memcmp(p, needle, nl) && hits++ < 32)
				pr_info("sunstone_logdump: hit at %#llx\n",
					(unsigned long long)PFN_PHYS(pfn) + (p - va));
		}
		if (!(pfn & 0xfff))
			cond_resched();
	}
	pr_info("sunstone_logdump: scanned %lu pages, %lu hits for \"%s\"\n", pages, hits, needle);
}

static int __init logdump_init(void)
{
	int i, ok = 0;

	if (scan)
		scan_ram();

	dir = debugfs_create_dir("sunstone_logdump", NULL);
	for (i = 0; i < ARRAY_SIZE(regions); i++)
		if (!snap(&regions[i]))
			ok++;
	if (!ok) {
		debugfs_remove_recursive(dir);
		return -ENODEV;
	}
	return 0;
}

static void __exit logdump_exit(void)
{
	int i;

	debugfs_remove_recursive(dir);
	for (i = 0; i < ARRAY_SIZE(regions); i++)
		vfree(regions[i].blob.data);
}

module_init(logdump_init);
module_exit(logdump_exit);
MODULE_DESCRIPTION("sunstone: read-only snapshot of LK log_store and pstore RAM");
MODULE_LICENSE("GPL");
