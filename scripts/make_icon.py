#!/usr/bin/env python3
"""生成 App 图标：灯塔。纯白底、黑色的塔、顶上一盏蓝灯；另有深色和着色两种外观。

只用 Python 标准库：python3 scripts/make_icon.py
输出到 App/Assets.xcassets/AppIcon.appiconset/ 的 icon-1024.png、icon-1024-dark.png、icon-1024-tinted.png。
"""
import os
import struct
import sys
import zlib

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "icon"))
from iconsvg import (CANVAS, Gradient, Group, Icon, Layer, Shape, circle, icon_svg,  # noqa: E402
                     linear, polygon, radial, rasterize, rgb, rrect)

OUT = os.path.join(HERE, "..", "App", "Assets.xcassets", "AppIcon.appiconset")
BLUE, BLUE_LIGHT = "#007AFF", "#6CB4FF"


def lighthouse(tinted=False):
    cx = 512
    tower = polygon([(cx - 92, 430), (cx + 92, 430), (cx + 132, 820), (cx - 132, 820)])
    base = rrect(cx - 190, 812, 380, 52, 20)
    gallery = rrect(cx - 128, 404, 256, 34, 14)
    roof = polygon([(cx - 92, 262), (cx, 196), (cx + 92, 262)]) + rrect(cx - 92, 256, 184, 22, 6)
    lamp_top, lamp_bottom, glow_color = (("#FFFFFF", "#FFFFFF", "#FFFFFF") if tinted else (BLUE_LIGHT, BLUE, BLUE))
    lamp = Shape(rrect(cx - 70, 286, 140, 112, 18), linear(0, 286, 0, 398, (0, lamp_top, 1), (1, lamp_bottom, 1)))
    glow = Shape(circle(cx, 342, 250), radial(cx, 342, 250, (0, glow_color, 0.40), (1, glow_color, 0)))
    ink = linear(330, 200, 700, 860, (0, "#2B2E35", 1), (1, "#0B0C0F", 1))
    paper = (linear(330, 200, 700, 860, (0, "#9A9CA2", 1), (1, "#7C7E84", 1)) if tinted
             else linear(330, 200, 700, 860, (0, "#FFFFFF", 1), (1, "#D9DCE3", 1)))
    return Icon("lighthouse", ("#FFFFFF", "#FFFFFF"), dark_background=("#16171B", "#0A0A0C"), groups=[
        Group([Layer("lamp", [glow, lamp])]),
        Group([Layer("tower", Shape(tower + base + gallery + roof, ink), dark_color=paper)]),
    ])


def render(icon, size, dark, ss=3):
    top, bottom = icon.dark_background if dark else icon.background
    t, b = rgb(top), rgb(bottom)
    img = [[[t[i] + (b[i] - t[i]) * y / (size - 1) for i in range(3)] for _ in range(size)] for y in range(size)]
    scale = size / CANVAS
    for group in reversed(icon.groups):
        for layer in reversed(group.layers):
            for shape in layer.shapes:
                color = layer.dark_color if (dark and layer.dark_color) else shape.color
                grad = color if isinstance(color, Gradient) else None
                col = None if grad else rgb(color)
                for py, x0, vals in rasterize(shape.polys, size, scale, ss):
                    row = img[py]
                    for i, v in enumerate(vals):
                        if v <= 0:
                            continue
                        a = v * shape.opacity
                        if grad:
                            col, ga = grad.at((x0 + i + 0.5) / scale, (py + 0.5) / scale)
                            a *= ga
                        px = row[x0 + i]
                        for k in range(3):
                            px[k] += (col[k] - px[k]) * a
    return img


def write_rgb(path, img, gray=False):
    raw = bytearray()
    for row in img:
        raw.append(0)
        for r, g, b in row:
            if gray:
                r = g = b = 0.2126 * r + 0.7152 * g + 0.0722 * b
            raw += bytes(max(0, min(255, round(c * 255))) for c in (r, g, b))

    def chunk(tag, data):
        return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF)

    with open(path, "wb") as fh:
        fh.write(b"\x89PNG\r\n\x1a\n")
        fh.write(chunk(b"IHDR", struct.pack(">IIBBBBB", len(img[0]), len(img), 8, 2, 0, 0, 0)))
        fh.write(chunk(b"IDAT", zlib.compress(bytes(raw), 9)))
        fh.write(chunk(b"IEND", b""))


def main():
    icon = lighthouse()
    light = render(icon, 1024, dark=False)
    write_rgb(os.path.join(OUT, "icon-1024.png"), light)
    dark = render(icon, 1024, dark=True)
    write_rgb(os.path.join(OUT, "icon-1024-dark.png"), dark)
    # 着色外观：系统按亮度上色，给一张灰度图；灯要最亮，塔身压暗一些
    tinted = render(lighthouse(tinted=True), 1024, dark=True)
    write_rgb(os.path.join(OUT, "icon-1024-tinted.png"), tinted, gray=True)
    with open(os.path.join(HERE, "icon", "lighthouse.svg"), "w") as fh:
        fh.write(icon_svg(icon))
    with open(os.path.join(HERE, "icon", "lighthouse-dark.svg"), "w") as fh:
        fh.write(icon_svg(icon, dark=True))


if __name__ == "__main__":
    main()
