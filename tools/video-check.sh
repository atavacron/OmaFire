#!/usr/bin/env bash
# video-check.sh - hardware video decode check for the Fire Max 11. Run it ON THE TABLET.
#
#   tools/video-check.sh [CLIPDIR]          default ~/lab/video-check
#
# Every frame the mtk-vcodec decoder delivers must match ffmpeg's software decode, luma bit
# for luma, on both ways a player can take the tiled NV12 it outputs:
#   cpu  videoconvert's detile                        (waylandsink and friends)
#   gl   glupload: panfrost's compute detile of the   (Clapper, glimagesink, every GL sink)
#        MediaTek tile layout, read back with gldownload
# Chroma is left out: the GL path resamples it on the way through RGB.
#
# With Mesa's detile recursion in place (26.3.2 without sunstone-mesa-mtk-detile) the gl path
# dies with SIGSEGV on its first frame, which this reports as a crash. See
# docs/CHECKPOINT-20261220-video-decode-fix.md.
#
# Clips are 6 s of ffmpeg's lavfi mandelbrot, encoded on the tablet when missing (~1 min).
set -u
DIR=${1:-$HOME/lab/video-check}
export XDG_RUNTIME_DIR=${XDG_RUNTIME_DIR:-/run/user/$(id -u)}
export WAYLAND_DISPLAY=${WAYLAND_DISPLAY:-wayland-1}
unset GST_PLUGIN_FEATURE_RANK LD_LIBRARY_PATH
mkdir -p "$DIR" && cd "$DIR" || exit 2

#            name          file               W    H  fps  demux          parser     decoder         encoder arguments
clips="
h264-1080p60|h264-1080p60.mp4|1920|1080|60|qtdemux|h264parse|v4l2slh264dec|-c:v libx264 -preset fast -crf 23 -pix_fmt yuv420p -g 120 -an
h264-720p|h264-720p.mp4|1280|720|30|qtdemux|h264parse|v4l2slh264dec|-c:v libx264 -preset fast -crf 23 -pix_fmt yuv420p -g 60 -an
hevc-1080p|hevc-1080p.mp4|1920|1080|30|qtdemux|h265parse|v4l2slh265dec|-c:v libx265 -preset fast -crf 28 -pix_fmt yuv420p -tag:v hvc1 -g 60 -an
vp9-1080p|vp9-1080p.webm|1920|1080|30|matroskademux|vp9parse|v4l2slvp9dec|-c:v libvpx-vp9 -b:v 3M -deadline good -cpu-used 4 -g 60 -pix_fmt yuv420p -an
av1-1080p|av1-1080p.mp4|1920|1080|30|qtdemux|av1parse|v4l2slav1dec|-c:v libsvtav1 -preset 8 -crf 35 -pix_fmt yuv420p -g 60 -an
"

fail=0
printf '%-13s %6s  %-9s %-9s\n' clip frames "cpu=ffm" "gl=cpu"
# fd 3 carries the list: ffmpeg and gst-launch read stdin, and would eat it.
while IFS='|' read -r name file W H fps demux parse dec enc <&3; do
   [ -n "$name" ] || continue
   [ -f "$file" ] || ffmpeg -nostdin -v error -y -f lavfi -i "mandelbrot=size=${W}x${H}:rate=$fps" -t 6 $enc "$file"
   # An 80x120 crop at the centre keeps the dumps small; the compare is per frame, by MD5 of
   # the crop's luma. videoconvert before the crop also normalises the GL path's strides.
   x=$(( (W - 80) / 2 )) y=$(( (H - 120) / 2 ))
   crop="videocrop left=$x right=$((W - 80 - x)) top=$y bottom=$((H - 120 - y))"
   src="filesrc location=$file ! $demux ! $parse ! $dec"
   i420="videoconvert ! video/x-raw,format=I420"
   rm -f cpu-$name.yuv gl-$name.yuv ref-$name.yuv
   GST_DEBUG_NO_COLOR=1 GST_DEBUG=2 timeout 300 gst-launch-1.0 -q $src ! $i420 ! $crop ! filesink location=cpu-$name.yuv </dev/null >/dev/null 2>&1; rcpu=$?
   GST_DEBUG_NO_COLOR=1 GST_DEBUG=2 timeout 300 gst-launch-1.0 -q $src ! glupload ! glcolorconvert \
      ! "video/x-raw(memory:GLMemory),format=I420" ! gldownload ! $i420 ! $crop ! filesink location=gl-$name.yuv </dev/null >/dev/null 2>&1; rgl=$?
   ffmpeg -nostdin -v error -y -i "$file" -vf "crop=80:120:$x:$y" -pix_fmt yuv420p -f rawvideo ref-$name.yuv
   if [ $rcpu -ge 128 ] || [ $rgl -ge 128 ]; then
      printf '%-13s CRASH (cpu rc=%s, gl rc=%s)\n' "$name" "$rcpu" "$rgl"; fail=1; continue
   fi
   python3 - "$name" <<'PY' || fail=1
import hashlib, sys
name = sys.argv[1]; FS = 80 * 120 * 3 // 2; LUMA = 80 * 120
def luma(p):
    d = open(p, 'rb').read()
    return [hashlib.md5(d[i:i + LUMA]).hexdigest() for i in range(0, len(d) - FS + 1, FS)]
ref, cpu, gl = (luma(f'{k}-{name}.yuv') for k in ('ref', 'cpu', 'gl'))
def diff(a, b):
    return sum(x != y for x, y in zip(a, b)) + abs(len(a) - len(b))
dc, dg = diff(cpu, ref), diff(gl, cpu)
print('%-13s %6d  %-9s %-9s' % (name, len(ref), 'ok' if dc == 0 else f'{dc} differ',
      'ok' if dg == 0 else f'{dg} differ'))
sys.exit(0 if dc == 0 and dg == 0 else 1)
PY
done 3<<< "$clips"

if [ $fail -eq 0 ]; then echo "PASS: decoder bit-exact on both paths"; else echo "FAIL"; fi
exit $fail
