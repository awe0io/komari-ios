#!/usr/bin/env python3
"""分层矢量图标。

同一份图形可以：
- 导出 Icon Composer 的 .icon 包（icon.json + Assets/*.svg），交给 ictool 渲染液态玻璃；
- 在本地画一张平面预览（不带玻璃效果），只用来检查构图。

坐标系是 1024×1024 的图标画布，y 向下。只用 Python 标准库。
"""
import json
import math
import os
import struct
import zlib

CANVAS = 1024


# ---------- 颜色 ----------

def rgb(hexstr):
    h = hexstr.lstrip('#')
    return tuple(int(h[i:i + 2], 16) / 255 for i in (0, 2, 4))


def icon_color(hexstr, alpha=1.0):
    r, g, b = rgb(hexstr)
    return f"srgb:{r:.5f},{g:.5f},{b:.5f},{alpha:.5f}"


class Gradient:
    """线性或径向渐变；stops 是 [(位置 0–1, 颜色, 不透明度)]。坐标用 1024 画布。"""

    def __init__(self, kind, coords, stops):
        self.kind = kind
        self.coords = coords
        self.stops = [(o, rgb(c), a) for o, c, a in stops]
        self.raw = stops

    def t(self, x, y):
        if self.kind == "linear":
            x1, y1, x2, y2 = self.coords
            dx, dy = x2 - x1, y2 - y1
            return ((x - x1) * dx + (y - y1) * dy) / (dx * dx + dy * dy)
        cx, cy, r, ry = self.coords
        return math.hypot((x - cx) / r, (y - cy) / ry)

    def at(self, x, y):
        t = min(1.0, max(0.0, self.t(x, y)))
        stops = self.stops
        if t <= stops[0][0]:
            return stops[0][1], stops[0][2]
        for (o0, c0, a0), (o1, c1, a1) in zip(stops, stops[1:]):
            if t <= o1:
                k = (t - o0) / (o1 - o0) if o1 > o0 else 0
                return tuple(c0[i] + (c1[i] - c0[i]) * k for i in range(3)), a0 + (a1 - a0) * k
        return stops[-1][1], stops[-1][2]

    def svg(self, gid):
        stops = "".join(f'<stop offset="{o:.3f}" stop-color="{c}" stop-opacity="{a:.3f}"/>' for o, c, a in self.raw)
        if self.kind == "linear":
            x1, y1, x2, y2 = self.coords
            return (f'<linearGradient id="{gid}" gradientUnits="userSpaceOnUse" x1="{x1}" y1="{y1}" '
                    f'x2="{x2}" y2="{y2}">{stops}</linearGradient>')
        cx, cy, r, ry = self.coords
        return (f'<radialGradient id="{gid}" gradientUnits="userSpaceOnUse" cx="0" cy="0" r="1" '
                f'gradientTransform="translate({cx} {cy}) scale({r} {ry})">{stops}</radialGradient>')


def linear(x1, y1, x2, y2, *stops):
    return Gradient("linear", (x1, y1, x2, y2), stops)


def radial(cx, cy, r, *stops, ry=None):
    """径向渐变；给 ry 就是椭圆形的（例如地上的影子）。"""
    return Gradient("radial", (cx, cy, r, ry or r), stops)


# ---------- 几何 ----------

def area(poly):
    s = 0.0
    for i in range(len(poly)):
        x0, y0 = poly[i]
        x1, y1 = poly[(i + 1) % len(poly)]
        s += x0 * y1 - x1 * y0
    return s / 2


def oriented(poly, positive=True):
    """统一方向：同向的子路径按非零规则取并集，反向的就是挖洞。"""
    if (area(poly) > 0) != positive:
        return list(reversed(poly))
    return list(poly)


def _bezier_steps(points):
    length = sum(math.dist(a, b) for a, b in zip(points, points[1:]))
    return max(6, int(length / 5))


