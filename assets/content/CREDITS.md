# 素材来源与许可登记（CREDITS）

本作的要求是「程序化绘制 + 零商用美术」。此文件逐项说明画面里出现的每一样东西从哪来，
以及有没有第三方素材混进来。**结论：没有一个第三方美术、文本或数值资源。**

## 一、本项目自有的部分

| 内容 | 形式 | 来源 | 许可 |
|---|---|---|---|
| 12 种细胞形态、细胞器、装饰（鞭毛/纤毛/棘刺/壳/触角/环） | 代码绘制的 `Path`（`lib/painting/cell_portrait.dart`） | 本项目自写 | 随代码 MIT |
| 背景流体与奇点粒子场 | 自写 GLSL（`shaders/cytoplasm.frag`、`shaders/particle_field.frag`） | 本项目自写 | 随代码 MIT |
| 全部节点 / 生成器 / 成就 / 时代 / 日志文案与数值 | `assets/content/*.json`（JSONL） | 本项目自写、`tools/build_content.py` 按锚点公式推导 | CC BY-SA 4.0（见 `LICENSE-CONTENT.md`） |
| 配色与字号表 | `assets/content/theme.json` | 本项目自定 | CC BY-SA 4.0 |
| 图标 | `Icons.*` 字形（Flutter 内置 Material Icons 字体） | Flutter SDK 随附，非外部下载 | Apache License 2.0 |
| 应用图标（Android 五档 + Windows ico 六档） | `tools/gen_icon.py` 用标准库逐像素合成：暗底圆角方 + 双层膜 + 核 + 线粒体 | 本项目自写、无任何外部素材 | 随代码 MIT |
| 暴击音效 `crit.wav` | `tools/gen_sfx.py` 公式合成的 260ms 双音铃 | 本项目自写 | 随代码 MIT |

## 二、随运行时打包的第三方组件

| 组件 | 用途 | 许可 | 是否修改 |
|---|---|---|---|
| Flutter SDK / Flutter Engine | 渲染与窗口 | BSD-3-Clause | 否 |
| `material_ui`（Flutter 3.50.1 起的 Material 入口包） | 基础组件 | BSD-3-Clause | 否 |
| `cupertino_icons` | 模板遗留的图标字体依赖 | MIT | 否 |
| Material Icons 字体 | 导航与按钮图标 | Apache License 2.0 | 否 |

以上都是 SDK/包管理器随附，许可文本随各包分发，本项目未改动其源码。

## 三、字体

不引入自定义字体，全部使用宿主系统字体（Windows: Segoe UI / Android: Roboto）。
字体文件不随仓库或安装包分发，因此不涉及字体授权。

## 四、明确没有使用的东西

- 没有外部位图、照片、贴图、图集（`assets/content/` 下只有 JSONL 文本与 CREDITS）
- 没有第三方音频、音乐、音效；唯一的 `crit.wav` 由公式合成，来源见上表
- 应用图标是逐像素算出来的 PNG/ICO，不是下载或绘制的位图素材
- 没有 3D 模型、骨骼动画、视频
- 没有 Lottie / Rive / Spine 等动画资源
- 没有从任何商业作品或其素材包里提取的文件
- 没有 CC0 素材包（要求允许 ≤20 个 CC0 点缀素材，本作一个都没用，全部自绘）

## 五、如何自查

```bash
# 资产目录里只应有 JSONL 文本
find assets -type f
# 代码里不应出现任何图片/音频加载
grep -rn "AssetImage\|Image.asset\|rootBundle.load" lib/ || echo "无位图加载"
```
