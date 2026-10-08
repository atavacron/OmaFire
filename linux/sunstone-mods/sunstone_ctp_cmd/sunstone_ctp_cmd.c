// SPDX-License-Identifier: GPL-2.0
/*
 * sunstone_ctp_cmd - send raw I2C commands to the Sunstone Novatek CTP from kernel space.
 *
 * Why this exists: the vendor's CTP control path is a Novatek HID feature-report
 * protocol, not a plain raw-I2C register protocol. The extracted vendor functions
 * CTP_I2C_WRITE and CTP_I2C_READ build SET/GET_FEATURE report 0x0b frames, and the
 * mode/reset/state operations are reached through those helpers. The raw-I2C path
 * below remains useful as a negative control, but it is not a faithful vendor replay.
 *
 * They cannot be sent from userspace: i2c-hid_of owns the client address, so i2c-dev returns EBUSY:
 *
 *     write failed on /dev/i2c-0 addr 0x01: [Errno 16] Device or resource busy
 *
 * The address-ownership check applies to the i2c-dev userspace path only; a kernel driver may transfer
 * to that address freely via i2c_transfer(). So this module is a thin, runtime-only command channel:
 * it never binds the client, never claims the address and never unloads anything.
 *
 * Usage (vendor-framed diagnostic):
 *     insmod sunstone_ctp_cmd.ko vctx=0x2fd00 vdev0=0xf8 vdev1=0xf4 vdev2=0x03 vread_len=6
 *     echo 60 > .../parameters/vread
 *
 * That reset-state example emits:
 *     0b 0b 00 f8 f4 03 60 2f 00 00 08 00
 *
 * The generic `send` parameter is a raw-I2C negative control, not a faithful vendor mode/reset
 * operation. The CTP is on bus 0 at 7-bit address 0x01 per its DT node
 * (/i2c@11280000/nt36523n@1). Reversible: rmmod; it holds nothing.
 */
#include <linux/i2c.h>
#include <linux/hid.h>
#include <linux/module.h>
#include <linux/string.h>

#define MAX_PAYLOAD 16

static int bus = 0;
module_param(bus, int, 0444);
MODULE_PARM_DESC(bus, "i2c bus number of the CTP (default 0)");

static int addr = 0x01;
module_param(addr, int, 0444);
MODULE_PARM_DESC(addr, "7-bit i2c address of the CTP (default 0x01)");

static char payload[64] = "00 69";
static int fired;

/*
 * Parse "00 69" / "0x00 0x69" into bytes. Base 16 deliberately: with base 0, "69" is DECIMAL and
 * silently becomes 0x45 - the first deployment sent [00 45] for a requested "00 69". Base 16 also
 * accepts an explicit 0x prefix, so both spellings work.
 */
static int parse_payload(const char *s, u8 *out)
{
	char *buf, *tok, *cur;
	int n = 0;

	buf = kstrdup(s, GFP_KERNEL);
	if (!buf)
		return -ENOMEM;

	for (cur = buf; (tok = strsep(&cur, " ,")) != NULL && n < MAX_PAYLOAD;) {
		u8 v;

		if (!*tok)
			continue;
		if (kstrtou8(tok, 16, &v)) {
			kfree(buf);
			return -EINVAL;
		}
		out[n++] = v;
	}
	kfree(buf);
	return n ? n : -EINVAL;
}

/* Render bytes as "aa bb cc " into a fixed buffer; one site, so the two read paths cannot drift. */
static void fmt_hex(char *dst, size_t size, const u8 *data, int len)
{
	int i, off = 0;

	for (i = 0; i < len && off < (int)size - 4; i++)
		off += scnprintf(dst + off, size - off, "%02x ", data[i]);
	dst[off] = '\0';
}

/*
 * Shared plumbing for both channels: resolve the adapter, address every message at the CTP, transfer,
 * release the adapter. Returns 0 only if all messages completed, so callers can keep their own
 * logging. Deliberately never registers an i2c client: claiming the address would collide with
 * i2c-hid, which is exactly why this module exists instead of userspace i2c-dev writes.
 */
static int ctp_transfer(struct i2c_msg *msgs, int n)
{
	struct i2c_adapter *adap;
	int i, ret;

	adap = i2c_get_adapter(bus);
	if (!adap) {
		pr_err("sunstone_ctp_cmd: no i2c bus %d\n", bus);
		return -ENODEV;
	}

	for (i = 0; i < n; i++)
		msgs[i].addr = addr;

	ret = i2c_transfer(adap, msgs, n);
	i2c_put_adapter(adap);

	return ret == n ? 0 : (ret < 0 ? ret : -EIO);
}

