// gf-cmd: send one command to the Goodix fingerprint TA (OP-TEE) the way Fire OS's libgf_ca does,
// and dump what comes back. Research tool for the sunstone fingerprint port.
//
//   gf-cmd [--power] CMD_ID:SIZE[:OFFSET=HEXBYTES[,OFFSET=HEXBYTES...]] ...
//
// Each argument is one command; they run in order in one TA session and stop at the first
// failure (TEEC result or HAL status not 0). A "wait[:SECONDS]" argument (default 10) blocks
// until the sensor interrupts (/dev/goodix_fp, needs --power) and stops the sequence on a
// timeout. Dumps stop after 0x200 bytes (the IRQ command's buffer is 0x4ffa8).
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
#include <poll.h>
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
	if (last > 0x200) {
		printf("  (showing 0x200 of 0x%zx bytes up to the last non-zero byte)\n", last);
		last = 0x200;
	}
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
	if (argc - argi < 1) {
		fprintf(stderr, "usage: gf-cmd [--power] CMD_ID:SIZE[:OFF=HEX[,OFF=HEX...]] ...\n");
		return 2;
	}

	TEEC_Context ctx;
	TEEC_Session sess;
	uint32_t origin = 0;
	TEEC_Result r = TEEC_InitializeContext(NULL, &ctx);
	if (r == TEEC_SUCCESS)
		r = TEEC_OpenSession(&ctx, &sess, &gf_ta, TEEC_LOGIN_PUBLIC, NULL, NULL, &origin);
	if (r != TEEC_SUCCESS) {
		printf("open: 0x%08x origin %u\n", r, origin);
		return 1;
	}

	/* Each argument is one command, run in order in this one session; stop at the first
	 * command whose TEEC result or HAL status is not 0. */
	for (int i = argi; i < argc; i++) {
		if (!strncmp(argv[i], "wait", 4)) {
			int secs = argv[i][4] == ':' ? atoi(argv[i] + 5) : 10;
			struct pollfd pfd = { .fd = fd, .events = POLLIN };
			unsigned char ev;

			if (fd < 0) {
				printf("wait: needs --power\n");
				break;
			}
			printf("waiting up to %d s for a sensor interrupt...\n", secs);
			fflush(stdout);
			if (poll(&pfd, 1, secs * 1000) <= 0 || read(fd, &ev, 1) != 1) {
				printf("wait: no interrupt\n");
				break;
			}
			printf("interrupt (event %u)\n", ev);
			continue;
		}

		char *spec = strdup(argv[i]);
		char *sizep = strchr(spec, ':');
		char *fills = sizep ? strchr(sizep + 1, ':') : NULL;
		uint32_t cmd = strtoul(spec, NULL, 0);
		size_t size = sizep ? strtoul(sizep + 1, NULL, 0) : 0;
		unsigned char *buf = calloc(1, size ? size : 1);
		TEEC_Operation op;

		for (char *f = fills ? strtok(fills + 1, ",") : NULL; f; f = strtok(NULL, ",")) {
			char *eq = strchr(f, '=');
			size_t off = strtoul(f, NULL, 0);
			for (char *h = eq ? eq + 1 : NULL; h && h[0] && h[1] && off < size; h += 2) {
				unsigned int b;
				sscanf(h, "%2x", &b);
				buf[off++] = b;
			}
		}

		memset(&op, 0, sizeof(op));
		op.paramTypes = TEEC_PARAM_TYPES(TEEC_MEMREF_TEMP_INOUT, TEEC_VALUE_INOUT, TEEC_NONE,
						 TEEC_NONE);
		op.params[0].tmpref.buffer = buf;
		op.params[0].tmpref.size = size;
		op.params[1].value.a = cmd;
		r = TEEC_InvokeCommand(&sess, 1, &op, &origin);
		printf("cmd %u size %zu: TEEC 0x%08x origin %u, status (value.b) %u (0x%x)\n", cmd, size,
		       r, origin, op.params[1].value.b, op.params[1].value.b);
		hexdump(buf, size);
		free(buf);
		free(spec);
		if (r != TEEC_SUCCESS || op.params[1].value.b)
			break;
	}

	TEEC_CloseSession(&sess);
	TEEC_FinalizeContext(&ctx);
	if (fd >= 0) {
		ioctl(fd, GF_IOC_DISABLE_POWER);
		close(fd);
	}
	return 0;
}
