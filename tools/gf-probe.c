// gf-probe: talk to the Goodix fingerprint TA (OP-TEE 8aaaf200-…) of the Fire Max 11 the way
// Fire OS's libgf_hal does, for the sunstone fingerprint port (docs/FINGERPRINT.md).
//
//   gf-probe [-q] [-S DIR] CMD [ARGS]
//
//     info                              DETECT, INIT, INIT_FINISHED, GET_DEV_INFO, SET_ACTIVE_GROUP(0),
//                                       ENUMERATE, GET_AUTH_ID; dumps the replies
//     raw CLASS CMD LEN [OFF=HEX ...]   one command of any class; dumps the reply
//     scan CLASS CMD MAX [MIN] [STEP]   try lengths until MAX (default 4 at a time from HDR) and
//                                       print the ones the TA does not refuse as BAD_PARAMETERS
//     poll [N]                          class 3: TEST_DATA_NOISE_BASE, then TEST_POLLING_IMAGE x N;
//                                       writes frame-N.pgm (-S) and prints the frame size
//     enroll [SECS] [--bad-challenge] [--probe-save]
//                                       PRE_ENROLL, ENROLL with that challenge, IRQ pump, SAVE when
//                                       done; --probe-save sends a bogus SAVE first (1047 expected)
//     auth [SECS]                       AUTHENTICATE, IRQ pump, AUTHENTICATE_FINISH on a match,
//                                       re-armed after every verdict (one-shot, like the HAL)
//     save GROUP FINGER | remove GROUP FINGER | cancel
//
// Buffers: the command bodies start at 0x60 (the header before them is 0x60 bytes on this HAL;
// the QSEE HAL documented by wrobelda/goodix-fp-spi-linux starts at +100). Sizes are the ones
// libgf_hal.so passes: DETECT 0x220, INIT 0x158, INIT_FINISHED 100, PRE_ENROLL 0x68, ENROLL 0xb0,
// AUTHENTICATE 0x78, AUTHENTICATE_FINISH 0x78, IRQ 0x4ffa8, SAVE 0x6c, REMOVE 0xc0, ENUMERATE 0xb4.
//
// The IRQ pump follows hal_milan_irq(): one buffer for the whole interrupt, never cleared between
// the calls of one drain; the control block near the end is armed once (0x4ff9c = 1) and the TA's
// answer in that field (2, 4, 5: "call me again") is left alone afterwards.
//
// Build on the tablet: gcc -O2 -Wall -o gf-probe gf-probe.c -lteec   (needs /dev/tee0 and
// /dev/goodix_fp: group teeclnt, see the overlay's udev rule)
#include <errno.h>
#include <fcntl.h>
#include <poll.h>
#include <stdint.h>
#include <stdio.h>
#include <stdarg.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>
#include <sys/ioctl.h>
#include <tee_client_api.h>

#define GF_IOC_RESET		_IO('g', 2)
#define GF_IOC_ENABLE_IRQ	_IO('g', 3)
#define GF_IOC_ENABLE_POWER	_IO('g', 7)
#define GF_IOC_DISABLE_POWER	_IO('g', 8)

enum {
	CMD_DETECT = 1000, CMD_INIT, CMD_EXIT, CMD_DOWNLOAD_FW, CMD_DOWNLOAD_CFG,
	CMD_INIT_FINISHED = 1005, CMD_PRE_ENROLL, CMD_ENROLL, CMD_POST_ENROLL, CMD_CANCEL,
	CMD_AUTHENTICATE = 1010, CMD_GET_AUTH_ID, CMD_SAVE, CMD_REMOVE, CMD_SET_ACTIVE_GROUP,
	CMD_ENUMERATE, CMD_IRQ, CMD_SCREEN_ON, CMD_SCREEN_OFF,
	CMD_TEST_DATA_NOISE_BASE = 1097, CMD_TEST_POLLING_IMAGE,
	CMD_AUTHENTICATE_FINISH = 1086, CMD_GET_DEV_INFO = 1089,
};

