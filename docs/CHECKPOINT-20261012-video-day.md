# Checkpoint — 2026-10-12 end of day (Bluetooth, RTC, GPU DVFS, hardware video)

Detail for everything below is in `docs/CHECKPOINT-20261008-lk-log-found.md` §46-§50. This
file is the resume card.

## State of the tablet

* **p20 = v2-AK** (`e2308c92…`): kernel #25 (= #24 + `linux/kernel-25/0001` mtk-smi legacy
  TF-A IOMMU SMC layout), initramfs-24, DT with RTC, GPU DVFS (stock OPP table + speed bin,
  vgpu/vsram_gpu coupled as geralt, SRAM rail not always-on), VDO/VPP IOMMUs, larb21/23, the
  video decoder, SCP core 0 (DRAM 0x50000000, VREQ pin). Fallbacks in `/root/lab/`:
  boot-v2AJ.img (kernel #24, no IOMMUs/SCP), boot-v2AG.img (RTC, no DVFS), boot-v2AF.img.
* Module packages installed: linux-sunstone25-modules **7.2.3-2** (vcodec extended-VSI patch
  `linux/kernel-25/0002`), linux-sunstone24-modules 7.2.3-7 (btmtksdio), 23 and 22 kept.
* Userspace: bluez enabled; GStreamer 1.28.8 set (bad plugins for v4l2codecs); patched
  `/usr/lib/gstreamer-1.0/libgstv4l2codecs.so` (backup `.pacman`; source and patch in
  `packaging/gst-v4l2codecs-sunstone/`, build tree `~alarm/build/gst/`); glmark2; Clapper +
  gst-plugin-gtk4. Test clips in `/tmp` on the tablet (lost on reboot; recipe: checkpoint §49).
* Desktop up, Wi-Fi/SSH, Bluetooth icon in the bar (pairing untested), RTC time from boot.

## Done today

1. Bluetooth: `btmtksdio` on the MT7902's second SDIO function (CONFIG_BT_MTKSDIO=m, modules
   pkgrel 7), BlueZ, scan works. (§46)
2. RTC: MT6359 RTC node enabled; rtc0 at 3.7 s, preloader checks unaffected (year shown as
   2094 there; harmless). Needed a lab module to add the MFD cell for the live test. (§47)
3. GPU DVFS 390-950 MHz, 575-750 mV, glmark2 311 → 521. Two failed images on the way:
   coupled rails need `regulator-coupled-max-spread` on both nodes, and the MediaTek coupler
   refuses enable-time balancing of the SRAM rail unless its use_count is 0, so no
   `regulator-always-on` on vsram_gpu. (§48)
4. Hardware video decode: Amazon's TF-A only takes the vendor layout of the IOMMU SMC
   (a1 = (3 << 8) | larb); mtk-smi patched to fall back to it; IOMMUs on; SCP boots the
   geralt firmware; decoder probes. The firmware speaks the extended VSI without advertising
   it and its `vdec_h264_slice_info_ext` has `reserved` after `crc`; vcodec patched. H.264,
   HEVC, VP9, AV1 bit-exact vs ffmpeg (`tools/detile-mm21.py`). (§49)
5. Playback: GStreamer v4l2codecs set the video meta to the padded size → videoconvertscale
   scaled it; patched. GL sinks detile on the GPU: 1080p60 at 0 drops, ~15 % CPU, playbin3
   picks glimagesink by itself; Clapper plays. (§50)

## Open / next

* Microphones (AFE uplink zeros, §44) — parked by the operator; then the voice pipeline
  (ROADMAP row 2b).
* Bluetooth pairing with a real device (audio sink → PipeWire).
* Video: gst-plugins-bad-sunstone package when the repo version moves (the dropped-in plugin
  is overwritten by upgrades); upstream the two GStreamer/kernel fixes; mpv/ffmpeg/browsers
  have no stateless-V4L2 path; encoder (video_encoder + larb19 disabled); AV1 VSI size
  mismatch message is harmless.
* GPU thermal throttling untested; vsram_gpu now switches with MFG1 (watch for anything that
  needed vsram_others).
* Remaining hardware rows: USB-C host/PD, suspend/resume, fuel gauge, keyboard cover,
  cameras (ROADMAP § Hardware support).

## Guardrails (unchanged)

Flash only with explicit approval; dd + fsync + sha256 readback of 4239 pages, then
`systemctl reboot` (fine since v2-U). Module trees only via packages. In-tree module
rebuilds with `make O=../buildN M=…` leave the .ko in the source tree. Never read the pwrap
regmap in debugfs. Hyprland-stack packages only as a previewed matched set.
