"""生成 1024×1024 的 App 图标：系统蓝底色，白色脉搏线。只用标准库。

用法：python3 scripts/make_icon.py App/Assets.xcassets/AppIcon.appiconset/icon-1024.png
"""
import math
import struct
import sys
import zlib

SIZE = 1024
BACKGROUND = (0x00, 0x7A, 0xFF)
FOREGROUND = (0xFF, 0xFF, 0xFF)
STROKE = 34  # 线宽的一半
POINTS = [(196, 548), (380, 548), (452, 352), (560, 708), (640, 470), (828, 470)]


def segment_distance(px, py, ax, ay, bx, by):
    dx, dy = bx - ax, by - ay
    t = ((px - ax) * dx + (py - ay) * dy) / (dx * dx + dy * dy)
    t = max(0.0, min(1.0, t))
    cx, cy = ax + t * dx, ay + t * dy
    return math.hypot(px - cx, py - cy)


def coverage(x, y):
    d = min(
        segment_distance(x + 0.5, y + 0.5, *POINTS[i], *POINTS[i + 1])
        for i in range(len(POINTS) - 1)
    )
    # 1 像素宽的抗锯齿边
    return max(0.0, min(1.0, STROKE + 0.5 - d))


def main(path):
    xs = [p[0] for p in POINTS]
    ys = [p[1] for p in POINTS]
    left, right = min(xs) - STROKE - 2, max(xs) + STROKE + 2
    top, bottom = min(ys) - STROKE - 2, max(ys) + STROKE + 2
    rows = []
    for y in range(SIZE):
        row = bytearray([0])  # PNG 每行的过滤类型
        for x in range(SIZE):
            a = coverage(x, y) if left <= x <= right and top <= y <= bottom else 0.0
            row += bytes(round(b + (f - b) * a) for b, f in zip(BACKGROUND, FOREGROUND))
        rows.append(bytes(row))
    raw = b"".join(rows)

    def chunk(kind, data):
        body = kind + data
        return struct.pack(">I", len(data)) + body + struct.pack(">I", zlib.crc32(body) & 0xFFFFFFFF)

    png = b"\x89PNG\r\n\x1a\n"
    png += chunk(b"IHDR", struct.pack(">IIBBBBB", SIZE, SIZE, 8, 2, 0, 0, 0))
    png += chunk(b"IDAT", zlib.compress(raw, 9))
    png += chunk(b"IEND", b"")
    with open(path, "wb") as f:
        f.write(png)


if __name__ == "__main__":
    main(sys.argv[1])
