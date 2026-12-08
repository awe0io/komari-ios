"""把图标按 iOS 圆角形状裁切，拼成浅色、深色两行加一行小尺寸的预览图。
用法：python3 preview.py <输出.png> <图标1.png> <图标2.png> ...
"""
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from iconkit import write_png

exec(open(os.path.join(os.path.dirname(os.path.abspath(__file__)), 'pngpeek.py')).read().split('w, h, bpp, rows = load')[0])  # 提供 load()


def downscale(rows, bpp, src, dst):
    """面积平均缩小，src 必须是 dst 的整数倍。"""
    k = src // dst
    out = []
    for ty in range(dst):
        line = bytearray(3 * dst)
        for tx in range(dst):
            acc = [0, 0, 0]
            for yy in range(ty * k, ty * k + k):
                r = rows[yy]
                for xx in range(tx * k, tx * k + k):
                    o = xx * bpp
                    acc[0] += r[o]
                    acc[1] += r[o + 1]
                    acc[2] += r[o + 2]
            n = k * k
            line[3 * tx:3 * tx + 3] = bytes((acc[0] // n, acc[1] // n, acc[2] // n))
        out.append(line)
    return out


def squircle_alpha(size, x, y, n=5.0):
    """超椭圆近似 iOS 图标外形，边缘 1 像素抗锯齿。"""
    a = size / 2
    u = abs(x + 0.5 - a) / a
    v = abs(y + 0.5 - a) / a
    f = (u ** n + v ** n) ** (1 / n)
    d = (f - 1) * a  # 近似到边缘的像素距离
    return max(0.0, min(1.0, 0.5 - d))


def main(out, paths):
    icons = []
    for p in paths:
        w, h, bpp, rows = load(p)
        icons.append((downscale(rows, bpp, 1024, 256), downscale(rows, bpp, 1024, 64)))
    gap = 40
    cols = len(icons)
    big, small = 256, 64
    width = cols * big + (cols + 1) * gap
    row_h = big + 2 * gap
    height = 2 * row_h + small + 2 * gap
    canvas = []
    for y in range(height):
        if y < row_h:
            bg = (0xF2, 0xF2, 0xF7)
        elif y < 2 * row_h:
            bg = (0x1C, 0x1C, 0x1E)
        else:
            bg = (0x8E, 0x8E, 0x93)
        canvas.append(bytearray(bytes(bg) * width))

    def paste(img, size, ox, oy):
        for y in range(size):
            src = img[y]
            dst = canvas[oy + y]
            for x in range(size):
                a = squircle_alpha(size, x, y)
                if a <= 0:
                    continue
                for ch in range(3):
                    o = 3 * (ox + x) + ch
                    dst[o] = int(dst[o] * (1 - a) + src[3 * x + ch] * a + 0.5)

    for i, (b, s) in enumerate(icons):
        ox = gap + i * (big + gap)
        paste(b, big, ox, gap)
        paste(b, big, ox, row_h + gap)
        paste(s, small, ox + (big - small) // 2, 2 * row_h + gap)
    write_png(out, canvas)
    print(width, height)


if __name__ == '__main__':
    main(sys.argv[1], sys.argv[2:])