#define HDR			0x60
#define IRQ_LEN			0x4ffa8
#define IRQ_MODE		0x4fd65		/* u32 0x02000000, unaligned: write bytes */
#define IRQ_MODE_U64		0x4fd69		/* u64 0, unaligned */
#define IRQ_SIZE		0x4fd94		/* u32 0x200 */
#define IRQ_ARM			0x4ff9c		/* in: 1; out: continuation */
#define IRQ_DUMP		0x4fd4c		/* u8 0 */
#define R_IRQ_TYPE		0x60		/* u32 bitmask */
#define R_OP			0x64		/* u32: 0 enroll, 1/2 authenticate, 6 navigate, 8 long press */
#define R_GROUP			0x4fcc0		/* u32 */
#define R_FINGER		0x4fcc4		/* u32 */
#define R_REMAINING		0x4fcc8		/* u16 */
#define R_PERF1			0x4fcd4		/* u32 */
#define R_PERF2			0x4fcd8		/* u32 */
#define R_SPI_SPEED		0x4ff98		/* u32 */

#define ERR_MATCH_FAIL_AND_RETRY	1064
#define ERR_FINGER_NOT_EXIST		1047
#define MAX_DRAIN			16

static const TEEC_UUID gf_ta = { 0x8aaaf200, 0x2450, 0x11e4,
				 { 0xab, 0xe2, 0x00, 0x02, 0xa5, 0xd5, 0xc5, 0x1b } };
static TEEC_Session sess;
static int quiet, silent, gdev = -1, frame_no;
static const char *save_dir;

static void put32(unsigned char *p, uint32_t v) { memcpy(p, &v, 4); }
static uint32_t get32(const unsigned char *p) { uint32_t v; memcpy(&v, p, 4); return v; }
static uint16_t get16(const unsigned char *p) { uint16_t v; memcpy(&v, p, 2); return v; }

static const char *gf_strerror(uint32_t e)
{
	switch (e) {
	case 1000: return "SUCCESS/BASE";
	case 1003: return "BAD_PARAMS";
	case 1006: return "NOT_MATCH";
	case 1007: return "CANCELED";
	case 1008: return "TIMEOUT";
	case 1009: return "PREPROCESS_FAILED";
	case 1010: return "GENERIC";
	case 1011: return "ACQUIRED_PARTIAL";
	case 1012: return "ACQUIRED_IMAGER_DIRTY";
	case 1013: return "DUPLICATE_FINGER";
	case 1025: return "SPI_GENERAL_ERROR";
	case 1032: return "OPEN_SECURE_OBJECT_FAILED";
	case 1033: return "READ_SECURE_OBJECT_FAILED";
	case 1034: return "WRITE_SECURE_OBJECT_FAILED";
	case 1035: return "DELETE_SECURE_OBJECT_FAILED";
	case 1036: return "SECURE_OBJECT_NOT_EXIST";
	case 1047: return "FINGER_NOT_EXIST";
	case 1049: return "TA_DEAD";
	case 1055: return "INVALID_HAT_VERSION";
	case 1056: return "INVALID_CHALLENGE";
	case 1057: return "UNTRUSTED_ENROLL";
	case 1060: return "SENSOR_BROKEN_CHECK_NEXT_FRAME";
	case 1062: return "SENSOR_IS_BROKEN";
	case 1063: return "SENSOR_NOT_AVAILABLE";
	case 1064: return "MATCH_FAIL_AND_RETRY";
	case 1070: return "UNKNOWN_CMD";
	case 1088: return "NO_GROUP_ID";
	case 1089: return "UNKNOWN_TEST_TOKEN";
	default: return NULL;
	}
}

static void say(int always, const char *fmt, ...)
{
	va_list ap;

	if (quiet && !always)
		return;
	va_start(ap, fmt);
	vprintf(fmt, ap);
	va_end(ap);
	putchar('\n');
}

