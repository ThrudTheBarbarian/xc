# raw_png.py -- a grey picture from qr_y4m's raw form (8-byte header: width, height, u32 little-endian;
# then a byte a pixel) as a PNG: raw_png.py <in> <out.png>.  Plain Python, no libraries.
import struct
import sys
import zlib

b = open(sys.argv[1], 'rb').read()
w, h = struct.unpack('<II', b[:8])
px = b[8:8 + w * h]
rows = b''.join(b'\x00' + px[r * w:(r + 1) * w] for r in range(h))


def chunk(t, d):
    return struct.pack('>I', len(d)) + t + d + struct.pack('>I', zlib.crc32(t + d) & 0xffffffff)


open(sys.argv[2], 'wb').write(b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', struct.pack('>IIBBBBB', w, h, 8, 0, 0, 0, 0)) +
                              chunk(b'IDAT', zlib.compress(rows)) + chunk(b'IEND', b''))
