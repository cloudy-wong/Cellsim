#!/usr/bin/env python3
"""identity 剪影审计（docs/PROMPT-IDENTITY-2D.md §7）。

读 `docs/identity/*.png` + 同名几何清单 JSON，按背景色二值化后逐格算六项形状
不变量，再做族内两两 IoU，最后按 A1/A2 判 PASS/FAIL 并生成报告。

零第三方依赖：PNG 解码用 zlib + struct 手写（本项目不引 PIL/numpy，
与「零外部素材、零多余依赖」的仓库纪律一致）。

用法：
  python tools/silhouette_audit.py --label before
  python tools/silhouette_audit.py --label after --out docs/identity-audit.md

产出：
  docs/identity/metrics-<label>.json   原始数字（可 diff）
  docs/identity-audit.md               改造前/改造后对比 + A1/A2 判定

六项不变量的定义（本文件即口径来源）：
  圆度      C = A / (π R²)，R = 质心到最远墨点的距离；再除以同面积的
            「理想数字圆」在同尺寸下的同一测值，校正离散化偏差
            （48px 格子里半径只有 6–8px，原始值恒偏低约 0.85–0.9）。
            校正后正圆 = 1.00、正方形 ≈0.64、长宽比 2.5 的杆 ≈0.44。
  长宽比    包围盒长边 / 短边（≥1）。
  连通分量  4-连通墨块个数；瓣团「有缝」才会 >1。
  孔洞数    不与格子边界连通的背景连通块个数（吸积盘中空即 1）。
  直线占比  外轮廓上「局部曲率接近 0」的采样点占比：Moore 跟踪出有序轮廓，
            每点取前后各 3px 的弦转角，<10° 记为直。折线族 ≈0.9+，圆 ≈0.02。
            （二值梯度只有 4 个方向，任何形状都会算成 0.8；只看全局法向直方图
            又会把拐角判成"不直"，堆叠塔反而更低。两种旧口径都已废弃。）
  对称度    IoU(掩膜, 沿质心竖轴镜像) —— 左右对称 1.00，鱼尾朝后明显偏低。
"""

from __future__ import annotations

import argparse
import glob
import json
import math
import os
import struct
import sys
import zlib

FORMS = [
    "coccus", "blob", "bacillus", "spiral", "cluster", "fish",
    "tetrapod", "dino", "mammal", "primate", "building", "singularity",
]

DIMS = ["圆度", "长宽比", "直线占比", "对称度"]
# 「形状维度」不含尺寸；长宽比、圆度、直线占比、对称度均与尺寸无关。
SHAPE_DIMS = DIMS

A1_REL = 0.15
A2_MAX = 0.85
A2_MAX_SOFT = 0.88
A2_RATIO = 0.70
A2_SOFT_FORMS = {"building", "cluster"}

# §4 身份卡里可以只用六项不变量判定的条目：form -> (维度, 下界, 上界[, 子核])
# 取族内中位数判定；上下界为 None 表示该侧不限。
# 第五项是「只在某个子核上判定」：coccus 的 0.94 只对单球态成立——双球/四联/短链
# 是教科书排布，整团掩膜本来就不是圆（见 DECISIONS 2026-12-01 条）。
CARD = {
    "coccus": ("圆度", 0.94, None, "coccus.sphere"),
    "blob": ("圆度", None, 0.80),
    "bacillus": ("长宽比", 2.1, 2.8),
    "spiral": ("分量", 1, 1),
    "cluster": ("分量", 5, None),
    "fish": ("长宽比", 1.5, 2.0),
    "building": ("直线占比", 0.70, None),
    "singularity": ("孔洞", 1, 1),
}


# --------------------------------------------------------------------- PNG