class Path:
    """SVG 风格的路径；曲线在构造时展平成折线（误差远小于一个像素）。"""

    def __init__(self):
        self.subpaths = []

    def M(self, x, y):
        self.subpaths.append([(x, y)])
        return self

    def L(self, x, y):
        self.subpaths[-1].append((x, y))
        return self

    def C(self, x1, y1, x2, y2, x, y):
        x0, y0 = self.subpaths[-1][-1]
        n = _bezier_steps([(x0, y0), (x1, y1), (x2, y2), (x, y)])
        for i in range(1, n + 1):
            t = i / n
            m = 1 - t
            self.subpaths[-1].append((
                m ** 3 * x0 + 3 * m * m * t * x1 + 3 * m * t * t * x2 + t ** 3 * x,
                m ** 3 * y0 + 3 * m * m * t * y1 + 3 * m * t * t * y2 + t ** 3 * y,
            ))
        return self

    def Q(self, x1, y1, x, y):
        x0, y0 = self.subpaths[-1][-1]
        n = _bezier_steps([(x0, y0), (x1, y1), (x, y)])
        for i in range(1, n + 1):
            t = i / n
            m = 1 - t
            self.subpaths[-1].append((
                m * m * x0 + 2 * m * t * x1 + t * t * x,
                m * m * y0 + 2 * m * t * y1 + t * t * y,
            ))
        return self

    def arc(self, cx, cy, rx, ry, a0, a1, rot=0.0):
        """沿椭圆弧走到终点（角度制，0 度朝右，90 度朝下）。"""
        pts = arc_points(cx, cy, rx, ry, a0, a1, rot)
        if self.subpaths and self.subpaths[-1]:
            self.subpaths[-1].extend(pts)
        else:
            self.subpaths.append(pts)
        return self

    def Z(self):
        return self

    def polys(self):
        return [oriented(p) for p in self.subpaths if len(p) >= 3]


def arc_points(cx, cy, rx, ry, a0, a1, rot=0.0, n=None):
    span = a1 - a0
    if n is None:
        n = max(8, int(abs(math.radians(span)) * max(rx, ry) / 4))
    c, s = math.cos(math.radians(rot)), math.sin(math.radians(rot))
    pts = []
    for i in range(n + 1):
        a = math.radians(a0 + span * i / n)
        x, y = rx * math.cos(a), ry * math.sin(a)
        pts.append((cx + x * c - y * s, cy + x * s + y * c))
    return pts


def circle(cx, cy, r):
    return ellipse(cx, cy, r, r)


def ellipse(cx, cy, rx, ry, rot=0.0):
    pts = arc_points(cx, cy, rx, ry, 0, 360, rot)[:-1]
    return [oriented(pts)]


def ring(cx, cy, rx, ry, width, rot=0.0):
    """椭圆环：外圈正向、内圈反向。"""
    outer = ellipse(cx, cy, rx + width / 2, ry + width / 2, rot)[0]
    inner = ellipse(cx, cy, rx - width / 2, ry - width / 2, rot)[0]
    return [outer, oriented(inner, positive=False)]


def rrect(x, y, w, h, r):
    r = min(r, w / 2, h / 2)
    pts = []
    for cx, cy, a0 in ((x + w - r, y + r, -90), (x + w - r, y + h - r, 0),
                       (x + r, y + h - r, 90), (x + r, y + r, 180)):
        pts += arc_points(cx, cy, r, r, a0, a0 + 90, n=14)
    return [oriented(pts)]


def polygon(points):
    return [oriented(list(points))]


def stroke(points, width, closed=False, caps=True):
    """把折线描边转成填充多边形（各段四边形 + 圆形接头），SVG 和预览都按填充处理。"""
    hw = width / 2
    pts = list(points) + ([points[0]] if closed else [])
    polys = []
    for (ax, ay), (bx, by) in zip(pts, pts[1:]):
        dx, dy = bx - ax, by - ay
        length = math.hypot(dx, dy)
        if length == 0:
            continue
        nx, ny = -dy / length * hw, dx / length * hw
        polys.append(oriented([(ax + nx, ay + ny), (bx + nx, by + ny), (bx - nx, by - ny), (ax - nx, ay - ny)]))
    joints = pts[1:-1] if not closed else pts
    if caps and not closed:
        joints = pts
    for (px, py) in joints:
        polys += ellipse(px, py, hw, hw)
    return polys


def curve_points(path):
    """取一条开放路径的点列（用 Path 画曲线，再拿来描边）。"""
    return path.subpaths[0]


def transform(polys, rotate=0.0, about=(512, 512), translate=(0, 0), scale=1.0):
    c, s = math.cos(math.radians(rotate)), math.sin(math.radians(rotate))
    ox, oy = about
    out = []
    for poly in polys:
        q = []
        for x, y in poly:
            x, y = (x - ox) * scale, (y - oy) * scale
            q.append((ox + x * c - y * s + translate[0], oy + x * s + y * c + translate[1]))
        out.append(q)
    return out


# ---------- 图层结构 ----------

