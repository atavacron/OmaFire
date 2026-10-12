#!/usr/bin/env python3
# detile-mm21.py - turn one raw MM21 / NV12_16L32S frame from the MT8188 decoder into I420.
#   tools/detile-mm21.py RAW.bin CODED_W CODED_H VISIBLE_W VISIBLE_H OUT.yuv
# Luma: 16x32 tiles, chroma (NV12 interleaved): 16x16 tiles, both in tile raster order.
# Used to prove the decoder bit-exact against ffmpeg (checkpoint 49): the GStreamer 1.28
# software converter for this format is not.
import sys, numpy as np
raw, W, H, VW, VH, out = sys.argv[1], int(sys.argv[2]), int(sys.argv[3]), int(sys.argv[4]), int(sys.argv[5]), sys.argv[6]
b = np.fromfile(raw, dtype=np.uint8)
ysz = W*H
y = b[:ysz].reshape(H//32, W//16, 32, 16)          # tile rows, tile cols, rows in tile, cols in tile
Y = y.transpose(0, 2, 1, 3).reshape(H, W)
uv = b[ysz:ysz + W*H//2].reshape((H//2)//16, W//16, 16, 16)
UV = uv.transpose(0, 2, 1, 3).reshape(H//2, W)
U = UV[:, 0::2]; V = UV[:, 1::2]
with open(out, 'wb') as f:
    f.write(Y[:VH, :VW].tobytes()); f.write(U[:VH//2, :VW//2].tobytes()); f.write(V[:VH//2, :VW//2].tobytes())
print("wrote", out)