/*
 * Writing this parameter performs the transfer. Provided as a string parameter with a callback so a
 * single `echo` sends an arbitrary command, instead of needing one module reload per byte.
 */
static int send_set(const char *val, const struct kernel_param *kp)
{
	struct i2c_msg msg;
	u8 bytes[MAX_PAYLOAD];
	int n, ret;

	n = parse_payload(val, bytes);
	if (n < 0) {
		pr_err("sunstone_ctp_cmd: bad payload '%s' (want hex bytes, e.g. \"00 69\")\n", val);
		return n;
	}

	msg.flags = 0;
	msg.len = n;
	msg.buf = bytes;

	ret = ctp_transfer(&msg, 1);
	if (!ret) {
		pr_info("sunstone_ctp_cmd: sent %d byte(s) [%*ph] to bus %d addr 0x%02x\n",
			n, n, bytes, bus, addr);
		fired++;
		return 0;
	}

	pr_err("sunstone_ctp_cmd: transfer failed (%d) to bus %d addr 0x%02x\n", ret, bus, addr);
	return ret;
}

/* show the last payload tried; must match the char[] backing store (param_get_charp would treat the
 * array contents as a char** and dereference them - a real bug caught before deployment) */
static int send_get(char *buffer, const struct kernel_param *kp)
{
	return scnprintf(buffer, PAGE_SIZE, "%s\n", payload);
}

static const struct kernel_param_ops send_ops = {
	.set = send_set,
	.get = send_get,
};
module_param_cb(send, &send_ops, &payload, 0644);
MODULE_PARM_DESC(send, "write a hex byte string here to transmit it (e.g. \"50 01\")");

static int __init ctp_cmd_init(void)
{
	pr_info("sunstone_ctp_cmd: ready - bus=%d addr=0x%02x (default payload '%s')\n",
		bus, addr, payload);
	return 0;
}

/*
 * Register read path: write an address payload, then read `rlen` bytes back.
 *
 * NOTE (2026-09-19, from objdump of vendor i2c-hid-nt36523n.ko): the vendor's
 * nvt_check_fw_reset_state() does NOT do a raw write+read. Its CTP_I2C_READ
 * (0x394c) sends HID SET_FEATURE report 0x0b with framing, then GET_FEATURE
 * 0x0b. The register/context comes from a runtime context word (+448), not
 * the caller buffer. The old raw read of {00 60} is retained only as a
 * historical negative control; it is not a reset-state verdict. Use vwrite /
 * vread below for vendor-framed transactions; the raw path stays for plug
 * pulls and negative controls only.
 *
 *   echo "60 00" > .../parameters/read    ; then: cat .../parameters/read -> "60 00 a7 ... " hex
 */
static char read_result[128] = "(no read yet)";
static unsigned int rlen = 6;
module_param(rlen, uint, 0644);
MODULE_PARM_DESC(rlen, "number of bytes to read back after the address payload (default 6)");

static int read_set(const char *val, const struct kernel_param *kp)
{
	struct i2c_msg msgs[2];
	u8 addr_bytes[MAX_PAYLOAD];
	u8 data[32];
	int n, ret;

	n = parse_payload(val, addr_bytes);
	if (n < 0) {
		pr_err("sunstone_ctp_cmd: bad read address '%s'\n", val);
		return n;
	}
	if (rlen < 1 || rlen > sizeof(data)) {
		pr_err("sunstone_ctp_cmd: rlen %u out of range 1..%zu\n", rlen, sizeof(data));
		return -EINVAL;
	}

	msgs[0].flags = 0;
	msgs[0].len = n;
	msgs[0].buf = addr_bytes;
	msgs[1].flags = I2C_M_RD;
	msgs[1].len = rlen;
	msgs[1].buf = data;

	ret = ctp_transfer(msgs, 2);
	if (ret) {
		pr_err("sunstone_ctp_cmd: read of %u byte(s) after [%*ph] failed (%d)\n",
		       rlen, n, addr_bytes, ret);
		return ret;
	}

	fmt_hex(read_result, sizeof(read_result), data, rlen);
	pr_info("sunstone_ctp_cmd: read after [%*ph] -> [%*ph]\n", n, addr_bytes, rlen, data);
	return 0;
}