/* One TA command. class: 1 normal, 2 client, 3 factory test, 4 dump. Returns the HAL status
 * (param 1 value b) or -1 with the TEEC result printed. */
static int invoke(int cls, uint32_t cmd, unsigned char *buf, size_t len)
{
	TEEC_Operation op;
	uint32_t origin = 0;
	TEEC_Result r;
	const char *n;

	memset(&op, 0, sizeof(op));
	op.paramTypes = TEEC_PARAM_TYPES(TEEC_MEMREF_TEMP_INOUT, TEEC_VALUE_INOUT, TEEC_NONE,
					 TEEC_NONE);
	op.params[0].tmpref.buffer = buf;
	op.params[0].tmpref.size = len;
	op.params[1].value.a = cmd;
	r = TEEC_InvokeCommand(&sess, cls, &op, &origin);
	if (r != TEEC_SUCCESS) {
		if (!silent)
			say(1, "cmd %u (class %d): TEEC 0x%08x origin %u", cmd, cls, r, origin);
		return -1;
	}
	if (!quiet) {
		n = gf_strerror(op.params[1].value.b);
		if (op.params[1].value.b)
			say(1, "  cmd %u: status %u (%s)", cmd, op.params[1].value.b,
			    n ? n : "?");
	}
	return op.params[1].value.b;
}

static void hexdump(const unsigned char *p, size_t n)
{
	size_t i, j;

	for (i = 0; i < n; i += 16) {
		printf("    %04zx:", i);
		for (j = 0; j < 16 && i + j < n; j++)
			printf(" %02x", p[i + j]);
		printf("\n");
	}
}

static void nonzero(const unsigned char *p, size_t n)
{
	size_t i, start = 0;
	int in = 0;

	for (i = 0; i < n; i++) {
		if (p[i] && !in) {
			in = 1;
			start = i;
		} else if (!p[i] && in) {
			size_t j;
			for (j = i; j < n && j < i + 32; j++)
				if (p[j])
					break;
			if (j < n && j < i + 32)
				continue;
			in = 0;
			printf("    nonzero %zu..%zu (%zu bytes)\n", start, i - 1, i - start);
		}
	}
	if (in)
		printf("    nonzero %zu..%zu (%zu bytes)\n", start, n - 1, n - start);
}

static void save(const char *tag, const unsigned char *p, size_t n)
{
	char path[512];
	FILE *f;

	if (!save_dir)
		return;
	snprintf(path, sizeof(path), "%s/%s-%03d.bin", save_dir, tag, ++frame_no);
	f = fopen(path, "wb");
	if (!f) {
		perror(path);
		return;
	}
	fwrite(p, 1, n, f);
	fclose(f);
	say(0, "  saved %s", path);
}

/* Wait for the sensor's interrupt line; returns 1 on an interrupt, 0 on timeout. */
static int wait_irq(int ms)
{
	struct pollfd pfd = { .fd = gdev, .events = POLLIN };
	unsigned char ev;
	ssize_t n;
	int r;

	do {
		r = poll(&pfd, 1, ms);
	} while (r < 0 && errno == EINTR);
	if (r <= 0)
		return 0;
	n = read(gdev, &ev, 1);
	if (n != 1)
		return 0;
	return 1;
}

