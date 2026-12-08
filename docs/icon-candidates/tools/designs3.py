#!/usr/bin/env python3
"""第三轮图标：每个都是几块简单的大形状，分成前后几组，玻璃质感交给 Icon Composer。

用法：python3 designs3.py <输出目录> [编号...]
输出：<编号>.icon 包，以及 <编号>-flat.png / <编号>-flat-dark.png 平面预览（只看构图）。
"""
import math
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from iconsvg import (Group, Icon, Layer, Path, Shape, arc_points, circle, ellipse,  # noqa: E402
                     icon_svg, polygon, ring, rrect, sheet_svg, stroke, transform)

GREEN = "#34C759"
WHITE = "#FFFFFF"


# ---------- 11 陀螺 ----------

def koma():
    tilt = dict(rotate=-12, about=(512, 600), scale=1.12, translate=(-22, -60))
    cx, cy, rx, ry = 512, 440, 270, 104
    body = (Path().M(cx - rx, cy)
            .C(cx - rx + 8, cy + 120, cx - 80, cy + 250, cx - 14, cy + 340)
            .Q(cx, cy + 362, cx + 14, cy + 340)
            .C(cx + 80, cy + 250, cx + rx - 8, cy + 120, cx + rx, cy)
            .arc(cx, cy, rx, ry, 0, 180).Z())
    rings = [(1.0, GREEN), (0.74, WHITE), (0.5, GREEN), (0.26, WHITE)]
    ring_layers = [Layer(f"ring{i}", Shape(transform(ellipse(cx, cy, rx * k, ry * k), **tilt), color))
                   for i, (k, color) in enumerate(rings)]
    spindle = rrect(cx - 24, cy - 190, 48, 200, 24)
    return Icon(
        "11-koma",
        background=("#4F5BEA", "#2A31A8"),
        dark_background=("#1E2366", "#0D1033"),
        groups=[
            Group([Layer("spindle", Shape(transform(spindle, **tilt), WHITE))], translucency=0.2),
            Group(list(reversed(ring_layers)), translucency=0.25),
            Group([Layer("body", Shape(transform(body.polys(), **tilt), "#E9ECF5"))], translucency=0.3),
        ],
    )


# ---------- 12 牛顿摆 ----------

def cradle():
    r, gap, top, length, theta = 84, 168, 236, 322, 30
    a = 424
    rest = [a, a + gap, a + 2 * gap]
    swung = (a - length * math.sin(math.radians(theta)), top + length * math.cos(math.radians(theta)))
    rest_y = top + length
    bar = rrect(a - 56, top - 50, 2 * gap + 112, 50, 25)
    strings = (stroke([(a, top), swung], 13)
               + stroke([(rest[1], top), (rest[1], rest_y)], 13)
               + stroke([(rest[2], top), (rest[2], rest_y)], 13))
    return Icon(
        "12-cradle",
        background=("#3A4456", "#151A23"),
        dark_background=("#1F2530", "#07090D"),
        groups=[
            Group([
                Layer("ping", Shape(circle(*swung, r), "#F2F4F8")),
                Layer("middle", Shape(circle(rest[1], rest_y, r), "#F2F4F8")),
                Layer("pong", Shape(circle(rest[2], rest_y, r), GREEN)),
            ], translucency=0.15),
            Group([
                Layer("strings", Shape(strings, "#C9D0DB")),
                Layer("bar", Shape(bar, "#AEB7C5")),
            ], translucency=0.3),
        ],
    )


# ---------- 13 纸鹤 ----------

def crane():
    # 面朝左的千纸鹤（侧面）：翅膀高高竖起，脖子和尾巴向两边斜上方伸出
    body = [(372, 612), (520, 548), (690, 606), (540, 724)]
    body_shade = [(372, 612), (520, 548), (540, 724)]
    wing = [(430, 590), (770, 150), (668, 606)]
    wing_fold = [(430, 590), (770, 150), (560, 600)]
    wing_back = [(420, 586), (268, 196), (580, 566)]
    neck = [(392, 646), (206, 300), (470, 690)]
    head = [(206, 300), (150, 370), (236, 350)]
    tail = [(600, 690), (880, 352), (672, 636)]
    light, mid, shade = "#FFFFFF", "#E6EBF3", "#C6D0E2"
    return Icon(
        "13-crane",
        background=("#FF7A59", "#E5384F"),
        dark_background=("#5A1A24", "#2A0A12"),
        groups=[
            Group([
                Layer("wing-front", [Shape(polygon(wing), mid), Shape(polygon(wing_fold), light)]),
            ], translucency=0.2),
            Group([
                Layer("body", [Shape(polygon(body), light), Shape(polygon(body_shade), mid)]),
                Layer("neck", [Shape(polygon(neck), light), Shape(polygon(head), mid)]),
                Layer("tail", Shape(polygon(tail), mid)),
            ], translucency=0.2),
            Group([Layer("wing-back", Shape(polygon(wing_back), shade))], translucency=0.35),
        ],
    )


