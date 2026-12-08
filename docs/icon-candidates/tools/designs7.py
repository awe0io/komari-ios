#!/usr/bin/env python3
"""第七轮：纯白背景，黑色主体，一处蓝色点睛；构图左右对称。

用法：python3 designs7.py <输出目录>
"""
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from iconsvg import (Group, Icon, Layer, Path, Shape, circle, ellipse, icon_svg,  # noqa: E402
                     linear, polygon, radial, ring, rrect, sheet_svg)

WHITE_BG = ("#FFFFFF", "#FFFFFF")
DARK_BG = ("#16171B", "#0A0A0C")
BLUE, BLUE_LIGHT = "#007AFF", "#6CB4FF"


def ink(x0, y0, x1, y1):
    """黑色主体：极轻的渐变，左上微亮。"""
    return linear(x0, y0, x1, y1, (0, "#2B2E35", 1), (1, "#0B0C0F", 1))


def paper(x0, y0, x1, y1):
    """深色外观下主体换成浅色。"""
    return linear(x0, y0, x1, y1, (0, "#FFFFFF", 1), (1, "#D9DCE3", 1))


def eclipse_halo():
    """24 日食：黑色圆盘，外面一圈蓝光，正上方一颗光点。"""
    cx = cy = 512
    r = 240
    halo = Shape(circle(cx, cy, 360), radial(cx, cy, 360, (0, BLUE, 0), (0.655, BLUE, 0), (0.675, BLUE_LIGHT, 0.95),
                                             (0.76, BLUE, 0.35), (1, BLUE, 0)))
    disc = Shape(circle(cx, cy, r), radial(cx - 70, cy - 80, 320, (0, "#2B2E35", 1), (1, "#07080A", 1)))
    rim = Shape(ring(cx, cy, r + 1, r + 1, 4), "#D6E9FF")
    sx, sy = cx, cy - r
    spark_glow = Shape(circle(sx, sy, 120), radial(sx, sy, 120, (0, "#FFFFFF", 1), (0.2, BLUE_LIGHT, 0.8), (1, BLUE, 0)))
    spark = Shape(circle(sx, sy, 17), "#FFFFFF")
    return Icon("24-eclipse", WHITE_BG, dark_background=DARK_BG,
                groups=[Group([Layer("eclipse", [halo, disc, rim, spark_glow, spark])])])


def eclipse_crescent():
    """25 日出：蓝色的光从黑色圆盘背后露出一弯，顶上一颗光点。"""
    cx, cy, r = 512, 540, 250
    light = Shape(circle(cx, cy - 34, r + 12), linear(0, cy - r - 46, 0, cy + 60,
                                                      (0, BLUE_LIGHT, 1), (1, BLUE, 1)))
    disc = Shape(circle(cx, cy, r), radial(cx - 70, cy - 80, 320, (0, "#2B2E35", 1), (1, "#07080A", 1)))
    sx, sy = cx, cy - 34 - r - 12 + 22
    spark_glow = Shape(circle(sx, sy, 90), radial(sx, sy, 90, (0, "#FFFFFF", 1), (0.25, "#FFFFFF", 0.6), (1, "#FFFFFF", 0)))
    spark = Shape(circle(sx, sy, 13), "#FFFFFF")
    return Icon("25-sunrise", WHITE_BG, dark_background=DARK_BG,
                groups=[Group([Layer("sunrise", [light, disc, spark_glow, spark])])])


def lighthouse():
    """26 灯塔：黑色的塔，顶上亮着一盏蓝灯，整夜守着。"""
    cx = 512
    tower = polygon([(cx - 92, 430), (cx + 92, 430), (cx + 132, 820), (cx - 132, 820)])
    base = rrect(cx - 190, 812, 380, 52, 20)
    gallery = rrect(cx - 128, 404, 256, 34, 14)
    roof = polygon([(cx - 92, 262), (cx, 196), (cx + 92, 262)]) + rrect(cx - 92, 256, 184, 22, 6)
    lamp = Shape(rrect(cx - 70, 286, 140, 112, 18), linear(0, 286, 0, 398, (0, BLUE_LIGHT, 1), (1, BLUE, 1)))
    glow = Shape(circle(cx, 342, 250), radial(cx, 342, 250, (0, BLUE, 0.40), (1, BLUE, 0)))
    return Icon("26-lighthouse", WHITE_BG, dark_background=DARK_BG, groups=[
        Group([Layer("lamp", [glow, lamp])]),
        Group([Layer("tower", Shape(tower + base + gallery + roof, ink(330, 200, 700, 860)),
                     dark_color=paper(330, 200, 700, 860))]),
    ])


def monolith():
    """27 方碑：一块黑色方碑，上面一道蓝光。亮着就是在线。"""
    x, y, w, h = 332, 196, 360, 624
    shadow = Shape(ellipse(512, 832, 280, 34), radial(512, 832, 280, (0, "#000000", 0.22), (1, "#000000", 0), ry=34))
    slab = Shape(rrect(x, y, w, h, 46), ink(x, y, x + w, y + h))
    glow = Shape(ellipse(512, 340, 230, 80), radial(512, 340, 230, (0, BLUE, 0.6), (1, BLUE, 0), ry=80))
    light = Shape(rrect(417, 330, 190, 20, 10), linear(417, 0, 607, 0, (0, BLUE_LIGHT, 1), (1, BLUE, 1)))
    return Icon("27-monolith", WHITE_BG, dark_background=DARK_BG, groups=[
        Group([Layer("light", [glow, light])]),
        Group([Layer("slab", slab, dark_color=paper(x, y, x + w, y + h))]),
        Group([Layer("shadow", shadow, glass=False)]),
    ])


DESIGNS = {"24": eclipse_halo, "25": eclipse_crescent, "26": lighthouse, "27": monolith}


def main():
    out = sys.argv[1]
    os.makedirs(out, exist_ok=True)
    icons = [make() for make in DESIGNS.values()]
    for icon in icons:
        for dark in (False, True):
            with open(os.path.join(out, f"{icon.name}{'-dark' if dark else ''}.svg"), "w") as fh:
                fh.write(icon_svg(icon, dark))
    with open(os.path.join(out, "preview.svg"), "w") as fh:
        fh.write(sheet_svg(icons))


if __name__ == "__main__":
    main()
