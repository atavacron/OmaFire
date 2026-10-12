# gst-v4l2codecs-sunstone

GStreamer's `v4l2codecs` plugin (gst-plugins-bad 1.28.8) with one fix, built natively on the
tablet and dropped over the packaged plugin. Needed for correct pictures from the MT8188
hardware decoder (checkpoint §50).

`0001-v4l2codecs-video-meta-uses-the-display-size.patch`: the decoder's buffer pool set the
GstVideoMeta width/height from the V4L2 format, which for the tiled MM21 output is the padded
size (1280x768 for 720p, 1920x1088 for 1080p). The caps carry the display size, and
videoconvertscale scales a bigger meta down to the caps: squeezed picture, padding rows
visible at the bottom. The pool now gets the display size from each codec element
(`gst_v4l2_codec_pool_set_display_size`) and the tile strides keep describing the padded
layout. With it, HEVC/H.264/VP9 frames through `videoconvert` are bit-exact against ffmpeg.
Worth sending upstream.

Build on the tablet (meson/ninja/gcc installed; ~3 min, only this plugin is built):

    cd ~/build/gst && curl -LO https://gstreamer.freedesktop.org/src/gst-plugins-bad/gst-plugins-bad-1.28.8.tar.xz
    tar xf gst-plugins-bad-1.28.8.tar.xz && cd gst-plugins-bad-1.28.8
    patch -p1 < ../0001-v4l2codecs-video-meta-uses-the-display-size.patch
    meson setup b -Dauto_features=disabled -Dv4l2codecs=enabled -Dintrospection=disabled \
          -Dtests=disabled -Dexamples=disabled -Ddoc=disabled -Dnls=disabled -Dorc=enabled
    ninja -C b
    sudo cp /usr/lib/gstreamer-1.0/libgstv4l2codecs.so{,.pacman}   # once
    sudo cp b/sys/v4l2codecs/libgstv4l2codecs.so /usr/lib/gstreamer-1.0/
    rm -rf ~/.cache/gstreamer-1.0

The plugin links the in-tree libgstcodecs via RUNPATH, which does not exist under /usr/lib,
so it falls back to the system libgstcodecs-1.0 (same 1.28.8): fine. A gst-plugins-bad
upgrade overwrites the file; redo the copy (or turn this into a gst-plugins-bad-sunstone
package like squeekboard-sunstone when the version moves).
