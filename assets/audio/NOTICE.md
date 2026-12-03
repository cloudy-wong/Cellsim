# 音频来源与授权

## 背景音乐曲库：`assets/audio/bgm/*.wav`（10 首）

按时代切换（`lib/audio/bgm.dart`）：第 1 时代放第 1 首 … 第 10 时代放第 10 首，
时代推进时自动换曲，Android 侧做交叉淡入淡出。

每首都是「原曲前 40 秒 → 单声道 22.05kHz 16-bit → 首尾淡入淡出」的可循环片段，
体积约 1.3–1.8MB，合计 17.2MB。

| # | 文件 | 曲目 | 作曲 | 录音授权 | 来源（Wikimedia Commons） |
|---|---|---|---|---|---|
| 1 | `01_gymnopdie.wav` | Gymnopédie No. 1 | Erik Satie | **CC0 1.0** | `File:Gymnopedie No. 1..ogg`（上传者 Teknopazzo） |
| 2 | `02_gnossienne.wav` | Gnossienne No. 1 | Erik Satie | Public domain | `File:Satie - Gnossienne 1.ogg` |
| 3 | `10_gnossienne2.wav` | Gnossienne No. 2 | Erik Satie | Public domain | `File:Gnossienne 2 (Satie).ogg` |
| 4 | `09_gymnopdie3.wav` | Gymnopédie No. 3 | Erik Satie | Public domain | `File:Satie Gymnopedie No. 3 for piano solo 01.wav` |
| 5 | `05_prelude.wav` | Prelude in C major, BWV 846 | J. S. Bach | **CC0 1.0**（演奏：Kimiko Ishizaka，Open Well-Tempered Clavier） | `File:Kimiko Ishizaka - Bach - Well-Tempered Clavier, Book 1 - 01 Prelude No. 1 in C major, BWV 846.ogg` |
| 6 | `07_ave_maria.wav` | Ave Maria, D. 839 | Franz Schubert | Public domain（演奏：United States Navy Band） | `File:Ave Maria (USNB).ogg` |
| 7 | `06_nocturne.wav` | Nocturne in E-flat major, Op. 9 No. 2 | Frédéric Chopin | Public domain | `File:Nocturne in E flat major, Op. 9 no. 2.mp3` |
| 8 | `04_clair.wav` | Clair de lune（Suite bergamasque） | Claude Debussy | Public domain | `File:Clair de lune (Claude Debussy) Suite bergamasque.ogg` |
| 9 | `03_morning.wav` | Morning Mood（Peer Gynt Suite No. 1, Op. 46） | Edvard Grieg | Public domain（演奏：Musopen） | `File:Musopen - Morning.ogg` |
| 10 | `08_canon.wav` | Canon in D major, P. 37（1694 arrangement） | Johann Pachelbel | **CC BY 4.0**（需署名） | `File:Pachelbel Canon 1694 arrangement.mp3` |

### 授权说明

- 全部作品的**乐谱**都已进入公有领域（作者逝世超过 70 年）。
- 录音授权分三档：CC0（无需署名）、Public domain（无需署名）、CC BY 4.0（**需署名**）。
  第 10 首是 CC BY 4.0，署名就是上表那一行；本文件随仓库分发即满足署名要求。
- 刻意**没有**选 CC BY-SA（传染性授权）与来源不明的录音。
- 全部来自 Wikimedia Commons，直链可在对应 `File:` 页面查到。

### 处理方式（可复现）

```bash
python build/make_bgm.py        # 下载 → ffmpeg 裁 40s → 单声道 22.05kHz → 淡入淡出
```

脚本对已存在的文件会跳过下载；中间文件在 `build/bgm_src/`（不入库）。

> 为什么是 WAV 不是 OGG/MP3：Windows 侧背景音乐走 `winmm PlaySoundW(SND_LOOP)`，只认 WAV；
> 一份 WAV 三端共用，换 OGG 会让 PC 端静默。

## 音效：`assets/audio/crit.wav`、`assets/audio/unlock.wav`

由 `tools/gen_sfx.py` 用公式合成的 16-bit PCM WAV（正弦叠加 + 指数包络），
**不含任何第三方素材**。改完同步一份到 `android/app/src/main/res/raw/`
（SoundPool 走资源 id 最稳）：

```bash
python tools/gen_sfx.py
cp assets/audio/crit.wav assets/audio/unlock.wav android/app/src/main/res/raw/
```

## 旧的合成 BGM

`tools/gen_bgm.py` 是 v1.11 的程序合成版（C 大调分解和弦），已被上面的曲库取代。
脚本保留但**默认不覆盖**现有素材（要覆盖得加 `--force`），它的输出路径
（`res/raw/bgm.wav`）也已经不是游戏读取的位置。