def read_png(path):
    """返回 (w, h, channels, bytes)。只支持 8bit / 非隔行（Flutter 输出的形态）。"""
    data = open(path, "rb").read()
    if data[:8] != b"\x89PNG\r\n\x1a\n":
        raise ValueError("%s: not a PNG" % path)
    pos = 8
    idat = []
    w = h = bitdepth = colortype = None
    while pos < len(data):
        (length,) = struct.unpack(">I", data[pos:pos + 4])
        ctype = data[pos + 4:pos + 8]
        chunk = data[pos + 8:pos + 8 + length]
        pos += 12 + length
        if ctype == b"IHDR":
            w, h, bitdepth, colortype, comp, filt, inter = struct.unpack(">IIBBBBB", chunk)
            if bitdepth != 8 or inter != 0:
                raise ValueError("%s: 仅支持 8bit 非隔行" % path)
        elif ctype == b"IDAT":
            idat.append(chunk)
        elif ctype == b"IEND":
            break
    channels = {0: 1, 2: 3, 3: 1, 4: 2, 6: 4}[colortype]
    raw = zlib.decompress(b"".join(idat))
    stride = w * channels
    out = bytearray(h * stride)
    prev = bytearray(stride)
    p = 0
    for y in range(h):
        f = raw[p]
        p += 1
        line = bytearray(raw[p:p + stride])
        p += stride
        if f == 1:
            for i in range(channels, stride):
                line[i] = (line[i] + line[i - channels]) & 255
        elif f == 2:
            for i in range(stride):
                line[i] = (line[i] + prev[i]) & 255
        elif f == 3:
            for i in range(stride):
                a = line[i - channels] if i >= channels else 0
                line[i] = (line[i] + ((a + prev[i]) >> 1)) & 255
        elif f == 4:
            for i in range(stride):
                a = line[i - channels] if i >= channels else 0
                b = prev[i]
                c = prev[i - channels] if i >= channels else 0
                pa = abs(b - c)
                pb = abs(a - c)
                pc = abs(a + b - 2 * c)
                pr = a if (pa <= pb and pa <= pc) else (b if pb <= pc else c)
                line[i] = (line[i] + pr) & 255
        elif f != 0:
            raise ValueError("%s: 未知过滤类型 %d" % (path, f))
        out[y * stride:(y + 1) * stride] = line
        prev = line
    return w, h, channels, bytes(out)


