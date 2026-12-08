#!/usr/bin/env python3
"""第五轮：简单、克制。一个主体，最多两种颜色，靠细腻的渐变出体积。

用法：python3 designs5.py <输出目录> [编号...]
"""
import math
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from iconsvg import (Group, Icon, Layer, Path, Shape, arc_points, circle, ellipse,  # noqa: E402
                     icon_svg, linear, oriented, polygon, radial, rgb, rrect, sheet_svg, transform)


def mix(c0, c1, k):
    a, b = rgb(c0), rgb(c1)
    return "#" + "".join(f"{round((a[i] + (b[i] - a[i]) * k) * 255):02X}" for i in range(3))


def uptime():
    """16 在线环：一圈快要合上的环，一颗小球沿着环往前走。"""
    cx = cy = 512
    r, w = 262, 92
    start, end = -90, 222
    track = [oriented(arc_points(cx, cy, r + w / 2, r + w / 2, 0, 360)[:-1]),
             oriented(arc_points(cx, cy, r - w / 2, r - w / 2, 0, 360)[:-1], positive=False)]
    segs = []
    n = 120
    for i in range(n):
        a0 = start + (end - start) * i / n - 0.4
        a1 = start + (end - start) * (i + 1) / n + 0.4
        outer = arc_points(cx, cy, r + w / 2, r + w / 2, a0, a1, n=3)
        inner = arc_points(cx, cy, r - w / 2, r - w / 2, a1, a0, n=3)
        segs.append(Shape([oriented(outer + inner)], mix("#2F7BFF", "#34C759", i / (n - 1))))
    cap = Shape(circle(cx + r * math.cos(math.radians(start)), cy + r * math.sin(math.radians(start)), w / 2), "#2F7BFF")
    bx, by = cx + r * math.cos(math.radians(end)), cy + r * math.sin(math.radians(end))
    glow = Shape(circle(bx, by, 210), radial(bx, by, 210, (0, "#34C759", 0.55), (1, "#34C759", 0)))
    ball = Shape(circle(bx, by, 74), radial(bx - 24, by - 24, 110, (0, "#FFFFFF", 1), (1, "#D8F5E1", 1)))
    return Icon(
        "16-uptime",
        background=("#141E3A", "#070B16"),
        dark_background=("#0C1226", "#030509"),
        groups=[
            Group([Layer("ball", [glow, ball])]),
            Group([Layer("ring", [cap] + segs)]),
            Group([Layer("track", Shape(track, "#FFFFFF", opacity=0.07))]),
        ],
    )


def koma():
    """17 陀螺：白色陀螺身、绿色顶面，轻微倾斜。"""
    tilt = dict(rotate=-10, about=(512, 560))
    cx, cy, rx, ry = 512, 430, 290, 108
    body = (Path().M(cx - rx, cy)
            .C(cx - rx + 14, cy + 140, cx - 70, cy + 290, cx - 10, cy + 372)
            .Q(cx, cy + 388, cx + 10, cy + 372)
            .C(cx + 70, cy + 290, cx + rx - 14, cy + 140, cx + rx, cy)
            .arc(cx, cy, rx, ry, 0, 180).Z())
    return Icon(
        "17-koma",
        background=("#3C42D6", "#191C70"),
        dark_background=("#171A55", "#07081F"),
        groups=[
            Group([Layer("spindle", Shape(transform(rrect(cx - 30, cy - 168, 60, 186, 30), **tilt),
                                          linear(0, 260, 0, 440, (0, "#FFFFFF", 1), (1, "#E3E7F2", 1))))]),
            Group([Layer("top", Shape(transform(ellipse(cx, cy, rx, ry), **tilt),
                                      linear(220, 0, 800, 0, (0, "#5DE586", 1), (1, "#22A847", 1))))]),
            Group([Layer("body", Shape(transform(body.polys(), **tilt),
                                       linear(0, 440, 0, 820, (0, "#FFFFFF", 1), (1, "#BFC7E0", 1))))]),
        ],
    )


def kite():
    """18 风筝：一个菱形，绿白相间。"""
    xf = dict(rotate=-14, about=(512, 500), scale=1.02)
    top, right, bottom, left, cross = (512, 130), (736, 384), (512, 900), (288, 384), (512, 384)
    white = linear(0, 130, 0, 900, (0, "#FFFFFF", 1), (1, "#E2E9F5", 1))
    green = linear(0, 130, 0, 900, (0, "#62E38B", 1), (1, "#25A94A", 1))
    return Icon(
        "18-kite",
        background=("#5AA9FF", "#1E57D2"),
        dark_background=("#10295A", "#050E22"),
        groups=[Group([
            Layer("green", Shape(transform(polygon([top, right, cross]) + polygon([left, cross, bottom]), **xf), green)),
            Layer("white", Shape(transform(polygon([top, cross, left]) + polygon([cross, right, bottom]), **xf), white)),
        ])],
    )


def mari():
    """19 小毬：一颗悬着的小球和它的影子。"""
    cx, cy, r = 512, 448, 232
    ball = Shape(circle(cx, cy, r), radial(cx - 90, cy - 100, 380,
                                          (0, "#8DF0A9", 1), (0.5, "#34C759", 1), (1, "#16773A", 1)))
    shadow = Shape(ellipse(cx, 798, 230, 46), radial(cx, 798, 230, (0, "#0B1A12", 0.26), (0.55, "#0B1A12", 0.10),
                                                     (1, "#0B1A12", 0), ry=46))
    return Icon(
        "19-mari",
        background=("#F4F6FA", "#DCE2EC"),
        dark_background=("#1F232B", "#0B0D11"),
        groups=[
            Group([Layer("ball", ball)]),
            Group([Layer("shadow", shadow, glass=False)]),
        ],
    )


DESIGNS = {"16": uptime, "17": koma, "18": kite, "19": mari}


def main():
    out = sys.argv[1]
    keys = sys.argv[2:] or list(DESIGNS)
    os.makedirs(out, exist_ok=True)
    icons = []
    for key in keys:
        icon = DESIGNS[key]()
        icons.append(icon)
        icon.preview(os.path.join(out, f"{key}-flat.png"), size=360, ss=3)
        icon.preview(os.path.join(out, f"{key}-flat-dark.png"), size=360, ss=3, dark=True)
        for dark in (False, True):
            with open(os.path.join(out, f"{icon.name}{'-dark' if dark else ''}.svg"), "w") as fh:
                fh.write(icon_svg(icon, dark))
    with open(os.path.join(out, "round5-preview.svg"), "w") as fh:
        fh.write(sheet_svg(icons))


if __name__ == "__main__":
    main()
