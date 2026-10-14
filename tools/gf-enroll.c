// gf-enroll: drive the Goodix fingerprint TA through an enroll attempt and print the IRQ event
// mask on each touch. Research tool for the sunstone fingerprint port (docs/FINGERPRINT.md).
//
//   gf-enroll [--untrusted] [touches]
//
// Sequence (as Fire OS's libgf_hal, one TA session, sensor powered):
//   DETECT_SENSOR, INIT, INIT_FINISHED, SET_ACTIVE_GROUP(0), PRE_ENROLL, ENROLL
// then loop: wait for a sensor interrupt, send GF_CMD_IRQ, print the event mask at reply+0x60.
// The ENROLL buffer carries a 69-byte hw_auth_token at 0x6a; without Android's gatekeeper it is
// zero, so this tool is really asking whether the TA enrolls without a valid HAT.
// --untrusted: not implemented yet (factory enroll that bypasses the HAT); placeholder.
//
// Build on the tablet: gcc -O2 -Wall -o gf-enroll gf-enroll.c -lteec   (run as root)
#include <fcntl.h>
#include <poll.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <unistd.h>
#include <tee_client_api.h>

#define GF_IOC_RESET		_IO('g', 2)
#define GF_IOC_ENABLE_IRQ	_IO('g', 3)
#define GF_IOC_ENABLE_POWER	_IO('g', 7)
#define GF_IOC_DISABLE_POWER	_IO('g', 8)

#define CMD_DETECT		1000
#define CMD_INIT		1001
#define CMD_INIT_FINISHED	1005
#define CMD_SET_ACTIVE_GROUP	1014
#define CMD_PRE_ENROLL		1006
#define CMD_ENROLL		1007
#define CMD_AUTHENTICATE	1010
#define CMD_IRQ			1016

#define IRQ_BUF_SIZE		0x4ffa8
#define EVENT_OFF		0x60		/* reply: 32-bit event mask */
#define IRQ_IN_MODE		0x4ff9c		/* HAL sets this to 1 before the call */

static const TEEC_UUID gf_ta = { 0x8aaaf200, 0x2450, 0x11e4,
				 { 0xab, 0xe2, 0x00, 0x02, 0xa5, 0xd5, 0xc5, 0x1b } };

static TEEC_Session sess;

/* Invoke GF_CMD `cmd` with a `size`-byte in/out buffer; returns the HAL status (value.b). */
static uint32_t invoke(uint32_t cmd, unsigned char *buf, size_t size, TEEC_Result *tr)
{
	TEEC_Operation op;
	uint32_t origin = 0;

	memset(&op, 0, sizeof(op));
	op.paramTypes = TEEC_PARAM_TYPES(TEEC_MEMREF_TEMP_INOUT, TEEC_VALUE_INOUT, TEEC_NONE,
					 TEEC_NONE);
	op.params[0].tmpref.buffer = buf;
	op.params[0].tmpref.size = size;
	op.params[1].value.a = cmd;
	*tr = TEEC_InvokeCommand(&sess, 1, &op, &origin);
	return op.params[1].value.b;
}

static int step(uint32_t cmd, unsigned char *buf, size_t size, const char *name)
{
	TEEC_Result tr;
	uint32_t st = invoke(cmd, buf, size, &tr);

	printf("%-18s cmd %u: TEEC 0x%08x status %u\n", name, cmd, tr, st);
	return tr == TEEC_SUCCESS && st == 0;
}

