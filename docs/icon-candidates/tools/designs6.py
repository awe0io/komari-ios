#!/usr/bin/env python3
"""第六轮：推翻重来的四个新构思。一个主体、最多两种颜色、细腻渐变。

用法：python3 designs6.py <输出目录> [编号...]
"""
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from iconsvg import (Group, Icon, Layer, Path, Shape, arc_points, circle, ellipse,  # noqa: E402
                     icon_svg, linear, oriented, radial, ring, rrect, sheet_svg, transform)

GREEN = "#34C759"


def eclipse():
    """20 日食：一轮黑色的月亮，边上一圈光，右上角亮着一颗“钻石环”。"""
    cx = cy = 512
    r = 236
    corona = Shape(circle(cx, cy, 360), radial(cx, cy, 360,
                                               (0, GREEN, 0), (0.64, GREEN, 0), (0.66, "#C8FFD9", 0.95),
                                               (0.74, "#4BE08A", 0.45), (1, GREEN, 0)))
    moon = Shape(circle(cx, cy, r), radial(cx - 60, cy - 70, 300, (0, "#12161F", 1), (1, "#06080C", 1)))
    rim = Shape(ring(cx, cy, r + 1, r + 1, 5), "#E9FFF1", opacity=0.9)
    bx, by = arc_points(cx, cy, r, r, -42, -42, n=1)[0]
    bead_glow = Shape(circle(bx, by, 150), radial(bx, by, 150, (0, "#FFFFFF", 0.95), (0.18, "#B9FFD0", 0.7),
                                                  (1, GREEN, 0)))
    bead = Shape(circle(bx, by, 18), "#FFFFFF")
    return Icon(
        "20-eclipse",
        background=("#0D111C", "#04050A"),
        dark_background=("#080A12", "#020305"),
        groups=[Group([Layer("eclipse", [corona, moon, rim, bead_glow, bead])])],
    )


def monolith():
    """21 方碑：一块黑色的石碑，上面一道绿光。"""
    x, y, w, h = 322, 196, 380, 620
    shadow = Shape(ellipse(512, 826, 290, 36), radial(512, 826, 290, (0, "#000000", 0.6), (1, "#000000", 0), ry=36))
    slab = Shape(rrect(x, y, w, h, 44), linear(x, 0, x + w, 0, (0, "#3A3F4A", 1), (1, "#1A1D23", 1)))
    sheen = Shape(rrect(x, y, w, h, 44), linear(0, y, 0, y + h, (0, "#FFFFFF", 0.10), (0.4, "#FFFFFF", 0), (1, "#000000", 0.2)))
    glow = Shape(ellipse(512, 330, 240, 84), radial(512, 330, 240, (0, GREEN, 0.5), (1, GREEN, 0), ry=84))
    light = Shape(rrect(412, 321, 200, 18, 9), linear(412, 0, 612, 0, (0, "#7DF0A1", 1), (1, "#2FBF57", 1)))
    return Icon(
        "21-monolith",
        background=("#2A2E36", "#0B0C0F"),
        dark_background=("#16181D", "#050607"),
        groups=[
            Group([Layer("light", [glow, light])]),
            Group([Layer("slab", [slab, sheen])]),
            Group([Layer("shadow", shadow, glass=False)]),
        ],
    )


def toggle():
    """22 开关：一个打开的开关。服务器开着，它就是绿的。"""
    track = Shape(rrect(132, 312, 760, 400, 200), linear(0, 312, 0, 712, (0, "#5BE07F", 1), (1, "#28B04C", 1)))
    knob_shadow = Shape(circle(692, 532, 194), radial(692, 532, 194, (0, "#0B3D1C", 0.30), (0.82, "#0B3D1C", 0.12),
                                                       (1, "#0B3D1C", 0)))
    knob = Shape(circle(692, 512, 168), linear(0, 344, 0, 680, (0, "#FFFFFF", 1), (1, "#EEF1F5", 1)))
    return Icon(
        "22-toggle",
        background=("#FFFFFF", "#E6EAF0"),
        dark_background=("#2A2D33", "#101114"),
        groups=[
            Group([Layer("knob", [knob_shadow, knob])]),
            Group([Layer("track", track)]),
        ],
    )


def lantern():
    """23 灯笼：夜里提一盏灯守着，灯亮着就是还在线。"""
    cx, cy, rx, ry = 512, 540, 250, 280
    top_y, bottom_y = cy - 236, cy + 236
    import math
    k = math.degrees(math.asin((cy - top_y) / ry))
    body = Path().arc(cx, cy, rx, ry, -90 + (90 - k), 90 - (90 - k)).arc(cx, cy, rx, ry, 90 + (90 - k), 270 - (90 - k))
    paper = Shape(body.polys(), radial(cx, cy + 10, 300, (0, "#F4FFF7", 1), (0.45, "#9BF0B6", 1), (1, "#2BAA52", 1), ry=330))
    ribs = []
    for t in (-0.62, -0.2, 0.2, 0.62):
        yy = cy + t * 236
        half = rx * math.sqrt(max(0, 1 - ((yy - cy) / ry) ** 2))
        ribs += ellipse(cx, yy, half, 14)
    rib_shapes = [Shape([p], "#0E5A2A", opacity=0.10) for p in ribs[::1]]
    cap_w = 2 * rx * math.sqrt(1 - ((top_y - cy) / ry) ** 2) + 36
    caps = rrect(cx - cap_w / 2, top_y - 34, cap_w, 48, 18) + rrect(cx - cap_w / 2, bottom_y - 14, cap_w, 48, 18)
    glow = Shape(circle(cx, cy, 440), radial(cx, cy, 440, (0, GREEN, 0.35), (0.6, GREEN, 0.12), (1, GREEN, 0)))
    return Icon(
        "23-lantern",
        background=("#121A2B", "#05070D"),
        dark_background=("#0B1120", "#020306"),
        groups=[
            Group([Layer("caps", Shape(caps, linear(0, top_y - 34, 0, bottom_y + 34, (0, "#2B2F38", 1), (1, "#15171C", 1))))]),
            Group([Layer("paper", [paper] + rib_shapes)]),
            Group([Layer("glow", glow, glass=False)]),
        ],
    )


DESIGNS = {"20": eclipse, "21": monolith, "22": toggle, "23": lantern}


def main():
    out = sys.argv[1]
    keys = sys.argv[2:] or list(DESIGNS)
    os.makedirs(out, exist_ok=True)
    icons = []
    for key in keys:
        icon = DESIGNS[key]()
        icons.append(icon)
        for dark in (False, True):
            with open(os.path.join(out, f"{icon.name}{'-dark' if dark else ''}.svg"), "w") as fh:
                fh.write(icon_svg(icon, dark))
    with open(os.path.join(out, "preview.svg"), "w") as fh:
        fh.write(sheet_svg(icons))
    return icons


if __name__ == "__main__":
    main()