class Shape:
    def __init__(self, polys, color, opacity=1.0):
        self.polys = polys
        self.color = color
        self.opacity = opacity


class Layer:
    def __init__(self, name, shapes, glass=True, opacity=1.0, dark_color=None, blend=None):
        self.name = name
        self.shapes = shapes if isinstance(shapes, list) else [shapes]
        self.glass = glass
        self.opacity = opacity
        self.dark_color = dark_color   # 深色外观下整层换色（Icon Composer 的 fill 覆盖）
        self.blend = blend


class Group:
    def __init__(self, layers, shadow='neutral', shadow_opacity=0.5, translucency=0.4,
                 specular=True, blur=None, lighting=None, name=None):
        self.layers = layers
        self.shadow = shadow
        self.shadow_opacity = shadow_opacity
        self.translucency = translucency
        self.specular = specular
        self.blur = blur
        self.lighting = lighting
        self.name = name


class Icon:
    """groups 从前到后排列（和 Icon Composer 的图层面板一致：第一个在最上面）。"""

    def __init__(self, name, background, groups, dark_background=None):
        self.name = name
        self.background = background            # (顶部颜色, 底部颜色)
        self.dark_background = dark_background
        self.groups = groups

    # ---- .icon 包 ----

    def _fill(self, pair):
        top, bottom = pair
        return {
            "linear-gradient": [icon_color(top), icon_color(bottom)],
            "orientation": {"start": {"x": 0.5, "y": 0}, "stop": {"x": 0.5, "y": 1}},
        }

    def write_bundle(self, outdir):
        bundle = os.path.join(outdir, f"{self.name}.icon")
        assets = os.path.join(bundle, "Assets")
        os.makedirs(assets, exist_ok=True)
        for f in os.listdir(assets):
            os.remove(os.path.join(assets, f))
        manifest = {"groups": [], "supported-platforms": {"squares": "shared"}}
        if self.dark_background:
            manifest["fill-specializations"] = [
                {"value": self._fill(self.background)},
                {"appearance": "dark", "value": self._fill(self.dark_background)},
            ]
        else:
            manifest["fill"] = self._fill(self.background)
        for gi, group in enumerate(self.groups):
            g = {"layers": []}
            if group.name:
                g["name"] = group.name
            g["shadow"] = {"kind": group.shadow, "opacity": group.shadow_opacity}
            if group.translucency is None:
                g["translucency"] = {"enabled": False, "value": 0.5}
            else:
                g["translucency"] = {"enabled": True, "value": group.translucency}
            g["specular"] = group.specular
            if group.blur is not None:
                g["blur-material"] = group.blur
            if group.lighting:
                g["lighting"] = group.lighting
            for layer in group.layers:
                filename = f"{gi}-{layer.name}.svg"
                with open(os.path.join(assets, filename), "w") as fh:
                    fh.write(svg_for(layer.shapes))
                entry = {"image-name": filename, "name": layer.name, "glass": layer.glass}
                if layer.opacity != 1.0:
                    entry["opacity"] = layer.opacity
                if layer.blend:
                    entry["blend-mode"] = layer.blend
                if layer.dark_color:
                    entry["fill-specializations"] = [
                        {"value": {"solid": icon_color(layer.shapes[0].color)}},
                        {"appearance": "dark", "value": {"solid": icon_color(layer.dark_color)}},
                    ]
                g["layers"].append(entry)
            manifest["groups"].append(g)
        with open(os.path.join(bundle, "icon.json"), "w") as fh:
            json.dump(manifest, fh, indent=2, ensure_ascii=False)
        return bundle

    # ---- 平面预览 ----

    def preview(self, path, size=512, dark=False, ss=4):
        top, bottom = self.dark_background if (dark and self.dark_background) else self.background
        t, b = rgb(top), rgb(bottom)
        img = []
        for y in range(size):
            k = y / (size - 1)
            c = tuple(t[i] + (b[i] - t[i]) * k for i in range(3))
            img.append([list(c) for _ in range(size)])
        scale = size / CANVAS
        for group in reversed(self.groups):
            for layer in reversed(group.layers):
                for shape in layer.shapes:
                    color = layer.dark_color if (dark and layer.dark_color) else shape.color
                    grad = color if isinstance(color, Gradient) else None
                    col = None if grad else rgb(color)
                    alpha = shape.opacity * layer.opacity
                    cov = rasterize(shape.polys, size, scale, ss)
                    for (py, x0, vals) in cov:
                        row = img[py]
                        for i, v in enumerate(vals):
                            if v <= 0:
                                continue
                            a = v * alpha
                            if grad:
                                col, ga = grad.at((x0 + i + 0.5) / scale, (py + 0.5) / scale)
                                a *= ga
                            px = row[x0 + i]
                            px[0] += (col[0] - px[0]) * a
                            px[1] += (col[1] - px[1]) * a
                            px[2] += (col[2] - px[2]) * a
        write_png(path, img, mask=squircle_mask(size))


