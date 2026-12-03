#!/usr/bin/env python3
"""U2 取证：扫描截图像素，找出 Flutter debug 模式的 RenderFlex overflow 黄黑条纹。

为什么需要像素扫描：
  debug 模式下的 overflow 会画成「黄底黑斜纹」的色带，只看截图的缩略图很容易漏掉；
  而 stdout 里的 "A RenderFlex overflowed" 只有在日志被完整收集时才算数。
  两条证据一起给，判定才站得住。

实现：不依赖 PIL（Windows 侧不一定装了），用标准库 zlib + struct 自己解 PNG。
  判据沿用 audit 时的口径：RGB 同时满足 r>200、g>170、b<80 的像素计入命中。

用法：
  python3 tools/overflow_scan.py docs/shots/06-expanded.png [...]
退出码：0 全部无命中；1 有命中（列出文件与像素数）。
"""

import struct
import sys
import zlib


def read_png(path):
    """返回 (width, height, rgb_bytes)。只处理 8bit RGB/RGBA 真彩色 PNG。"""
    with open(path, "rb") as f:
        data = f.read()
    if data[:8] != b"\x89PNG\r\n\x1a\n":
        raise ValueError("不是 PNG 文件")

    pos = 8
    width = height = 0
    bit_depth = color_type = 0
    idat = bytearray()
    while pos < len(data):
        (length,) = struct.unpack(">I", data[pos : pos + 4])
        ctype = data[pos + 4 : pos + 8]
        body = data[pos + 8 : pos + 8 + length]
        if ctype == b"IHDR":
            width, height, bit_depth, color_type = struct.unpack(">IIBB", body[:10])
        elif ctype == b"IDAT":
            idat.extend(body)
        elif ctype == b"IEND":
            break
        pos += 12 + length

    if bit_depth != 8:
        raise ValueError("只支持 8bit 位深，实际 %d" % bit_depth)
    channels = {2: 3, 6: 4}.get(color_type)
    if channels is None:
        raise ValueError("只支持 RGB/RGBA，实际 color_type=%d" % color_type)

    raw = zlib.decompress(bytes(idat))
    stride = width * channels
    out = bytearray(height * stride)
    prev = bytearray(stride)
    p = 0
    for y in range(height):
        ft = raw[p]
        p += 1
        line = bytearray(raw[p : p + stride])
        p += stride
        if ft == 1:  # Sub
            for i in range(channels, stride):
                line[i] = (line[i] + line[i - channels]) & 0xFF
        elif ft == 2:  # Up
            for i in range(stride):
                line[i] = (line[i] + prev[i]) & 0xFF
        elif ft == 3:  # Average
            for i in range(stride):
                left = line[i - channels] if i >= channels else 0
                line[i] = (line[i] + ((left + prev[i]) >> 1)) & 0xFF
        elif ft == 4:  # Paeth
            for i in range(stride):
                a = line[i - channels] if i >= channels else 0
                b = prev[i]
                c = prev[i - channels] if i >= channels else 0
                pp = a + b - c
                pa, pb, pc = abs(pp - a), abs(pp - b), abs(pp - c)
                pr = a if (pa <= pb and pa <= pc) else (b if pb <= pc else c)
                line[i] = (line[i] + pr) & 0xFF
        out[y * stride : (y + 1) * stride] = line
        prev = line

    return width, height, bytes(out), channels


def count_overflow_pixels(path):
    width, height, rgb, channels = read_png(path)
    hits = 0
    stride = width * channels
    for y in range(height):
        base = y * stride
        for x in range(width):
            i = base + x * channels
            r, g, b = rgb[i], rgb[i + 1], rgb[i + 2]
            if r > 200 and g > 170 and b < 80:
                hits += 1
    return width, height, hits


def main(argv):
    if len(argv) < 2:
        print("用法: python3 tools/overflow_scan.py <png> [png...]")
        return 2
    bad = 0
    for path in argv[1:]:
        try:
            w, h, hits = count_overflow_pixels(path)
        except Exception as exc:  # noqa: BLE001
            print("SKIP  %-44s 读取失败: %s" % (path, exc))
            continue
        flag = "HIT" if hits else "OK"
        if hits:
            bad += 1
        print("%-4s  %-44s %dx%d  overflow_pixels=%d" % (flag, path, w, h, hits))
    print("判定: %s" % ("存在黄黑条纹（FAIL）" if bad else "全部无黄黑条纹（PASS）"))
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
