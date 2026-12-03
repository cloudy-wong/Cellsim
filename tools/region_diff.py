#!/usr/bin/env python3
"""U9 区域差异取证：把整图分成 HUD（顶部 0–12%）/ 视口（中部）/ 其余，
逐区计算归一化像素差，避免时间相关效果（呼吸/浮字）在整图口径下淹没模式切换的差异。

用法：
  python3 tools/region_diff.py <基准.png> <对比.png>
输出：整图 + 顶部 HUD 带 + 视口带 的 diff%。
"""
import sys

from overflow_scan import read_png


def region_diff(base, cmp_, y0, y1):
    w1, h1, a, _ = read_png(base)
    w2, h2, b, _ = read_png(cmp_)
    assert (w1, h1) == (w2, h2), "尺寸不同"
    stride = w1 * 3
    total = 0
    n = 0
    y_start = max(0, int(h1 * y0))
    y_end = min(h1, int(h1 * y1))
    for y in range(y_start, y_end):
        for x in range(w1):
            i = y * stride + x * 3
            total += abs(a[i] - b[i]) + abs(a[i + 1] - b[i + 1]) + abs(a[i + 2] - b[i + 2])
            n += 3
    return total / n / 255.0 * 100.0


def main(argv):
    if len(argv) < 3:
        print("用法: python3 tools/region_diff.py <基准.png> <对比.png>")
        return 1
    base, cmp_ = argv[1], argv[2]
    w, h, _, _ = read_png(base)
    print("基准: %s  (%dx%d)" % (base, w, h))
    print("对比: %s" % cmp_)
    print("整图        : %6.2f%%" % region_diff(base, cmp_, 0.0, 1.0))
    print("HUD 顶部带  : %6.2f%%" % region_diff(base, cmp_, 0.0, 0.12))
    print("视口中部带  : %6.2f%%" % region_diff(base, cmp_, 0.12, 0.55))
    print("底部带      : %6.2f%%" % region_diff(base, cmp_, 0.55, 1.0))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
