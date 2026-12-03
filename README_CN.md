# Cellsim · 显微纪元

[英文版](README.md) · 当前版本 **v1.13.7+23**

> 一个用 Flutter 写的开源放置游戏：437 个节点、167 个生成器，所有细胞都是 CustomPainter 参数化绘制，没有贴图，也没有引入游戏引擎。

**Cellsim · 显微纪元** 是一款荧光显微矢量图谱风格的细胞进化放置游戏。
从一滴原生质开始：点击视口收割 `φ`，买下第一口热泉渗口让产出自动增长，沿进化树穿过十个时代，
在第 8 时代接触符号线 `σ`，最终走向奇点、把观测样本重结晶为晶核 `◇`。

画面不是贴图：所有物种都是 `CellPortrait` 用 `CustomPainter` 参数化绘制的矢量肖像。
数值、文案、配色、成就与日志全部放在 `assets/content/` 的 JSONL 里，代码只读表。
提交信息一律英文；本文件是纯中文独立版，英文版见 [README.md](README.md)。

## 截图

本公开仓只推源码，不含截图与取证材料。

## 核心玩法

1. **收割与自动产出**：点击视口获得 `φ`；购买生成器后每秒自动产出，支持 `×1 / ×10 / MAX`。
2. **进化树**：437 个节点按时代与线路分带，同一条线聚在一起、不同时代散开；点击节点看详情并解锁。
3. **双线推进**：生命线 317 节点 / 117 生成器，符号线 120 节点 / 50 生成器；符号线从第 8 时代开始产出 `σ`。
4. **十个时代**：原始汤 → 单细胞 → 多细胞 → 海洋 → 登陆 → 恐龙 → 哺乳 → 灵长 → 文明 → 奇点。
5. **培养皿**：把已拥有的物种拖进视口；归一化距离 ≤ 0.22 的一对加成 +6%，最多 10 对。
6. **奇点重置**：`pendingCore = floor(sqrt(protoplasm / 1e9))`，倍率 `1 + 0.05 × sqrt(core)`；双击确认。
7. **成就与日志**：150 条观测式成就、40 条编号显微日志，没有会说话的旁白角色。
8. **离线结算**：离开超过 60 秒才结算，封顶 8 小时。
9. **无障碍**：减弱动效、Okabe–Ito 蓝黄色盲模式（`φ/σ` 变为 `◼/●`）。

## 快速开始

需要 Flutter `3.50.1 stable` / Dart `3.14.0`；Android 构建另需 JDK 17 与 Android SDK 34+。

```bash
flutter pub get

flutter run -d windows
flutter run -d android

flutter build windows --release
flutter build apk --release
```

项目使用 `package:material_ui/material_ui.dart`（Flutter 3.50.1 已移除旧的 `material.dart` 入口）。
签名密钥不在仓库内；分平台构建按上面的命令在本机执行。

## 操作

| 操作 | 方式 |
|---|---|
| 收割原生质 | 点击视口，或按 `空格` |
| 切换页面 | `1` / `2` / `3` |
| 关闭浮层 | `Esc` |
| 摆放物种 | 从生成器列表拖拽已拥有的物种到视口 |
| 查看节点详情 | 进化树点击节点；视口里悬停/长按看浮签与节点详情 |
| 奇点重置 | 进入奇点页，8 秒内点第二次确认 |
| 存档管理 | 设置面板：导出 / 导入 / 重置 / 清空培养皿 |

## 内容与校验

内容表是 JSONL（一行一个对象，忽略空行与 `//` 注释）。当前规模：
**437 节点 / 167 生成器 / 150 成就 / 40 条日志**。

```bash
dart run tools/validate_content.dart
dart run tools/check_quota.dart
dart run tools/scan_banned.dart --all
dart run tools/sim_speed.dart

flutter analyze
flutter test
```

`tools/android_verify.sh` 在可 root 的模拟器上跑 T1–T6；生产真机无法 `adb root`，
存档断言以模拟器为准，真机用截图与版本信息核对。

## 获取安装包

**远端仓库只推源码、只跑静态校验，不再提供任何安装包，也不再发 Release。**
需要安装包时按上面的「快速开始」在本地构建：

```text
dist/cellsim-<版本>-windows-x64.zip
dist/cellsim-<版本>-release.apk
dist/SHA256SUMS-<版本>.txt
```

Linux 按项目硬约束仅由 CI 产出；当前 CI 为 verify-only，也不上传安装包。
本地校验和写法（在 `dist/` 目录内执行，避免路径前缀）：

```bash
sha256sum -c SHA256SUMS-1.13.7.txt
```

## 文档索引

本公开仓只推源码；构建与校验命令见上文。开发流水、决策记录与验收证据不进入公开仓。

## 许可

- **代码**（`lib/`、`packages/`、`tools/`、`shaders/`）：MIT，见 [LICENSE](LICENSE)。
- **内容**（`assets/content/`）：CC BY-SA 4.0，见 [LICENSE-CONTENT.md](LICENSE-CONTENT.md)。

机制属于放置品类公共设计；表达层全部自建。
