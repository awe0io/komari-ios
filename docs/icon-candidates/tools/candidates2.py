"""第二轮图标候选（更独特的构思）。用法：python3 candidates2.py <输出目录> [编号...]"""
import math
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from iconkit import (Canvas, hash01, hexc, lerp, ramp, sd_arc, sd_circle, sd_ellipse, sd_polygon,
                     sd_polyline, sd_round, sd_rrect, sd_subtract, sd_union, write_png)

WHITE = (1.0, 1.0, 1.0)
GREEN = hexc('30D158')


def norm(v):
    length = math.sqrt(sum(a * a for a in v))
    return tuple(a / length for a in v)


def cross(a, b):
    return (a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0])


def dot(a, b):
    return a[0] * b[0] + a[1] * b[1] + a[2] * b[2]


def clamp01(v):
    return 0.0 if v < 0 else 1.0 if v > 1 else v


def soft_disc(c, x, y, r, color, alpha):
    """边缘柔和的光斑（散景）。"""
    c.shape(sd_circle(x, y, r), (x - r, y - r, x + r, y + r), color,
            alpha=alpha, alpha_fn=lambda px, py: clamp01(1.0 - (math.hypot(px - x, py - y) / r) ** 2))


# ---------------------------------------------------------------- 6 小毬

def temari(c):
    """6 小毬：Komari 读起来像日语的“小毬”（小手鞠球）。靛蓝底线的手鞠球，
    顶上是菊花纹，腰带一圈金线；花纹汇聚的极点是一颗绿色珠子，就是在线指示灯。"""
    c.fill(lambda x, y: lerp(hexc('FBF6EC'), hexc('E6D8BF'), clamp01(math.hypot(x - 512, y - 380) / 820) ** 1.2))

    cx, cy, R = 512, 530, 346
    ball = sd_circle(cx, cy, R)
    box = (cx - R, cy - R, cx + R, cy + R)
    c.shadow(sd_ellipse(cx, cy + R - 26, R * 0.78, 54), (cx - R, cy + R - 90, cx + R, cy + R + 40),
             radius=30, strength=0.30)

    BASE, WH, SKY, GOLD = hexc('223170'), hexc('FBF7EF'), hexc('7DB4F2'), hexc('F2B544')
    MAIN = [(0.30, GOLD), (0.50, WH), (0.74, SKY), (1.0, WH)]
    SECOND = [(0.5, WH), (1.0, GOLD)]

    tilt, yaw = math.radians(27), math.radians(-13)
    P = norm((math.sin(yaw) * math.cos(tilt), -math.sin(tilt), math.cos(yaw) * math.cos(tilt)))
    up = -P[1]
    E1 = norm((0.0 - up * P[0], -1.0 - up * P[1], 0.0 - up * P[2]))
    E2 = cross(P, E1)
    L = norm((-0.5, -0.75, 0.8))
    H = norm((L[0], L[1], L[2] + 1.0))
    sector = 2 * math.pi / 8
    half = math.pi / 2

    def band(d, bands):
        for edge, col in bands:
            if d < edge:
                return col
        return bands[-1][1]

    def surface(x, y):
        nx, ny = (x - cx) / R, (y - cy) / R
        rr = min(1.0, nx * nx + ny * ny)
        nz = math.sqrt(1.0 - rr)
        a = math.acos(max(-1.0, min(1.0, nx * P[0] + ny * P[1] + nz * P[2])))
        south = a > half
        a2 = math.pi - a if south else a
        u = a2 / half
        th = math.atan2(nx * E2[0] + ny * E2[1] + nz * E2[2], nx * E1[0] + ny * E1[1] + nz * E1[2])
        if south:
            th = -th
        sa = math.sin(a2)
        col, tex = BASE, None
        if u > 0.952:
            m = (u - 0.952) / 0.048
            col, tex = (GOLD if m > 0.25 else WH), m * 5
        else:
            k = round(th / sector)
            w = sa * (th - k * sector) / (sector / 2)
            d = abs(u - 0.44) / 0.44 + abs(w) / 0.5
            if d < 1.0:
                col, tex = band(d, MAIN), d * 16
            else:
                k2 = math.floor(th / sector) + 0.5
                w2 = sa * (th - k2 * sector) / (sector / 2)
                d2 = abs(u - 0.75) / 0.2 + abs(w2) / 0.4
                if d2 < 1.0:
                    col, tex = band(d2, SECOND), d2 * 9
        if tex is not None:
            f = 1.0 - 0.07 * (0.5 + 0.5 * math.cos(tex * 2 * math.pi))
        else:
            f = 1.0 - 0.04 * (0.5 + 0.5 * math.cos(th * 34 + u * 21))
        ndl = nx * L[0] + ny * L[1] + nz * L[2]
        shade = (0.55 + 0.52 * max(0.0, ndl)) * (0.9 + 0.1 * nz) * f
        spec = 0.20 * max(0.0, nx * H[0] + ny * H[1] + nz * H[2]) ** 24
        return (min(1.0, col[0] * shade + spec), min(1.0, col[1] * shade + spec), min(1.0, col[2] * shade + spec))

    c.shape(ball, box, None, color_fn=surface, ss=2)

    # 极点的绿色珠子
    bx, by, br = cx + P[0] * R, cy + P[1] * R, 27
    bead = sd_circle(bx, by, br)
    bbox = (bx - br, by - br, bx + br, by + br)
    c.glow(bead, bbox, GREEN, 18, 0.45)

    def bead_col(x, y):
        dx, dy = (x - bx) / br, (y - by) / br
        rr = min(1.0, dx * dx + dy * dy)
        z = math.sqrt(1.0 - rr)
        base = lerp(hexc('8CFFAF'), hexc('139A42'), math.sqrt(rr))
        k = 0.62 + 0.5 * max(0.0, dx * L[0] + dy * L[1] + z * L[2])
        s = 0.75 * max(0.0, dx * H[0] + dy * H[1] + z * H[2]) ** 40
        return tuple(min(1.0, v * k + s) for v in base)
    c.shape(bead, bbox, None, color_fn=bead_col, ss=2)


