// optee-ta-open: try TEEC_OpenSession on each TA UUID given (no params, public login) and report.
// Build on the tablet: gcc -O2 -Wall -o optee-ta-open optee-ta-open.c -lteec (run as root or teeclnt).
#include <stdio.h>
#include <string.h>
#include <tee_client_api.h>

static int parse_uuid(const char *s, TEEC_UUID *u)
{
	unsigned int b[16];
	if (sscanf(s, "%8x-%4hx-%4hx-%2x%2x-%2x%2x%2x%2x%2x%2x",
		   &u->timeLow, &u->timeMid, &u->timeHiAndVersion,
		   &b[0], &b[1], &b[2], &b[3], &b[4], &b[5], &b[6], &b[7]) != 11)
		return -1;
	for (int i = 0; i < 8; i++)
		u->clockSeqAndNode[i] = b[i];
	return 0;
}

static const char *origin(uint32_t o)
{
	switch (o) {
	case TEEC_ORIGIN_API: return "API";
	case TEEC_ORIGIN_COMMS: return "COMMS";
	case TEEC_ORIGIN_TEE: return "TEE";
	case TEEC_ORIGIN_TRUSTED_APP: return "TA";
	default: return "?";
	}
}

int main(int argc, char **argv)
{
	TEEC_Context ctx;
	TEEC_Result r = TEEC_InitializeContext(NULL, &ctx);
	if (r != TEEC_SUCCESS) {
		printf("InitializeContext: 0x%08x\n", r);
		return 1;
	}
	for (int i = 1; i < argc; i++) {
		TEEC_UUID u;
		TEEC_Session sess;
		uint32_t orig = 0;
		if (parse_uuid(argv[i], &u)) {
			printf("%s: bad uuid\n", argv[i]);
			continue;
		}
		r = TEEC_OpenSession(&ctx, &sess, &u, TEEC_LOGIN_PUBLIC, NULL, NULL, &orig);
		printf("%s: 0x%08x origin=%s%s\n", argv[i], r, origin(orig),
		       r == TEEC_SUCCESS ? "  SESSION OPEN" : "");
		if (r == TEEC_SUCCESS)
			TEEC_CloseSession(&sess);
	}
	TEEC_FinalizeContext(&ctx);
	return 0;
}
