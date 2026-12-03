#!/usr/bin/env python3
"""程序化生成应用图标（Windows .ico + Android 五档 mipmap）。

零外部素材、零依赖：只用标准库写 PNG / ICO 字节流。
图形语言沿用 §UI 规格的「荧光显微矢量图谱」：深色底 + 双层膜 + 核 + 线粒体，
与参考品的低多边形 3D 明确区分（DIFFERENTIATION 第 7 行）。

用法：python tools/gen_icon.py
"""
from __future__ import annotations

import math
import os
import struct
import zlib

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


def clamp01(x: float) -> float:
    return 0.0 if x < 0 else (1.0 if x > 1 else x)


def smooth(a: float, b: float, x: float) -> float:
    t = clamp01((x - a) / (b - a)) if b != a else 0.0
    return t * t * (3 - 2 * t)


def mix(c1, c2, t):
    return tuple(c1[i] + (c2[i] - c1[i]) * t for i in range(3))


def seg_dist(px, py, ax, ay, bx, by) -> float:
    dx, dy = bx - ax, by - ay
    l2 = dx * dx + dy * dy
    t = clamp01(((px - ax) * dx + (py - ay) * dy) / l2) if l2 else 0.0
    return math.hypot(px - (ax + t * dx), py - (ay + t * dy))


def rounded_rect_sdf(x, y, half=0.92, radius=0.22) -> float:
    qx = abs(x) - (half - radius)
    qy = abs(y) - (half - radius)
    return math.hypot(max(qx, 0.0), max(qy, 0.0)) + min(max(qx, qy), 0.0) - radius


def pixel(x, y):
    """归一化坐标 [-1,1] → RGB 三元组（alpha 由调用方单独算）。"""
    # 背景：暗底 + 中心极淡的荧光辉光
    glow = math.exp(-(x * x + y * y) / 0.52)
    col = mix((11, 15, 20), (18, 39, 42), glow * 0.55)

    cy = 0.04
    dx, dy = x, y - cy
    r = math.hypot(dx, dy)

    # 外发光（L7 的图标版）
    col = mix(col, (70, 194, 176), math.exp(-((r - 0.60) ** 2) / 0.030) * 0.30)

    # 细胞质：中心亮、边缘暗的径向渐变（L1+L2）
    body = 1 - smooth(0.600, 0.622, r)
    if body > 0:
        lit = (0.5 + 0.5 * math.cos(min(r / 0.62, 1.0) * math.pi))
        col = mix(col, mix((18, 66, 62), (63, 169, 153), lit), body * 0.94)

    # 双层膜：外亮边 / 内暗边（L6）
    outer = smooth(0.586, 0.596, r) * (1 - smooth(0.614, 0.624, r))
    inner = smooth(0.552, 0.562, r) * (1 - smooth(0.570, 0.580, r))
    col = mix(col, (117, 230, 210), outer * 0.95)
    col = mix(col, (9, 30, 31), inner * 0.85)

    # 内膜上半高光弧（L3）
    arc = math.exp(-((r - 0.52) ** 2) / 0.004)
    if dy < -0.12 and dx > -0.34:
        col = mix(col, (176, 244, 229), arc * 0.55)

    # 核（L4）：大圆 + 暗边
    nr = math.hypot(dx + 0.07, dy + 0.03)
    core = 1 - smooth(0.215, 0.230, nr)
    if core > 0:
        col = mix(col, (12, 46, 47), core * 0.92)
    rim = smooth(0.212, 0.221, nr) * (1 - smooth(0.231, 0.240, nr))
    col = mix(col, (139, 226, 210), rim * 0.80)

    # 线粒体：胶囊 + 内褶线（L4）
    mitos = [
        (0.30, -0.20, 0.41, -0.08),
        (-0.31, 0.24, -0.10, 0.33),
        (0.20, 0.32, 0.36, 0.36),
    ]
    for ax, ay, bx, by in mitos:
        d = seg_dist(x, y, ax, ay, bx, by)
        cap = 1 - smooth(0.050, 0.060, d)
        if cap > 0:
            col = mix(col, (36, 119, 108), cap * 0.95)
            fold = smooth(0.018, 0.024, d) * (1 - smooth(0.030, 0.036, d))
            col = mix(col, (150, 238, 219), fold * 0.35)

    # 核糖体点阵：用确定的位置，不随机
    for px, py in [(-0.34, -0.25), (-0.18, -0.38), (0.40, 0.12), (-0.42, 0.05),
                   (0.06, 0.42), (-0.04, -0.30), (0.30, -0.40)]:
        d = math.hypot(x - px, y - py)
        col = mix(col, (151, 232, 215), (1 - smooth(0.016, 0.024, d)) * 0.65)

    return col


def render(size: int) -> bytes:
    row = bytearray()
    for yy in range(size):
        y = 1 - 2 * (yy + 0.5) / size
        row.append(0)  # PNG filter: None
        for xx in range(size):
            x = -1 + 2 * (xx + 0.5) / size
            sdf = rounded_rect_sdf(x, y)
            alpha = 1 - smooth(-0.012, 0.012, sdf)
            col = pixel(x, y)
            row.extend((int(col[0]), int(col[1]), int(col[2]), int(alpha * 255)))
    return bytes(row)


def png_chunk(tag: bytes, payload: bytes) -> bytes:
    return (struct.pack('>I', len(payload)) + tag + payload +
            struct.pack('>I', zlib.crc32(tag + payload) & 0xffffffff))


def write_png(path: str, size: int) -> bytes:
    ihdr = struct.pack('>IIBBBBB', size, size, 8, 6, 0, 0, 0)
    data = (b'\x89PNG\r\n\x1a\n' + png_chunk(b'IHDR', ihdr) +
            png_chunk(b'IDAT', zlib.compress(render(size), 9)) +
            png_chunk(b'IEND', b''))
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, 'wb') as f:
        f.write(data)
    return data


def write_ico(path: str, sizes) -> None:
    images = [(s, write_png(os.path.join(ROOT, '.icon-tmp-%d.png' % s), s))
              for s in sizes]
    header = struct.pack('<HHH', 0, 1, len(images))
    offset = 6 + 16 * len(images)
    entries = b''
    for size, data in images:
        entries += struct.pack('<BBBBHHII',
                               0 if size >= 256 else size,
                               0 if size >= 256 else size,
                               0, 0, 1, 32, len(data), offset)
        offset += len(data)
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, 'wb') as f:
        f.write(header + entries + b''.join(d for _, d in images))
    for size, _ in images:
        os.remove(os.path.join(ROOT, '.icon-tmp-%d.png' % size))


def main() -> None:
    android = {
        'mipmap-mdpi': 48,
        'mipmap-hdpi': 72,
        'mipmap-xhdpi': 96,
        'mipmap-xxhdpi': 144,
        'mipmap-xxxhdpi': 192,
    }
    for folder, size in android.items():
        write_png(os.path.join(ROOT, 'android', 'app', 'src', 'main', 'res',
                               folder, 'ic_launcher.png'), size)
    write_ico(os.path.join(ROOT, 'windows', 'runner', 'resources',
                           'app_icon.ico'), [16, 32, 48, 64, 128, 256])
    print('icons generated: android x5 + windows app_icon.ico (6 sizes)')


if __name__ == '__main__':
    main()