def svg_for(shapes):
    parts = [f'<svg xmlns="http://www.w3.org/2000/svg" width="{CANVAS}" height="{CANVAS}" '
             f'viewBox="0 0 {CANVAS} {CANVAS}">']
    for shape in shapes:
        d = []
        for poly in shape.polys:
            d.append("M" + " L".join(f"{x:.2f} {y:.2f}" for x, y in poly) + " Z")
        op = f' fill-opacity="{shape.opacity:.3f}"' if shape.opacity != 1.0 else ""
        parts.append(f'<path fill="{shape.color}"{op} d="{" ".join(d)}"/>')
    parts.append("</svg>")
    return "\n".join(parts)


# ---------- 光栅化（扫描线 + 超采样，非零规则） ----------

def rasterize(polys, size, scale, ss):
    edges = []
    for poly in polys:
        n = len(poly)
        for i in range(n):
            x0, y0 = poly[i]
            x1, y1 = poly[(i + 1) % n]
            x0, y0, x1, y1 = x0 * scale * ss, y0 * scale * ss, x1 * scale * ss, y1 * scale * ss
            if y0 == y1:
                continue
            d = 1
            if y0 > y1:
                x0, y0, x1, y1 = x1, y1, x0, y0
                d = -1
            edges.append((y0, y1, x0, (x1 - x0) / (y1 - y0), d))
    if not edges:
        return []
    edges.sort(key=lambda e: e[0])
    ymin = max(0, int(edges[0][0]))
    ymax = min(size * ss, int(max(e[1] for e in edges)) + 1)
    width = size * ss
    rows = {}
    active = []
    ei = 0
    for j in range(ymin, ymax):
        yc = j + 0.5
        while ei < len(edges) and edges[ei][0] <= yc:
            active.append(edges[ei])
            ei += 1
        active = [e for e in active if e[1] > yc]
        xs = sorted((e[2] + (yc - e[0]) * e[3], e[4]) for e in active if e[0] <= yc)
        if not xs:
            continue
        py = j // ss
        acc = rows.get(py)
        if acc is None:
            acc = rows[py] = [0] * size
        wind = 0
        for k in range(len(xs) - 1):
            wind += xs[k][1]
            if wind == 0:
                continue
            ca = max(0, math.ceil(xs[k][0] - 0.5))
            cb = min(width, math.ceil(xs[k + 1][0] - 0.5))
            if cb <= ca:
                continue
            pa, pb = ca // ss, (cb - 1) // ss
            if pa == pb:
                acc[pa] += cb - ca
            else:
                acc[pa] += ss * (pa + 1) - ca
                for p in range(pa + 1, pb):
                    acc[p] += ss
                acc[pb] += cb - ss * pb
    out = []
    norm = 1 / (ss * ss)
    for py, acc in rows.items():
        first = next((i for i, v in enumerate(acc) if v), None)
        if first is None:
            continue
        last = max(i for i, v in enumerate(acc) if v)
        out.append((py, first, [min(1.0, v * norm) for v in acc[first:last + 1]]))
    return out


def squircle_mask(size, n=5.0):
    """近似 iOS 的连续圆角外形，只用于预览。"""
    half = size / 2
    mask = []
    for y in range(size):
        row = []
        for x in range(size):
            acc = 0
            for sy in (0.25, 0.75):
                for sx in (0.25, 0.75):
                    u = abs((x + sx - half) / half)
                    v = abs((y + sy - half) / half)
                    acc += 1 if u ** n + v ** n <= 1 else 0
            row.append(acc / 4)
        mask.append(row)
    return mask


def write_png(path, img, mask=None):
    h, w = len(img), len(img[0])
    raw = bytearray()
    for y in range(h):
        raw.append(0)
        for x in range(w):
            r, g, b = img[y][x]
            a = mask[y][x] if mask else 1.0
            raw += bytes((
                max(0, min(255, round(r * 255))),
                max(0, min(255, round(g * 255))),
                max(0, min(255, round(b * 255))),
                max(0, min(255, round(a * 255))),
            ))

    def chunk(tag, data):
        c = struct.pack(">I", len(data)) + tag + data
        return c + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF)

    with open(path, "wb") as fh:
        fh.write(b"\x89PNG\r\n\x1a\n")
        fh.write(chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 6, 0, 0, 0)))
        fh.write(chunk(b"IDAT", zlib.compress(bytes(raw), 9)))
        fh.write(chunk(b"IEND", b""))


