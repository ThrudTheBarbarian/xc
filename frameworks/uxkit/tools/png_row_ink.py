#!/usr/bin/env python3
"""png_row_ink.py SHOT.png SCREEN_W_PT ROW_Y_PT WANT_PT: where a drawn border ends on one row.

Reads an 8-bit RGB/RGBA PNG (a simulator screenshot) with zlib alone, takes the row at ROW_Y_PT
(points; the scale is the PNG's width over SCREEN_W_PT), and finds the rightmost pixel darker than
the background near the field's right end.  Prints "ok END" when that is WANT_PT within a point,
else "bad END"."""
import struct, sys, zlib

def rows(path):
    data = open(path, 'rb').read()
    assert data[:8] == b'\x89PNG\r\n\x1a\n'
    pos, idat, w, h, ct = 8, b'', 0, 0, 0
    while pos < len(data):
        n, kind = struct.unpack('>I4s', data[pos:pos + 8])
        body = data[pos + 8:pos + 8 + n]
        if kind == b'IHDR':
            w, h, depth, ct = struct.unpack('>IIBB', body[:10])
            assert depth == 8 and ct in (2, 6), 'only 8-bit RGB/RGBA'
        elif kind == b'IDAT':
            idat += body
        pos += 12 + n
    bpp = 4 if ct == 6 else 3
    raw = zlib.decompress(idat)
    stride = w * bpp
    prev = bytearray(stride)
    out = []
    i = 0
    for _ in range(h):
        f = raw[i]; i += 1
        cur = bytearray(raw[i:i + stride]); i += stride
        for x in range(stride):
            a = cur[x - bpp] if x >= bpp else 0
            b = prev[x]
            c = prev[x - bpp] if x >= bpp else 0
            if f == 1: cur[x] = (cur[x] + a) & 255
            elif f == 2: cur[x] = (cur[x] + b) & 255
            elif f == 3: cur[x] = (cur[x] + ((a + b) >> 1)) & 255
            elif f == 4:
                p = a + b - c; pa, pb, pc = abs(p - a), abs(p - b), abs(p - c)
                cur[x] = (cur[x] + (a if pa <= pb and pa <= pc else b if pb <= pc else c)) & 255
        out.append(cur); prev = cur
    return w, h, bpp, out

w, h, bpp, rs = rows(sys.argv[1])
sw, ypt, want = int(sys.argv[2]), int(sys.argv[3]), int(sys.argv[4])
scale = w / sw
row = rs[int(ypt * scale)]
bg = row[(w - 2) * bpp:(w - 2) * bpp + 3]  # the background, at the screen's far right
last = -1
for x in range(int((want - 40) * scale), w):
    px = row[x * bpp:x * bpp + 3]
    if sum(abs(px[k] - bg[k]) for k in range(3)) > 24:
        last = x
end = (last + 1) / scale
print(('ok' if abs(end - want) <= 1 else 'bad') + ' %.1f pt (want %d; scale %.0f)' % (end, want, scale))