/* Log one IRQ reply. */
static void irq_report(int n, int st, const unsigned char *b)
{
	uint32_t mask = get32(b + R_IRQ_TYPE), op = get32(b + R_OP);
	static const char *bits[] = { [1] = "FINGER_DOWN", [2] = "FINGER_UP", [7] = "IMAGE",
		[8] = "RESET", [10] = "ONE_FRAME_DONE", [14] = "FDT", [16] = "FARGO_ERR",
		[17] = "FARGO_FATAL", [18] = "RESET_ERR", [19] = "CHIP_RESET_ERR" };
	int i;

	printf("  [%d] irq_type=0x%08x op=%u cont=%u status=%d", n, mask, op,
	       get32(b + IRQ_ARM), st);
	for (i = 0; i < 20; i++)
		if ((mask & (1u << i)) && bits[i])
			printf(" %s", bits[i]);
	if (st && gf_strerror((uint32_t)st))
		printf(" (%s)", gf_strerror((uint32_t)st));
	printf("\n");
	if (!(mask & 0x480))
		return;
	/* the frame reply: what the TA made of this sample */
	printf("      finger=0x%08x remaining=%u perf=%u/%u spi=%u", get32(b + R_FINGER),
	       get16(b + R_REMAINING), get32(b + R_PERF1), get32(b + R_PERF2),
	       get32(b + R_SPI_SPEED));
	if (!st && op != 0)
		printf("  *** RECOGNISED, finger 0x%08x ***", get32(b + R_FINGER));
	else if (!st)
		printf("  *** sample accepted, %u to go ***", get16(b + R_REMAINING));
	else if (st == 1045)
		printf("  (DUPLICATE_AREA: a different part of the finger)");
	else if (st == 1012)
		printf("  (IMAGER_DIRTY: wipe the key and the finger)");
	else if (st == 1011)
		printf("  (PARTIAL: cover the whole strip, slower)");
	else if (st == 1064)
		printf("  (no match)");
	else if (op != 0)
		printf("  (rejected sample)");
	printf("\n");
}

/* Service one interrupt: GF_CMD_IRQ until the mask is zero or the TA stops asking for more.
 * Returns the status of the last call that carried a frame (IMAGE or ONE_FRAME_DONE), -2 when
 * none did, -1 on a transport error. */
static int irq_service(unsigned char *b, int *frames, uint32_t *group, uint32_t *finger,
		       uint16_t *remaining)
{
	int n, st, frame_st = -2;

	for (n = 0; n < MAX_DRAIN; n++) {
		uint32_t cont;
		if (n == 0) {
			/* armed once per interrupt, as hal_milan_irq does */
			b[IRQ_DUMP] = 0;
			put32(b + IRQ_MODE, 0x02000000);
			memset(b + IRQ_MODE_U64, 0, 8);
			put32(b + IRQ_SIZE, 0x200);
			put32(b + IRQ_ARM, 1);
		}
		st = invoke(1, CMD_IRQ, b, IRQ_LEN);
		if (st < 0)
			return -1;
		irq_report(n, st, b);
		save("irq", b, IRQ_LEN);
		if (get32(b + R_IRQ_TYPE) & 0x480) {
			frame_st = st;
			if (frames)
				(*frames)++;
			if (group) {
				*group = get32(b + R_GROUP);
				*finger = get32(b + R_FINGER);
				*remaining = get16(b + R_REMAINING);
			}
		}
		if (get32(b + R_IRQ_TYPE) == 0)
			break;
		cont = get32(b + IRQ_ARM);
		if (n > 0 && cont != 2 && cont != 4 && cont != 5)
			break;
	}
	return frame_st;
}

static int sensor_up(void)
{
	gdev = open("/dev/goodix_fp", O_RDWR);
	if (gdev < 0 || ioctl(gdev, GF_IOC_ENABLE_POWER) || ioctl(gdev, GF_IOC_RESET) ||
	    ioctl(gdev, GF_IOC_ENABLE_IRQ)) {
		perror("/dev/goodix_fp");
		return -1;
	}
	return 0;
}

static void sensor_down(void)
{
	if (gdev >= 0) {
		ioctl(gdev, GF_IOC_DISABLE_POWER);
		close(gdev);
	}
}

static int step(int cls, uint32_t cmd, unsigned char *buf, size_t len, const char *name)
{
	int st = invoke(cls, cmd, buf, len);

	if (st < 0)
		return -1;
	printf("%-16s cmd %u: status %d%s%s\n", name, cmd, st, st ? " (" : "",
	       st ? (gf_strerror((uint32_t)st) ? gf_strerror((uint32_t)st) : "?") : "");
	return st;
}