# ---------------------------------------------------------------- 7 机箱猫

def servercat(c):
    """7 机箱猫：一台长了猫耳朵的服务器。两只眼睛是绿色指示灯，胡须是散热孔。"""
    c.linear(hexc('5C8FFF'), hexc('2A50DC'), 115)

    body = sd_rrect(512, 606, 300, 208, 118)
    ear_l = sd_round(sd_polygon([(250, 560), (300, 236), (486, 470)]), 30)
    ear_r = sd_round(sd_polygon([(774, 560), (724, 236), (538, 470)]), 30)
    sil = sd_union(body, ear_l, ear_r)
    box = (180, 190, 844, 846)
    c.shadow(sil, box, radius=30, strength=0.28, dy=22)
    c.shape(sil, box, None, color_fn=lambda x, y: lerp(hexc('FFFFFF'), hexc('E3EAFA'), clamp01((y - 220) / 620)))

    pink = hexc('FFC4D2')
    c.shape(sd_round(sd_polygon([(298, 436), (312, 304), (408, 404)]), 14), (270, 276, 430, 456), pink)
    c.shape(sd_round(sd_polygon([(726, 436), (712, 304), (616, 404)]), 14), (594, 276, 754, 456), pink)

    for ex in (402, 622):
        ey = 594
        c.shape(sd_circle(ex, ey, 64), (ex - 66, ey - 66, ex + 66, ey + 66), hexc('1B2440'))
        led = sd_circle(ex, ey, 44)
        c.glow(led, (ex - 44, ey - 44, ex + 44, ey + 44), GREEN, 14, 0.45)
        c.shape(led, (ex - 46, ey - 46, ex + 46, ey + 46), None, color_fn=lambda x, y, ex=ex, ey=ey: ramp(
            [(0.0, hexc('C8FFD6')), (0.45, hexc('4BE07A')), (1.0, hexc('139A45'))],
            math.hypot(x - (ex - 10), y - (ey - 12)) / 56))
        c.shape(sd_circle(ex - 14, ey - 16, 12), (ex - 28, ey - 30, ex, ey - 2), WHITE, alpha=0.85)

    c.shape(sd_round(sd_polygon([(496, 664), (528, 664), (512, 682)]), 6), (480, 650, 545, 695), hexc('FF8FA8'))
    mouth = sd_union(sd_arc(491, 684, 21, 20, 160, 5), sd_arc(533, 684, 21, 20, 160, 5))
    c.shape(mouth, (460, 670, 565, 715), hexc('8A96B6'))

    vent = hexc('C3CEE8')
    for yy in (650, 684, 718):
        for x0, x1 in ((250, 322), (702, 774)):
            c.shape(sd_rrect((x0 + x1) / 2, yy, (x1 - x0) / 2, 8, 8), (x0 - 2, yy - 10, x1 + 2, yy + 10), vent)


