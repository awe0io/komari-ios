"""纯标准库的小型矢量渲染：距离场抗锯齿，用来画 App 图标候选。"""
import array
import math
import struct
import zlib


def hexc(value, alpha=1.0):
    value = value.lstrip('#')
    return (int(value[0:2], 16) / 255, int(value[2:4], 16) / 255, int(value[4:6], 16) / 255)


def lerp(a, b, t):
    return tuple(a[i] + (b[i] - a[i]) * t for i in range(3))


# ---------- 距离函数 ----------

def sd_circle(cx, cy, r):
    return lambda x, y: math.hypot(x - cx, y - cy) - r


def sd_rrect(cx, cy, hw, hh, rad):
    def f(x, y):
        qx = abs(x - cx) - hw + rad
        qy = abs(y - cy) - hh + rad
        outside = math.hypot(max(qx, 0.0), max(qy, 0.0))
        inside = min(max(qx, qy), 0.0)
        return outside + inside - rad
    return f


def _seg(px, py, ax, ay, bx, by):
    dx, dy = bx - ax, by - ay
    t = ((px - ax) * dx + (py - ay) * dy) / (dx * dx + dy * dy)
    t = 0.0 if t < 0 else 1.0 if t > 1 else t
    return math.hypot(px - ax - t * dx, py - ay - t * dy)


def sd_polyline(points, half_width):
    segs = [(*points[i], *points[i + 1]) for i in range(len(points) - 1)]
    return lambda x, y: min(_seg(x, y, *s) for s in segs) - half_width


def sd_arc(cx, cy, r, start_deg, end_deg, half_width):
    """从 start 到 end 顺时针（屏幕坐标，0° 指向右，90° 指向下），圆头。"""
    a0, a1 = math.radians(start_deg), math.radians(end_deg)
    sweep = (a1 - a0) % (2 * math.pi) or 2 * math.pi
    e0 = (cx + r * math.cos(a0), cy + r * math.sin(a0))
    e1 = (cx + r * math.cos(a1), cy + r * math.sin(a1))

    def f(x, y):
        ang = (math.atan2(y - cy, x - cx) - a0) % (2 * math.pi)
        if ang <= sweep:
            return abs(math.hypot(x - cx, y - cy) - r) - half_width
        return min(math.hypot(x - e0[0], y - e0[1]), math.hypot(x - e1[0], y - e1[1])) - half_width
    return f


def sd_union(*fs):
    return lambda x, y: min(f(x, y) for f in fs)


def sd_intersect(*fs):
    return lambda x, y: max(f(x, y) for f in fs)


def sd_subtract(a, b):
    """a 减去 b"""
    return lambda x, y: max(a(x, y), -b(x, y))


def sd_round(f, r):
    """往外扩 r（圆角）"""
    return lambda x, y: f(x, y) - r


def sd_polygon(points):
    """任意简单多边形的精确距离（Inigo Quilez 的写法）。"""
    pts = [(float(a), float(b)) for a, b in points]
    n = len(pts)

    def f(x, y):
        d = (x - pts[0][0]) ** 2 + (y - pts[0][1]) ** 2
        s = 1.0
        j = n - 1
        for i in range(n):
            vix, viy = pts[i]
            vjx, vjy = pts[j]
            ex, ey = vjx - vix, vjy - viy
            wx, wy = x - vix, y - viy
            t = (wx * ex + wy * ey) / (ex * ex + ey * ey)
            t = 0.0 if t < 0 else 1.0 if t > 1 else t
            bx, by = wx - ex * t, wy - ey * t
            dd = bx * bx + by * by
            if dd < d:
                d = dd
            c1 = y >= viy
            c2 = y < vjy
            c3 = ex * wy > ey * wx
            if (c1 and c2 and c3) or (not c1 and not c2 and not c3):
                s = -s
            j = i
        return s * math.sqrt(d)
    return f


def sd_ellipse(cx, cy, a, b, angle_deg=0.0):
    """椭圆（近似距离，够抗锯齿用），可旋转。"""
    ca, sa = math.cos(math.radians(angle_deg)), math.sin(math.radians(angle_deg))

    def f(x, y):
        dx, dy = x - cx, y - cy
        px = dx * ca + dy * sa
        py = -dx * sa + dy * ca
        k0 = math.hypot(px / a, py / b)
        k1 = math.hypot(px / (a * a), py / (b * b))
        if k1 == 0:
            return -min(a, b)
        return k0 * (k0 - 1.0) / k1
    return f


def ramp(stops, t):
    """多段渐变：stops = [(位置, 颜色), ...]，位置从小到大。"""
    if t <= stops[0][0]:
        return stops[0][1]
    for (t0, c0), (t1, c1) in zip(stops, stops[1:]):
        if t <= t1:
            return lerp(c0, c1, (t - t0) / (t1 - t0) if t1 > t0 else 0.0)
    return stops[-1][1]


def hash01(ix, iy, seed=0):
    """整数坐标的确定性随机数 [0, 1)。"""
    h = (ix * 374761393 + iy * 668265263 + seed * 1442695041) & 0xFFFFFFFF
    h = ((h ^ (h >> 13)) * 1274126177) & 0xFFFFFFFF
    return ((h ^ (h >> 16)) & 0xFFFFFF) / float(0x1000000)


def smoothstep(e0, e1, x):
    t = max(0.0, min(1.0, (x - e0) / (e1 - e0)))
    return t * t * (3 - 2 * t)


# ---------- 画布 ----------