/* DETECT, INIT, INIT_FINISHED. Returns 0 when all three succeed. */
static int bringup(void)
{
	unsigned char buf[0x220];

	memset(buf, 0, sizeof(buf));
	buf[0x218] = 4;			/* retry count, as libgf_hal */
	if (step(1, CMD_DETECT, buf, 0x220, "DETECT") != 0)
		return -1;
	if (!quiet)
		printf("    chip type 0x%x, series %u (1 = Milan)\n", get16(buf + 0x60), get16(buf + 0x62));
	memset(buf, 0, sizeof(buf));
	if (step(1, CMD_INIT, buf, 0x158, "INIT") != 0)
		return -1;
	if (!quiet) {
		int i;
		printf("    sensor parameters (u16):");
		for (i = 0; i < 12; i++)
			printf(" %u", get16(buf + HDR + 2 * i));
		printf("\n");
		hexdump(buf + HDR, 0x100);
		nonzero(buf + HDR, 0x158 - HDR);
	}
	memset(buf, 0, 100);
	return step(1, CMD_INIT_FINISHED, buf, 100, "INIT_FINISHED");
}

static int set_group(uint32_t group)
{
	unsigned char buf[100];

	memset(buf, 0, sizeof(buf));
	put32(buf + HDR, group);
	return step(1, CMD_SET_ACTIVE_GROUP, buf, 100, "SET_ACTIVE_GROUP");
}

static void enumerate(void)
{
	unsigned char buf[0xb4];
	uint32_t i, n;

	memset(buf, 0, sizeof(buf));
	if (step(1, CMD_ENUMERATE, buf, sizeof(buf), "ENUMERATE") != 0)
		return;
	n = get32(buf + HDR);
	printf("    %u fingers\n", n);
	for (i = 0; i < 10; i++)
		if (get32(buf + 0x8c + 4 * i))
			printf("    slot %u: group %u finger 0x%08x\n", i,
			       get32(buf + 0x64 + 4 * i), get32(buf + 0x8c + 4 * i));
}

static void cmd_info(void)
{
	static unsigned char buf[5500];

	if (bringup())
		return;
	memset(buf, 0, sizeof(buf));
	if (step(1, CMD_GET_DEV_INFO, buf, sizeof(buf), "GET_DEV_INFO") == 0) {
		hexdump(buf + HDR, 0x100);
		nonzero(buf + HDR, 0x200);
	}
	set_group(0);
	enumerate();
	memset(buf, 0, 0x68);
	step(1, CMD_GET_AUTH_ID, buf, 0x68, "GET_AUTH_ID");
	if (!quiet)
		hexdump(buf + HDR, 0x10);
}

static void cmd_raw(int argc, char **argv)
{
	unsigned char buf[65536];
	int cls, cmd, len, i;

	if (argc < 3) {
		fprintf(stderr, "raw CLASS CMD LEN [OFF=HEX ...]\n");
		return;
	}
	cls = atoi(argv[0]);
	cmd = atoi(argv[1]);
	len = (int)strtol(argv[2], NULL, 0);
	if (len < 0x60 || len > (int)sizeof(buf)) {
		fprintf(stderr, "bad length\n");
		return;
	}
	memset(buf, 0, len);
	for (i = 3; i < argc; i++) {
		char *eq = strchr(argv[i], '=');
		int off = atoi(argv[i]);
		if (!eq || off < 0 || off >= len) {
			fprintf(stderr, "bad field %s\n", argv[i]);
			return;
		}
		for (eq++; *eq && off < len; eq += 2, off++) {
			unsigned v;
			if (sscanf(eq, "%2x", &v) != 1)
				break;
			buf[off] = (unsigned char)v;
		}
	}
	if (step(cls, cmd, buf, len, "RAW") >= 0) {
		size_t last = len;
		while (last > HDR && !buf[last - 1])
			last--;
		hexdump(buf + HDR, last - HDR > 0x400 ? 0x400 : last - HDR);
		nonzero(buf + HDR, len - HDR);
		save("raw", buf, len);
	}
}

