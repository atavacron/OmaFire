# Fingerprint sensor (power key)

State as of 2026-10-13. The sensor is a Goodix GF3626ZS1 (Milan family) whose SPI bus belongs to the secure world: the Goodix trusted application in OP-TEE 3.14 (`<uuid>`, from Fire OS) drives the sensor, and Linux only switches power, reset and its interrupt.

## Working

- **OP-TEE**: `/dev/tee0` through the lab module `sunstone_optee_live` (adds `/firmware/optee` at runtime); `optee-client` 3.14.0 installed (`packaging/optee-client`), the nine Fire OS TAs in `/usr/lib/optee_armtz`. `tools/optee-ta-open.c` opens a session to the Goodix TA (and six others).
- **Kernel side of `/dev/goodix_fp`**: `linux/sunstone-mods/goodix_fp_tee` (driver, DT `goodix,fp-tee`: power `pio 113`, reset `pio 117` active low, IRQ `pio 9` rising, wakeup-source) and `sunstone_fp_live` (lab DT node). A reset gives 4 IRQs; an un-initialized, powered sensor pulses ~50 IRQ/s, so it starts powered off.
- **Sensor detection**: `GF_CMD_DETECT_SENSOR` succeeds once the secure world's clock request is answered (below); the TA returns the sensor configuration (chip type 0x2b = GF_CHIP_3626ZS1, series 1 = Milan).

## Key finding: MediaTek REE clock control (OP-TEE RPC 0x10)

Before it uses the fingerprint SPI controller, the secure world sends OP-TEE RPC `0x10` asking the normal world to enable a named clock group. Fire OS's kernel (`CONFIG_OPTEE_REE_CLK_CTRL`, vendor `optee.ko`: `optee_clkctrl_init`, `handle_rpc_func_kree_clock_control`; RPC 14 is a console flush) answers it; mainline OP-TEE forwards it to `tee-supplicant`, which rejects it ("Cmd [0x10] not supported"), and the TA then reports `GF_ERROR_SENSOR_NOT_AVAILABLE` (1062).

- Message: one `VALUE_INPUT` parameter; `a`+`b` = clock-group name (up to 16 chars), `c` = 1 enable / 0 disable; result 0, or `0xffff000a` when the group is unknown or the clock fails.
- Groups are the child nodes of the vendor DT's OP-TEE node: `gcpu`, `ecc`, `spi_fpr { clocks = <&infracfg_ao CLK_INFRA_AO_SPI4>; }` (`spi@11018000`).
- Lab proof: `sunstone_spiclk_live` (holds the SPI clocks on) plus a `tee-supplicant` patched to answer `0x10` with success → DETECT status 0.
- Durable fix, done: kernel #27 (`linux/kernel-27`, patch 0003) answers RPC `0x10` with clock groups from the OP-TEE DT node; v2-AM adds the OP-TEE (`spi_fpr`) and fingerprint nodes. Flashed 2026-10-13: DETECT works with the stock tee-supplicant and no lab modules. Still to describe: the `gcpu` and `ecc` groups (the secure world asks for `gcpu`; mapping in `linux/kernel-27/README.md`).

## Initialization works (2026-10-14, v2-AN)

`gf-cmd --power 1000:544:0x218=04 1001:0x158 1005:100` (one TA session) → all three return 0:

- `GF_CMD_DETECT_SENSOR` (1000): config block at 0x60 (chip type 0x2b GF3626ZS1, series 1 Milan, …).
- `GF_CMD_INIT` (1001, 0x158 B, sent zeroed = first run without cached OTP): sensor parameters
  from 0x60 (0xa0, 0x24, 0x2c, 0xa0, 0xa0, 0x0a, …) and the sensor's OTP blob at 0x8c, length
  at 0x14c (0x40 = 64 bytes, starting with the ID string `S3R531.`). Fire OS caches the blob in
  its data directory and passes it back in later INITs (the TA then skips re-reading it).
- `GF_CMD_INIT_FINISHED` (1005, 100 B): returns 0x010e at 0x60.
- The secure world requests the `gcpu` clock group during these commands (still undescribed).

## Enroll mode (2026-10-14, v2-AP)

