#!/usr/bin/env python3
"""Generate mybox iOS app icon (1024) without PIL: pure PNG via zlib."""
import struct, zlib, os

W = H = 1024
rows = []
for y in range(H):
    row = bytearray()
    for x in range(W):
        # dark rounded square background
        r, g, b = 12, 12, 16
        if 112 <= x <= 912 and 112 <= y <= 912:
            r, g, b = 28, 28, 36
        # red play triangle (400,300)-(400,724)-(760,512)
        if 400 <= x <= 760:
            t = (x - 400) / 360.0
            half = 212 * (1 - t)
            if abs(y - 512) <= half:
                r, g, b = 229, 9, 20
        row += bytes((r, g, b))
    rows.append(b"\x00" + bytes(row))
raw = b"".join(rows)

def chunk(tag, data):
    c = struct.pack(">I", len(data)) + tag + data
    c += struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF)
    return c

png = b"\x89PNG\r\n\x1a\n"
png += chunk(b"IHDR", struct.pack(">IIBBBBB", W, H, 8, 2, 0, 0, 0))
png += chunk(b"IDAT", zlib.compress(raw, 6))
png += chunk(b"IEND", b"")
out = os.path.join(os.path.dirname(__file__), "..", "MyBox", "Assets.xcassets",
                   "AppIcon.appiconset", "icon-1024.png")
os.makedirs(os.path.dirname(out), exist_ok=True)
with open(out, "wb") as f:
    f.write(png)
print("icon written", out, len(png))