# ---------------------------------------------------------------- 8 指示灯

def lamp(c):
    """8 指示灯：拉丝金属面板上一颗亮着的绿色指示灯。一切正常，它就一直亮着。"""
    cx, cy = 512, 512

    def plate(x, y):
        base = lerp(hexc('4A505B'), hexc('16181D'), clamp01(math.hypot(x - 512, y - 300) / 900) ** 0.85)
        iy = int(y)
        n = (hash01(int(x) // 4, iy, 1) - 0.5) * 0.02 + (hash01(7, iy, 2) - 0.5) * 0.035
        return tuple(clamp01(v * (1 + n)) for v in base)
    c.fill(plate)

    r_out, r_in, r_lamp = 330, 262, 248
    full = (cx - r_out, cy - r_out, cx + r_out, cy + r_out)
    c.glow(sd_circle(cx, cy, r_out), full, hexc('34E36A'), 80, 0.16)
    c.shadow(sd_circle(cx, cy, r_out), full, radius=28, strength=0.55, dy=16)
    light = math.radians(-125)

    def metal(x, y):
        dx, dy = x - cx, y - cy
        r = math.hypot(dx, dy)
        facing = math.cos(math.atan2(dy, dx) - light)
        phi = math.atan2(dy, dx)
        v = 0.60 + 0.20 * facing + 0.12 * math.cos(2 * (phi + 0.4)) + 0.018 * math.sin(r * 2.1)
        v += (hash01(int(phi * 700), int(r) // 3, 3) - 0.5) * 0.05
        if r > r_out - 12:
            k = (r - (r_out - 12)) / 12
            v += 0.20 * k * max(0.0, facing) - 0.12 * k * max(0.0, -facing)
        if r < r_in + 14:
            k = (r_in + 14 - r) / 14
            v += -0.30 * k * max(0.0, facing) + 0.15 * k * max(0.0, -facing)
        v = clamp01(v)
        return (v * 0.92, v * 0.94, v * 0.98)
    c.shape(sd_circle(cx, cy, r_out), full, None, color_fn=metal, ss=2)
    c.shape(sd_circle(cx, cy, r_in), full, hexc('08090B'))

    def dome(x, y):
        r = math.hypot(x - cx, y - cy)
        col = ramp([(0.0, hexc('D8FFE1')), (0.30, hexc('6BEF8F')), (0.70, hexc('23B852')), (1.0, hexc('0B6B2C'))],
                   math.hypot(x - (cx - 50), y - (cy - 62)) / 300)
        e = max(0.0, (r - 196) / 52)
        f = (1.0 + 0.016 * math.sin(r * 0.30)) * (1.0 - 0.35 * e * e)
        return tuple(clamp01(v * f) for v in col)
    c.shape(sd_circle(cx, cy, r_lamp), full, None, color_fn=dome, ss=2)

    hx, hy = cx - 70, cy - 108
    c.shape(sd_ellipse(hx, hy, 150, 82, -28), (hx - 170, hy - 110, hx + 170, hy + 110), WHITE, alpha=0.85,
            alpha_fn=lambda x, y: clamp01(0.9 - 0.55 * (((x - hx) * 0.447 + (y - hy) * 0.894) / 110 + 1)))
    rim = sd_subtract(sd_circle(cx, cy, r_lamp - 14), sd_circle(cx - 18, cy - 30, r_lamp - 14))
    c.shape(rim, full, hexc('B9FFCB'), alpha=0.35)


# ---------------------------------------------------------------- 9 萤火虫

def firefly(c):
    """9 萤火虫：夜里一只萤火虫，飞过的轨迹是一段心跳。亮着就说明还在线。"""
    fx, fy, ang, S = 650, 420, math.radians(-38), 1.32
    ca, sa = math.cos(ang), math.sin(ang)

    def at(lx, ly):
        lx, ly = lx * S, ly * S
        return fx + lx * ca - ly * sa, fy + lx * sa + ly * ca

    lx, ly = at(-82, 0)

    def bg(x, y):
        base = lerp(hexc('0D2B3E'), hexc('03111B'), y / 1024)
        g = 0.14 * math.exp(-math.hypot(x - lx, y - ly) / 260)
        return (min(1.0, base[0] + g * 0.75), min(1.0, base[1] + g), min(1.0, base[2] + g * 0.45))
    c.fill(bg)
    for bx, by, br, a in [(170, 230, 54, 0.10), (880, 800, 70, 0.08), (230, 880, 34, 0.10),
                          (900, 160, 28, 0.09), (600, 890, 44, 0.07), (110, 450, 22, 0.08)]:
        soft_disc(c, bx, by, br, hexc('B6F27E'), a)

    # 心跳轨迹：沿折线等距撒光点，越靠近萤火虫越亮
    path = [(84, 668), (232, 668), (282, 574), (344, 780), (400, 612), (440, 668), (474, 668), (508, 584)]
    pts, step, carry = [], 28.0, 0.0
    for (x0, y0), (x1, y1) in zip(path, path[1:]):
        seg = math.hypot(x1 - x0, y1 - y0)
        t = carry
        while t <= seg:
            pts.append((x0 + (x1 - x0) * t / seg, y0 + (y1 - y0) * t / seg))
            t += step
        carry = t - seg
    for i, (px, py) in enumerate(pts):
        k = i / (len(pts) - 1)
        r = 4.5 + 6.0 * k
        dotf = sd_circle(px, py, r)
        bbox = (px - r, py - r, px + r, py + r)
        c.glow(dotf, bbox, hexc('C8FF7A'), 7 + 7 * k, 0.14 + 0.32 * k)
        c.shape(dotf, bbox, hexc('E6FFB0'), alpha=0.3 + 0.68 * k)

    deg = math.degrees(ang)
    big = (fx - 340, fy - 340, fx + 340, fy + 340)
    # 后翅：透明，薄薄一圈亮边
    for side in (-1, 1):
        wx, wy = at(-10, 58 * side)
        wing = sd_ellipse(wx, wy, 104 * S, 36 * S, deg - 26 * side)
        c.shape(wing, big, hexc('DDEBFF'), alpha=0.30)
        edge = sd_subtract(wing, sd_ellipse(wx, wy, 104 * S - 6, 36 * S - 6, deg - 26 * side))
        c.shape(edge, big, hexc('F4F9FF'), alpha=0.55)
    # 尾灯的大片柔光
    lantern = sd_ellipse(lx, ly, 66 * S, 46 * S, deg)
    c.glow(lantern, big, hexc('B8FF6A'), 180, 0.24)
    # 腹部（前半段暗，后半段发光）
    ax, ay = at(-56, 0)
    c.shape(sd_ellipse(ax, ay, 86 * S, 54 * S, deg), big, hexc('2A3330'))
    c.glow(lantern, big, hexc('D8FF8A'), 54, 0.58)
    c.shape(lantern, big, None, color_fn=lambda x, y: ramp(
        [(0.0, hexc('FDFFE0')), (0.45, hexc('DAFC78')), (1.0, hexc('8FE65E'))],
        math.hypot(x - lx, y - ly) / (70 * S)), ss=2)
    dark = hexc('1E2626')
    tx, ty = at(26, 0)
    c.shape(sd_ellipse(tx, ty, 32 * S, 30 * S, deg), big, dark)
    px, py = at(60, 0)
    c.shape(sd_ellipse(px, py, 28 * S, 36 * S, deg), big, hexc('F08C4C'))
    sx2, sy2 = at(62, 0)
    c.shape(sd_ellipse(sx2, sy2, 9 * S, 12 * S, deg), big, hexc('2A1E18'), alpha=0.8)
    hx, hy = at(90, 0)
    c.shape(sd_circle(hx, hy, 18 * S), big, dark)
    for side in (-1, 1):
        line = sd_polyline([at(100, 8 * side), at(124, 16 * side), at(146, 30 * side), at(158, 52 * side)], 3.0 * S)
        c.shape(line, big, dark)


# ---------------------------------------------------------------- 10 山景

def sd_ridge(points):
    """折线下方的区域（负值在下面），距离精确到折线本身。"""
    line = sd_polyline(points, 0.0)

    def f(x, y):
        for (x0, y0), (x1, y1) in zip(points, points[1:]):
            if x0 <= x <= x1:
                yc = y0 + (y1 - y0) * (x - x0) / (x1 - x0)
                break
        else:
            yc = points[-1][1]
        d = line(x, y)
        return -d if y > yc else d
    return f


def landscape(c):
    """10 山景：黄昏的山脊线其实是三条监控曲线，太阳是在线指示灯。"""
    sky = [(0.0, hexc('231F63')), (0.38, hexc('5B3FA6')), (0.62, hexc('C9649B')),
           (0.80, hexc('F59A7C')), (1.0, hexc('FFC58A'))]
    c.fill(lambda x, y: ramp(sky, y / 760))
    for i in range(14):
        sx, sy = 60 + hash01(i, 1, 9) * 900, 60 + hash01(i, 2, 9) * 250
        r = 2.0 + 2.5 * hash01(i, 3, 9)
        c.shape(sd_circle(sx, sy, r), (sx - r, sy - r, sx + r, sy + r), WHITE, alpha=0.35 + 0.4 * hash01(i, 4, 9))

    sx, sy, sr = 640, 520, 116
    sun = sd_circle(sx, sy, sr)
    sbox = (sx - sr, sy - sr, sx + sr, sy + sr)
    c.glow(sun, sbox, hexc('FFD8A0'), 70, 0.40)
    c.shape(sun, sbox, None, color_fn=lambda x, y: lerp(hexc('FFF4CF'), hexc('FFBE78'), clamp01((y - sy + sr) / (2 * sr))))

    back = [(-10, 560), (80, 530), (170, 556), (260, 470), (350, 520), (430, 488), (520, 548), (610, 500),
            (700, 532), (790, 450), (880, 500), (960, 476), (1034, 520)]
    mid = [(-10, 660), (90, 628), (190, 676), (290, 590), (390, 640), (480, 612), (580, 668), (680, 606),
           (780, 650), (880, 598), (1034, 640)]
    front = [(-10, 770), (110, 730), (220, 776), (330, 690), (440, 742), (540, 700), (650, 760), (760, 700),
             (870, 748), (1034, 716)]
    for pts, fill, stroke, salpha in [(back, hexc('A16FC9'), hexc('F1D9FF'), 0.65),
                                      (mid, hexc('6743A5'), hexc('CDB6FF'), 0.75),
                                      (front, hexc('2C215F'), hexc('8FB4FF'), 0.95)]:
        top = min(p[1] for p in pts)
        c.shape(sd_ridge(pts), (0, top - 4, 1024, 1024), fill)
        c.shape(sd_polyline(pts, 3.5), (0, top - 8, 1024, max(p[1] for p in pts) + 8), stroke, alpha=salpha)
    for px, py in front[3:8:2]:
        c.shape(sd_circle(px, py, 10), (px - 12, py - 12, px + 12, py + 12), hexc('D6E4FF'))



# ---------------------------------------------------------------- 10 石堆

def cairn(c, bg=('4D6B8F', '1E2E45')):
    """10 石堆：几块石头叠得稳稳的，最上面一块亮着绿光——服务器要的就是一个“稳”字。"""
    c.fill(lambda x, y: lerp(hexc(bg[0]), hexc(bg[1]), clamp01(y / 1024) ** 0.9))
    soft_disc(c, 512, 300, 420, hexc('FFFFFF'), 0.06)

    L = norm((-0.45, -0.8, 0.65))

    def stone_fn(cx, cy, a, b, angle, light, dark, glow=False):
        ca, sa = math.cos(math.radians(angle)), math.sin(math.radians(angle))

        def fn(x, y):
            dx, dy = x - cx, y - cy
            px = (dx * ca + dy * sa) / a
            py = (-dx * sa + dy * ca) / b
            rr = min(1.0, px * px + py * py)
            n = norm((px * 0.9, py, math.sqrt(1.0 - rr) * 0.8 + 0.05))
            dif = max(0.0, dot(n, L))
            if glow:
                t = math.sqrt(rr)
                col = ramp([(0.0, hexc('E4FFEA')), (0.5, hexc('7CF09B')), (1.0, hexc('1FA855'))], t * 0.8 + (1 - dif) * 0.3)
                return col
            col = lerp(dark, light, dif ** 0.8)
            s = (hash01(int(x) // 2, int(y) // 2, 5) - 0.5) * 0.06
            return tuple(clamp01(v * (1 + s)) for v in col)
        return fn

    k, oy = 1.06, -62
    stones = [
        (512, 752, 250, 92, -3, hexc('ECE6DD'), hexc('857E74')),
        (498, 606, 194, 76, 4, hexc('F3EEE7'), hexc('948B80')),
        (524, 484, 140, 62, -5, hexc('E6E0D7'), hexc('7F786F')),
    ]
    stones = [(512 + (x - 512) * k, 560 + (y - 560) * k + oy, a * k, b * k, an, li, da)
              for x, y, a, b, an, li, da in stones]
    gx, gy, ga, gb, gang = 512 + (510 - 512) * k, 560 + (386 - 560) * k + oy, 86 * k, 48 * k, 3
    floor_y = stones[0][1] + stones[0][3] - 4
    c.shape(lambda x, y: -1.0, (0, floor_y - 110, 1024, floor_y + 110), (0.0, 0.0, 0.0),
            alpha_fn=lambda x, y: 0.42 * math.exp(-((x - 512) / 250) ** 2 - ((y - floor_y) / 26) ** 2))
    for i, (cx, cy, a, b, ang, light, dark) in enumerate(stones):
        box = (cx - a - 4, cy - a - 4, cx + a + 4, cy + a + 4)
        if i > 0:
            c.shadow(sd_ellipse(cx + 6, cy + 16, a * 0.9, b * 0.75, ang), box, radius=12, strength=0.30)
        c.shape(sd_ellipse(cx, cy, a, b, ang), box, None, color_fn=stone_fn(cx, cy, a, b, ang, light, dark), ss=2)

    gem = sd_ellipse(gx, gy, ga, gb, gang)
    gbox = (gx - 110, gy - 110, gx + 110, gy + 110)
    c.shadow(sd_ellipse(gx + 4, gy + 14, ga * 0.9, gb * 0.7, gang), gbox, radius=10, strength=0.25)
    c.glow(gem, (gx - 280, gy - 280, gx + 280, gy + 280), hexc('4BE07A'), 80, 0.26)
    c.glow(gem, gbox, hexc('9CFFB8'), 22, 0.40)
    ca, sa = math.cos(math.radians(gang)), math.sin(math.radians(gang))

    def jade(x, y):
        dx, dy = x - gx, y - gy
        px = (dx * ca + dy * sa) / ga
        py = (-dx * sa + dy * ca) / gb
        rr = min(1.0, px * px + py * py)
        core = math.hypot(px + 0.18, py + 0.10)
        col = ramp([(0.0, hexc('F2FFF4')), (0.35, hexc('A6F5BA')), (0.75, hexc('46CF77')), (1.0, hexc('1E8F4C'))], core)
        f = 1.0 - 0.18 * rr ** 3
        return tuple(clamp01(v * f) for v in col)
    c.shape(gem, gbox, None, color_fn=jade, ss=2)
    c.shape(sd_ellipse(gx - 30, gy - 22, 30, 9, gang - 8), gbox, WHITE, alpha=0.35)


DESIGNS = {'6': temari, '7': servercat, '8': lamp, '9': firefly, '10': cairn,
           '10b': lambda c: cairn(c, ('6FB3A9', '2C676B')), 'x-landscape': landscape}

if __name__ == '__main__':
    out = sys.argv[1]
    os.makedirs(out, exist_ok=True)
    for key in sys.argv[2:] or list(DESIGNS):
        canvas = Canvas(1024)
        DESIGNS[key](canvas)
        path = os.path.join(out, f'icon-{key}.png')
        write_png(path, canvas.to_rgb_rows())
        print('wrote', path, flush=True)