# ---------- 14 风筝 ----------

def kite():
    xf = dict(rotate=-16, about=(512, 420), translate=(36, -6), scale=1.08)
    top, right, bottom, left, cross = (512, 140), (694, 352), (512, 660), (330, 352), (512, 352)
    tail = Path().M(512, 660).C(470, 740, 600, 790, 548, 870).C(520, 912, 470, 930, 452, 990)
    tail_pts = tail.subpaths[0]
    bows = []
    for k in (0.3, 0.62):
        i = int(len(tail_pts) * k)
        (x0, y0), (x1, y1) = tail_pts[i - 1], tail_pts[i + 1]
        ang = math.degrees(math.atan2(y1 - y0, x1 - x0))
        x, y = tail_pts[i]
        bow = [(x, y), (x - 58, y - 40), (x - 58, y + 40), (x, y), (x + 58, y - 40), (x + 58, y + 40)]
        bows += transform([[bow[0], bow[1], bow[2]], [bow[3], bow[5], bow[4]]], rotate=ang - 90, about=(x, y))
    string = stroke([cross, (1100, 1200)], 7)
    green_part = polygon([top, right, cross]) + polygon([left, cross, bottom])
    white_part = polygon([top, cross, left]) + polygon([cross, right, bottom])
    return Icon(
        "14-kite",
        background=("#7CCBFF", "#2E7BEF"),
        dark_background=("#0F2A55", "#050E22"),
        groups=[
            Group([
                Layer("green", Shape(transform(green_part, **xf), GREEN)),
                Layer("white", Shape(transform(white_part, **xf), WHITE)),
            ], translucency=0.15),
            Group([
                Layer("tail", [Shape(transform(stroke(tail_pts, 12), **xf), WHITE),
                               Shape(transform([b for b in bows], **xf), WHITE)]),
                Layer("string", Shape(transform(string, **xf), WHITE, opacity=0.7)),
            ], translucency=0.3),
        ],
    )


# ---------- 15 浮标 ----------

def bobber():
    cx, cy, r, water = 512, 528, 168, 640
    a = math.degrees(math.asin((water - cy) / r))
    hw = math.sqrt(r * r - (water - cy) ** 2)
    visible = Path().arc(cx, cy, r, r, 180 - a, 360 + a).arc(cx, water, hw, 22, 0, 180)
    cap = Path().arc(cx, cy, r, r, 180, 360).arc(cx, cy, r, 28, 0, 180)
    ripples = []
    for (rx, ry, w, op) in ((390, 104, 14, 0.28), (296, 78, 16, 0.45), (206, 54, 18, 0.7)):
        ripples.append(Shape(ring(cx, water + 6, rx, ry, w), WHITE, opacity=op))
    return Icon(
        "15-bobber",
        background=("#3FD0D9", "#0B6FA8"),
        dark_background=("#0B3B4F", "#03141F"),
        groups=[
            Group([
                Layer("antenna", [Shape(rrect(cx - 12, cy - r - 120, 24, 130, 12), WHITE),
                                  Shape(circle(cx, cy - r - 124, 30), GREEN)]),
            ], translucency=0.15),
            Group([
                Layer("cap", Shape(cap.polys(), "#FF5B3A")),
                Layer("body", Shape(visible.polys(), WHITE)),
            ], translucency=0.15),
            Group([Layer("ripples", ripples)], translucency=0.4),
        ],
    )


DESIGNS = {"11": koma, "12": cradle, "13": crane, "14": kite, "15": bobber}


def main():
    out = sys.argv[1]
    keys = sys.argv[2:] or list(DESIGNS)
    os.makedirs(out, exist_ok=True)
    icons = []
    for key in keys:
        icon = DESIGNS[key]()
        icons.append(icon)
        icon.write_bundle(out)
        icon.preview(os.path.join(out, f"{key}-flat.png"), size=320, ss=3)
        for dark in (False, True):
            name = f"{icon.name}{'-dark' if dark else ''}.svg"
            with open(os.path.join(out, name), "w") as fh:
                fh.write(icon_svg(icon, dark))
        print("done", icon.name)
    with open(os.path.join(out, "round3-preview.svg"), "w") as fh:
        fh.write(sheet_svg(icons))


if __name__ == "__main__":
    main()
