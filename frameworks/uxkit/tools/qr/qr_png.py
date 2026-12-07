# qr_png.py -- for run_qrcode.sh only: read test_qrcode's output (QR <text>, rows of 0/1, END) and write
# each code as a PNG (4-module quiet zone, 8 px a module) in the directory given; print "file<TAB>text".
import sys, zlib, struct, os
out = sys.argv[1]
codes, cur, text = [], None, None
for line in sys.stdin.read().splitlines():
    if line.startswith("QR "):
        text, cur = line[3:], []
    elif line == "END" and cur is not None:
        codes.append((text, cur)); cur = None
    elif cur is not None:
        cur.append(line)
for n, (text, rows) in enumerate(codes):
    s, q, k = len(rows), 4, 8
    w = (s + 2 * q) * k
    raw = bytearray()
    for py in range(w):
        raw.append(0)
        my = py // k - q
        for px in range(w):
            mx = px // k - q
            dark = 0 <= mx < s and 0 <= my < s and rows[my][mx] == "1"
            raw.append(0 if dark else 255)
    def chunk(t, d):
        return struct.pack(">I", len(d)) + t + d + struct.pack(">I", zlib.crc32(t + d) & 0xffffffff)
    png = b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", w, w, 8, 0, 0, 0, 0)) + chunk(b"IDAT", zlib.compress(bytes(raw))) + chunk(b"IEND", b"")
    f = os.path.join(out, "qr%d.png" % n)
    open(f, "wb").write(png)
    print("%s\t%s" % (f, text))