After DETECT, INIT and INIT_FINISHED in one session, `GF_CMD_ENROLL` (1007, 0xb0 bytes: group
id at 0x60, a 69-byte hw_auth_token at 0x6a, sent zeroed) returns 0. The sensor then interrupts
and `GF_CMD_IRQ` (1016, 0x4ffa8-byte buffer) returns 0. `gf-cmd` has a `wait[:SECONDS]` step for
the interrupt. Touches on the power key raise sensor interrupts (counted in sysfs), but with
this sequence the IRQ replies carry only the zero header. Adding the Android order before ENROLL
works command by command: `GF_CMD_SET_ACTIVE_GROUP` (1014, 100 B, group id at 0x60) returns 0,
`GF_CMD_PRE_ENROLL` (1006, 0x68 B) returns 0 with an 8-byte challenge at 0x60. Decoding the
enroll flow further is still open.

## Enroll vs authenticate (2026-10-14, v2-AQ)

The capture path is being reverse-engineered with `tools/gf-enroll.c` (full session: DETECT, INIT,
INIT_FINISHED, SET_ACTIVE_GROUP(0), then enroll or authenticate, then GF_CMD_IRQ on each touch).

- **ENROLL (1007)** returns status 0 but does **not** arm the sensor: a finger on the glass
  raises no finger-detect interrupt, and the IRQ reply's event mask (reply+0x60) stays 0. ENROLL
  carries a 69-byte `hw_auth_token` at 0x6a that we send zeroed; Android fills it from gatekeeper
  after the user authenticates with the PIN/password (PRE_ENROLL (1006) returns the 8-byte
  challenge the HAT must echo). Without a valid HAT the TA accepts the command but never starts
  enroll. This is the enroll blocker.
- **AUTHENTICATE (1010, 0x78 B, operation id at 0x60, no HAT)** returns 0 and **does arm the
  sensor**: a real touch produced IRQ reply event mask **0x00000002 with cont (reply+0x4ff9c) = 2**
  (cont==2 means the HAL re-sends IRQ for the next step of the same touch, without waiting for a
  new hardware interrupt). The IRQ command's input buffer is set before the call: reply+0x4fd65 =
  0x2000000, reply+0x4fd94 = 0x200, reply+0x4ff9c = 1.

So authenticate is the way in without Android's gatekeeper. Open: decode the per-touch event
sequence (the cont==2 continuation: finger-down, image, match/no-match, matched finger id) and the
match result fields; then an enroll path that works without a HAT (candidate:
GF_CMD_TEST_UNTRUSTED_ENROLL / OPERATION_TEST_UNTRUSTED_ENROLL, the factory enroll that skips the
HAT). Note: polling GF_CMD_IRQ without a real hardware interrupt reports nothing, so capture must
be driven from the sensor's finger-detect interrupt.

## TA calling convention (Fire OS libgf_ca / libgf_hal)

`TEEC_InvokeCommand(session, 1, p0 = MEMREF_TEMP_INOUT {struct buffer}, p1 = VALUE_INOUT {a = GF_CMD id, b = HAL status on return})`. Ids and status codes come from the HAL's own tables (`cmd_id_table`, `err_table`): e.g. 1000 DETECT_SENSOR (544-byte buffer), 1001 INIT (0x158), 1005 INIT_FINISHED (100), 1007 ENROLL, 1010 AUTHENTICATE, 1013 REMOVE, 1015 ENUMERATE, 1016 IRQ. `tools/gf-cmd.c` sends one command and dumps the reply.

## Next

1. `gcpu` / `ecc` clock groups: in the board DT (vendor indices: `gcpu` = `CLK_INFRA_AO_GCPU`,
   `_66M_BCLK`, `_133M_BCLK`; `ecc` = `CLK_TOP_ECC` + `CLK_INFRA_AO_ECC_66M_HCLK`), boot image
   v2-AQ (kernel #29) **flashed 2026-10-14**: "3 REE clock group(s)", init without any "unknown group",
   enable counts balanced afterwards.
   Plumbing done 2026-10-14: the Fire OS TAs are a package (`packaging/fireos-optee-tas`,
   proprietary, built from the local extraction); Omarchy's `omarchy-hw-fingerprint` reports the
   TEE reader once a libfprint driver installs `/usr/share/libfprint/goodix-tee.ready`
   (tools/omarchy-arm 202389d4).
2. ~~Init sequence~~ (works, above); next the enroll / verify flow: ENROLL (1007) puts the TA in enroll mode, each sensor IRQ is answered with GF_CMD_IRQ (1016), which reports finger down / image / progress.
3. A libfprint driver → fprintd → Omarchy's fingerprint setup (PAM).

Lab tools: `linux/sunstone-mods/sunstone_spiclk_live` (SPI clocks on, `mask=`), `sunstone_reg_on` (hold named regulators on; the MT6359 LDOs refuse without DT constraints).
