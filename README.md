# Cellsim · Micro Era / 显微纪元

[中文](#中文) · [中文独立版](README_CN.md) · [English](#english)

---

## English

> Cellsim is an open-source Flutter incremental game with a pure-Dart simulation core and 437 procedurally drawn cell portraits — no sprites, no Flame engine.

**Cellsim** is a fluorescence-microscopy-style incremental game about cell evolution.
Start from a single drop of protoplasm, harvest `φ` by tapping the viewport, buy the
first hydrothermal vent, climb an evolution tree through ten eras, meet the symbolic
line `σ` in era 8, and finally recrystallize observations into core `◇`.

Every creature is a parametric vector portrait drawn by `CellPortrait` with
`CustomPainter` — no sprite sheets. Names, descriptions, colors, achievements and
balance tables live in JSONL under `assets/content/`; adding content usually means
adding a line, not editing Dart.

Current baseline: **v1.13.7+23**. All commits use English messages; user-facing docs
are bilingual, with a standalone Chinese edition at [`README_CN.md`](README_CN.md).

### Screenshots

Screenshots and development evidence are not shipped in this source-only repository.

### Features

1. **Harvest and automation** — tap the viewport for `φ`; generators produce while
   idle with `×1 / ×10 / MAX`.
2. **Evolution tree** — 437 nodes grouped by era and line, rendered by one
   `CustomPainter` with pan and zoom. Same-line nodes cluster; different eras spread
   apart. Tap a node for details and unlocks.
3. **Two currencies** — the bio line has 317 nodes / 117 generators; the symbolic line
   has 120 nodes / 50 generators and starts in era 8, producing `σ`.
4. **Ten eras** — primordial soup → unicellular → multicellular → ocean → land →
   dinosaurs → mammals → primates → civilization → singularity.
5. **Dish** — drag owned species into the viewport. Pairs within normalized distance
   `≤ 0.22` grant +6% each, up to 10 pairs (×1.6).
6. **Prestige** — `pendingCore = floor(sqrt(protoplasm / 1e9))`, multiplier
   `1 + 0.05 × sqrt(core)`; double-confirm prevents accidental resets.
7. **Achievements and logs** — 150 observation-style achievements and 40 numbered
   microscope logs. No talking narrator character.
8. **Offline progress** — settled only after 60+ seconds away, capped at 8 hours.
9. **Accessibility** — reduced motion and Okabe–Ito blue/yellow color-blind mode
   (`φ/σ` become `◼/●`).

### Quick start

Requires Flutter `3.50.1 stable` / Dart `3.14.0`. Android builds also need JDK 17 and
Android SDK 34+.

```bash
flutter pub get

flutter run -d windows          # desktop
flutter run -d android          # device or emulator

flutter build windows --release
flutter build apk --release
```

The project uses `package:material_ui/material_ui.dart` (Flutter 3.50.1 removed the
old `material.dart` entry point). `publish_to: 'none'` prevents accidental pub.dev
publishing. Signing keys are not included in this repository.

### Controls

| Action | Input |
|---|---|
| Harvest protoplasm | Click the viewport, or `Space` |
| Switch page | `1` / `2` / `3` |
| Close an overlay | `Esc` |
| Place a species | Drag an owned generator into the viewport |
| Node details | Click a node in the tree; hover or long-press in the viewport |
| Prestige | Enter the singularity tab and click confirm within 8 seconds |
| Save management | Settings panel: export / import / reset / clear dish |

### Layout and performance

- No Flame engine: native `CustomPainter` plus `AnimationController`; Flame is only
  evaluated if ≥300 sprites exceed 16 ms.
- Pure-Dart rules live in `packages/sim_core`, independently tested with `dart test`.
- Per-sprite `saveLayer` was removed; portraits use `high / medium / low / minimal`
  LOD and viewport/list/detail have `RepaintBoundary`. The 500-sprite probe is 6.00 ms.
- Saves are written atomically (temp → read-back → rename) with `.bak` fallback.

### Content and validation

Content tables are JSONL (one object per line; `//` and blank lines ignored).
Current scale: **437 nodes / 167 generators / 150 achievements / 40 logs**.

```bash
dart run tools/validate_content.dart
dart run tools/check_quota.dart
dart run tools/scan_banned.dart --all
dart run tools/sim_speed.dart

flutter analyze
flutter test
```

`tools/android_verify.sh` runs T1–T6 on a rootable emulator. Production Android
devices cannot `adb root`, so save-file assertions are emulator-only; real-device
checks use UI screenshots and version inspection.

### Downloads

**The remote repository ships source only: static verification in CI, no packages,
no Release assets.** Build locally with the commands in *Quick start*. Local outputs
are `dist/cellsim-<version>-windows-x64.zip`, `dist/cellsim-<version>-release.apk`
and `dist/SHA256SUMS-<version>.txt`; Linux remains CI-only by project constraint.

Verify a local checksum from inside `dist/` (avoid a `dist/` path prefix):

```bash
cd dist && sha256sum -c SHA256SUMS-1.13.7.txt
```

### Documentation

This public repository ships source code only. Build and verification commands are
listed above; development notes, decisions and acceptance evidence are kept out of
the public history.

### Licensing

- **Code** (`lib/`, `packages/`, `tools/`, `shaders/`): MIT — see [LICENSE](LICENSE).
- **Content** (`assets/content/`): CC BY-SA 4.0 — see [LICENSE-CONTENT.md](LICENSE-CONTENT.md).

The mechanics belong to the idle/incremental genre. Expression — names, copy, colors,
shapes, layout, narrative frame and balance tables — is original to this project.

---

## 中文

> 一个用 Flutter 写的开源放置游戏：437 个节点、167 个生成器，所有细胞都是 CustomPainter 参数化绘制，没有贴图，也没有引入游戏引擎。

**Cellsim · 显微纪元** 是一款荧光显微矢量图谱风格的细胞进化放置游戏。
从一滴原生质开始：点击视口收割 `φ`，买下第一口热泉渗口让产出自动增长，沿进化树穿过十个时代，
在第 8 时代接触符号线 `σ`，最终走向奇点、把观测样本重结晶为晶核 `◇`。

画面不是贴图：所有物种都是 `CellPortrait` 用 `CustomPainter` 参数化绘制的矢量肖像。
数值、文案、配色、成就与日志全部放在 `assets/content/` 的 JSONL 里，代码只读表。
当前基线：**v1.13.7+23**。提交信息一律英文，面向用户的文档中英双语；另有纯中文独立版 [`README_CN.md`](README_CN.md)。

### 截图

本公开仓只推源码，不含截图与取证材料。

### 核心玩法

1. **收割与自动产出**：点击视口获得 `φ`；购买生成器后每秒自动产出，支持 `×1 / ×10 / MAX`。
2. **进化树**：437 个节点按时代与线路分带，同一条线聚在一起、不同时代散开；点击节点看详情并解锁。
3. **双线推进**：生命线 317 节点 / 117 生成器，符号线 120 节点 / 50 生成器；符号线从第 8 时代开始产出 `σ`。
4. **十个时代**：原始汤 → 单细胞 → 多细胞 → 海洋 → 登陆 → 恐龙 → 哺乳 → 灵长 → 文明 → 奇点。
5. **培养皿**：把已拥有的物种拖进视口；归一化距离 ≤ 0.22 的一对加成 +6%，最多 10 对。
6. **奇点重置**：`pendingCore = floor(sqrt(protoplasm / 1e9))`，倍率 `1 + 0.05 × sqrt(core)`；双击确认。
7. **成就与日志**：150 条观测式成就、40 条编号显微日志，没有会说话的旁白角色。
8. **离线结算**：离开超过 60 秒才结算，封顶 8 小时。
9. **无障碍**：减弱动效、Okabe–Ito 蓝黄色盲模式（`φ/σ` 变为 `◼/●`）。

### 快速开始

需要 Flutter `3.50.1 stable` / Dart `3.14.0`；Android 构建另需 JDK 17 与 Android SDK 34+。

```bash
flutter pub get

flutter run -d windows
flutter run -d android

flutter build windows --release
flutter build apk --release
```

签名密钥不在仓库内；分平台构建按上面的命令在本机执行。

### 操作

| 操作 | 方式 |
|---|---|
| 收割原生质 | 点击视口，或按 `空格` |
| 切换页面 | `1` / `2` / `3` |
| 关闭浮层 | `Esc` |
| 摆放物种 | 从生成器列表拖拽已拥有的物种到视口 |
| 查看节点详情 | 进化树点击节点；视口里悬停/长按看浮签与节点详情 |
| 奇点重置 | 进入奇点页，8 秒内点第二次确认 |
| 存档管理 | 设置面板：导出 / 导入 / 重置 / 清空培养皿 |

### 内容与校验

```bash
dart run tools/validate_content.dart
dart run tools/check_quota.dart
dart run tools/scan_banned.dart --all
dart run tools/sim_speed.dart

flutter analyze
flutter test
```

`tools/android_verify.sh` 在可 root 的模拟器上跑 T1–T6。生产构建真机无法 `adb root`，
存档断言只在模拟器上做；真机侧用截图与版本信息人工核对。

### 获取安装包

**远端仓库只推源码、只跑静态校验，不再提供任何安装包，也不再发 Release。**
需要安装包时按上面的「快速开始」在本地构建；产物在
`dist/cellsim-<版本>-windows-x64.zip`、`dist/cellsim-<版本>-release.apk`，
校验和是 `dist/SHA256SUMS-<版本>.txt`。Linux 按硬约束仅由 CI 产出。

在 `dist/` 目录内校验（避免路径前缀）：

```bash
cd dist && sha256sum -c SHA256SUMS-1.13.7.txt
```

### 文档索引

本公开仓只推源码；构建与校验命令见上文。开发流水、决策记录与验收证据不进入公开仓。

### 许可

- **代码**（`lib/`、`packages/`、`tools/`、`shaders/`）：MIT，见 [LICENSE](LICENSE)。
- **内容**（`assets/content/`）：CC BY-SA 4.0，见 [LICENSE-CONTENT.md](LICENSE-CONTENT.md)。

机制属于放置品类公共设计；表达层全部自建。