static int read_get(char *buffer, const struct kernel_param *kp)
{
	return scnprintf(buffer, PAGE_SIZE, "%s\n", read_result);
}

static const struct kernel_param_ops read_ops = {
	.set = read_set,
	.get = read_get,
};
module_param_cb(read, &read_ops, NULL, 0644);
MODULE_PARM_DESC(read, "write a hex address payload to perform a read (see rlen)");

/*
 * HID feature-report channel.
 *
 * Reading register 0x60 with the raw-I2C read above returned HID *descriptor* bytes
 * ([05 0d 75 08 95 01] = Usage Page Digitizer / Report Size 8 / Report Count 1), because address 0x01
 * IS the HID interface. So the vendor's control channel is HID feature reports - consistent with the
 * vendor module's own "Command %x is not HIDGET/SETFEATURE" error string and with hid-multitouch
 * reporting "failed to fetch feature 3/10" on this unit.
 *
 * Payload convention: first byte = report ID, remaining bytes = data, sent as SET_FEATURE, e.g.
 *     echo "50 01" > .../parameters/feat      # change mode -> 0x01
 *
 * The hid_device is located by walking the i2c adapter's children to the client at `addr`, then that
 * client's child on the HID bus. Never claims the address, so it cannot collide with i2c-hid.
 *
 * find_ctp_hid() returns a REFERENCE (device_find_child) - the caller must put_device() it. It is
 * deliberately resolved per call rather than cached: caching pinned the hid_device, which blocked
 * `modprobe -r i2c_hid_of` and left the touch session dead with no input nodes, breaking the
 * documented recovery path for a stale HID session.
 */
static u8 last_feat_id;

static int match_client_addr(struct device *dev, const void *data)
{
	struct i2c_client *client = i2c_verify_client(dev);

	return client && client->addr == *(const int *)data;
}

static int match_hid_child(struct device *dev, const void *data)
{
	return dev->bus == &hid_bus_type;
}

static struct hid_device *find_ctp_hid(void)
{
	struct i2c_adapter *adap;
	struct device *client, *hd;

	adap = i2c_get_adapter(bus);
	if (!adap) {
		pr_err("sunstone_ctp_cmd: no i2c bus %d\n", bus);
		return NULL;
	}
	client = device_find_child(&adap->dev, &addr, match_client_addr);
	i2c_put_adapter(adap);
	if (!client) {
		pr_err("sunstone_ctp_cmd: no i2c client at bus %d addr 0x%02x\n", bus, addr);
		return NULL;
	}

	hd = device_find_child(client, NULL, match_hid_child);
	put_device(client);
	if (!hd) {
		pr_err("sunstone_ctp_cmd: i2c client 0x%02x has no hid_device child\n", addr);
		return NULL;
	}
	return to_hid_device(hd);	/* caller owns this reference and must put_device() it */
}

static int feat_set(const char *val, const struct kernel_param *kp)
{
	struct hid_device *hdev;
	u8 buf[MAX_PAYLOAD];
	int n, ret;

	n = parse_payload(val, buf);
	if (n < 2) {
		pr_err("sunstone_ctp_cmd: feature payload needs a report id plus data (e.g. \"50 01\")\n");
		return -EINVAL;
	}

	hdev = find_ctp_hid();
	if (!hdev) {
		pr_err("sunstone_ctp_cmd: no hid_device for bus %d addr 0x%02x\n", bus, addr);
		return -ENODEV;
	}

	ret = hid_hw_raw_request(hdev, buf[0], buf, n, HID_FEATURE_REPORT, HID_REQ_SET_REPORT);
	put_device(&hdev->dev);
	if (ret < 0) {
		pr_err("sunstone_ctp_cmd: SET_FEATURE id 0x%02x failed (%d)\n", buf[0], ret);
		return ret;
	}

	pr_info("sunstone_ctp_cmd: SET_FEATURE id 0x%02x [%*ph] -> %d byte(s)\n",
		buf[0], n, buf, ret);
	last_feat_id = buf[0];
	return 0;
}

static int feat_get(char *buffer, const struct kernel_param *kp)
{
	return scnprintf(buffer, PAGE_SIZE, "last feature id 0x%02x\n", last_feat_id);
}

static const struct kernel_param_ops feat_ops = {
	.set = feat_set,
	.get = feat_get,
};
module_param_cb(feat, &feat_ops, NULL, 0644);
MODULE_PARM_DESC(feat, "write 'RR [DD ...]' to send a HID feature report (RR = report id, hex)");

