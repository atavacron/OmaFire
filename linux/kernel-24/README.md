# Kernel #24

#23 (`../kernel-23/`) plus sound: ALSA/ASoC for the MT8188 AFE and the MT6359 codec, the GPIO
speaker amplifier, MT6359 accdet and USB audio.

- `sound.fragment`: CONFIG_SOUND/SND/SND_SOC=m, SND_SOC_MEDIATEK/MT8188/MT8188_MT6359=m,
  SND_SOC_MT6359(+ACCDET)=m, SND_SOC_SIMPLE_AMPLIFIER=m, SND_SOC_DMIC=m, SND_USB_AUDIO=m,
  SND_HRTIMER/SEQUENCER=m, SND_DYNAMIC_MINORS=y + SND_MAX_CARDS=32 (static minors allow only 8
  PCMs per card; the MT8188 card has 16 FEs), `CONFIG_LOCALVERSION="-sunstone24"`. olddefconfig changed nothing
  outside SND_*/SOUND (44 options in all).
- `light.fragment`: CONFIG_LTRF216A=m (LTR-578ALS ambient light sensor; modules pkgrel 5).
- `0003-iio-light-ltrf216a-add-LTR-578ALS.patch`: ltr578 entry (clear data, lux 0.8 x data /
  (gain x int) per the datasheet, references/LTR_578ALS_01_FINAL_DS_V1_4-1903823.pdf §10.1);
  modules pkgrel 6, DT compatible liteon,ltr578 (v2-AF).
- `bluetooth.fragment`: CONFIG_BT_MTKSDIO=m (MT7902 Bluetooth over SDIO function 2; modules pkgrel 7,
  Image unchanged `3ec52c29…`, build log `_k20/build24f.log`).
- `k24.config` = k23.config + the fragments (`merge_config.sh -m`, then olddefconfig).
- `0001-ASoC-mediatek-common-parse-aux-devs.patch`: the MediaTek sound card parses an optional
  `aux-devs` property (snd_soc_of_parse_aux_devs), so a simple-audio-amplifier can be wired in
  from the DT. Returns 0 without the property, so other boards are unaffected.
- `k24-tree-vs-v7.2.3.patch`: the whole source tree diff (the k21 patch + 0001).

**Reproducible build** (two clean builds gave the same Image and modules):

    export KBUILD_BUILD_VERSION=1 KBUILD_BUILD_TIMESTAMP="Mon Oct 12 03:00:00 EDT 2026" \
           KBUILD_BUILD_USER=user KBUILD_BUILD_HOST=buildhost
    cp k24.config ../build24/.config
    make O=../build24 ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- -j$(nproc) Image modules
    make O=../build24 ... INSTALL_MOD_PATH=STAGE INSTALL_MOD_STRIP=1 modules_install
    # out-of-tree, into extra/ (strip --strip-debug): panel_sunstone, sunstone_battery, mc3416

Image sha256 `3ec52c2951470a1f…`, 2 min 44 s. Modules: `linux-sunstone24-modules`
(packaging/linux-sunstone-modules, `_build=24`; pkgrel 4 = dynamic minors, Image unchanged). Boot image **v2-AC** = v2-AB's DT + audio, this
kernel: `e383bd00…`.
