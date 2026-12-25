"""Draws TooD's icon: three bars stepping into line. Usage: icon.py SIZE OUT.png [mac]

Phones round the corners themselves. "mac" draws the rounded tile and the space around it."""
import struct, sys, zlib
size, out = int(sys.argv[1]), sys.argv[2]
GROUND, BARS = (15, 82, 87), [((0.36, 0.27, 0.80), (236, 241, 239)), ((0.28, 0.46, 0.72), (224, 160, 58)), ((0.20, 0.65, 0.64), (236, 241, 239))]
H = 0.11
MAC = sys.argv[3:] == ["mac"]
def inside(x, y, bar):
    x0, y0, x1 = bar
    r = H / 2
    cx = min(max(x, x0 + r), x1 - r)
    return (x - cx) ** 2 + (y - y0 - r) ** 2 <= r * r
def tile(x, y):
    """Where a point of the Mac icon falls in the drawing, or None outside the rounded tile."""
    x, y, r = (x * 1024 - 100) / 824, (y * 1024 - 100) / 824, 0.225
    if not (0 <= x <= 1 and 0 <= y <= 1): return None
    dx, dy = max(r - x, x - 1 + r, 0), max(r - y, y - 1 + r, 0)
    return (x, y) if dx * dx + dy * dy <= r * r else None
rows = bytearray()
for py in range(size):
    rows.append(0)
    for px in range(size):
        c, seen = [0, 0, 0], 0
        for sy in range(3):
            for sx in range(3):
                x, y = (px + (sx + .5) / 3) / size, (py + (sy + .5) / 3) / size
                if MAC:
                    at = tile(x, y)
                    if not at: continue
                    x, y = at
                seen += 1
                ink = next((k for b, k in BARS if inside(x, y, b)), GROUND)
                for i in range(3): c[i] += ink[i]
        rows += bytes(v // max(seen, 1) for v in c)
        if MAC: rows.append(seen * 255 // 9)
def chunk(kind, data): return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))
open(out, "wb").write(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">2I5B", size, size, 8, 6 if MAC else 2, 0, 0, 0)) + chunk(b"IDAT", zlib.compress(bytes(rows), 9)) + chunk(b"IEND", b""))
