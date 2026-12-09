#!/usr/bin/env python3
"""生成首页点阵地球的数据：App/Model/GlobeData.swift。

- 陆地：在球面上均匀撒 SAMPLES 个点（斐波那契球面），落在陆地上的记 1，存成位图。
- 国家坐标：每个国家标注点的经纬度，按两位国家代码查（服务器的地区是国旗或国家代码）。

数据来自 Natural Earth（公有领域）。只用标准库：
    python3 scripts/globe/make_globe.py            # 自动下载
    python3 scripts/globe/make_globe.py land.geojson countries.geojson
"""
import base64
import json
import math
import os
import sys
import urllib.request

SAMPLES = 10000
BASE = "https://raw.githubusercontent.com/nvkelso/natural-earth-vector/master/geojson/"
ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
OUT = os.path.join(ROOT, "App", "Model", "GlobeData.swift")


def load(path_or_name):
    if os.path.exists(path_or_name):
        with open(path_or_name) as f:
            return json.load(f)
    with urllib.request.urlopen(BASE + path_or_name + ".geojson") as r:
        return json.load(r)


def polygons(geo):
    for feature in geo["features"]:
        g = feature["geometry"]
        if g["type"] == "Polygon":
            yield g["coordinates"]
        elif g["type"] == "MultiPolygon":
            yield from g["coordinates"]


def inside_ring(lon, lat, ring):
    hit = False
    j = len(ring) - 1
    for i in range(len(ring)):
        xi, yi = ring[i][0], ring[i][1]
        xj, yj = ring[j][0], ring[j][1]
        if (yi > lat) != (yj > lat) and lon < (xj - xi) * (lat - yi) / (yj - yi) + xi:
            hit = not hit
        j = i
    return hit


def main():
    land = load(sys.argv[1] if len(sys.argv) > 2 else "ne_110m_land")
    countries = load(sys.argv[2] if len(sys.argv) > 2 else "ne_50m_admin_0_countries")

    polys = []
    for poly in polygons(land):
        outer = poly[0]
        xs = [p[0] for p in outer]
        ys = [p[1] for p in outer]
        polys.append(((min(xs), max(xs), min(ys), max(ys)), poly))

    # 和 Swift 端 GlobeData.point(_:) 用同一套公式：y 朝北，经度往东时 z 减小
    golden = math.pi * (3 - math.sqrt(5))
    bits = bytearray((SAMPLES + 7) // 8)
    count = 0
    for i in range(SAMPLES):
        y = 1 - (i + 0.5) * 2 / SAMPLES
        r = math.sqrt(1 - y * y)
        a = i * golden
        x, z = math.cos(a) * r, math.sin(a) * r
        lat = math.degrees(math.asin(y))
        lon = math.degrees(math.atan2(-z, x))
        for (x0, x1, y0, y1), poly in polys:
            if x0 <= lon <= x1 and y0 <= lat <= y1 and inside_ring(lon, lat, poly[0]) \
                    and not any(inside_ring(lon, lat, hole) for hole in poly[1:]):
                bits[i // 8] |= 1 << (i % 8)
                count += 1
                break

    coords = {}
    for feature in countries["features"]:
        p = feature["properties"]
        code = p.get("ISO_A2_EH") or p.get("ISO_A2")
        if not code or len(code) != 2 or not code.isalpha() or code in coords:
            continue
        coords[code] = (round(p["LABEL_Y"], 2), round(p["LABEL_X"], 2))

    lines = [
        "// 由 scripts/globe/make_globe.py 生成，不要手改。数据来自 Natural Earth（公有领域）。",
        "",
        "enum GlobeData {",
        f"    /// 斐波那契球面上的采样点数；陆地 {count} 个。",
        f"    static let sampleCount = {SAMPLES}",
        "",
        "    /// 每个采样点一位，1 表示陆地。",
        f'    static let landBits = "{base64.b64encode(bytes(bits)).decode()}"',
        "",
        "    /// 国家代码 → (纬度, 经度)，取 Natural Earth 的标注点。",
        "    static let countries: [String: (Double, Double)] = [",
    ]
    for code in sorted(coords):
        lat, lon = coords[code]
        lines.append(f'        "{code}": ({lat}, {lon}),')
    lines += ["    ]", "}", ""]
    with open(OUT, "w") as f:
        f.write("\n".join(lines))
    print(f"陆地 {count}/{SAMPLES} 个点，{len(coords)} 个国家 → {OUT}")


if __name__ == "__main__":
    main()
