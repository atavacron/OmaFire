// SPDX-License-Identifier: GPL-2.0
/*
 * Lab module: ask the secure world whether OP-TEE is running behind TF-A (it has reserved
 * memory, mblock-6-optee-reserved) before a firmware/optee DT node is added. Only the
 * read-only fast calls of optee_smc.h: calls UID, calls revision, OS UUID, OS revision and
 * the capability exchange (which shared-memory modes it supports). Fails to load on purpose.
 *
 *   insmod sunstone_optee_probe.ko
 */
#include <linux/module.h>
#include <linux/arm-smccc.h>

#define OPTEE_SMC_CALLS_UID		0xbf00ff01
#define OPTEE_SMC_CALLS_REVISION	0xbf00ff03
#define OPTEE_SMC_CALL_GET_OS_UUID	0xb2000000
#define OPTEE_SMC_CALL_GET_OS_REVISION	0xb2000001
#define OPTEE_SMC_EXCHANGE_CAPABILITIES	0xb2000009
#define OPTEE_SMC_NSEC_CAP_UNIPROCESSOR	BIT(0)

static void call(const char *name, unsigned long fn, unsigned long a1)
{
	struct arm_smccc_res res;

	arm_smccc_smc(fn, a1, 0, 0, 0, 0, 0, 0, &res);
	pr_info("optee_probe: %-14s a0=%#lx a1=%#lx a2=%#lx a3=%#lx\n", name,
		res.a0, res.a1, res.a2, res.a3);
}

static int __init optee_probe_init(void)
{
	call("calls_uid", OPTEE_SMC_CALLS_UID, 0);
	call("calls_rev", OPTEE_SMC_CALLS_REVISION, 0);
	call("os_uuid", OPTEE_SMC_CALL_GET_OS_UUID, 0);
	call("os_rev", OPTEE_SMC_CALL_GET_OS_REVISION, 0);
	call("capabilities", OPTEE_SMC_EXCHANGE_CAPABILITIES, 0);
	return -EAGAIN; /* never stay loaded */
}
module_init(optee_probe_init);
MODULE_LICENSE("GPL");
MODULE_DESCRIPTION("sunstone lab: identify the OP-TEE OS behind TF-A");
