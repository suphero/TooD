"""Draws TooD's icon: three bars stepping into line. Usage: icon.py SIZE OUT.png"""
import struct, sys, zlib
size, out = int(sys.argv[1]), sys.argv[2]
GROUND, BARS = (15, 82, 87), [((0.36, 0.27, 0.80), (236, 241, 239)), ((0.28, 0.46, 0.72), (224, 160, 58)), ((0.20, 0.65, 0.64), (236, 241, 239))]
H = 0.11
def inside(x, y, bar):
    x0, y0, x1 = bar
    r = H / 2
    cx = min(max(x, x0 + r), x1 - r)
    return (x - cx) ** 2 + (y - y0 - r) ** 2 <= r * r
rows = bytearray()
for py in range(size):
    rows.append(0)
    for px in range(size):
        c = [0, 0, 0]
        for sy in range(3):
            for sx in range(3):
                x, y = (px + (sx + .5) / 3) / size, (py + (sy + .5) / 3) / size
                ink = next((k for b, k in BARS if inside(x, y, b)), GROUND)
                for i in range(3): c[i] += ink[i]
        rows += bytes(v // 9 for v in c)
def chunk(kind, data): return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))
open(out, "wb").write(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">2I5B", size, size, 8, 2, 0, 0, 0)) + chunk(b"IDAT", zlib.compress(bytes(rows), 9)) + chunk(b"IEND", b""))
