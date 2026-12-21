# Checkpoint — 2026-12-19: video playback regression (hardware decode crashes in the GL sink)

> **Superseded 2026-12-20 by `docs/CHECKPOINT-20261220-video-decode-fix.md`.** The crash was
> Mesa's panfrost detile recursing, not an import that cannot work; the fix is a one-instruction
> patch applied at boot, and the env drop-in and Clapper wrapper below are removed. The Clapper
> "flakiness" was a leftover clapper process holding the single-instance name. Kept as written.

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

## Root cause (pinned)

`v4l2slh264dec` emits **`NV12_16L32S`** — MediaTek's *tiled* NV12 (confirmed from its output caps) —
and GStreamer's GL sink recurses infinitely trying to import that tiled buffer into Mesa. Proof by
forcing a linear format before the sink:

| pipeline | result |
|---|---|
| `dec ! glimagesink` | SEGV |
| `dec ! videoconvert ! glimagesink` | SEGV (videoconvert passes the tiled format through) |
| `dec ! videoconvert ! video/x-raw,format=I420 ! glimagesink` | **OK** |
| `dec ! videoconvert ! video/x-raw,format=RGBA ! glimagesink` | **OK** |
| `dec ! glupload ! glcolorconvert ! glimagesink` | SEGV (glupload cannot take `NV12_16L32S`) |
| `dec ! videoconvert ! waylandsink` | **OK** |

So: *tiled NV12 out of the v4l2 decoder + GL import* is the failing pair. Decode is fine; the sink is
fine with linear formats; only the tiled buffer breaks the GL path.

### The core, for reference

```
PID 13080 (gst-play-1.0)   TID 13092 (gstglcontext)
Signal: 11 (SEGV)  si_code: SEGV_MAPERR        <- stack overflow
#0 .. #18   libgallium-26.3.2-arch1.1.so
frames #9-#18 repeat: +0x153b00c -> +0x153ed8c -> +0x158052c  (unbounded recursion)
```

`libgallium` is stripped, so `gdb` gives addresses only (`0x17b18d0` at the crash frame). A symbolized
trace needs Mesa debug symbols (no `debuginfod` configured on the tablet).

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
| hardware decode, on screen (GStreamer) | force a linear format before the sink: `… v4l2slh264dec ! videoconvert ! video/x-raw,format=I420 ! glimagesink` |
| hardware decode in an app that can't be given a capsfilter | `GST_PLUGIN_FEATURE_RANK=waylandsink:300,glimagesink:0 gst-play-1.0 FILE` (prerolls and plays) |
| any playback at all | `mpv FILE` (software decode) |
| Clapper | **broken** — it uses its own GL-based sink, so neither ranking `waylandsink` first nor a capsfilter reaches it; it still segfaults |

