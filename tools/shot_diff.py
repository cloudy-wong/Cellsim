#!/usr/bin/env python3
"""U9 取证辅助：两张 PNG 的归一化像素差异。

口径：
  diff_pct = 平均每通道绝对差 / 255 * 100
  （0 = 完全一致；100 = 平均差满量程）

关键用法：**必须先测「同模式两次运行」的差异作为噪声基线**。
本项目的视口图元会呼吸漂移，两次运行即使参数相同也不可能逐像素一致。
所以「A 模式 vs B 模式的差异」只有在明显大于「A 模式 vs A 模式的噪声基线」时，
才说明模式切换真的改变了渲染，不能只看一个孤立的差异百分比。

用法：
  python3 tools/shot_diff.py <a.png> <b.png> [<c.png> ...]
  第一张为基准，其余逐张与之比较；最后打印两两差异矩阵中的最大值。
退出码：0 至少产出一次比较；1 参数不足。
"""

import sys

from overflow_scan import read_png


def mean_abs_diff(path_a, path_b):
    w1, h1, a, c1 = read_png(path_a)
    w2, h2, b, c2 = read_png(path_b)
    if (w1, h1) != (w2, h2):
        raise ValueError(
            "尺寸不同：%dx%d vs %dx%d" % (w1, h1, w2, h2)
        )
    n = min(len(a), len(b))
    total = 0
    for i in range(n):
        total += abs(a[i] - b[i])
    per_channel = total / float(n)
    return per_channel / 255.0 * 100.0, (w1, h1)


def main(argv):
    if len(argv) < 3:
        print("用法: python3 tools/shot_diff.py <基准.png> <对比.png> [...]")
        return 1
    base = argv[1]
    print("基准: %s" % base)
    results = []
    for path in argv[2:]:
        try:
            pct, size = mean_abs_diff(base, path)
        except Exception as exc:  # noqa: BLE001
            print("SKIP  %-44s %s" % (path, exc))
            continue
        results.append((path, pct))
        print("  vs %-42s  diff = %6.2f%%  (%dx%d)" % (path, pct, size[0], size[1]))
    if not results:
        return 1
    best = max(results, key=lambda r: r[1])
    print("最大差异: %s %.2f%%" % (best[0], best[1]))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
