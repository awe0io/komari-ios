#!/usr/bin/env python3
"""在云端把 ictool 渲染出的图拼成一张对比图（需要 Pillow）。

用法：render_sheet.py <渲染目录> <输出 png>
渲染目录里的文件名是 <图标名>__<外观>.png。
"""
import glob
import os
import sys

from PIL import Image, ImageDraw


def rounded_mask(size):
    # ictool 的输出如果没带圆角，就按 iOS 的比例补一个
    scale = 4
    big = Image.new("L", (size * scale, size * scale), 0)
    ImageDraw.Draw(big).rounded_rectangle([0, 0, size * scale - 1, size * scale - 1],
                                          radius=int(size * scale * 0.2237), fill=255)
    return big.resize((size, size), Image.LANCZOS)


def tile(path, size):
    img = Image.open(path).convert("RGBA").resize((size, size), Image.LANCZOS)
    corner = img.getpixel((2, 2))[3]
    if corner > 200:
        img.putalpha(Image.composite(img.getchannel("A"), Image.new("L", img.size, 0), rounded_mask(size)))
    return img


def main(src, out):
    names = sorted({os.path.basename(p).split("__")[0] for p in glob.glob(os.path.join(src, "*__*.png"))})
    rows = [("Default", "#F2F2F7", 240), ("Dark", "#000000", 240), ("TintedDark", "#000000", 240),
            ("Default", "#8E8E93", 60)]
    pad = 28
    width = pad + len(names) * (240 + pad)
    heights = [size + 2 * pad if size > 100 else 120 for _, _, size in rows]
    sheet = Image.new("RGBA", (width, sum(heights)), "#FFFFFF")
    y = 0
    for (rendition, bg, size), h in zip(rows, heights):
        band = Image.new("RGBA", (width, h), bg)
        for k, name in enumerate(names):
            path = os.path.join(src, f"{name}__{rendition}.png")
            if not os.path.exists(path):
                continue
            x = pad + k * (240 + pad) + (240 - size) // 2
            band.alpha_composite(tile(path, size), (x, (h - size) // 2))
        sheet.alpha_composite(band, (0, y))
        y += h
    sheet.convert("RGB").save(out)


if __name__ == "__main__":
    main(sys.argv[1], sys.argv[2])
