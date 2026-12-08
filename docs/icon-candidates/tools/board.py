#!/usr/bin/env python3
"""一张对比图：浅色一行、深色一行、主屏幕实际大小一行。用法：board.py <设计模块> <输出目录>"""
import importlib
import sys

sys.path.insert(0, __import__('os').path.dirname(__file__))
from iconsvg import write_png  # noqa: E402
from sheet import load  # noqa: E402


def main(module, out):
    designs = importlib.import_module(module).DESIGNS
    keys = list(designs)
    big, small, pad = 300, 120, 40
    for k in keys:
        ic = designs[k]()
        ic.preview(f'{out}/{k}-big.png', size=big, ss=3)
        ic.preview(f'{out}/{k}-big-dark.png', size=big, ss=3, dark=True)
        ic.preview(f'{out}/{k}-small.png', size=small, ss=4)
    width = pad + len(keys) * (big + pad)
    canvas = []
    for bg, suffix in (('F2F2F7', 'big'), ('000000', 'big-dark'), ('8E8E93', 'small')):
        s = small if suffix == 'small' else big
        col = tuple(int(bg[i:i + 2], 16) / 255 for i in (0, 2, 4))
        band = [[list(col) for _ in range(width)] for _ in range(s + 2 * pad)]
        for n, k in enumerate(keys):
            img = load(f'{out}/{k}-{suffix}.png')
            ox = pad + n * (big + pad) + (big - s) // 2
            for y in range(s):
                for x in range(s):
                    r, g, b, a = img[y][x]
                    a /= 255
                    px = band[pad + y][ox + x]
                    for i, c in enumerate((r, g, b)):
                        px[i] = px[i] * (1 - a) + c / 255 * a
        canvas += band
    write_png(f'{out}/preview.png', canvas)


if __name__ == '__main__':
    main(sys.argv[1], sys.argv[2])