/* The TA refuses a known command whose buffer has the wrong length with TEEC BAD_PARAMETERS
 * before it dispatches; an unknown command gets status UNKNOWN_CMD. So the accepted length(s)
 * can be found by trying them. */
static void cmd_scan(int argc, char **argv)
{
	static unsigned char buf[65536];
	int cls, cmd, max, min = HDR, step = 4, len, found = 0;

	if (argc < 3) {
		fprintf(stderr, "scan CLASS CMD MAX [MIN] [STEP]\n");
		return;
	}
	cls = atoi(argv[0]);
	cmd = atoi(argv[1]);
	max = (int)strtol(argv[2], NULL, 0);
	if (argc > 3)
		min = (int)strtol(argv[3], NULL, 0);
	if (argc > 4)
		step = atoi(argv[4]);
	if (max > (int)sizeof(buf) || min < 0) {
		fprintf(stderr, "scan range 0..%zu\n", sizeof(buf));
		return;
	}
	silent = 1;
	for (len = min; len <= max; len += step) {
		int st;

		memset(buf, 0, len);
		st = invoke(cls, cmd, buf, len);
		if (st >= 0) {
			printf("class %d cmd %d: len %d accepted, status %d (%s)\n", cls, cmd, len,
			       st, gf_strerror((uint32_t)st) ? gf_strerror((uint32_t)st) : "?");
			if (!quiet && ++found <= 4) {
				size_t last = len;
				while (last > HDR && !buf[last - 1])
					last--;
				hexdump(buf + HDR, last - HDR > 0x80 ? 0x80 : last - HDR);
			}
		}
	}
	silent = 0;
	if (!found)
		printf("class %d cmd %d: no length in %d..%d accepted\n", cls, cmd, min, max);
}

/* A frame with no finger and no enrolment, through the factory-test table: TEST_DATA_NOISE_BASE
 * starts it, TEST_POLLING_IMAGE returns width * height * 2 bytes of 16-bit samples at HDR. */
static void cmd_poll(int argc, char **argv)
{
	static unsigned char buf[29680];
	int n = argc ? atoi(argv[0]) : 4, i, w = 160, h = 36;

	if (bringup())
		return;
	if (step(3, CMD_TEST_DATA_NOISE_BASE, buf, sizeof(buf), "TEST_NOISE_BASE") != 0)
		return;
	for (i = 0; i < n; i++) {
		char path[512];
		FILE *f;
		int y, min = 0xffff, max = 0;
		const uint16_t *px = (const uint16_t *)(buf + HDR);

		memset(buf, 0, sizeof(buf));
		if (step(3, CMD_TEST_POLLING_IMAGE, buf, 29668, "TEST_POLL_IMAGE") != 0)
			return;
		for (y = 0; y < h * w; y++) {
			if (px[y] < min)
				min = px[y];
			if (px[y] > max)
				max = px[y];
		}
		printf("    frame %d: %dx%d, samples %u..%u", i, w, h, min, max);
		if (save_dir) {
			snprintf(path, sizeof(path), "%s/frame-%03d.pgm", save_dir, i);
			f = fopen(path, "wb");
			if (f) {
				fprintf(f, "P5\n%d %d\n65535\n", w, h);
				fwrite(px, 2, w * h, f);
				fclose(f);
				printf(" -> %s", path);
			}
		}
		printf("\n");
		if (!quiet && i == 0)
			hexdump(buf + HDR, 64);
	}
}

/* PRE_ENROLL's challenge at HDR, little-endian. */
static int pre_enroll(uint64_t *challenge)
{
	unsigned char buf[0x68];

	memset(buf, 0, sizeof(buf));
	if (step(1, CMD_PRE_ENROLL, buf, sizeof(buf), "PRE_ENROLL") != 0)
		return -1;
	memcpy(challenge, buf + HDR, 8);
	printf("    challenge 0x%016llx\n", (unsigned long long)*challenge);
	return 0;
}