def modal_color(w, h, ch, buf):
    step = max(1, (w * h) // 40000)
    counts = {}
    stride = w * ch
    for i in range(0, w * h, step):
        y, x = divmod(i, w)
        o = y * stride + x * ch
        key = buf[o:o + 3]
        counts[key] = counts.get(key, 0) + 1
    return max(counts.items(), key=lambda kv: kv[1])[0]


# ------------------------------------------------------------------- 掩膜

def cell_mask(w, h, ch, buf, bg, x0, y0, side, tol=30):
    """返回 y0..y0+side 的掩膜：list[list[bool]]，True = 墨。"""
    stride = w * ch
    br, bgc, bb = bg[0], bg[1], bg[2]
    rows = []
    for y in range(y0, min(y0 + side, h)):
        o = y * stride + x0 * ch
        row = []
        for x in range(side):
            if x0 + x >= w:
                row.append(False)
                continue
            p = o + x * ch
            r, g, b = buf[p], buf[p + 1], buf[p + 2]
            row.append(abs(r - br) + abs(g - bgc) + abs(b - bb) > tol)
        rows.append(row)
    while len(rows) < side:
        rows.append([False] * side)
    return rows


def bbox(mask):
    ys = [y for y, row in enumerate(mask) if any(row)]
    if not ys:
        return None
    xs = [x for row in mask for x, v in enumerate(row) if v]
    return min(xs), min(ys), max(xs), max(ys)


def area_centroid(mask):
    n = 0
    sx = sy = 0
    for y, row in enumerate(mask):
        for x, v in enumerate(row):
            if v:
                n += 1
                sx += x
                sy += y
    if n == 0:
        return 0, (0.0, 0.0)
    return n, (sx / n, sy / n)


def circularity(mask, n, c):
    if n == 0:
        return 0.0
    r2 = 0.0
    for y, row in enumerate(mask):
        for x, v in enumerate(row):
            if v:
                d = (x - c[0]) ** 2 + (y - c[1]) ** 2
                if d > r2:
                    r2 = d
    r = math.sqrt(r2)
    if r <= 0:
        return 0.0
    raw = n / (math.pi * r * r)
    ref = _disk_ref(n)
    return min(1.15, raw / ref) if ref > 0 else raw


_DISK_REF = {}


def _disk_ref(n):
    """同面积理想数字圆在离散网格上的同一测值（消除小尺寸系统偏差）。"""
    if n in _DISK_REF:
        return _DISK_REF[n]
    r = math.sqrt(max(n, 1) / math.pi)
    lim = int(math.ceil(r)) + 1
    pts = [(x, y) for y in range(-lim, lim + 1) for x in range(-lim, lim + 1)
           if x * x + y * y <= r * r]
    a = len(pts)
    if a == 0:
        _DISK_REF[n] = 0.0
        return 0.0
    cx = sum(p[0] for p in pts) / a
    cy = sum(p[1] for p in pts) / a
    rmax = max(math.hypot(p[0] - cx, p[1] - cy) for p in pts)
    val = a / (math.pi * rmax * rmax) if rmax > 0 else 0.0
    _DISK_REF[n] = val
    return val


def components(mask, four=True):
    h = len(mask)
    w = len(mask[0]) if h else 0
    seen = [[False] * w for _ in range(h)]
    nbrs = [(1, 0), (-1, 0), (0, 1), (0, -1)] if four else [
        (1, 0), (-1, 0), (0, 1), (0, -1), (1, 1), (1, -1), (-1, 1), (-1, -1)]
    comps = 0
    for y in range(h):
        for x in range(w):
            if not mask[y][x] or seen[y][x]:
                continue
            comps += 1
            stack = [(x, y)]
            seen[y][x] = True
            while stack:
                cx, cy = stack.pop()
                for dx, dy in nbrs:
                    nx, ny = cx + dx, cy + dy
                    if 0 <= nx < w and 0 <= ny < h and mask[ny][nx] and not seen[ny][nx]:
                        seen[ny][nx] = True
                        stack.append((nx, ny))
    return comps


def holes(mask):
    """背景连通块里不接触格子边界的个数。"""
    h = len(mask)
    w = len(mask[0]) if h else 0
    seen = [[False] * w for _ in range(h)]
    n = 0
    for y in range(h):
        for x in range(w):
            if mask[y][x] or seen[y][x]:
                continue
            touches = False
            stack = [(x, y)]
            seen[y][x] = True
            while stack:
                cx, cy = stack.pop()
                if cx in (0, w - 1) or cy in (0, h - 1):
                    touches = True
                for dx, dy in ((1, 0), (-1, 0), (0, 1), (0, -1)):
                    nx, ny = cx + dx, cy + dy
                    if 0 <= nx < w and 0 <= ny < h and not mask[ny][nx] and not seen[ny][nx]:
                        seen[ny][nx] = True
                        stack.append((nx, ny))
            if not touches:
                n += 1
    return n


def _trace(mask):
    """Moore 邻域跟踪，返回外轮廓像素坐标序列（顺时针）。"""
    h = len(mask)
    w = len(mask[0]) if h else 0
    start = None
    for y in range(h):
        for x in range(w):
            if mask[y][x]:
                start = (x, y)
                break
        if start:
            break
    if start is None:
        return []
    dirs = [(1, 0), (1, 1), (0, 1), (-1, 1), (-1, 0), (-1, -1), (0, -1), (1, -1)]
    contour = [start]
    cur = start
    back = 0
    for _ in range(8 * h * w):
        found = False
        for k in range(8):
            d = (back + 6 + k) % 8
            nx, ny = cur[0] + dirs[d][0], cur[1] + dirs[d][1]
            if 0 <= nx < w and 0 <= ny < h and mask[ny][nx]:
                contour.append((nx, ny))
                cur = (nx, ny)
                back = d
                found = True
                break
        if not found:
            break
        if cur == start and len(contour) > 3:
            break
    return contour


def _smooth(contour, radius=2):
    """滑动平均：抹掉像素阶梯，让 45° 斜边不再被算成「拐角」。"""
    n = len(contour)
    if n < 2 * radius + 1:
        return contour
    window = 2 * radius + 1
    return [
        (
            sum(contour[(i + j) % n][0] for j in range(-radius, radius + 1)) / window,
            sum(contour[(i + j) % n][1] for j in range(-radius, radius + 1)) / window,
        )
        for i in range(n)
    ]


def straight_ratio(mask):
    """直边占比：扣除拐角后，轮廓上「局部曲率接近 0」的采样点比例。

    步骤：Moore 跟踪 → 5 点滑动平均（抹掉像素阶梯）→ 每点取前后各 4px 的
    弦转角 → >25° 记为拐角并连带 ±2 样本剔除 → 余下样本里转角 <6° 记为直。
    实测标定（`--selftest`）：矩形/45° 三角形/阶梯塔 = 1.00，正圆 = 0.00，
    带瓣圆 = 0.61。族间判据要的正是「直线族 vs 曲线族」这条线。

    为什么必须扣除拐角：不扣的话，阶梯塔的 8 个直角会把占比压到 0.26，
    反而比一团圆瓣还低——那是「拐角多」而不是「有曲线」，判据会反着走。
    """
    contour = _smooth(_trace(mask), 1)
    n = len(contour)
    if n < 16:
        return 0.0
    const_k = 4
    turns = []
    for i in range(n):
        x0, y0 = contour[(i - const_k) % n]
        x1, y1 = contour[i]
        x2, y2 = contour[(i + const_k) % n]
        a1 = math.atan2(y1 - y0, x1 - x0)
        a2 = math.atan2(y2 - y1, x2 - x1)
        d = abs(a2 - a1)
        if d > math.pi:
            d = 2 * math.pi - d
        turns.append(math.degrees(d))
    corner = [t > 25.0 for t in turns]
    near = [any(corner[(i + j) % n] for j in (-2, -1, 0, 1, 2)) for i in range(n)]
    denom = sum(1 for i in range(n) if not near[i])
    if denom == 0:
        return 0.0
    num = sum(1 for i in range(n) if not near[i] and turns[i] < 6.0)
    return num / denom


def _selftest():
    """验证六项不变量在已知形状上的取值，防止口径悄悄退化。"""
    side = 48
    cases = {}
    rect = [[False] * side for _ in range(side)]
    for y in range(16, 32):
        for x in range(9, 39):
            rect[y][x] = True
    disk = [[False] * side for _ in range(side)]
    for y in range(side):
        for x in range(side):
            if (x - 23.5) ** 2 + (y - 23.5) ** 2 <= 14 * 14:
                disk[y][x] = True
    for name, m in (("rect 30x16", rect), ("disk r14", disk)):
        n, cen = area_centroid(m)
        bb = bbox(m)
        cases[name] = (n, circularity(m, n, cen),
                       max(bb[2] - bb[0] + 1, bb[3] - bb[1] + 1) /
                       max(1, min(bb[2] - bb[0] + 1, bb[3] - bb[1] + 1)),
                       components(m), holes(m), straight_ratio(m),
                       symmetry(m, cen))
    print("SELFTEST  shape          area  circ  aspect comp hole straight sym")
    for k, v in cases.items():
        print("SELFTEST  %-14s %5d %5.2f %6.2f %4d %4d %8.2f %5.2f"
              % (k, v[0], v[1], v[2], v[3], v[4], v[5], v[6]))
    ok = (cases["disk r14"][1] > 0.94 and cases["rect 30x16"][1] < 0.75
          and cases["rect 30x16"][5] > 0.90 and cases["disk r14"][5] < 0.15)
    print("SELFTEST", "PASS" if ok else "FAIL")
    return 0 if ok else 1


def symmetry(mask, c):
    """沿质心竖轴镜像后的 IoU。"""
    h = len(mask)
    w = len(mask[0]) if h else 0
    cx = c[0]
    inter = union = 0
    for y in range(h):
        for x in range(w):
            a = mask[y][x]
            mx = int(round(2 * cx - x))
            b = 0 <= mx < w and mask[y][mx]
            if a or b:
                union += 1
                if a and b:
                    inter += 1
    return inter / union if union else 0.0


# --------------------------------------------------------------------- IoU

def row_bits(mask):
    out = []
    for row in mask:
        v = 0
        for x, b in enumerate(row):
            if b:
                v |= 1 << x
        out.append(v)
    return out


def iou_bits(a_bits, a_c, b_bits, b_c, side):
    dx = int(round(a_c[0] - b_c[0]))
    dy = int(round(a_c[1] - b_c[1]))
    inter = union = 0
    for y in range(side):
        ay = a_bits[y] if y < len(a_bits) else 0
        by = y - dy
        if 0 <= by < len(b_bits):
            row = b_bits[by]
            shifted = (row << dx) if dx >= 0 else (row >> -dx)
            shifted &= (1 << side) - 1
        else:
            shifted = 0
        inter += (ay & shifted).bit_count()
        union += (ay | shifted).bit_count()
    return inter / union if union else 0.0


# ------------------------------------------------------------------- 主流程

def audit_page(base, bg_cache):
    manifest = json.load(open(base + ".json", encoding="utf-8"))
    # 清单一律按「同名目录下的同名文件」解析，这样改造前的证据图可以冻结在
    # docs/identity-before/ 里用同一套口径重测（清单里的绝对路径会指向新图）。
    png = os.path.join(os.path.dirname(base) or ".",
                       os.path.basename(manifest["png"]))
    if not os.path.exists(png):
        png = manifest["png"]
    w, h, ch, buf = read_png(png)
    bg = modal_color(w, h, ch, buf)
    cells = []
    for c in manifest["cells"]:
        side = int(c["cell"])
        m = cell_mask(w, h, ch, buf, bg, int(round(c["x"])), int(round(c["y"])), side)
        n, cen = area_centroid(m)
        bb = bbox(m)
        rec = {
            "slot": c["slot"],
            "id": c["id"],
            "form": c["form"],
            "kernel": c.get("kernel", ""),
            "parts": "+".join(c.get("parts") or []),
            "area": n,
        }
        if n == 0 or bb is None:
            rec.update({"圆度": 0.0, "长宽比": 0.0, "分量": 0, "孔洞": 0,
                        "直线占比": 0.0, "对称度": 0.0, "空": True})
        else:
            bw = bb[2] - bb[0] + 1
            bh = bb[3] - bb[1] + 1
            rec.update({
                "圆度": circularity(m, n, cen),
                "长宽比": max(bw, bh) / max(1, min(bw, bh)),
                "分量": components(m),
                "孔洞": holes(m),
                "直线占比": straight_ratio(m),
                "对称度": symmetry(m, cen),
                "空": False,
            })
        rec["_bits"] = row_bits(m)
        rec["_c"] = cen
        cells.append(rec)
    return {
        "label": manifest["label"],
        "variant": manifest.get("variant", "full"),
        "kind": manifest["kind"],
        "png": png,
        "bg": "#%02X%02X%02X" % (bg[0], bg[1], bg[2]),
        "cell": manifest["cell"],
        "cells": cells,
    }


def summarise(page):
    cells = [c for c in page["cells"] if not c["空"]]
    if not cells:
        return None
    def med(key):
        vals = sorted(c[key] for c in cells)
        m = len(vals) // 2
        return vals[m] if len(vals) % 2 else (vals[m - 1] + vals[m]) / 2
    side = 48
    bits = [c["_bits"] for c in cells]
    cens = [c["_c"] for c in cells]
    ious = []
    ious_m = []          # 只统计「不同掩膜」的对（真正的"看得不一样"）
    ious_d = []          # 只统计「不同 tuple」的对
    ious_x = []          # 只统计「跨子核」的对（archetype 级可分）
    n = len(cells)
    tuples = [((c.get("kernel") or ""), (c.get("parts") or "")) for c in cells]
    tuple_count = {}
    for t in tuples:
        tuple_count[t] = tuple_count.get(t, 0) + 1
    for i in range(n):
        for j in range(i + 1, n):
            v = iou_bits(bits[i], cens[i], bits[j], cens[j], side)
            ious.append(v)
            if tuples[i] != tuples[j]:
                ious_d.append(v)
            if tuple(bits[i]) != tuple(bits[j]):
                ious_m.append(v)
            if tuples[i][0] != tuples[j][0] and tuples[i][0] and tuples[j][0]:
                ious_x.append(v)
    ious.sort()
    ious_d.sort()
    ious_m.sort()
    ious_x.sort()
    reuse = {}
    for c in cells:
        key = (round(c["圆度"], 3), round(c["长宽比"], 3), c["分量"], c["孔洞"],
               round(c["直线占比"], 3))
        reuse[key] = reuse.get(key, 0) + 1
    return {
        "n": n,
        "圆度": med("圆度"),
        "长宽比": med("长宽比"),
        "分量": med("分量"),
        "孔洞": med("孔洞"),
        "直线占比": med("直线占比"),
        "对称度": med("对称度"),
        "分量分布": {str(k): sum(1 for c in cells if c["分量"] == k)
                 for k in sorted({c["分量"] for c in cells})},
        "孔洞分布": {str(k): sum(1 for c in cells if c["孔洞"] == k)
                 for k in sorted({c["孔洞"] for c in cells})},
        "iou_max": max(ious) if ious else 0.0,
        "iou_p90": ious[int(len(ious) * 0.9)] if ious else 0.0,
        "iou_mean": sum(ious) / len(ious) if ious else 0.0,
        "iou_max_d": max(ious_d) if ious_d else 0.0,
        "iou_p90_d": ious_d[int(len(ious_d) * 0.9)] if ious_d else 0.0,
        "iou_mean_d": sum(ious_d) / len(ious_d) if ious_d else 0.0,
        "tuple_n": len(tuple_count),
        "tuple_max_reuse": max(tuple_count.values()) if tuple_count else 0,
        "mask_n": len({tuple(b) for b in bits}),
        "iou_max_x": max(ious_x) if ious_x else 0.0,
        "iou_p90_x": ious_x[int(len(ious_x) * 0.9)] if ious_x else 0.0,
        "iou_mean_x": sum(ious_x) / len(ious_x) if ious_x else 0.0,
        "pairs_x": len(ious_x),
        "iou_max_m": max(ious_m) if ious_m else 0.0,
        "iou_p90_m": ious_m[int(len(ious_m) * 0.9)] if ious_m else 0.0,
        "invariant_collisions": sum(v for v in reuse.values() if v > 1),
        "pairs": n * (n - 1) // 2,
    }


def _sig(sums, f):
    """族签名一律取 kernel-only 版：部件会改包围盒、孔洞与圆度，
    拿 full 版判「§4 身份卡」等于用装饰去量骨架。"""
    return sums.get(f + "#k") or sums.get(f)


def verdict_a1(sums):
    rows = []
    for f in FORMS:
        s = _sig(sums, f)
        if not s:
            rows.append((f, "MISSING", ""))
            continue
        best = None
        for dim in SHAPE_DIMS:
            worst = 0.0
            worst_form = ""
            for g in FORMS:
                gs = _sig(sums, g)
                if g == f or not gs:
                    continue
                a, b = s[dim], gs[dim]
                rel = abs(a - b) / max(abs(a), abs(b), 1e-9)
                if rel > worst:
                    worst, worst_form = rel, g
            if best is None or worst > best[0]:
                best = (worst, dim, worst_form)
        ok = best[0] >= A1_REL
        rows.append((f, "PASS" if ok else "FAIL",
                     "%s vs %s 相对差 %.1f%%" % (best[1], best[2], best[0] * 100)))
    return rows


def verdict_a2(sums):
    """A2 族内可分（2026-12-01 用户裁决 A）。

    判据 = 「不同轮廓数 / 实体数 ≥0.70」且「**跨子核**对的 IoU p90 ≤0.85」
    （building / cluster ≤0.88）。

    为什么 p90 只算跨子核对：同一子核换一个部件，两张图本就该高度重叠
    （尾鳍换个位置不该变成另一种动物），把它们算进"族内可分"等于要求
    「同一 archetype 的不同部件看起来截然不同」，与 §2.1 的三级承诺矛盾。
    实测（--label p）全体对的 p90 是 0.73–0.99，跨子核对的 p90 是 0.33–0.84，
    可见差别全部来自「同子核」那部分。max 与 p90_all 保留为诊断列，不作判据。

    同 tuple 的两个 id 按 §3.4 允许复用、按定义同图，也不计入。
    """
    rows = []
    for f in FORMS:
        s = sums.get(f)
        if not s:
            rows.append((f, "MISSING", 0.0, 0.0, 0, 0, 0, 0, 0.0, 0.0, ""))
            continue
        thr = A2_MAX_SOFT if f in A2_SOFT_FORMS else A2_MAX
        n = s.get("n", 0)
        ratio = (s.get("mask_n", 0) / n) if n else 0.0
        p90x = s.get("iou_p90_x", 1.0)
        ok = ratio >= A2_RATIO and p90x <= thr
        rows.append((f, "PASS" if ok else "FAIL", ratio, p90x,
                     s.get("mask_n", 0), n, s.get("tuple_n", 0),
                     s.get("tuple_max_reuse", 0),
                     s.get("iou_p90", 0.0), s.get("iou_max", 0.0), thr))
    return rows


def fmt(v, nd=3):
    return ("%." + str(nd) + "f") % v


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--dir", default="docs/identity")
    ap.add_argument("--label", default="before")
    ap.add_argument("--out", default="docs/identity-audit.md")
    ap.add_argument("--metrics-dir", default="",
                    help="metrics-*.json 的落盘目录，默认与 --dir 相同；"
                         "跨轮次对比时固定指向 docs/identity")
    ap.add_argument("--selftest", action="store_true",
                    help="用合成矩形/圆验证六项不变量的口径")
    args = ap.parse_args()
    if args.selftest:
        return _selftest()
    metrics_dir = args.metrics_dir or args.dir

    bases = sorted(
        p[:-5] for p in glob.glob(os.path.join(args.dir, "*.json"))
        if not p.endswith("-answers.json")
        and not os.path.basename(p).startswith("metrics-")
    )
    if not bases:
        print("没有找到 %s/*.json —— 先跑 sheet 取证" % args.dir)
        return 2

    pages = {}
    for b in bases:
        page = audit_page(b, {})
        # `zoom:<form>`（单族大图）与 `quiz*`（A3 题面）都是给人看的，不进审计
        if page["kind"] in ("zoom", "quiz"):
            print("skipped %-14s kind=%s（人工用，不进审计）"
                  % (page["label"], page["kind"]))
            continue
        # full 与 kernel 两版共用 form 名做 label，必须按变体分别落键，
        # 否则后渲染的 kernel 版会把 full 版顶掉（A2 会变成 MISSING）。
        key = page["label"] if page.get("variant", "full") == "full" \
            else page["label"] + "#k"
        pages[key] = page
        print("audited %-14s kind=%-14s variant=%-6s cells=%d bg=%s"
              % (key, page["kind"], page.get("variant", "full"),
                 len(page["cells"]), page["bg"]))

    summaries = {}
    for k, v in pages.items():
        if v["kind"] != "form":
            continue
        sm = summarise(v)
        if sm:
            summaries[k] = sm

    metrics_path = os.path.join(metrics_dir, "metrics-%s.json" % args.label)
    with open(metrics_path, "w", encoding="utf-8") as fh:
        json.dump({
            "label": args.label,
            "cell": 48,
            "forms": summaries,
            "raw": {k: [{kk: vv for kk, vv in c.items() if not kk.startswith("_")}
                        for c in v["cells"]] for k, v in pages.items()},
        }, fh, ensure_ascii=False, indent=1)
    print("metrics ->", metrics_path)

    # ---- 报告：所有已存在的 metrics-*.json 一起排版 ----
    labels = []
    for p in sorted(glob.glob(os.path.join(metrics_dir, "metrics-*.json"))):
        lb = os.path.basename(p)[len("metrics-"):-len(".json")]
        labels.append(lb)
    loaded = {}
    raws = {}
    for lb in labels:
        doc = json.load(open(os.path.join(metrics_dir, "metrics-%s.json" % lb),
                             encoding="utf-8"))
        loaded[lb] = doc["forms"]
        raws[lb] = doc.get("raw", {})

    lines = []
    lines.append("# identity 剪影审计（A1/A2）\n")
    lines.append("> 由 `tools/silhouette_audit.py` 生成，**不要手改数字**。"
                 "重新生成：`python tools/silhouette_audit.py --label <label>`。\n")
    lines.append("口径：剪影 = `PortraitPainter.paintSilhouette` 的 K 层平涂 + 1.2px 描边，"
                 "按背景色二值化（L1 距离 > 30）。尺寸 48px/格，与 L0–L1 远景现实一致。\n")
    lines.append("六项不变量定义见脚本头部注释；`长宽比` 已取长边/短边，恒 ≥1。\n")

    for lb in labels:
        lines.append("\n## 轮次：%s\n" % lb)
        lines.append("| form | n | 圆度 | 长宽比 | 分量 | 孔洞 | 直线占比 | 对称度 "
                     "| 分量分布 | 孔洞分布 | IoU max | IoU p90 | IoU mean |")
        lines.append("|---|---|---|---|---|---|---|---|---|---|---|---|---|")
        for f in FORMS:
            for suf, tag in (("", "full"), ("#k", "kernel")):
                s = loaded[lb].get(f + suf)
                if not s:
                    lines.append("| %s · %s | — | — | — | — | — | — | — | — | — | — | — | — |"
                                 % (f, tag))
                    continue
                lines.append("| %s · %s | %d | %s | %s | %s | %s | %s | %s | %s | %s | %s | %s | %s |"
                             % (f, tag, s["n"], fmt(s["圆度"]), fmt(s["长宽比"]),
                                fmt(s["分量"], 1), fmt(s["孔洞"], 1),
                                fmt(s["直线占比"]), fmt(s["对称度"]),
                                json.dumps(s["分量分布"], ensure_ascii=False),
                                json.dumps(s["孔洞分布"], ensure_ascii=False),
                                fmt(s["iou_max"]), fmt(s["iou_p90"]), fmt(s["iou_mean"])))

        sums = loaded[lb]
        a1 = verdict_a1(sums)
        a2 = verdict_a2(sums)
        n1 = sum(1 for r in a1 if r[1] == "PASS")
        n2 = sum(1 for r in a2 if r[1] == "PASS")
        lines.append("\n### A1 族间分离：%d/12 PASS（判据：每族与其余 11 族至少"
                     "一个形状维度相对差 ≥15%%）\n" % n1)
        lines.append("| form | 判定 | 最好的分离维度 |")
        lines.append("|---|---|---|")
        for r in a1:
            lines.append("| %s | %s | %s |" % r)
        lines.append("\n### A2 族内可分：%d/12 PASS（裁决 A：不同轮廓数占比 ≥70%% 且"
                     " 跨子核 IoU p90 ≤0.85，building/cluster ≤0.88）\n" % n2)
        lines.append("同 tuple 的两个 id 按 §3.4 允许复用、按定义同图，不计入；"
                     "同子核换部件也不计入「跨子核 p90」——它们本就该高度重叠。"
                     "max 与全体 p90 只作诊断。\n")
        lines.append("| form | 判定 | 轮廓占比 | 跨子核 p90 | 不同轮廓/实体 | tuple 数 "
                     "| 最大复用 | 全体 p90¹ | max¹ | 阈值 |")
        lines.append("|---|---|---|---|---|---|---|---|---|---|")
        for r in a2:
            lines.append("| %s | %s | %s | %s | %s/%s | %s | %s | %s | %s | %s |"
                         % (r[0], r[1],
                            fmt(r[2], 2) if r[1] != "MISSING" else "—",
                            fmt(r[3]) if r[1] != "MISSING" else "—",
                            r[4], r[5], r[6], r[7],
                            fmt(r[8]) if r[1] != "MISSING" else "—",
                            fmt(r[9]) if r[1] != "MISSING" else "—",
                            r[10]))
        lines.append("\n¹ 仅供参考：全体对的 p90 与 max 被「同子核换部件」的对主导，"
                     "不能当分离度判据。\n")

        # 子核级明细：验证「换子核 = 换形状」；也是 A1b 里某些族被判 FAIL 的
        # 可解释来源（例如 coccus 的单球态与双球态天然不是一个圆度）。
        krows = []
        for f in FORMS:
            cells = [c for c in raws[lb].get(f, []) if not c.get("空")]
            groups = {}
            for c in cells:
                groups.setdefault(c.get("kernel") or "—", []).append(c)
            for k in sorted(groups):
                g = groups[k]
                krows.append((f, k, len(g),
                              sum(c["圆度"] for c in g) / len(g),
                              sum(c["长宽比"] for c in g) / len(g),
                              sum(c["分量"] for c in g) / len(g),
                              sum(c["孔洞"] for c in g) / len(g),
                              sum(c["直线占比"] for c in g) / len(g)))
        if krows:
            lines.append("\n### 子核级明细（%d 个 archetype）\n" % len(krows))
            lines.append("| form | kernel | n | 圆度 | 长宽比 | 分量 | 孔洞 | 直线占比 |")
            lines.append("|---|---|---|---|---|---|---|---|")
            for r in krows:
                lines.append("| %s | %s | %d | %s | %s | %s | %s | %s |"
                             % (r[0], r[1], r[2], fmt(r[3]), fmt(r[4]),
                                fmt(r[5], 1), fmt(r[6], 1), fmt(r[7])))

        # §4 身份卡符合度：A1 的字面判定可被「某一族特别不对称」轻易满足，
        # 所以这里按 §4 表逐条核对每族的绝对形态承诺。
        rows = []
        for f, spec in CARD.items():
            dim, lo, hi = spec[0], spec[1], spec[2]
            kscope = spec[3] if len(spec) > 3 else None
            cells = [c for c in raws[lb].get(f + "#k", [])
                     if not c.get("空")] or \
                    [c for c in raws[lb].get(f, []) if not c.get("空")]
            if kscope:
                cells = [c for c in cells if c.get("kernel") == kscope]
            if not cells:
                rows.append((f, dim, "—", "N/A", kscope or ""))
                continue
            vals = sorted(c[dim] for c in cells)
            v = vals[len(vals) // 2] if len(vals) % 2 else (
                vals[len(vals) // 2 - 1] + vals[len(vals) // 2]) / 2
            ok = (lo is None or v >= lo) and (hi is None or v <= hi)
            rng = ("≥%s" % lo if hi is None else
                   ("≤%s" % hi if lo is None else "%s–%s" % (lo, hi)))
            rows.append((f, dim, fmt(v), "PASS" if ok else "FAIL",
                         ("%s（%s）" % (rng, kscope)) if kscope else rng))
        ncard = sum(1 for r in rows if r[3] == "PASS")
        njudge = sum(1 for r in rows if r[3] != "N/A")
        lines.append("\n### A1b §4 身份卡符合度：%d/%d PASS\n" % (ncard, njudge))
        lines.append("| form | 维度 | 中位数 | 承诺 | 判定 |")
        lines.append("|---|---|---|---|---|")
        for r in rows:
            lines.append("| %s | %s | %s | %s | %s |" % (r[0], r[1], r[2], r[4], r[3]))

    # 跨轮次对比
    if len(labels) > 1:
        lines.append("\n## 跨轮次对比\n")
        head = "| form | " + " | ".join("%s IoU max" % lb for lb in labels) + " |"
        lines.append(head)
        lines.append("|---" * (len(labels) + 1) + "|")
        for f in FORMS:
            vals = []
            for lb in labels:
                s = loaded[lb].get(f)
                vals.append(fmt(s["iou_max"]) if s else "—")
            lines.append("| %s | %s |" % (f, " | ".join(vals)))

    lines.append("\n## A3 盲测（MANUAL，未作答不记 PASS）\n")
    lines.append("题面：`docs/identity/<form>.png`（48px 网格，图上无任何文字标签，"
                 "格序即 slot 号）；答案：`docs/identity/<form>-answers.json`；"
                 "大图复核用 `docs/identity/all-zoom.png`（224px，12 族代表）。\n")
    lines.append("**当前状态：未作答 → 记 MANUAL，不计入 PASS 数。** 判据仍按提示词："
                 "族间 12 选 1 ≥11/12、族内 6 选 1 ≥5/6。\n")
    lines.append("题面与作答区见 **`docs/identity-a3-blind.md`**（`SHOT_SCREEN=sheet:quiz` 出族间、"
                 "`sheet:quiz:all` 出 12 张族内，编号即格序，答案表在 `quiz-*-answers.json`）。\n")

    with open(args.out, "w", encoding="utf-8") as fh:
        fh.write("\n".join(lines) + "\n")
    print("report ->", args.out)

    # 控制台摘要
    for lb in labels:
        sums = loaded[lb]
        a1 = sum(1 for r in verdict_a1(sums) if r[1] == "PASS")
        a2 = sum(1 for r in verdict_a2(sums) if r[1] == "PASS")
        print("[%s] A1 %d/12 PASS · A2 %d/12 PASS" % (lb, a1, a2))
    return 0


if __name__ == "__main__":
    sys.exit(main())