/*
 * GET_FEATURE read.
 *
 * The vendor's nvt_check_fw_reset_state() sends the vendor-framed SET/GET pair
 * (not a raw write) and returns six data bytes. For n=6, the Linux raw-HID API
 * must be given count=6; i2c-hid then requests the n+2 low-level wire bytes and
 * strips the two-byte HID length prefix. In the returned data, [0] is report ID
 * 0x0b and [1] is the state byte checked by the vendor; it must be in
 * [expected, 0xaf]. The old fget path below is retained as a separate generic
 * report-id diagnostic, not as the vendor reset-state operation. Its count is an independent
 * diagnostic and does not redefine the vendor n semantics above.
 */
static unsigned int fget_len = 6;
module_param(fget_len, uint, 0644);
MODULE_PARM_DESC(fget_len, "response length for the GET_FEATURE read (default 6)");

static char fget_result[128] = "(no read yet)";

static int fget_set(const char *val, const struct kernel_param *kp)
{
	struct hid_device *hdev;
	u8 buf[64];
	u8 want_id;
	int n, ret;

	n = parse_payload(val, buf);
	if (n < 1) {
		pr_err("sunstone_ctp_cmd: fget needs a report id (e.g. \"60\")\n");
		return -EINVAL;
	}
	/*
	 * Record the requested id BEFORE the call: on a GET the transport writes the response into buf,
	 * so logging buf[0] afterwards reports a mangled id (observed as "id 0x17" for a request of 0x03).
	 */
	want_id = buf[0];
	if (fget_len < 1 || fget_len > sizeof(buf)) {
		pr_err("sunstone_ctp_cmd: fget_len %u out of range 1..%zu\n", fget_len, sizeof(buf));
		return -EINVAL;
	}

	hdev = find_ctp_hid();
	if (!hdev)
		return -ENODEV;

	memset(buf + n, 0, sizeof(buf) - n);
	ret = hid_hw_raw_request(hdev, buf[0], buf, fget_len, HID_FEATURE_REPORT,
				 HID_REQ_GET_REPORT);
	put_device(&hdev->dev);
	if (ret < 0) {
		pr_err("sunstone_ctp_cmd: GET_FEATURE id 0x%02x failed (%d) - check fget_len against the report size\n",
		       want_id, ret);
		return ret;
	}

	fmt_hex(fget_result, sizeof(fget_result), buf, ret);
	pr_info("sunstone_ctp_cmd: GET_FEATURE id 0x%02x -> %d byte(s) [%*ph]\n",
		want_id, ret, ret, buf);
	return 0;
}

static int fget_get(char *buffer, const struct kernel_param *kp)
{
	return scnprintf(buffer, PAGE_SIZE, "%s\n", fget_result);
}

static const struct kernel_param_ops fget_ops = {
	.set = fget_set,
	.get = fget_get,
};
module_param_cb(fget, &fget_ops, NULL, 0644);
MODULE_PARM_DESC(fget, "write a report id to GET_FEATURE from it; read back the response bytes");

static void __exit ctp_cmd_exit(void)
{
	pr_info("sunstone_ctp_cmd: unloaded after %d transfer(s)\n", fired);
}