int main(int argc, char **argv)
{
	int touches = 12, argi = 1, auth = 0;
	unsigned char *big = calloc(1, IRQ_BUF_SIZE);
	unsigned char small[0x220] = { 0 };
	int fd;

	setvbuf(stdout, NULL, _IOLBF, 0);

	if (argi < argc && !strcmp(argv[argi], "auth")) {
		auth = 1;
		argi++;
	}
	if (argi < argc)
		touches = atoi(argv[argi]);

	fd = open("/dev/goodix_fp", O_RDONLY);
	if (fd < 0 || ioctl(fd, GF_IOC_ENABLE_POWER) || ioctl(fd, GF_IOC_RESET) ||
	    ioctl(fd, GF_IOC_ENABLE_IRQ)) {
		perror("/dev/goodix_fp");
		return 1;
	}

	TEEC_Context ctx;
	uint32_t origin = 0;
	TEEC_Result r = TEEC_InitializeContext(NULL, &ctx);
	if (r == TEEC_SUCCESS)
		r = TEEC_OpenSession(&ctx, &sess, &gf_ta, TEEC_LOGIN_PUBLIC, NULL, NULL, &origin);
	if (r != TEEC_SUCCESS) {
		printf("open session: 0x%08x origin %u\n", r, origin);
		return 1;
	}

	memset(small, 0, sizeof(small));
	small[0x218] = 4;			/* DETECT retry count */
	if (!step(CMD_DETECT, small, 0x220, "DETECT")) goto out;
	memset(small, 0, sizeof(small));
	if (!step(CMD_INIT, small, 0x158, "INIT")) goto out;
	memset(small, 0, 100);
	if (!step(CMD_INIT_FINISHED, small, 100, "INIT_FINISHED")) goto out;
	memset(small, 0, 100);
	if (!step(CMD_SET_ACTIVE_GROUP, small, 100, "SET_ACTIVE_GROUP")) goto out;
	if (auth) {
		memset(small, 0, 0x78);		/* AUTHENTICATE: operation id (challenge) at 0x60, 0 */
		if (!step(CMD_AUTHENTICATE, small, 0x78, "AUTHENTICATE")) goto out;
		printf("authenticate active; touch the power key (up to %d touches)...\n", touches);
	} else {
		memset(small, 0, 0x68);
		if (!step(CMD_PRE_ENROLL, small, 0x68, "PRE_ENROLL")) goto out;
		printf("  challenge: ");
		for (int i = 0x60; i < 0x68; i++) printf("%02x", small[i]);
		printf("\n");
		memset(small, 0, 0xb0);		/* ENROLL: group 0 at 0x60, zeroed HAT at 0x6a */
		if (!step(CMD_ENROLL, small, 0xb0, "ENROLL")) goto out;
		printf("enroll active; touch the power key (up to %d touches)...\n", touches);
	}
	/* Poll the IRQ command directly (it reads the sensor status over SPI each call) instead of
	 * relying on the hardware-interrupt timing: log every call whose event mask or continuation
	 * is non-zero, for `touches` seconds total. */
	long calls = (long)touches * 1000 / 30;
	int reported = 0;

	for (long c = 0; c < calls; c++) {
		TEEC_Result tr;
		uint32_t st, mask, cont;

		memset(big, 0, IRQ_BUF_SIZE);
		*(uint32_t *)(big + 0x4fd65) = 0x2000000;
		*(uint32_t *)(big + 0x4fd94) = 0x200;
		*(uint32_t *)(big + IRQ_IN_MODE) = 1;
		st = invoke(CMD_IRQ, big, IRQ_BUF_SIZE, &tr);
		mask = *(uint32_t *)(big + EVENT_OFF);
		cont = *(uint32_t *)(big + IRQ_IN_MODE);
		if (mask != 0 || cont == 2 || st != 0) {
			printf("  [%ld] IRQ st %u mask 0x%08x cont %u  x64=0x%x x68=0x%x x6c=0x%x x70=0x%x\n",
			       c, st, mask, cont, *(uint32_t *)(big + 0x64),
			       *(uint32_t *)(big + 0x68), *(uint32_t *)(big + 0x6c),
			       *(uint32_t *)(big + 0x70));
			reported++;
		}
		if (tr != TEEC_SUCCESS)
			break;
		usleep(30000);
	}
	printf("done: %d non-idle IRQ replies\n", reported);

out:
	TEEC_CloseSession(&sess);
	TEEC_FinalizeContext(&ctx);
	ioctl(fd, GF_IOC_DISABLE_POWER);
	close(fd);
	free(big);
	return 0;
}
