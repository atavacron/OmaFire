# Kernel #21

`k21-tree-vs-v7.2.3.patch` / `k21.config`. On top of #20a (`../kernel-20/`):

1. `drivers/gpu/drm/panfrost/` reverted to v7.2.3 exactly. #19/#20's 367 lines of vendor-DT
   workarounds (uppercase IRQ names, bg3d clock looked up through mfgcfg, power domains held on
   for the uptime, `sunstone_kmsg_dump_now()` writing 256 KiB to the eMMC cache partition on every
   probe) are not needed on our own DT, where the GPU is described as mainline does for MT8370
   (`mediatek,mt8370-mali`, two core domains). Stock panfrost can now power-gate the GPU.
2. `CONFIG_MT7921S=m` (with MT76_CORE, MT76_SDIO, MT76_CONNAC_LIB, MT792x_LIB, MT7921_COMMON).
   Built in, mt7921s probed at ~1.2 s inside the initramfs and could miss the packaged firmware
   (`linux-firmware-mediatek`, rootfs only): "hardware init failed", no wlan0. As a module it loads
   from the rootfs via udev with the firmware present.

`BACKLIGHT_CLASS_DEVICE` stays `=m` on purpose: `=y` would break the `backlight.ko`-dependent
modules shared with #19 in `/lib/modules/7.2.3-dirty` (the v2-C fallback). vermagic unchanged.

Module install (shared dir with #19): the six mt76 .ko files under
`kernel/drivers/net/wireless/mediatek/mt76/`, #21's `modules.builtin{,.modinfo}` (the old ones kept
as `.k19`), then `depmod -a 7.2.3-dirty`. On #19, udev's attempt to load mt7921s.ko next to the
built-in driver fails on duplicate symbols, harmlessly.

Image sha256 `a1042a07…` (gzip -9n `03310b11…`).
