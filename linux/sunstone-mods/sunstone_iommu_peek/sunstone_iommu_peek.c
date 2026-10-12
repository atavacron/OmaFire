// SPDX-License-Identifier: GPL-2.0
/*
 * Lab module: read back the MM IOMMUs' bank-0 registers (page-table base, control, fault
 * registers) while holding their power domains, to see whether the kernel's writes landed
 * (v2-AK: vdec faults with pa=0x0, as if the hardware walks a page table at PA 0).
 *
 *   insmod sunstone_iommu_peek.ko
 */
#include <linux/module.h>
#include <linux/io.h>
#include <linux/platform_device.h>
#include <linux/pm_runtime.h>

static const struct { const char *name; phys_addr_t base; } iommus[] = {
	{ "14018000.iommu", 0x14018000 },	/* vpp */
	{ "1c028000.iommu", 0x1c028000 },	/* vdo */
};

static const struct { const char *name; u32 off; } regs[] = {
	{ "PT_BASE_ADDR", 0x000 }, { "MISC_CTRL", 0x048 }, { "DCM_DIS", 0x050 },
	{ "WR_LEN_CTRL", 0x054 }, { "TBW_ID", 0x0a0 }, { "CTRL_REG", 0x110 },
	{ "IVRP_PADDR", 0x114 }, { "INT_CONTROL0", 0x120 }, { "INT_MAIN_CONTROL", 0x124 },
	{ "CPE_DONE", 0x12c }, { "FAULT_ST1", 0x134 }, { "FAULT_VA", 0x13c },
	{ "INVLD_PA", 0x140 }, { "INT_ID", 0x150 },
};

static int __init peek_init(void)
{
	int i, j;

	for (i = 0; i < ARRAY_SIZE(iommus); i++) {
		struct device *dev = bus_find_device_by_name(&platform_bus_type, NULL, iommus[i].name);
		void __iomem *b;
		int ret;

		if (!dev) {
			pr_info("iommu_peek: %s: no device\n", iommus[i].name);
			continue;
		}
		ret = pm_runtime_resume_and_get(dev);
		b = ioremap(iommus[i].base, 0x1000);
		pr_info("iommu_peek: %s (rpm get %d, usage %d):", iommus[i].name, ret,
			atomic_read(&dev->power.usage_count));
		if (b) {
			for (j = 0; j < ARRAY_SIZE(regs); j++)
				pr_cont(" %s=%#x", regs[j].name, readl_relaxed(b + regs[j].off));
			/* banks 1-4 page-table bases, in case ports were steered there */
			for (j = 1; j < 5; j++)
				pr_cont(" bank%d.PT=%#x", j, readl_relaxed(b + j * 0x1000 + 0));
			iounmap(b);
		}
		pr_cont("\n");
		if (!ret)
			pm_runtime_put(dev);
		put_device(dev);
	}
	return -EAGAIN;
}
module_init(peek_init);
MODULE_LICENSE("GPL");
MODULE_DESCRIPTION("sunstone lab: read back MM IOMMU registers");
