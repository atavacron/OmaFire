# Checkpoint — 2026-12-20: video decode fixed (Mesa's MediaTek detile recursion)

**Status: fixed and live on the tablet (rootfs only, nothing flashed). Hardware decode reaches
every GStreamer GL sink and stock Clapper; `tools/video-check.sh` passes. The Mesa fix is a
one-instruction patch applied by SHA-256, with a fallback for any other Mesa. mpv and the
browsers still decode in software: nothing on desktop Linux gives them the stateless V4L2
decoder, and they play 1080p in real time as it is.**

Supersedes the diagnosis in `docs/CHECKPOINT-20261219-video-decode-regression.md` (its
"tiled NV12 cannot be imported into GL" was wrong; its workarounds are removed).

## Root cause

The decoder was never at fault, and neither is GStreamer's import. Mesa 26.3.2's panfrost
*does* accept the decoder's tiled NV12 (DRM modifier `0x0b00000000000001`, MediaTek 16L32) and
detiles it with a compute pass. The pass is what recurses:

1. A GL sink samples the imported frame: `panfrost_create_sampler_view` →
   `pan_resource_modifier_legalize` → `pan_resource_modifier_convert` (to linear, with a copy) →
   `screen->vtbl.mtk_detile` = `panfrost_mtk_detile_compute` (`pan_cmdstream.c`).
2. That pass binds the **still-tiled** source planes as shader images with
   `pipe->set_shader_images()`.