/*
 * Vendor-framed channel (decoded 2026-09-19 from i2c-hid-nt36523n.ko).
 *
 * The vendor's control operations are not plain I2C writes. CTP_I2C_WRITE (0x3af4) builds SET_FEATURE report 0x0b as:
 *   [0b, (n+4)lo, (n+4)hi, C0, C1, C2, D0..D(n-1)]
 * where n = payload bytes AFTER the command byte (total SET length n+6),
 * and C0..C2 are the low 3 bytes of the context word (+448) whose low byte
 * each call site ORRs its command into (0x50/0x51 change-mode, 0x60 reset
 * check). The command byte itself travels in the context, NOT in the body:
 * the vendor memcpy's from payload+1.
 *
 * A raw `feat "0b 50 01"` (3 bytes) is therefore NOT the vendor framing;
 * the framed form of change-mode-1 is [0b 06 00 50 00 00 01] (7 bytes).
 *
 * The vendor's CTP_I2C_READ uses a fixed 12-byte SET_FEATURE request. Its encoded
 * length field is n+2, where n is the vendor call's data length. The Linux
 * hid_hw_raw_request() count is n, because i2c-hid adds the two-byte HID
 * response envelope itself. For a reset-state check n=6: SET field 8 and Linux
 * GET count 6, with six visible data bytes (report ID plus five payload bytes).
 * A firmware-pipe check uses n=2: SET field 4 and Linux GET count 2.
 *
 * vctx: base context word (default 0 = fresh module, matching a vendor
 *   call site's first invocation). Effective context = vctx | CC.
 * vdev0..vdev2: device-constant bytes for the READ framing slot [3..5]
 *   (from the NT36523N memory map, currently known to be f8 f4 03 for this module).
 * vwrite "CC [DD ...]": framed SET only (mirrors CTP_I2C_WRITE exactly).
 * vread "CC [DD ...]": framed SET, then GET_FEATURE 0x0b. Set vread_len to the
 *   vendor call's data length n; the helper derives the n+2 wire length field,
 *   the fixed 12-byte SET request, and passes n to Linux hid_hw_raw_request().
 *
 * `vread_len` is named for the existing sysfs ABI, but its value is the vendor
 * CTP_I2C_READ data length n (not the final wire length).
 *
 * Intended first use is read-intent only: the vendor's 0x9f/0x60 state and flash-ID paths.
 * No erase/program opcode is ever sent by these paths unless a human hand-types it.
 */
static u32 vctx;
module_param(vctx, uint, 0644);
MODULE_PARM_DESC(vctx, "base context word ORRd with the command byte (default 0 = fresh)");

static u8 vdev0, vdev1, vdev2;
module_param(vdev0, byte, 0644);
module_param(vdev1, byte, 0644);
module_param(vdev2, byte, 0644);
MODULE_PARM_DESC(vdev0, "READ framing device-constant byte for SET slot [3] (default 0)");
MODULE_PARM_DESC(vdev1, "READ framing device-constant byte for SET slot [4] (default 0)");
MODULE_PARM_DESC(vdev2, "READ framing device-constant byte for SET slot [5] (default 0)");

static unsigned int vread_len = 8;
module_param(vread_len, uint, 0644);
MODULE_PARM_DESC(vread_len, "vendor CTP_I2C_READ data length n; Linux GET count is n (default n=8)");

static char vresult[256] = "(no vendor-framed xfer yet)";

/* Build the framed SET body for payload (cc = payload[0], data = rest).
 * Returns SET length, or negative errno. */
static int vbuild_set(const u8 *payload, int n, u32 ctx, u8 *out, bool is_read,
		      unsigned int read_len)
{
	u8 c0 = ctx & 0xff, c1 = (ctx >> 8) & 0xff, c2 = (ctx >> 16) & 0xff;
	int total;

	if (is_read) {
		/* [0b 0b 00 D0 D1 D2 C0 C1 C2 00 LL HH], always 12 bytes. */
		if (read_len < 1 || read_len > 248)
			return -EINVAL;
		out[0] = 0x0b; out[1] = 0x0b; out[2] = 0x00;
		out[3] = vdev0; out[4] = vdev1; out[5] = vdev2;
		out[6] = c0; out[7] = c1; out[8] = c2; out[9] = 0x00;
		/* Vendor CTP_I2C_READ: the SET request is 12 bytes, but its
		 * length field is n+2. Linux receives n data bytes because its
		 * HID transport supplies the two-byte response envelope. */
		{
			int wire_len = read_len + 2;

			out[10] = wire_len & 0xff;
			out[11] = (wire_len >> 8) & 0xff;
		}
		total = 12;
		if (n > 1)
			pr_warn("sunstone_ctp_cmd: vread ignores %d trailing payload byte(s)\n",
				n - 1);
	} else {
		/* [0b, (m+4)lo, (m+4)hi, C0, C1, C2, data...], m = n-1 */
		int m = n - 1;
		int L = m + 5;

		if (m < 0 || m > 52)
			return -EINVAL;
		out[0] = 0x0b;
		out[1] = L & 0xff; out[2] = (L >> 8) & 0xff;
		out[3] = c0; out[4] = c1; out[5] = c2;
		if (m)
			memcpy(out + 6, payload + 1, m);
		total = 6 + m;
	}
	return total;
}

