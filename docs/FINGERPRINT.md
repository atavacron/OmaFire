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

## TA calling convention (Fire OS libgf_ca / libgf_hal)

`TEEC_InvokeCommand(session, 1, p0 = MEMREF_TEMP_INOUT {struct buffer}, p1 = VALUE_INOUT {a = GF_CMD id, b = HAL status on return})`. Ids and status codes come from the HAL's own tables (`cmd_id_table`, `err_table`): e.g. 1000 DETECT_SENSOR (544-byte buffer), 1001 INIT (0x158), 1005 INIT_FINISHED (100), 1007 ENROLL, 1010 AUTHENTICATE, 1013 REMOVE, 1015 ENUMERATE, 1016 IRQ. `tools/gf-cmd.c` sends one command and dumps the reply.

## Next

1. `gcpu` / `ecc` clock groups in the DT (next boot image).
2. The init sequence (DETECT → INIT → INIT_FINISHED) and the enroll / verify flow in one TA session.
3. A libfprint driver → fprintd → Omarchy's fingerprint setup (PAM).

Lab tools: `linux/sunstone-mods/sunstone_spiclk_live` (SPI clocks on, `mask=`), `sunstone_reg_on` (hold named regulators on; the MT6359 LDOs refuse without DT constraints).
