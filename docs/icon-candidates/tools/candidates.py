"""5 个图标候选。用法：python3 candidates.py <输出目录> [编号...]"""
import math
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from iconkit import (Canvas, hexc, sd_arc, sd_circle, sd_polyline, sd_rrect, sd_union,
                     write_png)

WHITE = (1.0, 1.0, 1.0)
GREEN = hexc('30D158')


def rack(c):
    """1 服务器机架：蓝色渐变底，三层白色机架，每层一颗绿色状态灯。"""
    c.linear(hexc('3D95FF'), hexc('0058D6'), 100)
    units = [312, 512, 712]
    for cy in units:
        box = sd_rrect(512, cy, 300, 82, 44)
        c.shadow(box, (212, cy - 82, 812, cy + 82), radius=22, strength=0.22, dy=14)
    for k, cy in enumerate(units):
        box = sd_rrect(512, cy, 300, 82, 44)
        c.shape(box, (212, cy - 82, 812, cy + 82), WHITE)
        dot = sd_circle(306, cy, 28)
        c.glow(dot, (278, cy - 28, 334, cy + 28), GREEN, 10, 0.35)
        c.shape(dot, (278, cy - 28, 334, cy + 28), GREEN)
        for j, x in enumerate((560, 640, 720)):
            slot = sd_rrect(x, cy, 14, 40, 14)
            c.shape(slot, (x - 14, cy - 40, x + 14, cy + 40), hexc('C9DAF2'))


def gauge(c):
    """2 仪表盘：浅色底，灰色轨道上一段蓝色进度弧，深色指针。"""
    c.linear(hexc('FFFFFF'), hexc('E6ECF5'), 90)
    cx, cy, r = 512, 584, 300
    track = sd_arc(cx, cy, r, 150, 30, 52)
    c.shape(track, (cx - r - 60, cy - r - 60, cx + r + 60, cy + r + 60), hexc('D9E0EA'))
    fill = sd_arc(cx, cy, r, 150, 150 + 240 * 0.62, 52)
    blue0, blue1 = hexc('5AB0FF'), hexc('0A6CFF')

    def fill_color(x, y):
        t = (math.degrees(math.atan2(y - cy, x - cx)) - 150) % 360 / 240
        t = max(0.0, min(1.0, t / 0.62))
        return tuple(blue0[i] + (blue1[i] - blue0[i]) * t for i in range(3))
    c.shape(fill, (cx - r - 60, cy - r - 60, cx + r + 60, cy + r + 60), None, color_fn=fill_color)
    ang = math.radians(150 + 240 * 0.62)
    tip = (cx + 232 * math.cos(ang), cy + 232 * math.sin(ang))
    needle = sd_polyline([(cx, cy), tip], 22)
    c.shadow(needle, (min(cx, tip[0]) - 30, min(cy, tip[1]) - 30, max(cx, tip[0]) + 30, max(cy, tip[1]) + 30),
             radius=14, strength=0.18, dy=8)
    c.shape(needle, (min(cx, tip[0]) - 30, min(cy, tip[1]) - 30, max(cx, tip[0]) + 30, max(cy, tip[1]) + 30),
            hexc('1C1C1E'))
    hub = sd_circle(cx, cy, 58)
    c.shape(hub, (cx - 60, cy - 60, cx + 60, cy + 60), hexc('1C1C1E'))
    c.shape(sd_circle(cx, cy, 22), (cx - 24, cy - 24, cx + 24, cy + 24), WHITE)


def pulse(c):
    """3 深色监控折线：深色底，淡网格，发光的绿色折线。"""
    c.linear(hexc('152238'), hexc('04070D'), 70)
    grid = hexc('FFFFFF')
    for v in (312, 512, 712):
        c.shape(sd_rrect(512, v, 400, 2, 2), (112, v - 3, 912, v + 3), grid, alpha=0.07)
        c.shape(sd_rrect(v, 512, 2, 400, 2), (v - 3, 112, v + 3, 912), grid, alpha=0.07)
    pts = [(150, 560), (360, 560), (432, 360), (548, 730), (640, 470), (708, 560), (850, 560)]
    line = sd_polyline(pts, 30)
    box = (120, 330, 900, 760)
    c.glow(line, box, GREEN, 46, 0.55)
    c.shape(line, box, GREEN)
    dot = sd_circle(850, 560, 46)
    c.glow(dot, (804, 514, 896, 606), GREEN, 40, 0.6)
    c.shape(dot, (804, 514, 896, 606), hexc('B9F6CA'))


def kmark(c):
    """4 K 字标：靛蓝到蓝的渐变底，白色几何 K，上臂末端一颗绿色状态灯。"""
    c.linear(hexc('6A5CFF'), hexc('0A84FF'), 60)
    hw = 56
    stem = sd_polyline([(352, 262), (352, 762)], hw)
    arm = sd_polyline([(400, 548), (640, 318)], hw)
    leg = sd_polyline([(492, 470), (676, 762)], hw)
    k = sd_union(stem, arm, leg)
    box = (290, 200, 740, 820)
    c.shadow(k, box, radius=24, strength=0.25, dy=16)
    c.shape(k, box, WHITE)
    dot = sd_circle(688, 272, 74)
    ring = sd_circle(688, 272, 96)
    c.shadow(ring, (592, 176, 784, 368), radius=20, strength=0.22, dy=12)
    c.shape(ring, (592, 176, 784, 368), WHITE)
    c.glow(dot, (614, 198, 762, 346), GREEN, 14, 0.3)
    c.shape(dot, (614, 198, 762, 346), GREEN)


def grid(c):
    """5 状态格：深色底，3×3 圆角方块，大部分绿色，一块橙色——像一个迷你状态页。"""
    c.linear(hexc('1E2430'), hexc('0B0E14'), 90)
    colors = [GREEN] * 9
    colors[5] = hexc('FF9F0A')
    size, gap = 176, 40
    start = 512 - (3 * size + 2 * gap) / 2 + size / 2
    for i in range(9):
        cx = start + (i % 3) * (size + gap)
        cy = start + (i // 3) * (size + gap)
        sq = sd_rrect(cx, cy, size / 2, size / 2, 46)
        box = (cx - size / 2, cy - size / 2, cx + size / 2, cy + size / 2)
        c.glow(sq, box, colors[i], 18, 0.22)
        c.shape(sq, box, colors[i])
        # 顶部一点高光，避免太平
        hl = sd_rrect(cx, cy - size / 2 + 30, size / 2 - 22, 12, 12)
        c.shape(hl, (cx - size / 2, cy - size / 2, cx + size / 2, cy - size / 2 + 50), WHITE, alpha=0.18)


DESIGNS = {'1': rack, '2': gauge, '3': pulse, '4': kmark, '5': grid}

if __name__ == '__main__':
    out = sys.argv[1]
    os.makedirs(out, exist_ok=True)
    keys = sys.argv[2:] or list(DESIGNS)
    for key in keys:
        canvas = Canvas(1024)
        DESIGNS[key](canvas)
        path = os.path.join(out, f'icon-{key}.png')
        write_png(path, canvas.to_rgb_rows())
        print('wrote', path, flush=True)
