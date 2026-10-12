// SPDX-License-Identifier: GPL-2.0
/*
 * Lab module: probe Amazon's TF-A for the MTK_SIP_KERNEL_IOMMU_CONTROL (0xC2000514) argument
 * layout. Mainline mtk-smi passes (cmd, larb, mmu_mask); the vendor mtk-smi.ko passes
 * ((cmd << 8) | larb, mmu_mask) with cmd 3 for "config SMI larb". With mmu_mask 0 the call
 * changes nothing (the larbs are in bypass already); only the return value is of interest.
 *
 *   insmod sunstone_smc_probe.ko larb=21
 */
#include <linux/module.h>
#include <linux/arm-smccc.h>
#include <linux/soc/mediatek/mtk_sip_svc.h>

static int larb = 21;
module_param(larb, int, 0444);
static int mask;
module_param(mask, int, 0444);

static int __init probe_init(void)
{
	struct arm_smccc_res res;

	arm_smccc_smc(MTK_SIP_KERNEL_IOMMU_CONTROL, 0, larb, mask, 0, 0, 0, 0, &res);
	pr_info("smc_probe: mainline layout (cmd0, larb %d, mask %#x): a0=%ld a1=%ld\n",
		larb, mask, (long)res.a0, (long)res.a1);
	arm_smccc_smc(MTK_SIP_KERNEL_IOMMU_CONTROL, (3 << 8) | larb, mask, 0, 0, 0, 0, 0, &res);
	pr_info("smc_probe: vendor layout ((3<<8)|larb %d, mask %#x): a0=%ld a1=%ld\n",
		larb, mask, (long)res.a0, (long)res.a1);
	return -EAGAIN; /* never stay loaded */
}
module_init(probe_init);
MODULE_LICENSE("GPL");
MODULE_DESCRIPTION("sunstone lab: probe the TF-A IOMMU SMC argument layout");
