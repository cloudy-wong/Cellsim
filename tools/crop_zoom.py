"""裁一块截图并放大，用来肉眼核对细节（信号弧、发光环、出芽等）。

用法：
    python3 tools/crop_zoom.py <src.png> <x> <y> <w> <h> <scale> <out.png>

只依赖标准库（png 解码/编码手写），不引入 Pillow —— 本机没有装，
也不想为一次截图分析多一个依赖。
"""

import struct
import sys
import zlib


def read_png(path):
    data = open(path, 'rb').read()
    pos = 8
    width = height = 0
    color_type = 0
    idat = bytearray()
    while pos < len(data):
        (length,) = struct.unpack('>I', data[pos:pos + 4])
        kind = data[pos + 4:pos + 8]
        body = data[pos + 8:pos + 8 + length]
        if kind == b'IHDR':
            width, height, _bit, color_type = struct.unpack('>IIBB', body[:10])
        elif kind == b'IDAT':
            idat.extend(body)
        elif kind == b'IEND':
            break
        pos += 12 + length
    channels = {2: 3, 6: 4}[color_type]
    raw = zlib.decompress(bytes(idat))
    stride = width * channels
    out = bytearray(height * stride)
    prev = bytearray(stride)
    p = 0
    for y in range(height):
        filt = raw[p]
        p += 1
        line = bytearray(raw[p:p + stride])
        p += stride
        if filt == 1:
            for i in range(channels, stride):
                line[i] = (line[i] + line[i - channels]) & 0xFF
        elif filt == 2:
            for i in range(stride):
                line[i] = (line[i] + prev[i]) & 0xFF
        elif filt == 3:
            for i in range(stride):
                left = line[i - channels] if i >= channels else 0
                line[i] = (line[i] + ((left + prev[i]) >> 1)) & 0xFF
        elif filt == 4:
            for i in range(stride):
                a = line[i - channels] if i >= channels else 0
                b = prev[i]
                c = prev[i - channels] if i >= channels else 0
                pp = a + b - c
                pa, pb, pc = abs(pp - a), abs(pp - b), abs(pp - c)
                pr = a if (pa <= pb and pa <= pc) else (b if pb <= pc else c)
                line[i] = (line[i] + pr) & 0xFF
        out[y * stride:(y + 1) * stride] = line
        prev = line
    return width, height, bytes(out), channels


def chunk(kind, data):
    return (struct.pack('>I', len(data)) + kind + data
            + struct.pack('>I', zlib.crc32(kind + data) & 0xFFFFFFFF))


def main():
    src, x, y, w, h, scale, out = sys.argv[1:8]
    x, y, w, h, scale = int(x), int(y), int(w), int(h), int(scale)
    width, height, rgb, channels = read_png(src)
    x1 = min(x + w, width)
    y1 = min(y + h, height)
    rows = []
    for yy in range(y, y1):
        row = bytearray()
        for xx in range(x, x1):
            i = (yy * width + xx) * channels
            pixel = rgb[i:i + 3]
            for _ in range(scale):
                row += pixel
        for _ in range(scale):
            rows.append(bytes(row))
    crop_w = (x1 - x) * scale
    crop_h = len(rows)
    raw = b''.join(b'\x00' + r for r in rows)
    png = (b'\x89PNG\r\n\x1a\n'
           + chunk(b'IHDR', struct.pack('>IIBBBBB', crop_w, crop_h, 8, 2, 0, 0, 0))
           + chunk(b'IDAT', zlib.compress(raw, 6))
           + chunk(b'IEND', b''))
    open(out, 'wb').write(png)
    print('saved', out, crop_w, crop_h)


if __name__ == '__main__':
    main()
