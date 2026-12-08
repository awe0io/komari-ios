#!/usr/bin/env python3
"""把本地平面预览拼成一张（只认本工具写出的 8 位 RGBA、无滤波 PNG）。"""
import struct, sys, zlib
sys.path.insert(0, __import__('os').path.dirname(__file__))
from iconsvg import write_png

def load(path):
    data = open(path, 'rb').read()
    pos, idat, w, h = 8, b'', 0, 0
    while pos < len(data):
        n, tag = struct.unpack('>I4s', data[pos:pos + 8])
        body = data[pos + 8:pos + 8 + n]
        if tag == b'IHDR':
            w, h = struct.unpack('>II', body[:8])
        elif tag == b'IDAT':
            idat += body
        pos += 12 + n
    raw = zlib.decompress(idat)
    rows = []
    stride = w * 4 + 1
    for y in range(h):
        line = raw[y * stride + 1:(y + 1) * stride]
        rows.append([tuple(line[x * 4:x * 4 + 4]) for x in range(w)])
    return rows

def main(out, bg_hex, paths):
    bg = tuple(int(bg_hex[i:i + 2], 16) / 255 for i in (0, 2, 4))
    imgs = [load(p) for p in paths]
    s, pad = len(imgs[0]), 24
    W = pad + len(imgs) * (s + pad)
    H = s + 2 * pad
    canvas = [[list(bg) for _ in range(W)] for _ in range(H)]
    for k, img in enumerate(imgs):
        ox = pad + k * (s + pad)
        for y in range(s):
            for x in range(s):
                r, g, b, a = img[y][x]
                a /= 255
                px = canvas[pad + y][ox + x]
                for i, c in enumerate((r, g, b)):
                    px[i] = px[i] * (1 - a) + c / 255 * a
    write_png(out, canvas)

if __name__ == '__main__':
    main(sys.argv[1], sys.argv[2], sys.argv[3:])
