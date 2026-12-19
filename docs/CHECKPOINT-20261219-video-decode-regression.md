# Checkpoint — 2026-12-19: video playback regression (hardware decode crashes in the GL sink)

**Status: open. Hardware H.264 decode works to `waylandsink`; it segfaults when the
frames reach a GL sink. Clapper is broken. Nothing flashed; this is a software-stack
regression in the running rootfs (Mesa 26.3.2 + GStreamer 1.28.10).**

## How it surfaced

Recording the README's hero video. `clapper` crashed on every clip; `gst-play-1.0` crashed
on every clip; mpv played but felt slow. The README claims (written from the kernel-#25 era,
~2026-10-12): *"Hardware video decoder (H.264, HEVC, VP9, AV1) … verified bit-exact; 1080p60
plays without drops in GStreamer players such as Clapper"* and *"Clapper video player using the
hardware decoder"*. Both are false on the current rootfs.

Clips used (all reproduced the crash): H.264 Constrained Baseline 1280×720, Main 1920×1080,
High 1280×720, High 1080×1920.

## Evidence — the decoder is not the problem

| pipeline (`gst-launch-1.0`, same file) | result |
|---|---|
| `h264parse ! v4l2slh264dec ! fakesink` | **OK** |
| `h264parse ! v4l2slh264dec ! videoconvert ! waylandsink` | **OK — hardware decode, on screen** |
| `h264parse ! v4l2slh264dec ! glimagesink` | **SEGV** |
| `h264parse ! v4l2slh264dec ! videoconvert ! glimagesink` | **SEGV** (so it is not the dmabuf import: a CPU copy still crashes) |
| `h264parse ! openh264dec ! glimagesink` | **OK** (the GL sink is fine with software frames) |

Each piece alone works. Only *stateless-V4L2-decoded frames into a GL sink* crashes.

## Root cause (from the captured core)

`coredumpctl` had the cores (`/var/lib/systemd/coredump/`, no root needed to list):

```
PID 13080 (gst-play-1.0)   TID 13092 (gstglcontext)
Signal: 11 (SEGV)  si_code: SEGV_MAPERR        <- stack overflow
#0 .. #18   libgallium-26.3.2-arch1.1.so
frames #9-#18 repeat: +0x153b00c -> +0x153ed8c -> +0x158052c  (unbounded recursion)
```

Infinite recursion inside **Mesa 26.3.2 Gallium (Panfrost)** on GStreamer's GL-context thread,
when the GL sink consumes the stateless decoder's frames. `SEGV_MAPERR` (not a bad pointer) plus
the repeating frame cycle = stack exhaustion.

## mpv is a separate, quieter failure

mpv does not crash, but it never engages the hardware decoder:

* `--hwdec=v4l2m2m` → *"Unsupported hwdec"* (the valid name here is `v4l2m2m-copy`).
* `--hwdec=v4l2m2m-copy` → accepted, **but `hwdec-current` reports `no`**.
* CPU time for 8 s of 1080×1920 is the same either way: **11.4 s user with `--hwdec=no` vs
  11.3 s user with `--hwdec=v4l2m2m-copy`** → software decoding both times.
* `h264_v4l2m2m` is listed in mpv's codec list, so the wrapper exists; it is simply not selected.

## What works today

| want | use |
|---|---|
| hardware decode, on screen | `GST_PLUGIN_FEATURE_RANK=waylandsink:300,glimagesink:0 gst-play-1.0 FILE` (prerolls and plays) |
| any playback at all | `mpv FILE` (software decode) |
| Clapper | **broken** — it uses its own GL-based sink, so ranking `waylandsink` first does not help it; it still segfaults |

There is **no hardware encoder in use anywhere**: `wf-recorder` (the port's screen recorder) encodes
with libx264 on the CPU. `/dev/video0` is `mtk-vcodec-dec` (decode only, as expected).

## Regression timeline

* The README's claims date from the kernel-#25 era (~2026-10-12).
* The current desktop rootfs was rebuilt/installed **2026-12-18** and carries
  `mesa 1:26.3.2-1`, `gstreamer 1.28.10-2`, `gst-plugins-bad 1.28.10-2` (all installed 2026-12-18
  10:48). `libgstv4l2codecs.so` is dated 2026-12-15.
* No `gst-libav`/`avdec_h264` present; the software H.264 decoder is `openh264dec`.

## Next steps

1. **Is it Mesa-version-specific?** Downgrade `mesa` to the previous release and re-run
   `gst-launch-1.0 filesrc location=clip.mp4 ! qtdemux ! h264parse ! v4l2slh264dec ! glimagesink`.
   Reversible; needs root. (Command handed to the owner.)
2. If yes → pin/hold Mesa, or report upstream (Mesa Gallium + GStreamer GL + v4l2codecs).
3. If no → bisect GStreamer (`gst-plugins-bad` 1.28.10 / `libgstv4l2codecs.so`).
4. Get a symbolized backtrace for an upstream report: the core needs Mesa's debug symbols
   (`debuginfod` or `mesa` debug package) — `coredumpctl gdb` with them installed.
5. Workaround to ship in the image meanwhile: rank `waylandsink` above `glimagesink` for
   GStreamer apps (environment drop-in), and note that Clapper specifically needs its sink fixed.
6. Fix the README's video claims to match reality until this is resolved.