3. `panfrost_set_shader_images()` (`pan_context.c`) converts every AFBC/AFRC/**MTK-tiled**
   resource it is handed, "since images require pixel-level granularity" → back to step 1.
4. About 1,260 rounds later the `gstglcontext` thread's stack is gone: SIGSEGV, SEGV_MAPERR,
   3,800 frames all in `libgallium`.

Step 3 is the regression: Mesa commit `19022985a132`, "panfrost: Fix MTK tiled resources mapped
as shader images" (Loïc Molinari, MR !40124, authored 2026-03-25, landed 2026-07-16), added
`drm_is_mtk_tiled()` to that check. It is in 26.3.2 and still in `main` on 2026-12-20, so no
release fixes it. The October rootfs (Mesa 26.2.2, §50 of the 2026-10-08 file) predates it,
which is why the GL path worked then.

How it was pinned, for reuse: `gdb -batch -ex run -ex 'bt -40'` on the crashing pipeline gives
the bottom of the stack once the recursion is thousands deep (the top is all `libgallium`);
`info sharedlibrary` gives its base, `aarch64-linux-gnu-readelf --debug-dump=frames` the
function bounds, `objdump` plus the `adrp`/`add` string references the names
(`'mtk_detile pre-barrier'`, `'resource_modifier_convert required due to: %s'`,
`'Shader image'`). Mesa source: `git clone --filter=blob:none --no-checkout --depth 1` from
gitlab.freedesktop.org works over plain HTTPS where the web UI sits behind Anubis.

## Fix

Source (kept at
`linux/sunstone-rootfs/usr/local/share/sunstone/mesa-mtk-detile/panfrost-mtk-detile-recursion.patch`,
applies to 26.3.2 and to `main`): a context flag `in_mtk_detile`, set around the detile's own
`set_shader_images()` call, and `panfrost_set_shader_images()` skips the MTK conversion while it
is set. Application image bindings on tiled resources keep being converted.

Shipped: `usr/local/bin/sunstone-mesa-mtk-detile` in the overlay, run at every boot before the
autologin getty (`etc/systemd/system/sunstone-mesa-mtk-detile.service`, enabled in
`image/build-rootfs.sh`) and after every mesa transaction
(`etc/pacman.d/hooks/sunstone-mesa-mtk-detile.hook`). It recognises `mesa 1:26.3.2-1`'s
`libgallium-26.3.2-arch1.1.so` by SHA-256 and flips one instruction: the mask of layout vendors
`panfrost_set_shader_images()` converts is built with `movk x25, #1, lsl #48` at file offset
`0x153ed4c` (`f2e00039`), and the MediaTek bit is that `#1`; it becomes `#0` (`f2e00019`). Copy,
patch the copy, verify the copy's hash, rename: a process with the old file mapped never sees a
half-patched page. The binary patch is broader than the source fix (no conversion of tiled
application image bindings either); nothing on the tablet binds such images.

| state of `libgallium` | action |
|---|---|
| `b497da5e…` (pristine, same bytes in the tablet and in `build/rootfs`) | patch → `f3c68749…`, remove the fallback |
| `f3c68749…` | nothing; remove the fallback |
| anything else (new Mesa, missing) | leave it, install the fallback, warn in the journal |

The fallback is the 2026-12-19 workaround, now system-wide and script-managed, from templates
in `usr/local/share/sunstone/video-fallback/`: `/etc/environment.d/95-sunstone-video-sink.conf`
(`GST_PLUGIN_FEATURE_RANK=waylandsink:300,glimagesink:0`, hardware decode with the CPU detile
for autovideosink players) and a `/usr/local/bin/clapper` wrapper (marked, so the script removes
only its own). It takes effect at the next login. So a Mesa upgrade can cost speed, never
playback. `pacman -Qkk mesa` reports one altered file: that is this. Rebuilding Mesa with the
source patch was not done (a full LLVM build on a 3.6 GB tablet is hours); with the fix upstream
the whole thing can be deleted.

## Verification

All on the tablet, rootfs `mesa 1:26.3.2-1`, `gst-plugins-bad 1.28.10-2`, kernel 7.2.3-#29.
Clips: 6 s of `lavfi mandelbrot`, encoded on the PC (`h264-1080p60`, `h264-720p`, `hevc-1080p`,
`vp9-1080p`, `av1-1080p`).

* **`tools/video-check.sh`** (on the tablet, ~1.5 min, clips in `~/lab/video-check/`): the
  decoder's luma through the CPU detile equals ffmpeg's software decode, and through the GL
  path (glupload, panfrost detile, gldownload) equals the CPU detile, **every frame**: 360, 180,
  180, 180, 180. PASS. Chroma is not compared (the GL path resamples it through RGB: 35 dB
  against the CPU path, same means). Before the fix the GL path crashed in every clip.
* **`glimagesink`, 1080p60**: SIGSEGV before; now 360 frames drawn, 0 dropped, 6.4 s wall for
  6 s of video, 1.33 s of CPU (1.56 s in a second run). The waylandsink fallback costs 5.4 s of
  CPU for the same clip; `openh264dec` takes 13.4 s and 2.2× real time, so demoting the decoder
  to software would not have kept up at 1080p60 either.
* **Stock Clapper** (no wrapper, default `clappersink`, as the menu launches it): the fractal
  clip renders letterboxed inside its 574×574 window, 0 errors in the log. `gst-play-1.0`
  plays to EOS with and without the old rank.
* **A mid-stream EOS drops one frame** (`identity eos-after=N` on a decoder: hardware frame 8
  missing, the rest shifted). Not seen at the natural end of a file (300 of 300 frames on the
  demo clip), so it only touches a stop or seek mid-stream; not chased.

## Corrections to earlier notes

* The 2026-12-19 Clapper "flakiness under rapid kill/relaunch" was a clapper process left
  running since 15:35 that day with the single-instance D-Bus name: every new launch handed it
  the file and waited, with no window of its own. Killed; Clapper launches normally.
* `packaging/gst-v4l2codecs-sunstone` is not needed: stock 1.28.10 sets the buffer's video meta
  to the display size and its frames are bit-exact on 720p (no squeeze). Marked retired.

## mpv and browsers (measured, left as they are)

| app | 1080p clip | result |
|---|---|---|
| mpv 0.42, `--vo=gpu` | H.264 60 fps | real time, 12.3 s CPU per 6 s |
| mpv | HEVC / VP9 / AV1 30 fps | real time, 9.3 / 8.0 / 13.5 s CPU |
| Chromium 159, local file | H.264 60 fps | 20 of 360 frames dropped, ~1.25 cores |
| Chromium | VP9 30 fps / AV1 30 fps | 5 of 180 dropped / 0 of 180 |

mpv 0.42 offers `vaapi`, `nvdec` and `vulkan` hwdecs only, and there is no VA-API driver for
panfrost. Chromium's V4L2 decoder is ChromeOS-only and knows no MM21. Firefox is software-only
on Linux. Giving them the hardware decoder is its own project: FFmpeg's V4L2 request-API
hwaccels (Kwiboo's fork, `v4l2-request-n8.1`) have no MM21 output, mpv has no DRM-PRIME interop,
so the realistic shape is that fork plus MM21-with-modifier output, a VA-API bridge on top
(`libva-v4l2-request`), Chromium's `VaapiVideoDecoder`, and panfrost's detile (which works
now). The distro `ffmpeg` is 9.1, the fork 8.1: a separate mpv build, not a system replacement.

## Tablet as left

* `libgallium` patched (`f3c68749…`), `sunstone-mesa-mtk-detile.service` enabled (its first
  boot run will be the "patched, nothing to do" branch; the tablet was not rebooted, see the
  guardrails), hook installed, the old `/usr/local/bin/clapper` wrapper removed, the user
  drop-in `~/.config/environment.d/95-sunstone-video-sink.conf` deleted. The running session
  still carries `GST_PLUGIN_FEATURE_RANK` from it until the next login: that only keeps
  autovideosink players on waylandsink; Clapper and `glimagesink` are on the GL path now.
* Applied with `sudo bash /home/alarm/lab/video-fix/install.sh` (staging since removed): the
  overlay files installed with `build-rootfs.sh`'s rules, the wrapper removed, the script run,
  the unit enabled.
* `~/lab/video-check/` holds the clips and a copy of `tools/video-check.sh` (31 MB); everything
  else from the lab is gone. `build/rootfs` carries the same pristine `libgallium`, so the
  image build gets the patch at its first boot through the unit.
* Not run: an image build with the new overlay and the enable line.

## Next

1. **Send the fix upstream**: the patch, the backtrace summary above, and the reproducer
   (any MediaTek tiled dmabuf sampled in GL on 26.3.2). MR against
   `gitlab.freedesktop.org/mesa/mesa`, panfrost reviewers. Once a release carries it, drop
   `sunstone-mesa-mtk-detile` and the fallback.
2. Hardware decode in mpv and Chromium, if wanted: see the shape above. Worth it for battery
   and 60 fps, not for playability.
3. Encoder (`video_encoder`, larb 19 disabled), unchanged.