class Canvas:
    def __init__(self, size=1024):
        self.n = size
        self.px = [array.array('d', bytes(8 * size * size)) for _ in range(3)]

    def _bbox(self, bbox, pad=2):
        x0, y0, x1, y1 = bbox
        return (max(0, int(x0) - pad), max(0, int(y0) - pad),
                min(self.n, int(x1) + pad + 1), min(self.n, int(y1) + pad + 1))

    def fill(self, color_fn):
        r, g, b = self.px
        n = self.n
        for y in range(n):
            for x in range(n):
                c = color_fn(x + 0.5, y + 0.5)
                i = y * n + x
                r[i], g[i], b[i] = c

    def linear(self, c0, c1, angle_deg=90):
        """线性渐变；90° 为从上到下。"""
        ang = math.radians(angle_deg)
        dx, dy = math.cos(ang), math.sin(ang)
        half = self.n / 2
        span = abs(dx) * half + abs(dy) * half

        def fn(x, y):
            t = ((x - half) * dx + (y - half) * dy) / (2 * span) + 0.5
            return lerp(c0, c1, min(1.0, max(0.0, t)))
        self.fill(fn)

    def shape(self, sdf, bbox, color, alpha=1.0, color_fn=None, ss=1, alpha_fn=None):
        """填充形状。ss>1 时颜色函数按 ss×ss 超采样（花纹边缘不锯齿）；alpha_fn 给逐像素透明度。"""
        r, g, b = self.px
        n = self.n
        x0, y0, x1, y1 = self._bbox(bbox)
        offs = [((i + 0.5) / ss - 0.5, (j + 0.5) / ss - 0.5) for j in range(ss) for i in range(ss)] if ss > 1 else None
        inv = 1.0 / (ss * ss)
        for y in range(y0, y1):
            py = y + 0.5
            for x in range(x0, x1):
                px_ = x + 0.5
                d = sdf(px_, py)
                if d >= 0.5:
                    continue
                cov = 1.0 if d <= -0.5 else 0.5 - d
                a = cov * alpha
                if alpha_fn is not None:
                    a *= alpha_fn(px_, py)
                    if a <= 0.0:
                        continue
                if color_fn is None:
                    c = color
                elif offs is None:
                    c = color_fn(px_, py)
                else:
                    cr = cg = cb = 0.0
                    for ox, oy in offs:
                        c0 = color_fn(px_ + ox, py + oy)
                        cr += c0[0]
                        cg += c0[1]
                        cb += c0[2]
                    c = (cr * inv, cg * inv, cb * inv)
                i = y * n + x
                r[i] += (c[0] - r[i]) * a
                g[i] += (c[1] - g[i]) * a
                b[i] += (c[2] - b[i]) * a

    def glow(self, sdf, bbox, color, radius, strength):
        """形状外面一圈柔光（滤色叠加），越远越淡。"""
        r, g, b = self.px
        n = self.n
        x0, y0, x1, y1 = self._bbox(bbox, pad=int(radius * 4))
        for y in range(y0, y1):
            py = y + 0.5
            for x in range(x0, x1):
                d = sdf(x + 0.5, py)
                a = strength if d <= 0 else strength * math.exp(-d / radius)
                if a < 0.004:
                    continue
                i = y * n + x
                r[i] = 1 - (1 - r[i]) * (1 - color[0] * a)
                g[i] = 1 - (1 - g[i]) * (1 - color[1] * a)
                b[i] = 1 - (1 - b[i]) * (1 - color[2] * a)

    def shadow(self, sdf, bbox, radius, strength, dy=0):
        """形状下方的柔和阴影（变暗）。"""
        r, g, b = self.px
        n = self.n
        x0, y0, x1, y1 = self._bbox((bbox[0], bbox[1] + dy, bbox[2], bbox[3] + dy), pad=int(radius * 3))
        for y in range(y0, y1):
            py = y + 0.5 - dy
            for x in range(x0, x1):
                d = sdf(x + 0.5, py)
                a = strength if d <= 0 else strength * math.exp(-(d * d) / (2 * radius * radius))
                if a < 0.004:
                    continue
                i = y * n + x
                k = 1 - a
                r[i] *= k
                g[i] *= k
                b[i] *= k

    def to_rgb_rows(self):
        n = self.n
        r, g, b = self.px
        rows = []
        for y in range(n):
            row = bytearray(3 * n)
            base = y * n
            for x in range(n):
                i = base + x
                row[3 * x] = max(0, min(255, int(r[i] * 255 + 0.5)))
                row[3 * x + 1] = max(0, min(255, int(g[i] * 255 + 0.5)))
                row[3 * x + 2] = max(0, min(255, int(b[i] * 255 + 0.5)))
            rows.append(row)
        return rows


def write_png(path, rows, alpha_rows=None):
    h = len(rows)
    w = len(rows[0]) // 3
    if alpha_rows is None:
        raw = b''.join(b'\x00' + bytes(r) for r in rows)
        color_type = 2
    else:
        parts = []
        for r, a in zip(rows, alpha_rows):
            line = bytearray(4 * w)
            line[0::4] = r[0::3]
            line[1::4] = r[1::3]
            line[2::4] = r[2::3]
            line[3::4] = a
            parts.append(b'\x00' + bytes(line))
        raw = b''.join(parts)
        color_type = 6

    def chunk(t, d):
        return struct.pack('>I', len(d)) + t + d + struct.pack('>I', zlib.crc32(t + d) & 0xffffffff)
    png = (b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', struct.pack('>IIBBBBB', w, h, 8, color_type, 0, 0, 0))
           + chunk(b'IDAT', zlib.compress(raw, 9)) + chunk(b'IEND', b''))
    with open(path, 'wb') as f:
        f.write(png)
