"""合成 Cellsim 的程序化音效（16-bit PCM WAV，无第三方素材）。

用法：
    python3 tools/gen_sfx.py

产出：
    assets/audio/crit.wav   暴击提示音（约 260ms，两声上行铃音 + 起始爆裂）

为什么自己合成：
  项目的美术是"全部程序绘制、零位图、零第三方素材"，音效沿用同一条线 ——
  波形由公式生成，仓库里不出现任何版权来源不明的音频文件，也不依赖下载。
"""

import math
import struct
import wave
from pathlib import Path

RATE = 44100
OUT_DIR = Path('assets/audio')


def envelope(i, total, attack=0.004, decay=3.2):
    """快起 + 指数衰减，避免爆音（起点处不做斜边会听到'啪'）。"""
    t = i / total
    a = min(1.0, (i / RATE) / attack) if attack > 0 else 1.0
    return a * math.exp(-decay * t)


def tone(buf, start_s, freq, dur_s, amp, detune=0.0, decay=3.2):
    """把一个正弦音叠加到缓冲区，带轻微失谐让它更像金属铃而不是纯音。"""
    n0 = int(start_s * RATE)
    n = int(dur_s * RATE)
    for i in range(n):
        idx = n0 + i
        if idx >= len(buf):
            break
        t = i / RATE
        e = envelope(i, n, attack=0.003, decay=decay)
        v = math.sin(2 * math.pi * freq * t)
        if detune:
            v = 0.72 * v + 0.28 * math.sin(2 * math.pi * (freq * (1 + detune)) * t)
        buf[idx] += amp * e * v


def burst(buf, dur_s=0.012, amp=0.35):
    """起始的极短噪声爆裂，给"暴击"一点冲击感。"""
    n = int(dur_s * RATE)
    seed = 12345
    for i in range(n):
        seed = (1103515245 * seed + 12345) & 0x7FFFFFFF
        r = (seed / 0x7FFFFFFF) * 2 - 1
        buf[i] += amp * r * math.exp(-28 * i / n)


def write_wav(path, buf):
    peak = max(1e-9, max(abs(x) for x in buf))
    scale = 0.89 / peak  # 留 1dB 余量，避免削波
    data = b''.join(
        struct.pack('<h', int(max(-1.0, min(1.0, x * scale)) * 32767)) for x in buf
    )
    path.parent.mkdir(parents=True, exist_ok=True)
    with wave.open(str(path), 'wb') as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(RATE)
        w.writeframes(data)
    return len(buf) / RATE


def main():
    total = int(0.26 * RATE)
    buf = [0.0] * total
    burst(buf)
    # 两声上行：E6 -> A6，第二声更长更亮，读作"打中了"
    tone(buf, 0.000, 1318.5, 0.14, 0.55, detune=0.004)
    tone(buf, 0.075, 1760.0, 0.185, 0.65, detune=-0.003, decay=2.6)
    dur = write_wav(OUT_DIR / 'crit.wav', buf)
    print(f'assets/audio/crit.wav  {dur * 1000:.0f}ms')


if __name__ == '__main__':
    main()
