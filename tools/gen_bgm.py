#!/usr/bin/env python3
"""程序合成一段古典风格背景音乐（零第三方素材）。

【2026-12-04 起已停用】游戏里的 BGM 换成了 CC0 的萨蒂《裸体歌舞 第 1 号》录音
（见 assets/audio/NOTICE.md），因为它明显更好听，而且 CC0 允许商用。
这个脚本保留下来只作为「万一要回到全程序生成」的备选，**默认不会覆盖**
现有素材：直接跑会在检测到已有 bgm 时退出，确实要覆盖请加 --force。
另外注意它的输出路径（res/raw/bgm.wav）已经不是游戏实际读取的位置 ——
现在读的是 assets/audio/bgm.wav（Windows 的 PlaySoundW 与 Android 共用一份）。

用纯标准库生成 PCM，写成 16-bit 44.1kHz 单声道 WAV：
  - 大调（C 大调）琶音 + 三和弦伴奏，缓慢 6/8 拍，类似巴洛克吉格/萨拉班德；
  - 每个音符是正弦基频 + 少量二次/三次谐波 + 指数衰减包络（拨弦/羽管键琴质感）；
  - 30 秒无缝循环（末尾 0.5s 淡出，开头 0.5s 淡入）。
"""
import sys
import math
import os
import struct
import wave

SR = 44100
DURATION = 30.0
FADE = 0.6

# C 大调音阶（Hz），两个八度
NOTE = {
    'C4': 261.63, 'D4': 293.66, 'E4': 329.63, 'F4': 349.23,
    'G4': 392.00, 'A4': 440.00, 'B4': 493.88, 'C5': 523.25,
    'D5': 587.33, 'E5': 659.25, 'G5': 783.99, 'C3': 130.81,
    'E3': 164.81, 'G3': 196.00, 'F3': 174.61, 'A3': 220.00,
}

# 8 小节和弦进行（C - Am - F - G - C - G - Am - F），每小节 2 拍
CHORDS = [
    ('C4', 'E4', 'G4'), ('A3', 'C4', 'E4'),
    ('F3', 'A3', 'C4'), ('G3', 'B3' if 'B3' in NOTE else 'D4', 'G4'),
    ('C4', 'E4', 'G4'), ('G3', 'D4', 'G4'),
    ('A3', 'C4', 'E4'), ('F3', 'A3', 'C4'),
]
# 上方旋律：每小节两个八分音符组，C 大调琶音上下行
MELODY = [
    'C5', 'E5', 'G5', 'E5', 'C5', 'G4', 'E4', 'G4',
    'A4', 'C5', 'E5', 'C5', 'A4', 'E4', 'A3', 'C4',
    'F4', 'A4', 'C5', 'A4', 'F4', 'C4', 'F3', 'A3',
    'G4', 'D5', 'G5', 'D5', 'G4', 'D4', 'G3', 'D4',
    'C5', 'E5', 'G5', 'E5', 'C5', 'G4', 'C4', 'E4',
    'D5', 'G5', 'D5', 'G4', 'D4', 'G3', 'B4', 'D5',
    'C5', 'E5', 'A4', 'C5', 'E5', 'A4', 'E4', 'A3',
    'F4', 'A4', 'C5', 'F4', 'C4', 'A3', 'F3', 'C4',
]


def add_note(buf, start, dur, freq, amp):
    """在 buf 的 [start, start+dur) 叠加一个带谐波与衰减的音符。"""
    n = int(dur * SR)
    for i in range(n):
        t = i / SR
        env = math.exp(-3.2 * t / max(dur, 1e-6))
        # 基频 + 二次 + 三次谐波，模拟羽管键琴/拨弦
        v = (
            math.sin(2 * math.pi * freq * t)
            + 0.32 * math.sin(2 * math.pi * freq * 2 * t)
            + 0.14 * math.sin(2 * math.pi * freq * 3 * t)
        )
        idx = start + i
        if 0 <= idx < len(buf):
            buf[idx] += amp * env * v


def main():
    root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    # v1.13.9：游戏实际的 BGM 是 assets/audio/bgm.wav（Windows 与 Android 共用），
    # 这个脚本只在**两处都不存在**时才会写 res/raw 的备份版；
    # 确实要覆盖请加 --force（否则误跑一次就把 CC0 录音冲掉了）。
    live = os.path.join(root, 'assets', 'audio', 'bgm.wav')
    out_path = os.path.join(root, 'android', 'app', 'src', 'main', 'res', 'raw', 'bgm.wav')
    if '--force' not in sys.argv and (os.path.exists(live) or os.path.exists(out_path)):
        print('SKIP: 已有 %s（或 %s）；确实要覆盖请加 --force' % (live, out_path))
        return
    n = int(DURATION * SR)
    buf = [0.0] * n

    beat = DURATION / 8.0  # 每小节 3.75s
    # 伴奏：每小节起始弹一次三和弦（低八度、轻）
    for bar in range(8):
        t0 = bar * beat
        for name in CHORDS[bar]:
            f = NOTE.get(name, NOTE['C4'])
            add_note(buf, int(t0 * SR), beat * 0.92, f / 2, 0.055)

    # 旋律：每小节 8 个音符
    note_dur = beat / 8.0
    for i, name in enumerate(MELODY):
        t0 = i * note_dur
        f = NOTE.get(name, NOTE['C4'])
        add_note(buf, int(t0 * SR), note_dur * 1.4, f, 0.11)

    # 淡入淡出 + 限幅 + 转成 16bit PCM
    pcm = bytearray()
    for i, v in enumerate(buf):
        t = i / SR
        w = 1.0
        if t < FADE:
            w *= t / FADE
        if DURATION - t < FADE:
            w *= (DURATION - t) / FADE
        s = max(-1.0, min(1.0, v * w * 0.72))
        pcm += struct.pack('<h', int(s * 32767))

    out = out_path
    os.makedirs(os.path.dirname(out), exist_ok=True)
    with wave.open(out, 'wb') as wf:
        wf.setnchannels(1)
        wf.setsampwidth(2)
        wf.setframerate(SR)
        wf.writeframes(bytes(pcm))
    print('WROTE', out, len(pcm), 'bytes')


if __name__ == '__main__':
    main()