There is **no hardware encoder in use anywhere**: `wf-recorder` (the port's screen recorder) encodes
with libx264 on the CPU. `/dev/video0` is `mtk-vcodec-dec` (decode only, as expected).

## Regression timeline

* The README's claims date from the kernel-#25 era (~2026-10-12).
* The current desktop rootfs was rebuilt/installed **2026-12-18** and carries
  `mesa 1:26.3.2-1`, `gstreamer 1.28.10-2`, `gst-plugins-bad 1.28.10-2` (all installed 2026-12-18
  10:48). `libgstv4l2codecs.so` is dated 2026-12-15.
* No `gst-libav`/`avdec_h264` present; the software H.264 decoder is `openh264dec`.

## Fix (shipped in the overlay, 2026-12-19)

Two files, both overlay-only, no rebuild:

| file | what |
|---|---|
| `linux/sunstone-rootfs/home/alarm/.config/environment.d/95-sunstone-video-sink.conf` | `GST_PLUGIN_FEATURE_RANK=waylandsink:300,glimagesink:0` — demotes the GL sink so `autovideosink` picks `waylandsink`, which does not claim the tiled format; GStreamer then inserts a `videoconvert` and the hardware decoder still does the decode. Fixes every autovideosink-based player. |
| `linux/sunstone-rootfs/usr/local/bin/clapper` | a wrapper that runs `/usr/bin/clapper --video-sink="videoconvert ! video/x-raw,format=I420 ! gtk4paintablesink"`. Clapper hardcodes `clappersink` and demoting it by rank does not help (it is requested by name), so the flag is the only lever; `usr/local/bin` precedes `/usr/bin` in PATH, so the menu's `Exec=clapper` hits the wrapper. The sink is a **pipeline**, not a bare element — see the sink table below. |

### Choosing Clapper's sink (every embeddable sink fails on the tiled format its own way)

| sink | result |
|---|---|
| `clappersink` (Clapper's default) | SIGSEGV — recursion in Mesa Gallium |
| `glimagesink` | SIGSEGV — same |
| `gtk4paintablesink` alone | window opens, but `Gdk-CRITICAL: Failed to download 1080x1920 dmabuf texture (format NV12:0xb00000000000001)` on every frame and no picture (that modifier *is* the MTK tiled layout) |
| `videoconvert ! gtk4paintablesink` | still fails — `videoconvert` has a fast path for the tiled format and passes it through instead of converting |
| **`videoconvert ! video/x-raw,format=I420 ! gtk4paintablesink`** | **works** — 0 errors, renders inside Clapper's own window |
| `videoconvert ! video/x-raw,format=I420 ! glimagesink` | 0 errors, but `glimagesink` is standalone: Clapper pops the video into its own window and shows "External video output / Used video sink cannot be embedded within application window" |
| `waylandsink` (first attempt, wrong for this app) | plays, no crash — but same pop-out plus the same "External video output" error; fine for `autovideosink`-based players, wrong for Clapper |

The lesson: for Clapper the sink must be *both* embeddable *and* fed a linear format, so the fix is a pipeline that forces the conversion, not a bare sink name.

Verified on the device:

* `clapper --video-sink="videoconvert ! video/x-raw,format=I420 ! gtk4paintablesink" FILE` → window up, **0 Gdk/Gst errors**, fractal renders inside the window; screenshot differs from a bare-desktop baseline by 11.8% of pixels, matching the 574×574 window's area.
* `GST_PLUGIN_FEATURE_RANK=waylandsink:300,glimagesink:0 gst-play-1.0 FILE` → plays.
* CPU for 10 s of 1080×1920: 10.3 s user via `waylandsink` (hardware decode + CPU convert) vs 12.9 s user with the decoder demoted (software decode) — the convert costs real CPU at 1080p, but the hardware decoder still does the decode.
* `GST_PLUGIN_FEATURE_RANK=v4l2slh264dec:0` also fixes everything by forcing software decode (`openh264dec`); kept as a fallback, not shipped, because it gives up the hardware decoder.

Note the `--video-sink` flag and the env drop-in each need a fresh session (environment.d is read by
`systemd --user` at login), and the wrapper needs one `sudo install` to `/usr/local/bin`.

Installing the wrapper by hand: stage the file somewhere **persistent** (e.g. the user's home), not
`/tmp` — `/tmp` is tmpfs on this image, so a staged copy there is gone after a reboot and the
`install` then fails with "No such file or directory". And run the `install` **on the tablet**: the
repo path (`/run/media/...`) only exists on the build host, so running it there puts the wrapper on
the wrong machine. Verified working live: after a reboot the drop-in is present in the desktop
session (`/proc/<Hyprland>/environ` carries `GST_PLUGIN_FEATURE_RANK=waylandsink:300,glimagesink:0`),
so apps launched from the menu inherit it. Note `environment.d` feeds the **systemd user manager**,
not SSH shells — testing it over `ssh` shows nothing and proves nothing.

## Parked 2026-12-19 (owner's call) — where it actually stands

**Verified working:** the env drop-in. After a reboot
`GST_PLUGIN_FEATURE_RANK=waylandsink:300,glimagesink:0` is present in the desktop session's own
environment (`/proc/<Hyprland>/environ`), so every `autovideosink`-based GStreamer player now routes
through `waylandsink` and keeps the hardware decoder. `gst-play` on H.264 goes from SIGSEGV to
playing.

**Installed but NOT settled:** the Clapper wrapper (`/usr/local/bin/clapper`, installed by the owner;
staged copy was at `/home/alarm/clapper-staged`). In a clean launch it does what it should — window
up at 574×574, **0 Gdk/Gst errors**, picture renders. But it is **flaky under rapid kill/relaunch**:
the same command sometimes leaves `procs=1, clients=[]` (no window at all). Evidence it is not the
sink string: trials 2 and 3 below ran the *identical* command and disagreed.

| trial (same demo clip) | window | errors |
|---|---|---|
| `gtk4paintablesink` alone | yes | `Gdk-CRITICAL: Failed to download … dmabuf texture (format NV12:0xb0…)` every frame — no picture |
| pipeline sink, direct | **no** | — |
| the wrapper (same sink) | yes | none |
| no sink (Clapper default) | yes, then **SIGSEGV** | — |

Suspected cause of the flakiness: Clapper's GApplication single-instance / a stale D-Bus activation
entry (`busctl --user list` shows `com.github.rafostar.Clapper … activatable`) confusing a launch
that follows a kill too closely — *not* the sink itself. Not proven.

**Unfinished:** an A/B test (wrapper-with-hardware-decode vs Clapper's own
`plugin-feature-ranks='v4l2slh264dec:0'`, i.e. software decode, which is root-free and needs no
wrapper) was interrupted before it ran. That software-decode route is the fallback if the wrapper's
flakiness turns out to be real in normal use.

**If Clapper misbehaves before this is resumed**, the wrapper can be removed with
`sudo rm /usr/local/bin/clapper` to get back to stock behaviour (Clapper then crashes on H.264 as it
did before — the env drop-in still fixes the other players).

## Next steps

1. **Fix it properly, upstream.** The single defect is that GL sinks advertise `NV12_16L32S` but
   cannot import it, and recurse in Mesa instead of failing. Candidates: make `glupload`/`glimagesink`
   (gst-plugins-base) and `clappersink` (clapper) not claim the format — or handle it; add a guard in
   Mesa's import path so it errors rather than recursing; or teach `v4l2codecs` to hand out a linear
   format when the driver offers only tiled. Report to GStreamer and Mesa.
2. Symbolized trace for that report: install Mesa debug symbols (or configure `debuginfod`) so the
   `libgallium` frames resolve; the cores are in `/var/lib/systemd/coredump/`.
3. Re-test the README's HEVC / VP9 / AV1 claims once this is fixed — only H.264 was exercised here.