/* ENROLL: group id at HDR, dumping flag 0 at +9, then the 69-byte hw_auth_token_t: version 0,
 * the PRE_ENROLL challenge little-endian, everything else zero (the TA's challenge-only route). */
static int enroll_arm(uint64_t challenge)
{
	unsigned char buf[0xb0];

	memset(buf, 0, sizeof(buf));
	put32(buf + HDR, 0);
	memcpy(buf + HDR + 10, &challenge, 8);
	return step(1, CMD_ENROLL, buf, sizeof(buf), "ENROLL");
}

/* SAVE with the ids the enrolment reported. */
static int commit(uint32_t group, uint32_t finger)
{
	unsigned char buf[0x6c];

	memset(buf, 0, sizeof(buf));
	put32(buf + HDR, group);
	put32(buf + HDR + 4, finger);
	return step(1, CMD_SAVE, buf, sizeof(buf), "SAVE");
}

/* AUTHENTICATE_FINISH, as hal_milan_authenticate_finish fills it: the IRQ mask and op, each
 * byte-swapped, at body +4 and +8, then the matched group and finger at +12. */
static int auth_finish(const unsigned char *irq)
{
	unsigned char buf[0x78];

	memset(buf, 0, sizeof(buf));
	put32(buf + HDR + 4, __builtin_bswap32(get32(irq + R_IRQ_TYPE)));
	put32(buf + HDR + 8, __builtin_bswap32(get32(irq + R_OP)));
	memcpy(buf + HDR + 12, irq + R_GROUP, 8);
	return step(1, CMD_AUTHENTICATE_FINISH, buf, sizeof(buf), "AUTH_FINISH");
}

/* Pump interrupts for `secs` seconds: an enrolment commits when remaining hits 0 with a finger
 * id, an authentication finishes on a zero verdict and re-arms. */
static void pump(int auth, int secs)
{
	static unsigned char buf[IRQ_LEN];
	time_t deadline = time(NULL) + secs;
	int irqs = 0, frames = 0, committed = 0;

	printf("--- touch the power key (%d s) ---\n", secs);
	while (time(NULL) < deadline) {
		uint32_t group = 0, finger = 0;
		uint16_t remaining = 0;
		int fst;

		if (!wait_irq(1000))
			continue;
		printf("--- interrupt %d ---\n", ++irqs);
		memset(buf, 0, IRQ_LEN);
		fst = irq_service(buf, &frames, &group, &finger, &remaining);
		if (fst == -1)
			break;
		if (auth && fst == 0) {
			auth_finish(buf);
			/* one-shot: arm again for the next touch */
			memset(buf, 0, 0x78);
			put32(buf + HDR, 0);
			put32(buf + HDR + 16, 0xffffffff);
			step(1, CMD_AUTHENTICATE, buf, 0x78, "AUTHENTICATE");
		} else if (auth && fst == ERR_MATCH_FAIL_AND_RETRY) {
			/* a verdict ends the arm; re-arm for the next touch */
			memset(buf, 0, 0x78);
			put32(buf + HDR + 16, 0xffffffff);
			step(1, CMD_AUTHENTICATE, buf, 0x78, "AUTHENTICATE");
		} else if (!auth && !remaining && finger && !committed) {
			committed = 1;
			if (commit(group, finger) == 0) {
				set_group(0);
				enumerate();
			}
		}
	}
	printf("--- %d interrupts, %d frames ---\n", irqs, frames);
}