# ---------- 完整 SVG（背景 + 圆角外形 + 全部图层，可直接在浏览器里看） ----------

def squircle_path(size=CANVAS, n=5.0, steps=256):
    half = size / 2
    pts = []
    for i in range(steps):
        a = 2 * math.pi * i / steps
        c, s = math.cos(a), math.sin(a)
        x = half + half * math.copysign(abs(c) ** (2 / n), c)
        y = half + half * math.copysign(abs(s) ** (2 / n), s)
        pts.append(f"{x:.2f} {y:.2f}")
    return "M" + " L".join(pts) + " Z"


def icon_svg_body(icon, dark=False, prefix="i"):
    top, bottom = icon.dark_background if (dark and icon.dark_background) else icon.background
    grads = []
    out = [
        "<defs>",
        f'<linearGradient id="{prefix}-bg" x1="0" y1="0" x2="0" y2="1">'
        f'<stop offset="0" stop-color="{top}"/><stop offset="1" stop-color="{bottom}"/></linearGradient>',
        f'<clipPath id="{prefix}-mask"><path d="{squircle_path()}"/></clipPath>',
        f'<filter id="{prefix}-shadow" x="-30%" y="-30%" width="160%" height="160%">'
        f'<feDropShadow dx="0" dy="12" stdDeviation="16" flood-color="#000000" flood-opacity="{0.35 if dark else 0.22}"/></filter>',
        "%GRADIENTS%",
        "</defs>",
        f'<g clip-path="url(#{prefix}-mask)">',
        f'<rect width="{CANVAS}" height="{CANVAS}" fill="url(#{prefix}-bg)"/>',
    ]
    for group in reversed(icon.groups):
        out.append(f'<g filter="url(#{prefix}-shadow)">')
        for layer in reversed(group.layers):
            op = f' opacity="{layer.opacity:.3f}"' if layer.opacity != 1.0 else ""
            out.append(f'<g data-layer="{layer.name}"{op}>')
            for shape in layer.shapes:
                color = layer.dark_color if (dark and layer.dark_color) else shape.color
                if isinstance(color, Gradient):
                    gid = f"{prefix}-g{len(grads)}"
                    grads.append(color.svg(gid))
                    color = f"url(#{gid})"
                d = " ".join("M" + " L".join(f"{x:.1f} {y:.1f}" for x, y in poly) + " Z" for poly in shape.polys)
                sop = f' fill-opacity="{shape.opacity:.3f}"' if shape.opacity != 1.0 else ""
                out.append(f'<path fill="{color}"{sop} d="{d}"/>')
            out.append("</g>")
        out.append("</g>")
    out.append("</g>")
    return "\n".join(out).replace("%GRADIENTS%", "\n".join(grads))


def icon_svg(icon, dark=False):
    return (f'<svg xmlns="http://www.w3.org/2000/svg" width="{CANVAS}" height="{CANVAS}" '
            f'viewBox="0 0 {CANVAS} {CANVAS}">\n{icon_svg_body(icon, dark, "i")}\n</svg>\n')


def sheet_svg(icons, tile=240, pad=32):
    """浅色一行、深色一行的总览。"""
    width = pad + len(icons) * (tile + pad)
    height = 2 * (tile + 2 * pad)
    k = tile / CANVAS
    out = [f'<svg xmlns="http://www.w3.org/2000/svg" width="{width}" height="{height}" viewBox="0 0 {width} {height}">',
           f'<rect width="{width}" height="{tile + 2 * pad}" fill="#F2F2F7"/>',
           f'<rect y="{tile + 2 * pad}" width="{width}" height="{tile + 2 * pad}" fill="#000000"/>']
    for row, dark in enumerate((False, True)):
        for i, icon in enumerate(icons):
            x = pad + i * (tile + pad)
            y = pad + row * (tile + 2 * pad)
            out.append(f'<g transform="translate({x} {y}) scale({k:.6f})">')
            out.append(icon_svg_body(icon, dark, f"s{row}{i}"))
            out.append("</g>")
    out.append("</svg>")
    return "\n".join(out)
