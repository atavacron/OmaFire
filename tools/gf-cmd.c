// gf-cmd: send one command to the Goodix fingerprint TA (OP-TEE) the way Fire OS's libgf_ca does,
// and dump what comes back. Research tool for the sunstone fingerprint port.
//
//   gf-cmd [--power] CMD_ID SIZE [OFFSET=HEXBYTES ...]
//
// The CA convention (libgf_ca.so gf_ca_invoke_command, libgf_hal.so gf_hal_invoke_command):
// TEEC_InvokeCommand(session, 1, params[0] = TEMP_INOUT {buf, size},
// params[1] = VALUE_INOUT {a = GF_CMD_* id, b = HAL status on return}). GF_CMD ids from the HAL's
// cmd_id_table: 1000 DETECT_SENSOR (544 B), 1001 INIT (344 B), ...
// --power: power the sensor, reset it and enable its IRQ through /dev/goodix_fp (goodix_fp_tee)
// first, and keep it powered while the command runs.
//
// Build on the tablet: gcc -O2 -Wall -o gf-cmd gf-cmd.c -lteec   (run as root)
#include <fcntl.h>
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

static const TEEC_UUID gf_ta = { 0x8aaaf200, 0x2450, 0x11e4,
				 { 0xab, 0xe2, 0x00, 0x02, 0xa5, 0xd5, 0xc5, 0x1b } };

static void hexdump(const unsigned char *p, size_t n)
{
	size_t last = n;
	while (last > 0 && !p[last - 1])
		last--;
	for (size_t i = 0; i < last; i += 16) {
		printf("  %04zx:", i);
		for (size_t j = i; j < i + 16 && j < n; j++)
			printf(" %02x", p[j]);
		printf("  ");
		for (size_t j = i; j < i + 16 && j < n; j++)
			putchar(p[j] >= 0x20 && p[j] < 0x7f ? p[j] : '.');
		putchar('\n');
	}
	if (last < n)
		printf("  (zeros from 0x%zx to 0x%zx)\n", last, n);
}

int main(int argc, char **argv)
{
	int argi = 1, fd = -1;

	if (argc > 1 && !strcmp(argv[1], "--power")) {
		fd = open("/dev/goodix_fp", O_RDONLY);
		if (fd < 0 || ioctl(fd, GF_IOC_ENABLE_POWER) || ioctl(fd, GF_IOC_RESET) ||
		    ioctl(fd, GF_IOC_ENABLE_IRQ)) {
			perror("/dev/goodix_fp");
			return 1;
		}
		argi++;
	}
	if (argc - argi < 2) {
		fprintf(stderr, "usage: gf-cmd [--power] CMD_ID SIZE [OFFSET=HEXBYTES ...]\n");
		return 2;
	}
	uint32_t cmd = strtoul(argv[argi], NULL, 0);
	size_t size = strtoul(argv[argi + 1], NULL, 0);
	unsigned char *buf = calloc(1, size ? size : 1);

	for (int i = argi + 2; i < argc; i++) {
		char *eq = strchr(argv[i], '=');
		size_t off = strtoul(argv[i], NULL, 0);
		for (char *h = eq ? eq + 1 : NULL; h && h[0] && h[1] && off < size; h += 2) {
			unsigned int b;
			sscanf(h, "%2x", &b);
			buf[off++] = b;
		}
	}

	TEEC_Context ctx;
	TEEC_Session sess;
	TEEC_Operation op;
	uint32_t origin = 0;
	TEEC_Result r = TEEC_InitializeContext(NULL, &ctx);
	if (r == TEEC_SUCCESS)
		r = TEEC_OpenSession(&ctx, &sess, &gf_ta, TEEC_LOGIN_PUBLIC, NULL, NULL, &origin);
	if (r != TEEC_SUCCESS) {
		printf("open: 0x%08x origin %u\n", r, origin);
		return 1;
	}

	memset(&op, 0, sizeof(op));
	op.paramTypes = TEEC_PARAM_TYPES(TEEC_MEMREF_TEMP_INOUT, TEEC_VALUE_INOUT, TEEC_NONE, TEEC_NONE);
	op.params[0].tmpref.buffer = buf;
	op.params[0].tmpref.size = size;
	op.params[1].value.a = cmd;
	r = TEEC_InvokeCommand(&sess, 1, &op, &origin);
	printf("cmd %u size %zu: TEEC 0x%08x origin %u, status (value.b) %u (0x%x)\n", cmd, size, r,
	       origin, op.params[1].value.b, op.params[1].value.b);
	hexdump(buf, size);

	TEEC_CloseSession(&sess);
	TEEC_FinalizeContext(&ctx);
	if (fd >= 0) {
		ioctl(fd, GF_IOC_DISABLE_POWER);
		close(fd);
	}
	return 0;
}