static void cmd_enroll(int argc, char **argv)
{
	uint64_t challenge = 0;
	int secs = 30, bad = 0, probe = 0, i;

	for (i = 0; i < argc; i++) {
		if (!strcmp(argv[i], "--bad-challenge"))
			bad = 1;
		else if (!strcmp(argv[i], "--probe-save"))
			probe = 1;
		else
			secs = atoi(argv[i]);
	}
	if (bringup() || set_group(0) || pre_enroll(&challenge))
		return;
	if (bad)
		challenge ^= ~0ULL;
	if (enroll_arm(challenge) != 0)
		return;
	/* Opt-in known answer, no finger needed: a SAVE with nothing behind it is FINGER_NOT_EXIST.
	 * Not sent by default: whether it disturbs an armed enrolment is unknown. */
	if (probe) {
		unsigned char buf[0x6c];
		memset(buf, 0, sizeof(buf));
		put32(buf + HDR + 4, 0x11223344);
		step(1, CMD_SAVE, buf, sizeof(buf), "SAVE(probe)");
	}
	pump(0, secs);
}

static void cmd_auth(int argc, char **argv)
{
	unsigned char buf[0x78];
	int secs = argc ? atoi(argv[0]) : 30;

	if (bringup() || set_group(0))
		return;
	memset(buf, 0, sizeof(buf));
	put32(buf + HDR + 16, 0xffffffff);
	if (step(1, CMD_AUTHENTICATE, buf, sizeof(buf), "AUTHENTICATE") != 0)
		return;
	pump(1, secs);
}

int main(int argc, char **argv)
{
	TEEC_Context ctx;
	uint32_t origin = 0;
	TEEC_Result r;
	int argi = 1;

	while (argi < argc && argv[argi][0] == '-') {
		if (!strcmp(argv[argi], "-q"))
			quiet = 1;
		else if (!strcmp(argv[argi], "-S") && argi + 1 < argc)
			save_dir = argv[++argi];
		else
			break;
		argi++;
	}
	if (argi >= argc) {
		fprintf(stderr, "usage: gf-probe [-q] [-S DIR] CMD [ARGS]  (see the header)\n");
		return 2;
	}
	setvbuf(stdout, NULL, _IOLBF, 0);
	if (sensor_up())
		return 1;
	r = TEEC_InitializeContext(NULL, &ctx);
	if (r == TEEC_SUCCESS)
		r = TEEC_OpenSession(&ctx, &sess, &gf_ta, TEEC_LOGIN_PUBLIC, NULL, NULL, &origin);
	if (r != TEEC_SUCCESS) {
		printf("open session: TEEC 0x%08x origin %u\n", r, origin);
		sensor_down();
		return 1;
	}
	argv += argi;
	argc -= argi;
	if (!strcmp(argv[0], "info"))
		cmd_info();
	else if (!strcmp(argv[0], "raw"))
		cmd_raw(argc - 1, argv + 1);
	else if (!strcmp(argv[0], "scan"))
		cmd_scan(argc - 1, argv + 1);
	else if (!strcmp(argv[0], "poll"))
		cmd_poll(argc - 1, argv + 1);
	else if (!strcmp(argv[0], "enroll"))
		cmd_enroll(argc - 1, argv + 1);
	else if (!strcmp(argv[0], "auth"))
		cmd_auth(argc - 1, argv + 1);
	else if (!strcmp(argv[0], "cancel")) {
		unsigned char buf[0x60] = { 0 };
		step(1, CMD_CANCEL, buf, sizeof(buf), "CANCEL");
	} else if ((!strcmp(argv[0], "save") || !strcmp(argv[0], "remove")) && argc >= 3) {
		unsigned char buf[0xc0];
		memset(buf, 0, sizeof(buf));
		put32(buf + HDR, (uint32_t)strtoul(argv[1], NULL, 0));
		put32(buf + HDR + 4, (uint32_t)strtoul(argv[2], NULL, 0));
		step(1, !strcmp(argv[0], "save") ? CMD_SAVE : CMD_REMOVE, buf, sizeof(buf), argv[0]);
	} else {
		fprintf(stderr, "unknown command %s\n", argv[0]);
	}
	TEEC_CloseSession(&sess);
	TEEC_FinalizeContext(&ctx);
	sensor_down();
	return 0;
}
