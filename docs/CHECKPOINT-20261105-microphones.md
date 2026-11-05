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

7. **PMIC pads are right.** During capture the MT6359's own pad modes read `GPIO_MODE3` (0xde) 0x249 and `GPIO_MODE4` (0xe4) 0x249, exactly `mt6359_set_capture_gpio` (clk_miso and dat_miso0/1 in audio mode); `GPIO_MODE2` 0x0001 keeps clk_mosi in audio mode for protocol 2; `GPIO_DIR0` 0.
8. **The vendor modules do what mainline does** (`work-super/mods/`, objdump): `mtk_adda_mtkaif_cfg_event` writes CFG0 0x80010000, PAD_TOP |0x8, RX_CFG2 mask 0xf100 (the delay); `mtk_adda_ul_event` UL_SRC_CON0 mask 0x600002; `mt8188_mt6359_mtkaif_calibration` the same topckgen 0x32c/0x330 sequence; the vendor `mt6359_mtkaif_tx_enable` the same 0x23ca=0x0210 and 0x23e8 0x3800→0x3900. No vendor code sets the SoC RX FIFO bit either. The module's 0x7a0-0x7d4 constants outside those functions are a register-name dump table, which also names 0x7c0/0x7c4 (not in the mainline header).

9. **The Fire OS device tree adds nothing for the link** (`docs/lab/dtb/live/base/`, the Fire OS `/proc/device-tree` dump): its sound node (`mediatek,mt8188-sound`, vendor machine) muxes GPIO101-106 func1 exactly as ours, plus GPIO121-124 func1 (PCM1 CLK/SYNC/DO/DI; already mode 1 on our kernel from LK; PCM1 is a dummy link), and has ext-amp pin states. Its AFE node carries only `mediatek,infracfg`, `topckgen`, `mediatek,memif_force_sram = <6 0xf>` and the audiosys reset; no codec node has MTKAIF properties. (The base DTB in `boot-v2A-stockdtb` has sound disabled; the dtbo/LK fill it.)

So the software that drives the link is the same on Fire OS and on our kernel. What differs must be state these modules do not set: firmware (preloader/LK/ATF) initialisation, the vendor DT's properties for the AFE or codec, or a register in the AFE/topckgen/PMIC space nobody has compared yet.

## Next (pick one)

1. ~~Read the vendor's MTKAIF receive bring-up offline~~ done (finding 8): identical. the Fire OS DT's audio nodes are compared too (finding 9): nothing link-related differs. **Offline routes are exhausted.**: the Fire OS `snd-soc-mt8188-afe.ko` / `mt8188-sunstone.ko` from super/vendor (§44 already decoded the link table from them). Look for writes to AFE 0x7a0-0x7d4 (MTKAIF CFG/RX/PAD_TOP), any MTKAIF register outside that range (e.g. an RX_CFG3 or MON control), topckgen 0x320-0x33c, and PMIC 0x23b0-0x23fa, and the order relative to UL_SRC_CON0 bit 0. The vendor calibration may set RX FIFO/sync options the mainline port lacks.
2. **Stock comparison on hardware:** dump AFE 0x0000-0x3fff, topckgen 0x320-0x33c and PMIC 0x2380-0x25b0 while Fire OS records. Needs Fire OS booted: a boot-slot/flash decision for user under the guardrails.
3. Once data flows: put UL_SRC_BE in the DT (`dai-link-1 { link-name = "UL_SRC_BE"; codec { sound-dai = <&mt6359codec 0>; }; }`), add a UCM capture device so PipeWire gets a source, then Voxtype.

Bluetooth headset mics are a separate route: bluetoothd reports RFCOMM "Protocol not supported" (kernel without `CONFIG_BT_RFCOMM`), so HFP needs a kernel config change.

## SOLVED (same day): the mic type

The Fire OS device tree (`docs/lab/dtb/live/base/pwrap@10024000/mt6359/mt6359codec/`) sets `mediatek,mic-type-0 = 3`, `mic-type-1 = 1`, `mic-type-2 = 3`, `dmic-mode = 0`: the built-in mics on AIN0/AIN2 are **DCC** (DC-coupled), the headset mic on AIN1 is ACC. Our DT's `pmic/audio-codec` node sets all three to **0 (IDLE)**. Found by reading Fire OS's audio HAL (`audio.primary.mt8188.so` from vendor.img: `setMicType`, `UPLINK_SET_AMICDCC_BUFFER_TIME_MS`), then the vendor codec's DT properties. With mic types IDLE the PMIC sent a valid MTKAIF stream of zero samples.

Fix, running on the tablet and surviving reboots (the initramfs carries no modules, depmod searches `updates` first):

- `/usr/lib/modules/7.2.3-sunstone29-dirty/updates/sunstone/snd-soc-mt6359.ko` (sha256 `2db263cc…`): `docs/lab/mic/0002-mt6359-sunstone-mic-types-dcc.patch`, all-IDLE mic types become 3/1/3.
- `…/updates/sunstone/mt8188-mt6359.ko` (sha256 `73fc0c14…`): patch 0001, UL_SRC_BE gets DL_SRC_BE's MT6359 codec.
- Built out of tree against `_k20/build29` (`make -C _k20/src O=build29 M=<dir>`, host GCC 16.2.0 vs 16.1.0 as for the other extra modules), `strip --strip-debug`. Undo: delete `updates/sunstone/` and `depmod -a 7.2.3-sunstone29-dirty`.
- UCM `HiFi.conf` gains `SectionDevice."Mic"` (Fire OS's builtin_Mic_DualMic path; PCM 10 = UL4; PGA1/2 = 12 dB). PipeWire: `alsa_input.platform-sound.HiFi__Mic__source`, the default source. Backups `/root/deploy-mic-20261105/`.

Verified: steady room noise ~-70 dBFS after a 0.25 s DCC start-up surge; a 1 kHz tone from the speaker rises -120 → -59 dBFS only while it plays (700 Hz reference stays ~-105); `spd-say` speech recorded through PipeWire and `voxtype transcribe` returned "The quick-from-fox jumps over the lazy dog. Microphones are working on the fire tablet."

Left: put both fixes in the DT (`audio-codec` mic types 3/1/3, a `dai-link-1` UL_SRC_BE → `<&mt6359 0>`) with the next boot image, then drop the two modules; until then the image needs them too (it ships kernel #29's packaged modules: add them to `linux-sunstone29-modules` pkgrel 4 or the overlay). Not yet verified across a reboot on the tablet. Mic gain tuning; the headset mic (AIN1, ACC) untested.

Then: the bar mic did nothing. Voxtype logged each tap ("Recording started (external trigger)") and failed with "Audio connection failed": it records from ALSA `default`, and `pipewire-alsa` was not installed, so `default` was the raw card (device 0, playback only). Installed `pipewire-alsa` 1:1.6.10-1 on the tablet (and `image/packages.txt`); after a Voxtype restart, `voxtype record start` shows `recording` and the tap toggles. The bar mic stays dim when idle and lights while recording.
