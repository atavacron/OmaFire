# Checkpoint — 2026-11-05 (microphones: the SoC uplink works, the MTKAIF link delivers zeros)

Nothing flashed. Kernel #29 (`7.2.3-sunstone29-dirty`), boot image v2-AQ. Continues §44 of `CHECKPOINT-20261008-lk-log-found.md` (microphones parked 2026-10-12, ROADMAP row 2). Why now: Voxtype (dictation) is installed and needs a microphone; PipeWire has no source at all.

## State on the tablet right now (reverts on reboot)

- The machine driver `mt8188_mt6359` running is the patched out-of-tree build `/root/lab/mic/mt8188-mt6359-ulsrc.ko` (taint `O`), loaded with `rmmod`/`insmod` after stopping PipeWire. The packaged module in `/lib/modules` is untouched; a reboot puts the stock one back.
- Mixer state before the swap: `/root/lab/mic/asound-before.state` (`alsactl restore -f … 0`).
- Recordings and helpers: `/root/lab/mic/` (`afe-poke.py`, `peek.py`, `poke32.py`, `ul4-*.wav`).

## Findings (in order)

1. **UL_SRC_BE had no codec.** Our DT's sound node has a single `dai-link-0` (DL_SRC_BE → MT6359 `sound-dai <0x14 0>`). Mainline `mt8188-mt6359.c` declares UL_SRC_BE with dummy codecs and only DT `dai-link` nodes attach real ones, so the MT6359's capture DAI was never part of the card. Fix tested live: `docs/lab/mic/0001-mt8188-mt6359-ul_src-uses-dl_src-codec.patch` (UL_SRC_BE takes DL_SRC_BE's codec when it has none). After it, DAPM shows `AIF1 Capture` (mt6359) → `ADDA Capture` (AFE). The proper fix is a DT `dai-link` for UL_SRC_BE (boot image change). **Necessary, not sufficient: capture is still exact zeros.**
2. **Everything on the path powers.** During `arecord -D hw:0,10` (UL4): codec AIN0/AIN2, MIC_BIAS_0/2 (0x2526/0x252a read 0x21), PGA/ADC L/R, UL_SRC (0x238e=1), AFE_ON, AUDIF/AUD clocks, MTKAIF_TX, AIF1TX; AFE ADDA Capture/Enable, ADDA_MTKAIF_CFG, O034/O035 I168/I169, UL4; clocks `aud_adc`, `aud_afe`, `aud_a1sys(_hp)`, `top_a1sys_hp` on (`aud_ul_tml` off, as on MT8195, which works upstream without it). VAUD18 on (1.8 V, set by LK; the codec uses a dummy regulator).
3. **The SoC uplink works: AFE loopback captures.** Setting `AFE_ADDA_UL_SRC_CON0` (0x2e3c) bit 2 `UL_LOOPBACK_MODE_CTL` during playback of a 1 kHz tone put the tone on UL4 (155129 of 288000 frames non-zero on both channels, i.e. the 3 s the bit was set). So UL_SRC → I168/I169 → O034/O035 → UL4 memif/DMA are fine. **The fault is the data arriving over MTKAIF from the MT6359.** (October's UL_SRC_CON1 sine test used the MT8192 layout and proved nothing.)
4. **Both link ends are enabled and agree on protocol 2.** SoC: `AFE_ADDA_MTKAIF_CFG0` 0x80010000 (RX protocol 2, CLKINV_ADC), `SYNCWORD_CFG` 0x00636363, `RX_CFG0/1/2` 0x730/0x34330/0x30 (calibration reported OK: no "calibration fail"; delay 0). PMIC: `MTKAIF_CFG0` 0x0210, `RX_CFG0/1` 0x0730/0x4330, `SYNCWORD` 0x0063/0x6363, `AFE_AUD_PAD_TOP` 0x3000 → **0x3900** during capture (TX FIFOs on, per `mt6359_mtkaif_tx_enable`), `PAD_TOP_MON1` counting.
5. **SoC RX FIFO.** `AFE_AUD_PAD_TOP` (0x7d4) is 0x38 during capture: `RG_RX_FIFO_ON` (bit 0) is never set by the MT8188 (or MT8195) driver; MT8192's driver has a DAPM supply for it and toggles 0x38→0x39 in calibration. Setting it mid-capture changes `MTKAIF_MON0`'s top byte 0x08→0x38, but data stays zero; setting it before the capture starts (AFE held on by silent playback, so the PMIC TX FIFO comes up after it) also zero. `MTKAIF_MON1` reads 0 every time; `MON0` low bits count.
6. **Ruled out:** pinmux (GPIO101-106 are func1 AUD_CLK/SYNC/DAT_MOSI0/1, DAT_MISO0/1, claimed by `sound`; no other pins carry those functions; MISO pins input, pull-down); the topckgen test bit left by calibration (`CKSYS_AUD_TOP_CFG` 0x1000032c = 0x4 as on MT8192/MT8195; clearing it during capture: still zero); pad-sampling the link through pinctrl debugfs (reads 0 even during working playback: useless at these rates).

## Next (pick one)

1. **Read the vendor's MTKAIF receive bring-up offline** (no device risk): the Fire OS `snd-soc-mt8188-afe.ko` / `mt8188-sunstone.ko` from super/vendor (§44 already decoded the link table from them). Look for writes to AFE 0x7a0-0x7d4 (MTKAIF CFG/RX/PAD_TOP), any MTKAIF register outside that range (e.g. an RX_CFG3 or MON control), topckgen 0x320-0x33c, and PMIC 0x23b0-0x23fa, and the order relative to UL_SRC_CON0 bit 0. The vendor calibration may set RX FIFO/sync options the mainline port lacks.
2. **Stock comparison on hardware:** dump AFE 0x0000-0x3fff, topckgen 0x320-0x33c and PMIC 0x2380-0x25b0 while Fire OS records. Needs Fire OS booted: a boot-slot/flash decision for user under the guardrails.
3. Once data flows: put UL_SRC_BE in the DT (`dai-link-1 { link-name = "UL_SRC_BE"; codec { sound-dai = <&mt6359codec 0>; }; }`), add a UCM capture device so PipeWire gets a source, then Voxtype.

Bluetooth headset mics are a separate route: bluetoothd reports RFCOMM "Protocol not supported" (kernel without `CONFIG_BT_RFCOMM`), so HFP needs a kernel config change.