static int vdo_set(const u8 *set, int set_len)
{
	struct hid_device *hdev;
	int ret;

	hdev = find_ctp_hid();
	if (!hdev)
		return -ENODEV;
	ret = hid_hw_raw_request(hdev, 0x0b, (u8 *)set, set_len,
				 HID_FEATURE_REPORT, HID_REQ_SET_REPORT);
	put_device(&hdev->dev);
	if (ret < 0) {
		pr_err("sunstone_ctp_cmd: framed SET_FEATURE 0x0b [%*ph] failed (%d)\n",
		       set_len, set, ret);
		return ret;
	}
	pr_info("sunstone_ctp_cmd: framed SET_FEATURE 0x0b [%*ph] -> %d byte(s)\n",
		set_len, set, ret);
	return 0;
}

static int vwrite_set(const char *val, const struct kernel_param *kp)
{
	u8 payload[MAX_PAYLOAD], set[64];
	u32 ctx;
	int n, set_len, ret;

	n = parse_payload(val, payload);
	if (n < 1) {
		pr_err("sunstone_ctp_cmd: vwrite needs 'CC [DD ...]' (e.g. \"50 01\")\n");
		return -EINVAL;
	}
	ctx = vctx | payload[0];
	set_len = vbuild_set(payload, n, ctx, set, false, 0);
	if (set_len < 0)
		return set_len;
	ret = vdo_set(set, set_len);
	if (ret)
		return ret;
	fmt_hex(vresult, sizeof(vresult), set, set_len);
	fired++;
	return 0;
}

static int vwrite_get(char *buffer, const struct kernel_param *kp)
{
	return scnprintf(buffer, PAGE_SIZE, "%s\n", vresult);
}

static const struct kernel_param_ops vwrite_ops = {
	.set = vwrite_set,
	.get = vwrite_get,
};
module_param_cb(vwrite, &vwrite_ops, NULL, 0644);
MODULE_PARM_DESC(vwrite, "write 'CC [DD ...]' as a vendor-framed SET_FEATURE 0x0b (CC goes to context)");

static int vread_set(const char *val, const struct kernel_param *kp)
{
	struct hid_device *hdev;
	u8 payload[MAX_PAYLOAD], set[64], reply[64];
	u32 ctx;
	int n, set_len, ret;

	n = parse_payload(val, payload);
	if (n < 1) {
		pr_err("sunstone_ctp_cmd: vread needs 'CC [DD ...]' (e.g. \"60\" or \"9f\")\n");
		return -EINVAL;
	}
	if (vread_len < 1 || vread_len > sizeof(reply)) {
		pr_err("sunstone_ctp_cmd: vread_len %u out of range 1..%zu (Linux GET count is n)\n",
		       vread_len, sizeof(reply));
		return -EINVAL;
	}
	ctx = vctx | payload[0];
	set_len = vbuild_set(payload, n, ctx, set, true, vread_len);
	if (set_len < 0)
		return set_len;
	ret = vdo_set(set, set_len);
	if (ret)
		return ret;

	hdev = find_ctp_hid();
	if (!hdev)
		return -ENODEV;
	memset(reply, 0, sizeof(reply));
	reply[0] = 0x0b;
	ret = hid_hw_raw_request(hdev, 0x0b, reply,
				 vread_len,
				 HID_FEATURE_REPORT, HID_REQ_GET_REPORT);
	put_device(&hdev->dev);
	if (ret < 0) {
		pr_err("sunstone_ctp_cmd: vread GET_FEATURE 0x0b failed (%d)\n", ret);
		return ret;
	}
	fmt_hex(vresult, sizeof(vresult), reply, ret);
	pr_info("sunstone_ctp_cmd: vread ctx=0x%08x SET [%*ph] -> GET %d byte(s) [%*ph]\n",
		ctx, set_len, set, ret, ret, reply);
	fired++;
	return 0;
}

static int vread_get(char *buffer, const struct kernel_param *kp)
{
	return scnprintf(buffer, PAGE_SIZE, "%s\n", vresult);
}

static const struct kernel_param_ops vread_ops = {
	.set = vread_set,
	.get = vread_get,
};
module_param_cb(vread, &vread_ops, NULL, 0644);
MODULE_PARM_DESC(vread, "write 'CC' for a vendor-framed SET+GET_FEATURE 0x0b pair; reply kept whole");

module_init(ctp_cmd_init);
module_exit(ctp_cmd_exit);

MODULE_LICENSE("GPL");
MODULE_DESCRIPTION("Vendor-framed HID diagnostic channel for the Sunstone Novatek touch controller (with raw-I2C negative controls; i2c-dev returns EBUSY while i2c-hid owns the address)");
