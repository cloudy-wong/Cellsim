/// S1 主模拟屏。三层视口（背景 → 生物层 → 前景浮字）+ HUD + 生成器列表 + 详情栏，
/// 并承载阶段 2 的其余屏幕：S7 离线结算、S8 首次引导、设置面板（含导出/导入/重置）。
///
/// 本文件只做「摆放与交互」，颜色/字号全部来自 [Tokens]，图元全部来自 [PortraitPainter]。
library;

import 'dart:async';
import 'dart:io' show Platform;
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart'
    show PointerScrollEvent, PointerSignalEvent;
import 'package:flutter/services.dart'
    show Clipboard, ClipboardData, KeyEvent, KeyDownEvent, LogicalKeyboardKey;
import 'package:material_ui/material_ui.dart' hide Curves;
import 'package:sim_core/sim_core.dart';

import '../main.dart' show OfflineReport;
import '../audio/bgm.dart';
import '../audio/sfx.dart';
import '../painting/cell_portrait.dart';
import '../painting/effect_shaders.dart';
import '../persistence/save_store.dart';
import '../theme/tokens.dart';
import '../data/logs.dart';
import '../l10n/l10n.dart';
import 'achievements_screen.dart';
import 'intro_screen.dart';
import 'logs_screen.dart';
import 'species_codex.dart';
import 'tree_screen.dart';

/// 阶段 6 实测：全屏 cytoplasm shader 在本机把真实主界面从 15.7ms 推到 19.1ms，
/// 超过 U4 的 16ms 判据。按 §3 P5「shader 仅 expanded 且性能足时开启」，
/// 默认关闭；`--dart-define=SHADER_BG=1` 可在性能更足的设备上显式启用。
const bool kShaderBackdropEnabled = String.fromEnvironment('SHADER_BG') == '1';

class SimScreen extends StatefulWidget {
  /// v1.11：时间倍速档位（0.5× / 1× / 2× / 5× / 10×），公开供测试核对。
  static const List<double> kTimeScales = <double>[0.5, 1.0, 2.0, 5.0, 10.0];

  const SimScreen({
    super.key,
    required this.content,
    required this.tokens,
    required this.engine,
    this.store,
    this.offline,
    this.recoveredMessage,
    this.rootStore,
    this.activeSlot = 1,
    this.onViewportSample,
    this.autoOpenSettings = false,
    this.onLocaleChanged,
  });

  final ContentBundle content;
  final Tokens tokens;
  final GameEngine engine;
  final SaveStore? store;
  final OfflineReport? offline;
  final String? recoveredMessage;

  /// v1.11：存档槽位管理（根目录 store + 当前槽号）。
  final SaveStore? rootStore;
  final int activeSlot;

  /// 取证用：每帧回传图元的归一化坐标与缩放倍率（生产路径为 null）。
  final void Function(List<Offset> positions, List<String> ids, double scale)?
  onViewportSample;

  /// 取证专用：启动后自动打开设置面板（`SHOT_SCREEN=settings`），
  /// 生产路径恒为 false。用来证明桌面断点下存档入口真的可见可点。
  final bool autoOpenSettings;

  /// 语言切换回调：由 App 层重载文案包与内容包并整树重建。
  final ValueChanged<String>? onLocaleChanged;

  /// 取证专用：启动后自动进入物种详情屏（`SHOT_SCREEN=species`）。
  /// 空串 = 用视口里第一个图元；指定 id 则打开该物种。生产路径恒为 null。

  @override
  State<SimScreen> createState() => _SimScreenState();
}

/// 视口里的一个图元实例。
class _Critter {
  _Critter({
    required this.id,
    required this.visual,
    required this.x,
    required this.y,
    this.home = const Offset(0.5, 0.5),
    this.cellW = 1.0,
    this.cellH = 1.0,
    required this.phase,
    required this.speed,
    this.owned = true,
  });

  final String id;
  final PortraitVisual visual;
  double x;
  double y;

  /// v1.13.8：这个格子里的物种**是否已经拥有**。
  ///
  /// 用户要求「谱系有什么内容条目，你就全部显示出来」—— 于是培养皿里除了
  /// 已拥有的物种，还会摆上本时代尚未拥有（但已可见）的物种，画成半透明的
  /// 「空位」，让玩家一眼看到本时代还有多少没养过。空位不可拖、不参战，
  /// 点它只打开物种档案。
  final bool owned;

  /// v1.12：图元所属培养皿格子的中心（归一化坐标）与格子尺寸（归一化）。
  /// 生成/漂移/拖拽/绘制/命中共用，保证图元永远被自己格子罩住。
  final Offset home;
  final double cellW;
  final double cellH;
  final double phase;
  final double speed;

  /// 收到信号后的余辉（1 → 0 衰减）。绘制时表现为外圈亮一下。
  double glow = 0;

  /// v1.13 玩家拖拽造成的位移（归一化，相对 [home]）。
  ///
  /// 之前拖拽直接改 [x]/[y]，但每帧呼吸都会用 `home ± wobble` 重算，
  /// 结果松手一瞬间就被拽回格心 —— 拖了等于没拖。把拖拽位移单独存下来，
  /// 呼吸时叠加在它上面，位置才留得住。
  Offset dragOffset = Offset.zero;

  /// 出芽周期相位：每个个体错开，避免整屏同时冒泡。
  late final double budPhase = (phase * 3.7) % 6.0;
}

/// 一条细胞间信号：从 [from] 飞到 [to]，历时 [_kSignalLife] 秒。
///
/// 存的是**对象引用**而不是坐标：飞行这 1.1 秒里两个细胞还在漂移，
/// 每帧按当前位置重算轨迹，信号才会"跟着细胞走"而不是指向残影。
class _Signal {
  _Signal(this.from, this.to, this.start, this.crossLine);

  final _Critter from;
  final _Critter to;
  final double start;

  /// true = 跨货币线（生命 ↔ 符号）之间的信号，画成双色。
  final bool crossLine;
}

const double _kSignalLife = 1.1;

/// 两条信号之间的最小间隔（秒）。太密会变成满屏乱线，看不出"谁对谁说话"。
const double _kSignalInterval = 0.55;

class _Ripple {
  _Ripple(this.at, this.start);
  final Offset at;
  final double start;
}

class _FloatText {
  _FloatText(this.at, this.text, this.color, this.start);
  final Offset at;
  final String text;
  final Color color;
  final double start;
}

/// 图元在视口里的实际绘制框。
///
/// [_ViewportPainter] 的绘制与命中判定共用这一份 —— 否则判定框会与看到的
/// 图形错位（悬停高亮出现在别的图元上）。
/// v1.12 培养皿网格区域（归一化）：生成与绘制共用，保证格子线与图元落点一致。
const double _dishX0 = 0.04;
const double _dishY0 = 0.06;
const double _dishSpanX = 0.92;
const double _dishSpanY = 0.88;

/// 培养皿单格的世界尺寸（逻辑像素，@zoom 1）。
///
/// v1.13.4：格子尺寸**不再随物种数缩小、也不分页**。用户要求「格子可以比
/// 物种大、可以铺满整个界面也没关系，玩家可以缩小界面」。
/// v1.13.8（用户 2026-12-03）：**再放大一倍**（230 → 460），「起码还要大两倍，
/// 这样方便运动」—— 格子大了，拖图元、看剪影、点选都更从容；代价是整块培养皿
/// 更大，靠缩放/拖拽浏览。
const double _kDishCellPx = 460;

/// 单格的宽高比（宽 : 高）。>1 = 格子偏横向，鱼/恐龙这类横向剪影更舒展。
const double _dishCellAspect = 1.2;

/// 图元在自己格子里的最大偏移（相对格子尺寸）。>0 保证「不聚在格心」，
/// 也不会越过格子边界（生成后仍会被 [_clampToCell] 兜住）。
const double _kDishJitter = 0.26;

/// 培养皿布局：格子数、单格归一化尺寸、左上角原点（归一化）。
///
/// v1.13.2：从「只算 cols/rows」改为一份完整布局，因为格子可能被撑大到
/// 超出视口（见 [_kDishMinCell]），此时格子的原点不再固定是 [_dishX0]，
/// 而要按「以视口中心为中心」重新定位。生成、格线绘制、钳制三处共用。
class _DishLayout {
  const _DishLayout({
    required this.cols,
    required this.rows,
    required this.cellW,
    required this.cellH,
    required this.x0,
    required this.y0,
  });

  final int cols;
  final int rows;
  final double cellW;
  final double cellH;
  final double x0;
  final double y0;

  /// 整块培养皿的归一化尺寸（可能大于 1 = 超出视口，需要缩放/拖拽查看）。
  double get spanW => cols * cellW;
  double get spanH => rows * cellH;

  /// 视口尺寸未知时的兜底：一物种一格，占满 92%×88% 的视口。
  static const _DishLayout fallback = _DishLayout(
    cols: 1,
    rows: 1,
    cellW: _dishSpanX,
    cellH: _dishSpanY,
    x0: _dishX0,
    y0: _dishY0,
  );
}

/// v1.12：图元尺寸由所属格子决定 —— 不超过格子的 62%，保证格子明显大于
/// 物种、四周留白充足（用户 2026-12-02「格子可以比物种大」）。
/// 生成/绘制/命中三处共用这一份，避免错位。
double _critterBase(_Critter c, Size size) {
  final double cellPx = math.min(c.cellW * size.width, c.cellH * size.height);
  return (cellPx * 0.62).clamp(18.0, 260.0);
}

Rect _critterBoxOf(_Critter c, Size size) {
  final double base = _critterBase(c, size);
  final double half = base / 2 + 2;
  // 中心钳制在自己格子内，绝不越界占用别的产物空间。
  final double minX = (c.home.dx - c.cellW / 2) * size.width + half;
  final double maxX = (c.home.dx + c.cellW / 2) * size.width - half;
  final double minY = (c.home.dy - c.cellH / 2) * size.height + half;
  final double maxY = (c.home.dy + c.cellH / 2) * size.height - half;
  final Offset center = Offset(
    (c.x * size.width).clamp(minX, maxX > minX ? maxX : minX),
    (c.y * size.height).clamp(minY, maxY > minY ? maxY : minY),
  );
  return Rect.fromCenter(center: center, width: base, height: base);
}

class _SimScreenState extends State<SimScreen>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  GameEngine get _engine => widget.engine;
  Tokens get t => widget.tokens;

  late final AnimationController _clock;
  final List<_Critter> _critters = <_Critter>[];
  final List<_Ripple> _ripples = <_Ripple>[];
  final List<_FloatText> _floats = <_FloatText>[];

  /// 正在飞行的细胞间信号（最多同时几条，见 [_spawnSignal]）。
  final List<_Signal> _signals = <_Signal>[];

  /// 上次发信号的时刻。初值 0（而不是负数）：开局先让画面安静 0.55 秒，
  /// 否则第一帧就有一条线窜出来，像 bug 而不像行为。
  double _lastSignalAt = 0;
  int _signalCursor = 0;

  double _time = 0;
  double _lastTickSeconds = 0;
  String? _selectedId;

  /// v1.11：时间倍速（0.5× / 1× / 2× / 5× / 10×）。
  /// 只作用于实时 dt（产出 + 动画同步加速），不影响离线结算与内容数值尺子。
  double _timeScale = 1.0;

  /// 构成视图：被点选的图元 id（`g.xxx#0`）与下钻路径（构成节点 id 列表）。
  /// 为空表示不展开 —— 玩家不点就看不到内部结构（用户诉求 2）。

  /// 最近获得的物种签名。解锁/购买新物种后必须重建视口，
  /// 否则「解锁了不同物种，首页依旧没变化」（用户诉求 1）。
  String _recentSignature = '';
  int _spawnedEra = -1;

  /// 上次生成图元时的**列数**。列数是离散量（2–5），只有真正换断点才变；
  /// 用它判断要不要重排，而不是拿像素尺寸比较 —— 像素尺寸在安卓上会抖动。
  int _spawnedCols = -1;

  /// 培养皿当前页（0 起）。物种一页放不下时分页，格子因此保持大尺寸。
  int _lastSaveMs = 0;
  int _lastStuckCheckMs = 0;

  /// 视口的相机：缩放倍率与平移量（屏幕像素）。
  ///
  /// §UI 规格 §7 要求「expanded 拖拽平移 + 滚轮缩放；compact 双指缩放」，
  /// 此前一直没有实现（视口只有 onTapUp 收割），表现为"细胞拖不动、滚不动"。
  double _viewScale = 1.0;
  Offset _viewPan = Offset.zero;

  /// 最小缩放：v1.11 0.55 → v1.13.4 0.18 → v1.13.5 **0.06**。
  /// 后期 60+ 物种时培养皿是视口的 6–8 倍，18% 仍看不到全貌（用户反馈「主界面
  /// 只显示一部分已解锁内容」）。0.06 保证再大的培养皿也能缩到一屏里。
  static const double _minScale = 0.06;

  /// 玩家是否手动改过相机（缩放/平移）。为 false 时，视口尺寸变化会重新
  /// 自动适配一次；手动调过就不再打扰他。
  bool _userZoomed = false;

  /// 上次做自动适配时的视口尺寸，用来判断「首帧拿到真实尺寸 / 窗口尺寸变了」。
  Size _fitForSize = Size.zero;

  /// 最大缩放。v1.3 从 3.2 提到 8.0：用户要「放大看清细胞内部结构」
  /// （细胞膜 → 细胞质 → 细胞核/线粒体）。3.2 时单个细胞最多约 384px，
  /// 细胞器仍挤成一团；8.0 时近景细胞能占满整个视口，内部结构清晰可辨。
  static const double _maxScale = 8.0;

  /// 手势起始时的相机状态，用于把「相对变化」换算成绝对位置。
  double _gestureStartScale = 1.0;
  Offset _gestureStartPan = Offset.zero;
  Offset _gestureStartFocal = Offset.zero;

  /// 右侧生成器列表宽度（expanded 断点）。拖动竖向分割条改这个值。
  ///
  /// v1.1 布局互换：列表原本在视口下方（高 220dp，167 个生成器要滚很久），
  /// 详情在右侧；现在两者调换 —— 长列表放右侧纵向滚动，详情压成底部横条。
  double _listWidth = 400;
  int _guideStep = 2;
  LogBook _book = LogBook.empty();

  /// 当前布局宽度（dp）。图元容量按它算；initState 里还没有 MediaQuery，所以先给默认值。
  double _layoutWidth = 1280;
  final GlobalKey _viewportKey = GlobalKey();

  /// 悬停中的图元 id（格式 `g.seep#0`）。F4：桌面悬停要给可视反馈。
  String? _hoveredCritterId;

  /// 连击条的失效时刻：`_time` 超过它就藏起来（引擎那边的连击也同时归零）。
  double _comboUntil = 0;

  /// 当前是否有浮层打开（设置面板 / 详情 / 奇点 / 离线结算）。F10 的 Esc 依赖它。
  bool _overlayOpen = false;

  /// F5：连续多少秒「既没有可负担的购买、也没有可解锁的节点」。
  /// 满 60 秒时在顶部提示条给出下一步建议。
  int _stuckSeconds = 0;

  /// F5：卡住时的提示文案（为空表示未卡住）。
  String? _stuckHint;

  bool get _reduced => _engine.save.reducedMotion;
  bool get _cb => _engine.save.colorBlindMode;

  /// 图元在视口里的实际绘制框。与 [_ViewportPainter] 的绘制保持一致，
  /// 否则命中判定会与看到的图形错位。
  static Rect _critterBox(_Critter c, Size size) => _critterBoxOf(c, size);

  /// 命中测试：返回被指针覆盖的图元 id（取最近的一个）。
  ///
  /// 传入的是**屏幕坐标**，这里先反解相机（`(local - pan) / scale`）——
  /// 否则一缩放，判定框就会和看到的图元错位。
  String? _hitCritter(Offset local, Size size) {
    final Offset world = (local - _viewPan) / _viewScale;
    String? best;
    double bestDist = double.infinity;
    for (final _Critter c in _critters) {
      // 触摸热区不得小于 44dp（§UI 规格 §7），所以判定范围要放大
      final Rect box = _critterBox(c, size).inflate(22 / _viewScale);
      if (!box.contains(world)) continue;
      final double d = (box.center - world).distance;
      if (d < bestDist) {
        bestDist = d;
        best = c.id;
      }
    }
    return best;
  }

  // ------------------------------------------------------------------ 相机

  /// 把平移量夹回「至少还看得见画面」的范围。
  ///
  /// v1.13.4：平移的**中性值**不是 0 —— 画布是 `translate(pan); scale(s)`，
  /// 缩放以左上角为锚，所以「世界中心对准屏幕中心」对应
  /// `pan = (1 - s) × size / 2`。之前按 0 夹取，一旦 s<1 培养皿就被整体推到
  /// 左上角（自动适配后最左一列被切掉一半，就是这个原因）。
  /// 允许范围 = 中性值 ± 内容溢出量的一半；内容是「培养皿」与「视口×缩放」取大者。
  Offset _clampPan(Offset pan, Size size) {
    final _DishLayout dish = _dishLayout();
    final double s = _viewScale;
    final double cx = size.width * (1 - s) / 2;
    final double cy = size.height * (1 - s) / 2;
    final double contentW = math.max(1.0, dish.spanW) * size.width * s;
    final double contentH = math.max(1.0, dish.spanH) * size.height * s;
    final double slackX = math.max(0.0, (contentW - size.width) / 2);
    final double slackY = math.max(0.0, (contentH - size.height) / 2);
    return Offset(
      pan.dx.clamp(cx - slackX, cx + slackX),
      pan.dy.clamp(cy - slackY, cy + slackY),
    );
  }

  Size _viewportSize() {
    final RenderBox? box =
        _viewportKey.currentContext?.findRenderObject() as RenderBox?;
    return box?.size ?? Size.zero;
  }

  /// 全局坐标 → 视口本地坐标（滚轮缩放要用指针位置当锚点）。
  Offset _toLocal(Offset global) {
    final RenderBox? box =
        _viewportKey.currentContext?.findRenderObject() as RenderBox?;
    return box?.globalToLocal(global) ?? global;
  }

  /// 以某个屏幕点为锚点缩放：锚点下的世界坐标在缩放前后保持不动。
  void _zoomAt(Offset focal, double factor) {
    final Size size = _viewportSize();
    if (size.isEmpty) return;
    final double next = (_viewScale * factor).clamp(_minScale, _maxScale);
    if (next == _viewScale) return;
    final Offset worldFocal = (focal - _viewPan) / _viewScale;
    setState(() {
      _userZoomed = true;
      _viewScale = next;
      _viewPan = _clampPan(focal - worldFocal * next, size);
    });
  }

  /// 复位 = **回到「看得全」的适配视图**（不是死板的 100%）。
  ///
  /// 后期培养皿有 6–8 屏大，复位到 100% 等于把玩家扔回一小块角落；而「复位」
  /// 按钮只有在相机不是默认位时才出现，所以这里的语义就是「让我重新看全」。
  void _resetView() {
    setState(() {
      _userZoomed = false;
      _fitDish(_viewportSize(), force: true);
    });
  }

  /// 把整块培养皿缩放到视口内（居中）。`force=false` 时只在需要缩小时生效。
  void _fitDish(Size size, {bool force = false}) {
    if (size.isEmpty) return;
    final _DishLayout dish = _dishLayout();
    final double maxSpan = math.max(dish.spanW, dish.spanH);
    if (maxSpan <= 1.0 && !force) return;
    // 留 6% 边距，避免最外一圈格线贴着视口边。
    final double fit = maxSpan <= 1.0
        ? 1.0
        : (0.94 / maxSpan).clamp(_minScale, 1.0);
    _viewScale = force || fit < _viewScale ? fit : _viewScale;
    // 缩放以左上角为锚：(1 - s)·size/2 才是「把世界中心放回屏幕中心」。
    _viewPan = Offset(
      size.width * (1 - _viewScale) / 2,
      size.height * (1 - _viewScale) / 2,
    );
    _fitForSize = size;
  }

  /// v1.11：把相机聚焦到某个图元（按 id），让它落在视口中心并放大。
  /// 用于「聚焦当前产物」与「搜索聚焦」。找不到时返回 false。
  bool _focusCritter(String id) {
    final Size size = _viewportSize();
    if (size.isEmpty) return false;
    _Critter? target;
    for (final _Critter c in _critters) {
      if (c.id == id || c.id.startsWith('$id#')) {
        target = c;
        break;
      }
    }
    if (target == null) return false;
    final Offset world = Offset(
      target.x.clamp(0.02, 0.98) * size.width,
      target.y.clamp(0.08, 0.94) * size.height,
    );
    setState(() {
      _userZoomed = true;
      _viewScale = 3.0;
      // 画布变换是 translate(pan) → scale(s)，即 screen = pan + world·s。
      // v1.13.5 修：原来是 `world - center/s`，量纲都不对，聚焦后目标根本没
      // 落在正中（用户第 4 条「聚焦怎么弄都只到社会昆虫」的现象之一）。
      _viewPan = size.center(Offset.zero) - world * _viewScale;
    });
    return true;
  }

  /// 模糊搜索：按名称或 id 子串匹配最近获得的物种（大小写不敏感）。
  /// 模糊搜索（用户第 2 条）：前缀 > 子串 > 按序散字，前缀命中排前面。
  /// 除了「囊泡」「g.seep」这类连续输入，也容许「囊」跳字命中「脂质囊泡」，
  /// 手快打错顺序时仍能搜到。
  List<Generator> _searchGenerators(String query) {
    final String q = query.trim().toLowerCase();
    if (q.isEmpty) return <Generator>[];
    final List<(int, Generator)> hits = <(int, Generator)>[];
    for (final Generator g in _recentGenerators(167)) {
      final String name = g.name.toLowerCase();
      final String id = g.id.toLowerCase();
      final int score;
      if (name.startsWith(q) || id.startsWith(q)) {
        score = 0;
      } else if (name.contains(q) || id.contains(q)) {
        score = 1;
      } else if (_fuzzyContains(name, q) || _fuzzyContains(id, q)) {
        score = 2;
      } else {
        continue;
      }
      hits.add((score, g));
    }
    hits.sort(((int, Generator) a, (int, Generator) b) => a.$1 - b.$1);
    return <Generator>[for (final (int, Generator) h in hits) h.$2];
  }

  bool _fuzzyContains(String hay, String needle) {
    int i = 0;
    for (int k = 0; k < hay.length && i < needle.length; k++) {
      if (hay[k] == needle[i]) i++;
    }
    return i == needle.length;
  }

  /// v1.10 图元拖拽：按下命中某个生物时拖它本体，否则平移/缩放相机。
  /// 与收割（tap）、相机（pan）共用一套手势，靠「是否命中图元 + 是否真的移动」区分。
  String? _draggedCritterId;
  Offset _dragCritterStartLocal = Offset.zero;
  double _dragCritterStartX = 0;
  double _dragCritterStartY = 0;
  bool _didDragCritter = false;

  void _onViewScaleStart(ScaleStartDetails d) {
    _gestureStartScale = _viewScale;
    _gestureStartPan = _viewPan;
    _gestureStartFocal = d.localFocalPoint;
    _didDragCritter = false;

    // 单指按下图元 → 拖它本体；双指（d.pointerCount>1）始终走相机缩放。
    final Size size = _viewportSize();
    if (d.pointerCount < 2 && !size.isEmpty) {
      final String? hit = _hitCritter(d.localFocalPoint, size);
      if (hit != null) {
        for (final _Critter c in _critters) {
          if (c.id == hit) {
            // v1.13.8：本时代还没拥有的「空位」不参与拖拽（拖它没有意义），
            // 但按下仍然可以走点击 → 打开物种档案。
            if (!c.owned) return;
            _draggedCritterId = hit;
            _dragCritterStartLocal = d.localFocalPoint;
            _dragCritterStartX = c.x;
            _dragCritterStartY = c.y;
            return;
          }
        }
      }
    }
    _draggedCritterId = null;
  }

  void _onViewScaleUpdate(ScaleUpdateDetails d) {
    final Size size = _viewportSize();
    if (size.isEmpty) return;

    // 拖图元本体：屏幕位移 → 世界位移（除以缩放）→ 归一化坐标。
    if (_draggedCritterId != null) {
      final Offset delta = d.localFocalPoint - _dragCritterStartLocal;
      if (delta.distance > 6) _didDragCritter = true;
      final double dx = delta.dx / (_viewScale * size.width);
      final double dy = delta.dy / (_viewScale * size.height);
      setState(() {
        for (final _Critter c in _critters) {
          if (c.id == _draggedCritterId) {
            // v1.12：拖也只能在自己格子内移动，不越界、不挤到别的产物。
            // v1.13：记录的是相对格心的位移（dragOffset），呼吸时叠加上去，
            // 松手后不会被下一帧的呼吸重算拽回格心。
            final Offset target = Offset(
              _dragCritterStartX + dx,
              _dragCritterStartY + dy,
            );
            final Offset clamped = _clampToCell(c, target, size);
            c.dragOffset = clamped - c.home;
            c.x = clamped.dx;
            c.y = clamped.dy;
            break;
          }
        }
      });
      return;
    }

    // 单指 = 平移（scale 恒为 1）；双指 = 缩放 + 平移，锚点跟着两指中点走
    final double next = (_gestureStartScale * d.scale).clamp(
      _minScale,
      _maxScale,
    );
    final Offset worldFocal =
        (_gestureStartFocal - _gestureStartPan) / _gestureStartScale;
    setState(() {
      // v1.13.8：只有**真的**改变了缩放或平移才算「玩家手动调过相机」。
      // 之前无条件置 true，于是随便点一下（ScaleGestureRecognizer 也会走这里）
      // 就把自动适配永久关掉 —— 买完东西盘子越来越大有半个在屏幕外。
      if ((next - _viewScale).abs() > 1e-3 ||
          (d.localFocalPoint - worldFocal * next - _viewPan).distance > 2) {
        _userZoomed = true;
      }
      _viewScale = next;
      _viewPan = _clampPan(d.localFocalPoint - worldFocal * next, size);
    });
  }

  void _onViewScaleEnd(ScaleEndDetails d) {
    _draggedCritterId = null;
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _selectedId = widget.content.generators.isNotEmpty
        ? widget.content.generators.first.id
        : null;
    _spawnCritters();
    _clock = AnimationController(vsync: this, duration: const Duration(days: 1))
      ..addListener(_onFrame)
      ..repeat();

    if (widget.autoOpenSettings) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _openSettings();
      });
    }

    _guideStep = _engine.save.onboardingDone ? 2 : 0;

    // 暴击音效预热 + 背景音乐：放在首帧之后，别拖慢冷启动。
    // v1.13.10：按当前时代选曲（曲库 10 首，见 lib/audio/bgm.dart）。
    if (_engine.save.soundEnabled) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        Sfx.warmUp();
        Bgm.syncToEra(_engine.save.eraIndex, enabled: true);
      });
    }

    // 观测日志：一次读完，40 条量级，不需要懒加载
    LogBook.load().then((LogBook book) {
      if (mounted) setState(() => _book = book);
    });

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (widget.recoveredMessage != null) {
        _toast(widget.recoveredMessage!, t.warning);
      }
      final OfflineReport? off = widget.offline;
      if (off != null) _showOffline(off);
    });
  }

  @override
  void dispose() {
    _saveNow();
    WidgetsBinding.instance.removeObserver(this);
    _clock.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) {
      _saveNow();
      Bgm.pause();
    } else if (_engine.save.soundEnabled) {
      Bgm.syncToEra(_engine.save.eraIndex, enabled: true);
    }
  }

  void _saveNow() {
    final SaveStore? store = _activeStore;
    if (store == null) return;
    _engine.stampNow(DateTime.now().millisecondsSinceEpoch);
    store.save(_engine.save);
    _lastSaveMs = DateTime.now().millisecondsSinceEpoch;
  }

  // ------------------------------------------------------------------ 主循环

  void _onFrame() {
    final Duration? elapsed = _clock.lastElapsedDuration;
    if (elapsed == null) return;
    final double seconds = elapsed.inMicroseconds / 1e6;
    // 视觉时间用未截断的真实增量（上限 2 秒防熄屏恢复时跳变）；
    // 产出用截断到 0.25 秒的 dt，避免一次大跳把余额冲爆。
    final double rawDt = (seconds - _lastTickSeconds).clamp(0.0, 2.0);
    final double dt = rawDt.clamp(0.0, 0.25);
    _lastTickSeconds = seconds;
    // v1.13：这里必须累加**增量** dt，不能累加 AnimationController 的绝对
    // elapsed。原先写 `_time += seconds`，_time 会按 t²/2 增长（跑 60 秒
    // _time≈1800），所有 sin(_time*speed) 的角速度随运行时间线性飙升，
    // 表现为「每个物种都在疯狂抖动」——这正是用户第 12 条的根因。
    _time += rawDt;

    _engine.tick(dt * _timeScale);

    if (!_reduced) {
      // v1.13：图元在自己的格子里缓慢呼吸。振幅压到格子的 5%/3.5%，
      // 速度 0.18–0.42 rad/s（周期 15–35 秒），肉眼是"浮动"而不是"抖动"；
      // 第二个谐波只做轻微形变，避免两个轴同相位变成整体平移。
      for (final _Critter c in _critters) {
        final double wobble = math.sin(_time * c.speed + c.phase);
        final Offset base = c.home + c.dragOffset;
        final double nx = base.dx + wobble * c.cellW * 0.05;
        final double ny =
            base.dy +
            math.cos(_time * c.speed * 0.73 + c.phase * 1.7) * c.cellH * 0.035;
        final Offset clamped = _clampToCell(c, Offset(nx, ny), _viewportSize());
        c.x = clamped.dx;
        c.y = clamped.dy;
      }
    }

    widget.onViewportSample?.call(
      <Offset>[for (final _Critter c in _critters) Offset(c.x, c.y)],
      <String>[for (final _Critter c in _critters) c.id],
      _viewScale,
    );

    // 时代推进或「最近获得的物种集合」变化都要重建视口：
    // 只按 era 重建时，玩家买了新物种首页也不会变（用户诉求 1）。
    if (_engine.save.eraIndex != _spawnedEra ||
        _computeRecentSignature() != _recentSignature) {
      _spawnedEra = _engine.save.eraIndex;
      _spawnCritters();
    } else if (_dishLayout().cols != _spawnedCols) {
      // 首帧拿到真实宽高 / 断点切换后列数变了才重排。**不要**用
      // `_viewportSize() != 上次尺寸` 判断：安卓上视口尺寸会在小数位上
      // 反复变化，那样会每帧重建图元，整屏抖个不停（v1.13.3 真缺陷）。
      _spawnCritters();
    } else {
      // v1.13.5：视口尺寸变了（首帧拿到真实宽高 / 窗口缩放 / 横竖屏切换）时
      // 补一次自动适配。首帧 spawn 时视口还是 0，用的是经验尺寸，适配必然算错，
      // 结果是后期 60+ 物种的培养皿停在 18% 还被切掉一半（用户第 3 条）。
      // 尺寸要「实质变化」才触发，避免小数位抖动导致每帧重算相机。
      final Size vp = _viewportSize();
      if (!vp.isEmpty &&
          ((vp.width - _fitForSize.width).abs() > 2 ||
              (vp.height - _fitForSize.height).abs() > 2)) {
        if (!_userZoomed) {
          _fitDish(vp);
        } else {
          _fitForSize = vp;
        }
      }
    }

    _ripples.removeWhere((_Ripple r) => _time - r.start > 0.4);
    _floats.removeWhere((_FloatText f) => _time - f.start > 0.6);

    // 自动存档：1s 一次。
    // 原为 5s：U5 的离线对账脚本用 6s 两拍读存档算速率，5s 写入间隔会让首拍
    // 读到最长 5s 前的旧值，6s 窗口实际覆盖 6–11s 的产出，速率被高估约 1.75×，
    // 导致 T4「离线收益 ≥ 速率×离场×0.85」偶发误判 FAIL。改成 1s 后采样误差
    // 上界约 1.17× < 1/0.85，对账稳定；同时强杀丢档窗口从 5s 缩到 1s。
    final int now = DateTime.now().millisecondsSinceEpoch;
    if (now - _lastSaveMs > 1000) _saveNow();

    // F5 是 60 秒窗口，没必要每帧扫 167 个生成器 + 437 个节点。
    // 1 秒一次足够，且省掉热路径上一笔固定开销。
    if (now - _lastStuckCheckMs >= 1000) {
      _lastStuckCheckMs = now;
      _checkStuck();
    }

    _updateCellBehavior(dt);

    setState(() {});
  }

  /// 细胞之间的行为层（v1.1）。
  ///
  /// 三件事，全部是**表现层**，不改任何数值：
  ///   1. 信号脉冲：每隔 [_kSignalInterval] 秒，由一个细胞向最近邻发一条信号；
  ///   2. 接收反应：到达时接收方 `glow` 拉高，随后 0.6 秒衰减（外圈亮一下）；
  ///   3. 出芽：每个个体按自己的周期，在身侧鼓出一个小圆再缩回（纯视觉）。
  ///
  /// 减弱动效（`_reduced`）下整层关闭 —— 无障碍设置优先于表现。
  void _updateCellBehavior(double dt) {
    if (_reduced) {
      if (_signals.isNotEmpty) _signals.clear();
      return;
    }
    if (_critters.length >= 2 && _time - _lastSignalAt >= _kSignalInterval) {
      _lastSignalAt = _time;
      _spawnSignal();
    }
    // 到达即"打动"：飞行结束前 0.15s 给接收方拉高余辉，读作被激活
    for (final _Signal s in _signals) {
      final double p = (_time - s.start) / _kSignalLife;
      if (p > 0.85 && s.to.glow < 0.55) s.to.glow = 1.0;
    }
    _signals.removeWhere((_Signal s) => _time - s.start > _kSignalLife);
    for (final _Critter c in _critters) {
      if (c.glow > 0) c.glow = (c.glow - dt * 1.7).clamp(0.0, 1.0);
    }
  }

  /// 轮转发信者（保证每个细胞都有机会"说话"），接收者取最近的邻居。
  ///
  /// 只在距离 < 0.42（归一化）时发：隔得太远的两个细胞"喊话"不像信号，
  /// 像一条横穿屏幕的线，反而破坏景深。
  void _spawnSignal() {
    if (_signals.length >= 6) return;
    final int n = _critters.length;
    for (int k = 0; k < n; k++) {
      final _Critter from = _critters[(_signalCursor + k) % n];
      _Critter? best;
      double bestD = double.infinity;
      for (final _Critter other in _critters) {
        if (identical(other, from)) continue;
        final double dx = other.x - from.x;
        final double dy = other.y - from.y;
        final double d = math.sqrt(dx * dx + dy * dy);
        if (d < bestD) {
          bestD = d;
          best = other;
        }
      }
      // v1.12：图元一物种一格后彼此拉开，阈值 0.42→0.62 让相邻的格仍能交换信号。
      if (best == null || bestD > 0.62) continue;
      _signalCursor = (_signalCursor + k + 1) % n;
      final ContentLine? a = widget.content
          .generator(from.id.split('#').first)
          ?.line;
      final ContentLine? b = widget.content
          .generator(best.id.split('#').first)
          ?.line;
      _signals.add(_Signal(from, best, _time, a != b));
      return;
    }
  }

  /// F5：卡住检测。
  ///
  /// 判定：「连续 60 秒内既没有任何可负担的购买，也没有可解锁的节点」。
  /// 提示必须指向具体动作，不写「继续努力」这类空话。
  void _checkStuck() {
    // 有可负担的购买 → 不算卡住
    bool canBuy = false;
    for (final Generator g in widget.content.generators) {
      if (g.era > _engine.save.eraIndex) continue;
      if (_engine.balanceOf(g.line) >= _engine.generatorPrice(g, 1)) {
        canBuy = true;
        break;
      }
    }

    // 有可解锁的节点 → 不算卡住
    bool canUnlock = false;
    for (final Node n in widget.content.nodes) {
      if (n.era > _engine.save.eraIndex) continue;
      if (_engine.canUnlockNode(n) && _engine.balanceOf(n.line) >= n.cost) {
        canUnlock = true;
        break;
      }
    }

    if (canBuy || canUnlock) {
      _stuckSeconds = 0;
      if (_stuckHint != null) {
        setState(() => _stuckHint = null);
      }
      return;
    }

    _stuckSeconds++;
    if (_stuckSeconds < 60) return;

    final String? hint = _stuckAdvice();
    if (hint != _stuckHint) setState(() => _stuckHint = hint);
  }

  /// F5：给出下一步建议。指向具体动作，不写空话。
  String? _stuckAdvice() {
    // 找到最接近买得起的生成器，告诉玩家差多少、多久后能买。
    Generator? best;
    double bestGap = double.infinity;
    for (final Generator g in widget.content.generators) {
      if (g.era > _engine.save.eraIndex) continue;
      final double gap =
          _engine.generatorPrice(g, 1) - _engine.balanceOf(g.line);
      if (gap < bestGap) {
        bestGap = gap;
        best = g;
      }
    }
    if (best == null) return null;
    final double rate = _engine.rateOf(best.line);
    if (rate <= 0) {
      return '${tr('还差 ')}${formatNumber(bestGap)}${tr('，但当前产出速率为 0：')}'
          '${tr('先点击视野收割原生质。')}';
    }
    final String eta = formatDuration(bestGap / rate);
    return '${tr('还差 ')}${formatNumber(bestGap)}${tr(' 才能买「')}${best.name}${tr('」；')}'
        '${tr('按当前速率约 ')}$eta${tr(' 后可购买。')}';
  }

  /// 「最近增加的物质」= 存档里最近购买/解锁的物种（按 generatorCounts 的
  /// 插入顺序，最后出现的排最前），不足 [cap] 时再用当前时代已开放的物种补齐。
  /// 这样一解锁新物种，视口立刻出现它的肖像，而不是永远停在开局那几个。
  List<Generator> _recentGenerators(int cap) {
    final List<Generator> all = widget.content.generators
        .where((Generator g) => g.era <= _engine.save.eraIndex)
        .toList();
    final Map<String, Generator> byId = <String, Generator>{
      for (final Generator g in all) g.id: g,
    };
    final List<Generator> recent = <Generator>[];
    // Dart Map 保持插入顺序；存档 fromJson 也按 JSON 顺序还原。
    for (final String id
        in _engine.save.generatorCounts.keys.toList().reversed) {
      final Generator? g = byId[id];
      if (g == null || recent.contains(g)) continue;
      recent.add(g);
      if (recent.length >= cap) break;
    }
    if (recent.length >= cap) return recent;
    for (final Generator g in all) {
      if (recent.contains(g)) continue;
      recent.add(g);
      if (recent.length >= cap) break;
    }
    return recent;
  }

  String _computeRecentSignature() =>
      _engine.save.generatorCounts.keys.join(',');

  /// 已解锁（买过至少一个）的物种**全表**，按购买顺序倒序（最近买的排最前）。
  ///
  /// v1.13.3：**一个都没有时返回空表**。此前为了「开局视口不空」拿当前时代
  /// 的物种兜底，结果新存档一进主界面就有 6 个没买过的物种在培养皿里游
  /// （用户 2026-12-02 反馈「一开始主页面就存在了生物物种，应该什么都没有」）。
  /// 空培养皿 + 引导条（点视野收割）才是正确的开局状态。
  List<Generator> _allSpecies() {
    final Map<String, Generator> byId = <String, Generator>{
      for (final Generator g in widget.content.generators) g.id: g,
    };
    final List<Generator> owned = <Generator>[];
    for (final String id
        in _engine.save.generatorCounts.keys.toList().reversed) {
      final Generator? g = byId[id];
      if (g == null ||
          g.era > _engine.save.eraIndex ||
          _engine.save.countOf(id) <= 0 ||
          owned.contains(g)) {
        continue;
      }
      owned.add(g);
    }
    return owned;
  }

  /// 当前要画在培养皿里的物种 = 已拥有的（所有已到时代）+ 本时代尚未拥有但
  /// 已可见的物种（画成空位）。
  ///
  /// v1.13.8（用户 2026-12-03）：「主界面显示的条目还是没显示全，谱系有什么内容
  /// 条目，你就全部显示出来」。以前只摆「买过的」，玩家看不到本时代还剩哪些没养，
  /// 解锁完节点也觉得「什么都没发生」。现在本时代的全部条目都在盘子里，
  /// 没养的是半透明空位，买下就从空位变成实体。
  List<Generator> _unlockedSpecies() {
    final List<Generator> owned = _allSpecies();
    // 新存档（一个物种都没有）时保持空盘：第一课是「点视野收割」，
    // 先摆一排空位会把引导盖掉。
    if (owned.isEmpty) return owned;
    final Set<String> seen = <String>{for (final Generator g in owned) g.id};
    final List<Generator> all = <Generator>[...owned];
    for (final Generator g in widget.content.generators) {
      if (g.era != _engine.save.eraIndex || seen.contains(g.id)) continue;
      all.add(g);
    }
    return all;
  }

  /// 培养皿布局：单格按固定世界尺寸 [_kDishCellPx] 排，行列按现有物种数与
  /// 视口宽高比算出一个接近正方的方格阵；物种多了整块培养皿就比视口大
  /// （玩家缩小看全），但格子本身永远 230dp，不会随物种数被压小。
  ///
  /// 视口尺寸在首帧前是 0：先按经验宽高比 1.5 排；首帧拿到真实尺寸后
  /// 由 [_onFrame] 触发一次重建（列数变化即重建）。
  _DishLayout _dishLayout() {
    final Size vp = _viewportSize();
    // 行列数必须和**实际摆放的物种数**一致：`_spawnCritters` 摆的是
    // 「已拥有 + 本时代空位」，这里若还按已拥有数算，cols 会偏小，
    // 多出来的空位全叠在最后一格上（v1.13.8 真机实测：1 个物主 + 7 个空位
    // 挤成 cols=1 rows=1，屏幕上只剩一个）。
    final int n = math.max(1, _unlockedSpecies().length);
    final double w = vp.isEmpty ? 900 : vp.width;
    final double h = vp.isEmpty ? 600 : vp.height;
    final double cellPxW = _kDishCellPx;
    final double cellPxH = _kDishCellPx / _dishCellAspect;
    // 列数：让整块培养皿的宽高比接近视口（格子数最省、留白最匀）
    final int cols = math.max(
      1,
      math.sqrt(n * (w / h) * cellPxH / cellPxW).round(),
    );
    final int rows = math.max(1, (n / cols).ceil());
    final double cw = cellPxW / w;
    final double ch = cellPxH / h;
    return _DishLayout(
      cols: cols,
      rows: rows,
      cellW: cw,
      cellH: ch,
      x0: 0.5 - cols * cw / 2,
      y0: 0.5 - rows * ch / 2,
    );
  }

  void _spawnCritters() {
    _critters.clear();
    final math.Random rng = math.Random(7);
    final List<Generator> species = _unlockedSpecies();
    final _DishLayout dish = _dishLayout();
    final int cols = dish.cols;
    final double cellW = dish.cellW;
    final double cellH = dish.cellH;
    // 记录「这一轮是按几列排的」。抖动根因就是拿**像素尺寸**做比较：
    // 安卓上视口尺寸会随系统栏/输入法/断点在小数位上反复变化，
    // 每帧都判定「尺寸变了」→ 每帧重建图元 → 整屏抖。列数是离散量，
    // 只有真正换断点才变（1.13.3 实测修好）。
    _spawnedCols = cols;

    _recentSignature = _computeRecentSignature();
    _spawnedEra = _engine.save.eraIndex;

    // v1.13.4 一次自动适配：整块培养皿比视口大时，先把镜头缩到「看得全」，
    // 否则新买的物种会落在屏幕外、边缘的格子被切成半块（用户截图里的观感）。
    // 只降不升；培养皿本来装得下（≤1）时不缩放，保持格子 100% 的原始大小。
    if (!_userZoomed) _fitDish(_viewportSize());
    for (int gi = 0; gi < species.length; gi++) {
      final Generator g = species[gi];
      // 格子中心 + 确定性抖动：用 id 的哈希做偏移，保证「同一个物种每次
      // 都在同一个位置」，又不会像表格一样排得整整齐齐（用户 2026-12-02
      // 「不要聚在一起，也不要很规整的分布」）。
      final int h1 = seedFromId(g.id);
      final int h2 = seedFromId('${g.id}:y');
      final double jx =
          (((h1 % 1000) / 1000.0) - 0.5) * 2 * _kDishJitter * cellW;
      final double jy =
          (((h2 % 1000) / 1000.0) - 0.5) * 2 * _kDishJitter * cellH;
      final double cx = dish.x0 + ((gi % cols) + 0.5) * cellW + jx;
      final double cy = dish.y0 + ((gi ~/ cols) + 0.5) * cellH + jy;
      _critters.add(
        _Critter(
          id: '${g.id}#0',
          visual: g.visual,
          x: cx,
          y: cy,
          home: Offset(cx, cy),
          cellW: cellW,
          cellH: cellH,
          phase: rng.nextDouble() * math.pi * 2,
          // v1.13：呼吸周期 15–35 秒。原先 0.6–1.5 rad/s（4–10 秒一次）
          // 配上振荡错误的时间基，看起来像抽搐；现在放慢到接近呼吸。
          speed: 0.18 + rng.nextDouble() * 0.24,
          owned: _engine.save.countOf(g.id) > 0,
        ),
      );
    }
  }

  /// 把图元中心钳制在「自己的格子减去半个图元」的范围内。
  ///
  /// v1.13：约束必须与绘制/命中用的 `base` 一致。原先写死 11% 边距，
  /// 但图元本身占到格子的 64%（半宽 32%），于是存下来的位置可能贴着格边，
  /// 绘制时再被 `base/2` 二次钳制 → 拖到边缘会"弹回来"。
  /// 现在一处算清，存什么就画什么。
  Offset _clampToCell(_Critter c, Offset p, Size size) {
    final double halfNx = size.width <= 0
        ? 0
        : (_critterBase(c, size) / 2 + 2) / size.width;
    final double halfNy = size.height <= 0
        ? 0
        : (_critterBase(c, size) / 2 + 2) / size.height;
    final double dx = math.max(0.0, c.cellW / 2 - halfNx);
    final double dy = math.max(0.0, c.cellH / 2 - halfNy);
    return Offset(
      p.dx.clamp(c.home.dx - dx, c.home.dx + dx),
      p.dy.clamp(c.home.dy - dy, c.home.dy + dy),
    );
  }

  // ------------------------------------------------------------------ 交互

  /// 打开浮层（对话框 / 底部抽屉）。F10 的 Esc 靠 [_overlayOpen] 判断是否该关闭。
  Future<T> _showOverlay<T>(Future<T> Function() opener) async {
    _overlayOpen = true;
    try {
      return await opener();
    } finally {
      _overlayOpen = false;
    }
  }

  void _harvest(TapUpDetails d) => _harvestAt(d.localPosition);

  /// 收割核心。位置参数化，便于键盘空格键复用（F10）。
  ///
  /// v1.2 P0：收益改由 `engine.harvest(now)` 计算（连击 + 暴击），
  /// 界面只负责把它演出来 —— 浮字、涟漪、连击条、暴击音。
  void _harvestAt(Offset local) {
    // 拖完图元抬手时不触发收割（v1.10）——手势已被拖拽消费。
    if (_didDragCritter) {
      _didDragCritter = false;
      return;
    }
    // v1.13.7：点在物种上时，除了收割，还要能打开「物种档案」看详细介绍。
    // 先取命中再收割：收割不改图元坐标，取到的 id 仍有效。
    final Size vp = _viewportSize();
    final String? hit = vp.isEmpty ? null : _hitCritter(local, vp);
    final HarvestResult r = _engine.harvest(_time);
    _comboUntil = _time + GameEngine.kComboWindow;
    if (!_reduced) {
      _ripples.add(_Ripple(local, _time));
      // 暴击再加一圈外环，视觉上"打穿了"
      if (r.crit) _ripples.add(_Ripple(local, _time));
    }
    final String text = r.crit
        ? '${tr('暴击 +')}${formatNumber(r.amount)}'
        : '+${formatNumber(r.amount)}';
    _floats.add(
      _FloatText(
        local,
        text,
        r.crit ? t.warning : t.currency(isSymbol: false, colorblind: _cb),
        _time,
      ),
    );
    if (r.crit) Sfx.crit(enabled: _engine.save.soundEnabled);
    if (_guideStep == 0) _finishGuideStep();
    setState(() {});
    if (hit != null) _openCodex(hit.split('#').first);
  }

  /// v1.13.7：打开「物种档案」（只读介绍页）。
  ///
  /// 防连开：快速连点时只保留一层（`_codexOpen`），否则收藏夹式农场会把路由栈
  /// 堆到几十层。数值全部传快照，页面里不碰引擎。
  bool _codexOpen = false;

  void _openCodex(String generatorId) {
    final Generator? g = widget.content.generator(generatorId);
    if (g == null || _codexOpen) return;
    _codexOpen = true;
    final double rate = g.line == ContentLine.symbol
        ? _engine.symbolRatePerSecond
        : _engine.bioRatePerSecond;
    unawaited(
      Navigator.of(context)
          .push<void>(
            MaterialPageRoute<void>(
              builder: (BuildContext ctx) => SpeciesCodexScreen(
                content: widget.content,
                tokens: t,
                generator: g,
                owned: _engine.save.countOf(g.id),
                balance: _engine.balanceOf(g.line),
                totalRate: rate,
                time: _time,
              ),
            ),
          )
          .then((_) {
            _codexOpen = false;
            if (mounted) setState(() {});
          }),
    );
  }

  void _buy(Generator g, int count) {
    // v1.13.5 修 bug：MAX 分支只算了「买得起几个」，**从来没真的调用购买**，
    // 所以点 MAX 什么都不发生（用户 2026-12-03 第 10 条）。
    final int want = count < 0 ? _engine.maxAffordableGenerator(g) : count;
    if (want <= 0) {
      _toast(
        count < 0 ? tr('余额不足，一个都买不起') : tr('余额不足'),
        t.warning,
      );
      return;
    }
    final int before = _engine.save.countOf(g.id);
    final int bought = _engine.buyGenerator(g, want);
    if (bought <= 0) return;
    // 第一次拥有这个物种才需要重排培养皿（新格子要出现）。
    if (before == 0) _spawnCritters();
    _floats.add(
      _FloatText(
        Offset(0.5, 0.8),
        '+$bought ${g.name}',
        t.currency(isSymbol: g.line == ContentLine.symbol, colorblind: _cb),
        _time,
      ),
    );
    if (_guideStep <= 1) _finishGuideStep();
    setState(() {});
  }

  void _finishGuideStep() {
    setState(() => _guideStep++);
    if (_guideStep >= 2) {
      _engine.save.onboardingDone = true;
      _saveNow();
    }
  }

  void _skipGuide() {
    setState(() => _guideStep = 2);
    _engine.save.onboardingDone = true;
    _saveNow();
  }

  // ------------------------------------------------------------------ 布局

  @override
  Widget build(BuildContext context) {
    // InkWell / TextButton 需要 Material 祖先，否则整屏报 "No Material widget found"
    return Scaffold(
      backgroundColor: t.bg,
      body: SafeArea(
        child: Material(
          color: t.bg,
          child: LayoutBuilder(
            builder: (BuildContext context, BoxConstraints c) {
              final bool expanded = c.maxWidth >= 900;

              // 宽度变了（断点切换 / 窗口缩放）就按新容量重排，避免手机上挤成一团
              if ((c.maxWidth - _layoutWidth).abs() > 1) {
                _layoutWidth = c.maxWidth;
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  if (mounted) setState(_spawnCritters);
                });
              }

              final Widget body = expanded
                  ? Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: <Widget>[
                        _rail(),
                        Expanded(
                          child: Column(
                            children: <Widget>[
                              RepaintBoundary(child: _hud()),
                              if (_stuckHint != null) _stuckBar(),
                              Expanded(child: _viewport()),
                              // 详情压成底部横条（原先是右侧竖栏）
                              RepaintBoundary(child: _detailBar()),
                            ],
                          ),
                        ),
                        // 竖向分割条：左右拖动改列表宽度
                        _ListSplitter(
                          color: t.line,
                          axis: Axis.horizontal,
                          onDelta: (double dx) {
                            final double maxW = (c.maxWidth * 0.46)
                                .clamp(360.0, 620.0)
                                .toDouble();
                            setState(() {
                              _listWidth = (_listWidth - dx)
                                  .clamp(320.0, maxW)
                                  .toDouble();
                            });
                          },
                        ),
                        // 生成器列表放右侧全高（原先在视口下方）
                        RepaintBoundary(
                          child: SizedBox(
                            width: _listWidth,
                            child: _generatorList(),
                          ),
                        ),
                      ],
                    )
                  : Column(
                      children: <Widget>[
                        RepaintBoundary(child: _hud()),
                        if (_stuckHint != null) _stuckBar(),
                        // 视口与列表按 3:2 分剩余高度。写死 200/240 会在长屏手机上
                        // 留出约 13% 的空白（420x780 实测过）。
                        Expanded(flex: 3, child: _viewport()),
                        Expanded(
                          flex: 2,
                          child: RepaintBoundary(child: _generatorList()),
                        ),
                        // 窄屏没有左侧 rail，必须给底部导航，否则 S2/S4/S5/S9 在手机上不可达
                        RepaintBoundary(child: _bottomNav()),
                      ],
                    );

              return Focus(
                autofocus: true,
                onKeyEvent: _onKey,
                child: Stack(
                  children: <Widget>[
                    Positioned.fill(child: body),
                    if (_guideStep < 2)
                      Positioned(
                        left: 12,
                        right: 12,
                        bottom: expanded ? 12 : 72,
                        child: Center(child: _guideCard()),
                      ),
                  ],
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  // ------------------------------------------------------------------ HUD

  /// F10：桌面键盘快捷键。
  ///
  ///   空格 = 收割（等价于点击视口）
  ///   1/2/3 = 切页（观测 / 谱系 / 成就）
  ///   Esc = 关闭浮层
  ///
  /// 用 [Focus] + `onKeyEvent` 实现（不引入任何第三方库；§UI 规格 §8
  /// 「不得引入动画库」同理，键盘处理也不需要额外依赖）。
  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;

    // Esc：优先交给浮层自己处理（对话框的取消按钮），否则关闭当前路由
    if (event.logicalKey == LogicalKeyboardKey.escape) {
      if (_overlayOpen) {
        Navigator.of(context).pop();
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }

    // 空格：收割
    if (event.logicalKey == LogicalKeyboardKey.space) {
      _harvestAtViewportCenter();
      return KeyEventResult.handled;
    }

    // 1/2/3：切页
    final int? page = _pageForKey(event.logicalKey);
    if (page != null) {
      _switchPage(page);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  int? _pageForKey(LogicalKeyboardKey key) {
    if (key == LogicalKeyboardKey.digit1) return 0;
    if (key == LogicalKeyboardKey.digit2) return 1;
    if (key == LogicalKeyboardKey.digit3) return 2;
    return null;
  }

  /// F10：1/2/3 切页。0=观测（留在当前屏），1=谱系，2=成就。
  void _switchPage(int page) {
    switch (page) {
      case 1:
        _openTree();
      case 2:
        _openAchievements();
    }
  }

  /// F10：空格键收割。位置取视口中心（等价于一次点击）。
  void _harvestAtViewportCenter() {
    final RenderBox? box =
        _viewportKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null) return;
    _harvestAt(box.size.center(Offset.zero));
  }

  /// F5：卡住提示条。指向具体动作，不写空话。
  Widget _stuckBar() {
    final String hint = _stuckHint ?? '';
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      decoration: BoxDecoration(
        color: t.surfaceAlt,
        border: Border(
          bottom: BorderSide(color: t.warning.withValues(alpha: 0.55)),
        ),
      ),
      child: Row(
        children: <Widget>[
          Icon(Icons.info_outline, size: 16, color: t.warning),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              hint,
              style: t.styles['label']!.copyWith(color: t.textPrimary),
            ),
          ),
        ],
      ),
    );
  }

  /// v1.13.8：**下一个还能解的节点**（不管买不买得起）。
  ///
  /// 用户 2026-12-03：「到了学徒，无论我怎么点击解锁，右下方都不出现新的条目」。
  /// 现场是：`_affordableNode()` 只返回「已经买得起」的节点，一旦下一个节点
  /// 价格超过余额，提示条**整条消失**，玩家看到的就是「点了没反应、什么都没变」。
  /// 现在改成：始终显示下一个节点；买不起就写「还差 N σ」，按钮禁用并说明原因。
  Node? _nextNode() {
    for (final Node n in widget.content.nodes) {
      if (n.era > _engine.save.eraIndex) continue;
      if (_engine.save.unlockedNodeIds.contains(n.id)) continue;
      if (_engine.canUnlockNode(n)) return n;
    }
    return null;
  }

  /// HUD 上的「可解锁 X · N φ」入口。
  ///
  /// 左边点文字 → 进谱系页看上下文；右边「解锁」→ **就地解锁**，不跳页。
  /// 玩家反馈："主界面也应该能看到解锁按钮" —— 只给跳转不给按钮，
  /// 等于让他多走两步才能花掉那 30 φ。
  Widget _unlockHintChip(Node n) {
    final bool affordable = _engine.canAffordNode(n);
    return Container(
      // 固定宽度：名字长短不再改变「解锁」按钮的位置（用户第 5 条）。
      width: 268,
      decoration: BoxDecoration(
        color: t.protoplasm.withValues(alpha: 0.12),
        border: Border.all(color: t.protoplasm.withValues(alpha: 0.55)),
        borderRadius: BorderRadius.circular(3),
      ),
      child: Row(
        children: <Widget>[
          Expanded(
            child: InkWell(
              onTap: _openTree,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(8, 4, 6, 4),
                child: Row(
                  children: <Widget>[
                    Text(
                      tr('可解锁 '),
                      style: t.styles['label']!.copyWith(color: t.textDisabled),
                    ),
                    Expanded(
                      child: Text(
                        n.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: t.styles['label']!.copyWith(
                          color: t.protoplasm,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    Text(
                      affordable
                          ? '· ${formatNumber(n.cost)}'
                                '${n.line == ContentLine.symbol ? 'σ' : 'φ'} →'
                          : '· ${tr('还差 ')}${formatNumber(n.cost - _engine.balanceOf(n.line))}',
                      maxLines: 1,
                      style: t
                          .numeric(t.styles['label']!)
                          .copyWith(
                            color: affordable ? t.textSecondary : t.warning,
                          ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          Container(
            width: 1,
            height: 16,
            color: t.protoplasm.withValues(alpha: 0.4),
          ),
          // 「解锁」按钮固定在最右端、宽度固定 —— 名字再长也不会把它挤走。
          SizedBox(
            width: 54,
            child: InkWell(
              onTap: affordable
                  ? () => _unlockNode(n)
                  : () => _toast(
                      '${tr('还差 ')}${formatNumber(n.cost - _engine.balanceOf(n.line))}'
                      '${n.line == ContentLine.symbol ? 'σ' : 'φ'}${tr('，')}'
                      '${tr('先攒一会儿再解锁 ')}${n.name}',
                      t.warning,
                    ),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Text(
                  tr('解锁'),
                  textAlign: TextAlign.center,
                  style: t.styles['label']!.copyWith(
                    color: affordable ? t.protoplasm : t.textDisabled,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// 主界面就地解锁节点：解锁后 HUD 计数会跳、提示条可能消失（没有下一个买得起的）。
  void _unlockNode(Node n) {
    if (!_engine.unlockNode(n)) {
      // v1.13.8：以前失败是**静默 return**，玩家点了没反应只会以为按钮坏了。
      _toast(
        '${tr('余额不足，还差 ')}${formatNumber(n.cost - _engine.balanceOf(n.line))}',
        t.warning,
      );
      return;
    }
    _saveNow();
    final Size size = _viewportSize();
    if (!size.isEmpty) {
      final bool sym = n.line == ContentLine.symbol;
      // v1.13.5：解锁返还（成本的 25%，逐级递增）要看得见，否则玩家不知道
      // 这条规则存在。
      _floats.add(
        _FloatText(
          Offset(size.width / 2, size.height * 0.42),
          '${tr('已解锁 ')}${n.name}${tr(' · 返还 +')}${formatNumber(_engine.lastUnlockReward)}'
          '${sym ? 'σ' : 'φ'}',
          t.currency(isSymbol: sym, colorblind: _cb),
          _time,
        ),
      );
    }
    setState(() {});
    // v1.13.9：解锁成功给一声确认音（用户要求「解锁条目要有音效」）。
    Sfx.unlock(enabled: _engine.save.soundEnabled);
    // v1.13.8：本时代节点刚好集齐时，把「推进时代」直接怼到脸上。
    // 用户现场：解完最后一个节点后什么都没变（新物种要等时代推进才出现），
    // 于是以为卡死了。
    if (_engine.eraComplete) _promptAdvanceEra();
  }

  /// 本时代节点集齐后的推进确认。
  void _promptAdvanceEra() {
    final int era = _engine.save.eraIndex;
    if (era >= widget.content.eras.last.index) return;
    final Era next =
        widget.content.eraByIndex[era + 1] ?? widget.content.eras.last;
    _showOverlay<void>(
      () => showDialog<void>(
        context: context,
        builder: (BuildContext ctx) => AlertDialog(
          backgroundColor: t.surface,
          title: Text(tr('本时代节点已集齐'), style: t.styles['title']),
          content: Text(
            '${tr('第 ')}$era${tr(' 时代的节点全部点亮了。推进到第 ')}${era + 1}${tr(' 时代「')}${next.name}${tr('」后，')}'
            '${tr('新一代物种才会出现在培养皿与采购清单里。')}',
            style: t.styles['body']!.copyWith(color: t.textSecondary),
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: Text(tr('再看看'), style: t.styles['label']),
            ),
            TextButton(
              onPressed: () {
                Navigator.of(ctx).pop();
                _advanceEra();
              },
              child: Text(
                '${tr('推进到第 ')}${era + 1}${tr(' 时代 →')}',
                style: t.styles['label']!.copyWith(
                  color: t.accentOf(era + 1),
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _hud() {
    final Era era =
        widget.content.eraByIndex[_engine.save.eraIndex] ??
        widget.content.eras.first;
    final Color accent = t.accentOf(era.index);
    // 只算一次：canUnlockNode 要遍历 requires，别在 build 里反复扫 437 个节点
    final Node? unlockHint = _nextNode();
    final int totalNodes = widget.content.nodes
        .where((Node n) => n.era == era.index)
        .length;
    final int doneNodes = widget.content.nodes
        .where((Node n) => n.era == era.index && _engine.isNodeUnlocked(n))
        .length;
    final double progress = totalNodes == 0 ? 1 : doneNodes / totalNodes;

    final Widget resources = Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        _resource(
          label: tr('原生质'),
          value: formatNumber(_engine.save.protoplasm),
          rate: formatRate(_engine.bioRatePerSecond),
          color: t.currency(isSymbol: false, colorblind: _cb),
          glyph: 'φ',
        ),
        if (_engine.symbolUnlocked) ...<Widget>[
          const SizedBox(width: 20),
          _resource(
            label: tr('符号'),
            value: formatNumber(_engine.save.symbol),
            rate: formatRate(_engine.symbolRatePerSecond),
            color: t.currency(isSymbol: true, colorblind: _cb),
            glyph: 'σ',
          ),
        ],
      ],
    );

    return AnimatedContainer(
      duration: _reduced ? Duration.zero : const Duration(milliseconds: 400),
      curve: const Cubic(0.215, 0.61, 0.355, 1.0), // easeOutCubic
      padding: const EdgeInsets.fromLTRB(20, 14, 20, 10),
      decoration: BoxDecoration(
        color: t.surface,
        border: Border(bottom: BorderSide(color: t.line)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: <Widget>[
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    '${tr('时代 ')}${era.index} / ${widget.content.eras.length}',
                    style: t
                        .numeric(t.styles['label']!)
                        .copyWith(color: t.textSecondary),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    era.name,
                    style: t.styles['headline']!.copyWith(color: accent),
                  ),
                ],
              ),
              const Spacer(),
              // 大数值（如 100.02K）在 1080px 竖屏下会把 HUD 右侧挤出
              // 17px（debug 黄黑条纹实测）。用 scaleDown 保证任何数值都能装下。
              Expanded(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerRight,
                  child: resources,
                ),
              ),
              if (MediaQuery.sizeOf(context).width < 900) ...<Widget>[
                const SizedBox(width: 6),
                IconButton(
                  onPressed: _openSettings,
                  icon: Icon(
                    Icons.settings_outlined,
                    size: 20,
                    color: t.textSecondary,
                  ),
                  tooltip: tr('设置'),
                ),
              ],
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: <Widget>[
              Text(
                '${tr('本时代节点 ')}$doneNodes / $totalNodes',
                style: t.styles['label']!.copyWith(color: t.textSecondary),
              ),
              if (_engine.synergyPairs > 0) ...<Widget>[
                const SizedBox(width: 10),
                Text(
                  '${tr('协同 ×')}${_engine.synergyMultiplier.toStringAsFixed(2)}'
                  '${tr('（')}${_engine.synergyPairs}${tr(' 对）')}',
                  style: t
                      .numeric(t.styles['label']!)
                      .copyWith(color: t.symbol, fontWeight: FontWeight.w600),
                ),
              ],
              const SizedBox(width: 10),
              Expanded(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(2),
                  child: LinearProgressIndicator(
                    value: progress,
                    minHeight: 4,
                    backgroundColor: t.surfaceAlt,
                    valueColor: AlwaysStoppedAnimation<Color>(accent),
                  ),
                ),
              ),
              // v1.13.5：把「可解锁 X · 成本 → 解锁」钉在这一行的**最右端**并给
              // 固定宽度。之前它跟在计数后面行内排，节点名长短一变（「原始膜」→
              // 「类书编纂」）整块就往左右挪，按钮像在跳舞（用户第 5 条）。
              if (unlockHint != null &&
                  MediaQuery.sizeOf(context).width >= 600) ...<Widget>[
                const SizedBox(width: 10),
                _unlockHintChip(unlockHint),
              ],
              // 本时代节点全解锁后才出现。没有这个入口，手玩会永远停在第 1 时代
              // （`tryAdvanceEra` 此前只有无头模拟在调用，界面里没有任何触发点）。
              if (_engine.eraComplete) ...<Widget>[
                const SizedBox(width: 10),
                _advanceButton(t, accent, era.index),
              ],
            ],
          ),
          // compact（<600dp，即 Android 手机）专用入口。
          // 原先「可解锁 X」提示条被 width >= 600 挡住，手机端条件满足了也看不见，
          // 玩家只能自己猜到底部导航里有没有谱系页。这里给一条自带跳转的矮条。
          if (unlockHint != null &&
              MediaQuery.sizeOf(context).width < 600) ...<Widget>[
            const SizedBox(height: 8),
            _compactUnlockHint(unlockHint),
          ],
        ],
      ),
    );
  }

  /// 手机断点上的「可解锁 → 进谱系」条：左段直接进谱系，右段就地解锁（F 类要求：
  /// 信息出现在哪里，动作就在哪里可用，不做"看这里、做那里"的跳转中转）。
  Widget _compactUnlockHint(Node n) {
    final String glyph = n.line == ContentLine.symbol ? 'σ' : 'φ';
    return Container(
      height: 34,
      decoration: BoxDecoration(
        color: t.protoplasm.withValues(alpha: 0.12),
        border: Border.all(color: t.protoplasm.withValues(alpha: 0.55)),
        borderRadius: BorderRadius.circular(3),
      ),
      child: Row(
        children: <Widget>[
          Expanded(
            child: InkWell(
              onTap: _openTree,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(10, 4, 6, 4),
                child: Text(
                  '${tr('可解锁 ')}${n.name} · ${formatNumber(n.cost)} $glyph · ${tr('进谱系 →')}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: t.styles['label']!.copyWith(
                    color: t.protoplasm,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
          ),
          Container(
            width: 1,
            height: 18,
            color: t.protoplasm.withValues(alpha: 0.4),
          ),
          InkWell(
            onTap: () => _unlockNode(n),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Text(
                tr('解锁'),
                style: t.styles['label']!.copyWith(
                  color: t.protoplasm,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// 推进时代的按钮：只在「本时代节点全部解锁」时出现。
  ///
  /// 最后一个时代不显示按钮，改为一行静态说明，避免点了没反应。
  Widget _advanceButton(Tokens t, Color accent, int eraIndex) {
    final bool isLast = eraIndex >= widget.content.eras.last.index;
    if (isLast) {
      return Text(
        tr('已到最后一页'),
        style: t.styles['label']!.copyWith(color: t.textDisabled),
      );
    }
    return SizedBox(
      height: 26,
      child: TextButton(
        onPressed: _advanceEra,
        style: ButtonStyle(
          padding: WidgetStateProperty.all(
            const EdgeInsets.symmetric(horizontal: 10),
          ),
          backgroundColor: WidgetStateProperty.resolveWith<Color>(
            (Set<WidgetState> s) => s.contains(WidgetState.pressed)
                ? accent.withValues(alpha: 0.42)
                : (s.contains(WidgetState.hovered)
                      ? accent.withValues(alpha: 0.30)
                      : accent.withValues(alpha: 0.20)),
          ),
          overlayColor: WidgetStateProperty.all(Colors.transparent),
          side: WidgetStateProperty.all(
            BorderSide(color: accent.withValues(alpha: 0.65)),
          ),
          shape: WidgetStateProperty.all(
            RoundedRectangleBorder(borderRadius: BorderRadius.circular(3)),
          ),
        ),
        child: Text(
          tr('推进 →'),
          style: t.styles['label']!.copyWith(
            color: accent,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );
  }

  void _advanceEra() {
    final int? next = _engine.tryAdvanceEra();
    if (next == null) return;
    _spawnCritters();
    _saveNow();
    if (!mounted) return;
    setState(() {});
    final String name = widget.content.eraByIndex[next]?.name ?? '';
    _toast('${tr('进入第 ')}$next${tr(' 时代 · ')}$name', t.accentOf(next));
    // v1.13.10：时代推进是「重大变更」，BGM 换到新时代的曲目（交叉淡入淡出）。
    Bgm.syncToEra(next, enabled: _engine.save.soundEnabled);
    // 跨时代比解锁单个节点更重要，给同一套确认音（复用一条音源，不额外打包音频）。
    Sfx.unlock(enabled: _engine.save.soundEnabled);
  }

  Widget _resource({
    required String label,
    required String value,
    required String rate,
    required Color color,
    required String glyph,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.end,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Text(
              _cb ? (glyph == 'φ' ? '◼' : '●') : glyph,
              style: t.styles['label']!.copyWith(color: color),
            ),
            const SizedBox(width: 6),
            Text(
              label,
              style: t.styles['label']!.copyWith(color: t.textSecondary),
            ),
          ],
        ),
        const SizedBox(height: 2),
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            value,
            style: t.numeric(t.styles['display']!).copyWith(color: color),
          ),
        ),
        Text(
          rate,
          style: t.numeric(t.styles['label']!).copyWith(color: t.textSecondary),
        ),
      ],
    );
  }

  // ------------------------------------------------------------------ 视口

  Widget _viewport() {
    final Era era =
        widget.content.eraByIndex[_engine.save.eraIndex] ??
        widget.content.eras.first;
    return DragTarget<String>(
      onAcceptWithDetails: (DragTargetDetails<String> d) {
        final RenderBox? box =
            _viewportKey.currentContext?.findRenderObject() as RenderBox?;
        if (box == null) return;
        final Offset local = box.globalToLocal(d.offset);
        final Size size = box.size;
        if (size.isEmpty) return;
        // 落点要反解相机：缩放/平移后「屏幕上的这里」不等于「世界里的这里」
        final Offset world = (local - _viewPan) / _viewScale;
        _engine.placeInDish(
          d.data,
          world.dx / size.width,
          world.dy / size.height,
        );
        _floats.add(
          _FloatText(
            local,
            tr('放入培养皿'),
            t.currency(isSymbol: false, colorblind: _cb),
            _time,
          ),
        );
        _saveNow();
        setState(() {});
      },
      builder:
          (BuildContext ctx, List<String?> candidate, List<dynamic> rejected) {
            final bool hot = candidate.isNotEmpty;
            return GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTapUp: _harvest,
              // F4：长按图元 → 跳该节点详情（§UI 规格 §7）
              onLongPressStart: (LongPressStartDetails d) {
                _longPressCritter(d.globalPosition);
              },
              // §UI 规格 §7：拖拽平移 + 双指缩放。单指拖动走这里（scale 恒为 1）。
              onScaleStart: _onViewScaleStart,
              onScaleUpdate: _onViewScaleUpdate,
              onScaleEnd: _onViewScaleEnd,
              child: MouseRegion(
                cursor: SystemMouseCursors.precise,
                // F4：悬停 → 高亮 + 名称浮签
                // PointerHoverEvent 没有被 material_ui 转出，用基类 PointerEvent 即可
                onHover: (PointerEvent e) {
                  _onHoverCritter(e.localPosition);
                },
                onExit: (_) {
                  if (_hoveredCritterId != null) {
                    setState(() => _hoveredCritterId = null);
                  }
                },
                // §UI 规格 §7：桌面滚轮缩放。手势层的 onScale* 抓不到滚轮，必须走 pointer signal。
                child: Listener(
                  onPointerSignal: (PointerSignalEvent e) {
                    if (e is! PointerScrollEvent) return;
                    final Size size = _viewportSize();
                    if (size.isEmpty) return;
                    final Offset focal = _toLocal(e.position);
                    _zoomAt(focal, e.scrollDelta.dy > 0 ? 0.9 : 1.1);
                  },
                  child: Stack(
                    children: <Widget>[
                      Container(
                        key: _viewportKey,
                        foregroundDecoration: hot
                            ? BoxDecoration(
                                border: Border.all(
                                  color: t.symbol.withValues(alpha: 0.9),
                                  width: 2,
                                ),
                              )
                            : null,
                        child: RepaintBoundary(
                          child: ClipRect(
                            child: CustomPaint(
                              painter: _ViewportPainter(
                                critters: _critters,
                                ripples: _ripples,
                                floats: _floats,
                                accent: t.accentOf(era.index),
                                gridStep: t.gridStep,
                                // v1.11 培养皿格子：与物种锚点网格对齐，随相机缩放。
                                // v1.13.2：改传整份布局（格子可能被撑大到超出视口）。
                                dish: _dishLayout(),
                                bg: t.bg,
                                line: t.line,
                                textStyle: t
                                    .numeric(t.styles['title']!)
                                    .copyWith(
                                      // canvas 里 new 出来的 TextStyle 不带字体族，
                                      // 在测试环境会落到 Ahem（全变方框）。跟随应用默认族，
                                      // 既保证与界面文字同一套字形，也让取证截图可读。
                                      fontFamily: DefaultTextStyle.of(context)
                                          .style
                                          .fontFamily,
                                      color: t.textPrimary,
                                      fontWeight: FontWeight.w600,
                                    ),
                                time: _time,
                                animate: !_reduced,
                                // P5：shader 只在 expanded 且未减弱动效时启用；其余用静态渐变。
                                useShader:
                                    kShaderBackdropEnabled &&
                                    _layoutWidth >= 900 &&
                                    !_reduced &&
                                    EffectShaders.cytoplasmReady,
                                placed: _engine.save.placed,
                                content: widget.content,
                                hoveredId: _hoveredCritterId,
                                draggedId: _draggedCritterId,
                                selectedId: _selectedId,
                                viewScale: _viewScale,
                                viewPan: _viewPan,
                                signals: _signals,
                              ),
                              size: Size.infinite,
                            ),
                          ),
                        ),
                      ),
                      // 相机不在默认位时给一个复位入口：缩到 3.2× 又拖偏了，
                      // 光靠手感找不回来（双击复位会和收割的 tap 抢事件，所以用按钮）。
                      if (_viewScale != 1.0 || _viewPan != Offset.zero)
                        Positioned(right: 10, bottom: 10, child: _zoomChip()),
                      // v1.11：聚焦工具（当前产物 + 搜索聚焦），常驻右下角。
                      Positioned(
                        right: 10,
                        bottom: (_viewScale != 1.0 || _viewPan != Offset.zero)
                            ? 52
                            : 10,
                        child: _focusTools(),
                      ),
                      // v1.11：时间倍速按钮（0.5×–10×），点一下切下一档。
                      Positioned(left: 10, bottom: 10, child: _speedChip()),
                      // 连击条：只在连击还活着时出现，断了自动消失
                      if (_engine.combo >= 2 && _time < _comboUntil)
                        Positioned(left: 12, top: 10, child: _comboChip()),
                      // v1.13.4：构成说明卡已随「内部结构界面」一起移除。
                    ],
                  ),
                ),
              ),
            );
          },
    );
  }

  /// 连击条（视口左上角）：显示连击数与当前点击倍率。
  ///
  /// 只显示连击数不够用 —— 玩家看不到"连击到底换来了什么"，
  /// 所以把倍率（×1.16 这种）一起给出来。
  Widget _comboChip() {
    final int combo = _engine.combo;
    final double mult = _engine.comboMultiplier;
    // 快到上限时用警示色，暗示"再点也不涨了"
    final bool nearCap = combo >= GameEngine.kComboCap;
    final Color color = nearCap ? t.warning : t.protoplasm;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: t.surfaceAlt.withValues(alpha: 0.9),
        border: Border.all(color: color.withValues(alpha: 0.7)),
        borderRadius: BorderRadius.circular(3),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Text(
            tr('连击 '),
            style: t.styles['label']!.copyWith(color: t.textDisabled),
          ),
          Text(
            '×$combo',
            style: t
                .numeric(t.styles['label']!)
                .copyWith(color: color, fontWeight: FontWeight.w700),
          ),
          const SizedBox(width: 8),
          Text(
            '${tr('点击 ')}${mult.toStringAsFixed(2)}×',
            style: t
                .numeric(t.styles['label']!)
                .copyWith(color: t.textSecondary),
          ),
        ],
      ),
    );
  }

  /// v1.11：存档槽位管理。切换=先存当前槽再读目标槽；新建=空档；删除=移除槽目录。
  void _showSlotManager(BuildContext ctx) {
    final SaveStore? root = widget.rootStore;
    if (root == null) {
      _toast(tr('本次会话没有可用的存档通道'), t.warning);
      return;
    }
    showDialog<void>(
      context: ctx,
      builder: (BuildContext dctx) => StatefulBuilder(
        builder: (BuildContext dctx, StateSetter setDlg) {
          List<int> slots = SaveStore.listSlots(root);
          if (slots.isEmpty) slots = <int>[widget.activeSlot];
          final int active = widget.activeSlot;
          return AlertDialog(
            title: Text(tr('存档管理'), style: t.styles['title']),
            content: SizedBox(
              width: 300,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: slots.map((int slot) {
                  final SaveStore s = SaveStore.forSlot(root, slot);
                  final LoadResult r = s.load();
                  final String era = r.save != null
                      ? '${tr('第 ')}${r.save!.eraIndex}${tr(' 时代 · ')}${formatNumber(r.save!.protoplasm)}${tr(' 原生质')}'
                      : tr('空存档');
                  return ListTile(
                    dense: true,
                    leading: Icon(
                      slot == active
                          ? Icons.radio_button_checked
                          : Icons.radio_button_unchecked,
                      color: slot == active ? t.protoplasm : t.textDisabled,
                    ),
                    title: Text('${tr('存档 ')}$slot${slot == active ? tr('（当前）') : ''}'),
                    subtitle: Text(era, style: t.styles['label']),
                    onTap: slot == active
                        ? null
                        : () {
                            // 存当前槽 → 读目标槽 → 替换引擎存档
                            widget.store?.save(_engine.save);
                            final SaveV1? target = s.load().save;
                            SaveStore.setActiveSlot(root, slot);
                            _engine.save =
                                target ?? SaveV1(onboardingDone: true);
                            widget.store == null
                                ? null
                                : _swapStore(SaveStore.forSlot(root, slot));
                            _spawnCritters();
                            _saveNow();
                            if (dctx.mounted) Navigator.of(dctx).pop();
                            _toast('${tr('已切换到存档 ')}$slot', t.positive);
                          },
                    trailing: slots.length > 1 && slot != active
                        ? IconButton(
                            icon: Icon(
                              Icons.delete_outline,
                              size: 18,
                              color: t.dangerFor(_cb),
                            ),
                            onPressed: () {
                              final bool ok = SaveStore.deleteSlot(root, slot);
                              setDlg(() {});
                              _toast(
                                ok ? '${tr('已删除存档 ')}$slot' : tr('至少保留一个存档'),
                                ok ? t.positive : t.warning,
                              );
                            },
                          )
                        : null,
                  );
                }).toList(),
              ),
            ),
            actions: <Widget>[
              TextButton.icon(
                icon: const Icon(Icons.add),
                label: Text(tr('新建存档')),
                onPressed: () {
                  widget.store?.save(_engine.save);
                  final int next = SaveStore.createSlot(root);
                  SaveStore.setActiveSlot(root, next);
                  _engine.save = SaveV1(onboardingDone: true);
                  _swapStore(SaveStore.forSlot(root, next));
                  _spawnCritters();
                  _saveNow();
                  if (dctx.mounted) Navigator.of(dctx).pop();
                  _toast('${tr('已新建并切换到存档 ')}$next', t.positive);
                },
              ),
              TextButton(
                onPressed: () => Navigator.of(dctx).pop(),
                child: Text(tr('关闭')),
              ),
            ],
          );
        },
      ),
    );
  }

  /// 替换当前 store（widget.store 是 final，用 state 字段覆盖读取）。
  SaveStore? _runtimeStore;
  SaveStore? get _activeStore => _runtimeStore ?? widget.store;
  void _swapStore(SaveStore s) => _runtimeStore = s;

  /// v1.11：时间倍速切换 chip。点一下循环 0.5→1→2→5→10×。
  Widget _speedChip() {
    final String label = _timeScale == _timeScale.roundToDouble()
        ? '${_timeScale.round()}×'
        : '$_timeScale×';
    return InkWell(
      onTap: () {
        final int i = SimScreen.kTimeScales.indexOf(_timeScale);
        setState(() {
          _timeScale =
              SimScreen.kTimeScales[(i + 1) % SimScreen.kTimeScales.length];
        });
      },
      borderRadius: BorderRadius.circular(4),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
        decoration: BoxDecoration(
          color: t.surface.withValues(alpha: 0.92),
          border: Border.all(color: _timeScale > 1 ? t.protoplasm : t.line),
          borderRadius: BorderRadius.circular(4),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(Icons.speed, size: 13, color: t.textSecondary),
            const SizedBox(width: 4),
            Text(
              '${tr('速度 ')}$label',
              style: t
                  .numeric(t.styles['label']!)
                  .copyWith(color: t.textSecondary),
            ),
          ],
        ),
      ),
    );
  }

  /// 相机复位入口：显示当前倍率，点一下回到 100%。
  Widget _zoomChip() {
    return InkWell(
      onTap: _resetView,
      borderRadius: BorderRadius.circular(4),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          color: t.surface.withValues(alpha: 0.92),
          border: Border.all(color: t.line),
          borderRadius: BorderRadius.circular(4),
        ),
        child: Text(
          '${(_viewScale * 100).round()}% · ${tr('复位')}',
          style: t.numeric(t.styles['label']!).copyWith(color: t.textSecondary),
        ),
      ),
    );
  }

  /// v1.11：聚焦工具条 —— 只保留「搜索聚焦」。
  ///
  /// 用户 2026-12-03：「删除这个聚焦当前的功能吧，我发现目前做不好」。
  /// 「聚焦当前」的语义（当前到底是哪个物种）一直说不清，轮转也被否掉，
  /// 直接去掉；按名字精确定位仍由「搜索聚焦」提供。
  Widget _focusTools() {
    final ButtonStyle style = TextButton.styleFrom(
      minimumSize: Size.zero,
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
      backgroundColor: t.surface.withValues(alpha: 0.92),
      side: BorderSide(color: t.line),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
    );
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        TextButton(
          style: style,
          onPressed: _showFocusSearch,
          child: Text(
            tr('搜索聚焦'),
            style: t.styles['label']!.copyWith(
              color: t.accentOf(_engine.save.eraIndex),
            ),
          ),
        ),
      ],
    );
  }

  /// 搜索聚焦对话框：输入物种名/id 子串，模糊匹配后点结果聚焦。
  void _showFocusSearch() {
    final TextEditingController controller = TextEditingController();
    showDialog<void>(
      context: context,
      builder: (BuildContext ctx) => StatefulBuilder(
        builder: (BuildContext ctx, StateSetter setDlg) {
          final List<Generator> results = _searchGenerators(controller.text);
          return AlertDialog(
            title: Text(tr('搜索并聚焦产物'), style: t.styles['title']),
            content: SizedBox(
              width: 320,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  TextField(
                    controller: controller,
                    decoration: InputDecoration(
                      hintText: tr('输入名称或 id（支持模糊匹配）'),
                      prefixIcon: Icon(Icons.search),
                    ),
                    onChanged: (_) => setDlg(() {}),
                  ),
                  const SizedBox(height: 8),
                  if (controller.text.trim().isNotEmpty)
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxHeight: 260),
                      child: SingleChildScrollView(
                        child: Column(
                          children: results
                              .map(
                                (Generator g) => ListTile(
                                  dense: true,
                                  title: Text(g.name),
                                  subtitle: Text(
                                    '${g.id} · ${widget.content.eraByIndex[g.era]?.name ?? ''}',
                                  ),
                                  onTap: () {
                                    Navigator.of(ctx).pop();
                                    if (!_focusCritter(g.id)) {
                                      _toast(tr('该产物尚未进入视野'), t.warning);
                                    }
                                  },
                                ),
                              )
                              .toList(),
                        ),
                      ),
                    )
                  else
                    Padding(
                      padding: const EdgeInsets.all(12),
                      child: Text(
                        tr('输入关键字，例如「囊泡」「fish」「g.seep」'),
                        style: t.styles['label']!.copyWith(
                          color: t.textSecondary,
                        ),
                      ),
                    ),
                ],
              ),
            ),
            actions: <Widget>[
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(),
                child: Text(tr('关闭')),
              ),
            ],
          );
        },
      ),
    );
  }

  /// F4：悬停图元 → 记录高亮与浮签位置。
  void _onHoverCritter(Offset local) {
    final RenderBox? box =
        _viewportKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null) return;
    final String? hit = _hitCritter(local, box.size);
    if (hit == _hoveredCritterId) return;
    setState(() => _hoveredCritterId = hit);
  }

  /// F4：长按图元 → 跳该节点详情。
  ///
  /// 用长按落点的全局坐标做命中测试：触摸时 PointerHoverEvent 不触发，
  /// 但长按事件本身有 globalPosition，桌面与触屏都能用。
  void _longPressCritter(Offset global) {
    final RenderBox? box =
        _viewportKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null) return;
    final Offset local = box.globalToLocal(global);
    final String? hit = _hitCritter(local, box.size);
    if (hit == null) return;
    // 图元 id 形如 `g.seep#0`，去掉序号后才是内容 id
    final String contentId = hit.split('#').first;
    final Generator? g = widget.content.generator(contentId);
    if (g == null) return;
    if (MediaQuery.sizeOf(context).width >= 900) {
      setState(() => _selectedId = g.id);
      return;
    }
    _showDetailSheet(g);
  }

  // ------------------------------------------------------------------ 列表

  Widget _generatorList() {
    final List<Generator> visible = widget.content.generators
        .where((Generator g) => g.era <= _engine.save.eraIndex)
        .toList();

    return Container(
      decoration: BoxDecoration(
        color: t.surface,
        border: Border(top: BorderSide(color: t.line)),
      ),
      child: ListView.builder(
        padding: const EdgeInsets.symmetric(vertical: 6),
        itemCount: visible.length,
        itemBuilder: (BuildContext context, int i) => _generatorRow(visible[i]),
      ),
    );
  }

  Widget _generatorRow(Generator g) {
    final int owned = _engine.save.countOf(g.id);
    final bool unlocked = _engine.isGeneratorUnlocked(g);
    final double price1 = _engine.generatorPrice(g, 1);
    final double balance = _engine.balanceOf(g.line);
    final bool afford = balance >= price1;
    final Color c = t.currency(
      isSymbol: g.line == ContentLine.symbol,
      colorblind: _cb,
    );
    final bool selected = _selectedId == g.id;
    final String? eta = afford
        ? null
        : _etaText(price1 - balance, _engine.rateOf(g.line));

    return InkWell(
      onTap: () {
        if (MediaQuery.sizeOf(context).width >= 900) {
          setState(() => _selectedId = g.id);
        } else {
          _showDetailSheet(g);
        }
      },
      child: Container(
        // 不用固定 height：F2 的「还需 N / 预计 Ns 后可购买」是两行，
        // 固定高度会把第二行裁掉（实测 narrow 屏下 bottom overflowed）。
        // 改为最小高度 + 内容自适应，行高随提示行数变化。
        constraints: const BoxConstraints(minHeight: 72),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: selected ? t.surfaceAlt : Colors.transparent,
          border: Border(
            bottom: BorderSide(color: t.line.withValues(alpha: 0.4)),
          ),
        ),
        child: Row(
          children: <Widget>[
            // 只有已拥有的物种能被摆进培养皿（锁定态拖过去没有意义）
            if (owned <= 0)
              Opacity(
                opacity: 0.35,
                child: CellPortrait(
                  id: g.id,
                  visual: g.visual,
                  size: t.thumbSize,
                  time: _time,
                  lod: PortraitLod.medium,
                ),
              )
            else
              Draggable<String>(
                data: g.id,
                dragAnchorStrategy: pointerDragAnchorStrategy,
                feedback: Opacity(
                  opacity: 0.85,
                  child: SizedBox(
                    width: t.thumbSize * 1.4,
                    height: t.thumbSize * 1.4,
                    child: CellPortrait(
                      id: g.id,
                      visual: g.visual,
                      size: t.thumbSize * 1.4,
                      time: _time,
                    ),
                  ),
                ),
                childWhenDragging: Opacity(
                  opacity: 0.3,
                  child: CellPortrait(
                    id: g.id,
                    visual: g.visual,
                    size: t.thumbSize,
                    time: _time,
                    lod: PortraitLod.medium,
                  ),
                ),
                child: Opacity(
                  opacity: unlocked ? 1 : 0.35,
                  child: CellPortrait(
                    id: g.id,
                    visual: g.visual,
                    size: t.thumbSize,
                    time: _time,
                    lod: _reduced ? PortraitLod.medium : PortraitLod.high,
                  ),
                ),
              ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.center,
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      Flexible(
                        child: Text(
                          g.name,
                          overflow: TextOverflow.ellipsis,
                          style: t.styles['title']!.copyWith(
                            color: unlocked ? t.textPrimary : t.textDisabled,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        '×$owned',
                        style: t
                            .numeric(t.styles['label']!)
                            .copyWith(color: t.textSecondary),
                      ),
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '${formatRate(Curves.outputPerSecond(owned, g.baseOutput, _engine.globalMultiplier))}'
                    ' · ${tr('单个 ')}${formatNumber(price1)}',
                    overflow: TextOverflow.ellipsis,
                    style: t
                        .numeric(t.styles['label']!)
                        .copyWith(
                          color: afford ? t.textSecondary : t.textDisabled,
                        ),
                  ),
                  if (!afford)
                    // 「还需 N · 预计 Ns 后可购买」不能被截断成「还需 8 · 预计 16s 后…」。
                    // 窄屏（1080px）下文本列宽度不够，ellipsis 会吃掉关键信息。
                    // 做法：把差额与预计时间拆成两行，每行都短到不会溢出。
                    Padding(
                      padding: const EdgeInsets.only(top: 1),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text(
                            '${tr('还需 ')}${formatNumber(price1 - balance)}',
                            style: t
                                .numeric(t.styles['label']!)
                                .copyWith(color: t.warning),
                          ),
                          if (eta != null)
                            Text(
                              '${tr('预计 ')}$eta${tr(' 后可购买')}',
                              style: t
                                  .numeric(t.styles['label']!)
                                  .copyWith(color: t.warning),
                            ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
            _buyButton(g, 1, afford, c),
            const SizedBox(width: 6),
            _buyButton(g, 10, balance >= _engine.generatorPrice(g, 10), c),
            const SizedBox(width: 6),
            _buyButton(g, -1, afford, c),
          ],
        ),
      ),
    );
  }

  String? _etaText(double gap, double rate) {
    if (rate <= 0) return null;
    return formatDuration(gap / rate);
  }

  Widget _buyButton(Generator g, int count, bool enabled, Color accent) {
    final String label = count < 0 ? 'MAX' : '×$count';
    final String? maxLabel = count < 0 && enabled
        ? '${_engine.maxAffordableGenerator(g)}'
        : null;
    return SizedBox(
      width: count < 0 ? 62 : 46,
      height: 34,
      child: TextButton(
        onPressed: enabled ? () => _buy(g, count) : null,
        style: ButtonStyle(
          padding: WidgetStateProperty.all(EdgeInsets.zero),
          backgroundColor: WidgetStateProperty.resolveWith<Color>(
            (Set<WidgetState> s) => s.contains(WidgetState.disabled)
                ? t.surfaceAlt
                : (s.contains(WidgetState.pressed)
                      ? accent.withValues(alpha: 0.35)
                      : (s.contains(WidgetState.hovered)
                            ? accent.withValues(alpha: 0.26)
                            : accent.withValues(alpha: 0.16))),
          ),
          side: WidgetStateProperty.all(
            BorderSide(
              color: enabled ? accent.withValues(alpha: 0.55) : t.line,
            ),
          ),
          shape: WidgetStateProperty.all(
            RoundedRectangleBorder(borderRadius: BorderRadius.circular(3)),
          ),
        ),
        child: Text(
          maxLabel == null ? label : 'MAX·$maxLabel',
          style: t
              .numeric(t.styles['label']!)
              .copyWith(
                color: enabled ? accent : t.textDisabled,
                fontWeight: FontWeight.w600,
              ),
        ),
      ),
    );
  }

  // ------------------------------------------------------------------ 侧栏

  Widget _bottomNav() {
    return Container(
      height: 58,
      decoration: BoxDecoration(
        color: t.surface,
        border: Border(top: BorderSide(color: t.line)),
      ),
      child: Row(
        children: <Widget>[
          _navItem(Icons.blur_on, tr('观测'), true, null),
          _navItem(Icons.account_tree_outlined, tr('谱系'), false, _openTree),
          _navItem(
            Icons.workspace_premium_outlined,
            tr('成就'),
            false,
            _openAchievements,
          ),
          _navItem(Icons.receipt_long_outlined, tr('日志'), false, _openLogs),
          _navItem(Icons.auto_awesome_outlined, tr('奇点'), false, _openPrestige),
        ],
      ),
    );
  }

  Widget _navItem(
    IconData icon,
    String label,
    bool active,
    VoidCallback? onTap,
  ) {
    return Expanded(
      child: InkWell(
        onTap: onTap,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: <Widget>[
            Icon(
              icon,
              size: 19,
              color: active ? t.protoplasm : t.textSecondary,
            ),
            const SizedBox(height: 2),
            Text(
              label,
              style: t.styles['label']!.copyWith(
                color: active ? t.protoplasm : t.textSecondary,
                fontSize: 11,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _rail() {
    return Container(
      width: t.railWidth,
      decoration: BoxDecoration(
        color: t.surface,
        border: Border(right: BorderSide(color: t.line)),
      ),
      child: Column(
        children: <Widget>[
          const SizedBox(height: 16),
          _railItem(Icons.blur_on, tr('观测'), true),
          _railItem(Icons.account_tree_outlined, tr('谱系'), false, onTap: _openTree),
          _railItem(
            Icons.workspace_premium_outlined,
            tr('成就'),
            false,
            onTap: _openAchievements,
          ),
          _railItem(Icons.receipt_long_outlined, tr('日志'), false, onTap: _openLogs),
          _railItem(
            Icons.auto_awesome_outlined,
            tr('奇点'),
            false,
            onTap: _openPrestige,
          ),
          const Spacer(),
          _railItem(Icons.settings_outlined, tr('设置'), false, onTap: _openSettings),
          const SizedBox(height: 16),
        ],
      ),
    );
  }

  Widget _railItem(
    IconData icon,
    String label,
    bool active, {
    VoidCallback? onTap,
  }) {
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
        child: Column(
          children: <Widget>[
            Icon(icon, size: 20, color: active ? t.protoplasm : t.textDisabled),
            const SizedBox(height: 4),
            Text(
              label,
              style: t.styles['label']!.copyWith(
                color: active ? t.protoplasm : t.textDisabled,
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ------------------------------------------------------------------ 详情

  /// 底部详情横条（v1.1 布局互换后取代原先的右侧竖栏）。
  ///
  /// 为什么横条：右侧要留给生成器长列表（167 个，纵向滚动才顺手）。
  /// 详情里最常看的就是「单价 / 每个产出」，窄窗口下只留这两项，
  /// 其余（已购/涨价/倍率）在宽度够时才出现 —— 避免 900dp 断点上挤成溢出。
  Widget _detailBar() {
    final Generator? g = _selectedId == null
        ? null
        : widget.content.generator(_selectedId!);
    return Container(
      height: 96,
      decoration: BoxDecoration(
        color: t.surface,
        border: Border(top: BorderSide(color: t.line)),
      ),
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      child: g == null
          ? Center(
              child: Text(
                tr('在右侧列表选择一个生成器'),
                style: t.styles['body']!.copyWith(color: t.textDisabled),
              ),
            )
          : LayoutBuilder(
              builder: (BuildContext context, BoxConstraints c) {
                final bool wide = c.maxWidth >= 760;
                return Row(
                  children: <Widget>[
                    CellPortrait(
                      id: g.id,
                      visual: g.visual,
                      size: wide ? 76 : 64,
                      time: _time,
                      lod: PortraitLod.high,
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: <Widget>[
                          Row(
                            children: <Widget>[
                              Flexible(
                                child: Text(
                                  g.name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: t.styles['title']!.copyWith(
                                    color: t.textPrimary,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Text(
                                g.line == ContentLine.bio
                                    ? tr('生物线 · 原生质')
                                    : tr('符号线 · 符号'),
                                maxLines: 1,
                                style: t.styles['label']!.copyWith(
                                  color: t.currency(
                                    isSymbol: g.line == ContentLine.symbol,
                                    colorblind: _cb,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 4),
                          Text(
                            g.desc,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: t.styles['body']!.copyWith(
                              color: t.textSecondary,
                              height: 1.35,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 12),
                    _barStat(tr('单价'), formatNumber(_engine.generatorPrice(g, 1))),
                    _barStat(
                      tr('每个产出'),
                      formatRate(g.baseOutput * _engine.globalMultiplier),
                    ),
                    if (wide) ...<Widget>[
                      _barStat(tr('已购买'), '×${_engine.save.countOf(g.id)}'),
                      _barStat(
                        tr('涨价'),
                        '${((g.costGrowth - 1) * 100).toStringAsFixed(0)}% / ${tr('个')}',
                      ),
                      _barStat(
                        tr('全局倍率'),
                        '×${_engine.globalMultiplier.toStringAsFixed(2)}',
                      ),
                    ],
                  ],
                );
              },
            ),
    );
  }

  /// 详情横条里的单组「标签 + 数值」。
  Widget _barStat(String k, String v) {
    return Padding(
      padding: const EdgeInsets.only(left: 18),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(k, style: t.styles['label']!.copyWith(color: t.textSecondary)),
          const SizedBox(height: 2),
          Text(
            v,
            style: t
                .numeric(t.styles['label']!)
                .copyWith(color: t.textPrimary, fontWeight: FontWeight.w600),
          ),
        ],
      ),
    );
  }

  /// 窄屏详情：BottomSheet 复用同一份正文（§5「compact: BottomSheet 详情」）。
  Future<void> _showDetailSheet(Generator g) async {
    await _showOverlay<void>(
      () => showModalBottomSheet<void>(
        context: context,
        backgroundColor: t.surface,
        isScrollControlled: true,
        builder: (BuildContext ctx) => Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
          child: _detailBody(g, portraitSize: 120, showSpacer: false),
        ),
      ),
    );
  }

  Widget _detailBody(
    Generator g, {
    required double portraitSize,
    bool showSpacer = true,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Center(
          child: CellPortrait(
            id: g.id,
            visual: g.visual,
            size: portraitSize,
            time: _time,
            lod: PortraitLod.high,
          ),
        ),
        const SizedBox(height: 16),
        Text(
          g.name,
          style: t.styles['headline']!.copyWith(color: t.textPrimary),
        ),
        const SizedBox(height: 6),
        Text(
          g.line == ContentLine.bio ? tr('生物线 · 原生质') : tr('符号线 · 符号'),
          style: t.styles['label']!.copyWith(
            color: t.currency(
              isSymbol: g.line == ContentLine.symbol,
              colorblind: _cb,
            ),
          ),
        ),
        const SizedBox(height: 14),
        Text(
          g.desc,
          style: t.styles['body']!.copyWith(
            color: t.textSecondary,
            height: 1.5,
          ),
        ),
        if (showSpacer) const Spacer() else const SizedBox(height: 16),
        _kv(tr('单价'), formatNumber(_engine.generatorPrice(g, 1))),
        _kv(tr('每个产出'), formatRate(g.baseOutput * _engine.globalMultiplier)),
        _kv(tr('已购买'), '×${_engine.save.countOf(g.id)}'),
        _kv(tr('涨价'), '${((g.costGrowth - 1) * 100).toStringAsFixed(0)}% / ${tr('个')}'),
        _kv(tr('全局倍率'), '×${_engine.globalMultiplier.toStringAsFixed(2)}'),
      ],
    );
  }

  Widget _kv(String k, String v) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: <Widget>[
          Text(k, style: t.styles['label']!.copyWith(color: t.textSecondary)),
          Text(
            v,
            style: t
                .numeric(t.styles['label']!)
                .copyWith(color: t.textPrimary, fontWeight: FontWeight.w600),
          ),
        ],
      ),
    );
  }

  // ------------------------------------------------------------------ S8 引导

  Widget _guideCard() {
    final bool firstStep = _guideStep == 0;
    final Generator? first = widget.content.generators.isEmpty
        ? null
        : widget.content.generators.first;
    final String text = firstStep
        ? tr('点击视野任意位置收割原生质')
        : (first == null ? tr('在下方列表购买一个生成器') : '${tr('在下方购买「')}${first.name}${tr('」，让收割自动进行')}');

    return Container(
      constraints: const BoxConstraints(maxWidth: 460),
      padding: const EdgeInsets.fromLTRB(16, 10, 8, 10),
      decoration: BoxDecoration(
        color: t.surfaceAlt,
        border: Border.all(color: t.protoplasm.withValues(alpha: 0.5)),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Text(
            '${_guideStep + 1}/2',
            style: t.numeric(t.styles['label']!).copyWith(color: t.protoplasm),
          ),
          const SizedBox(width: 12),
          Flexible(
            child: Text(
              text,
              style: t.styles['body']!.copyWith(color: t.textPrimary),
            ),
          ),
          const SizedBox(width: 4),
          TextButton(
            onPressed: _skipGuide,
            child: Text(
              tr('跳过'),
              style: t.styles['label']!.copyWith(color: t.textSecondary),
            ),
          ),
        ],
      ),
    );
  }

  // ------------------------------------------------------------------ S7 离线

  Future<void> _showOffline(OfflineReport off) async {
    await _showOverlay<void>(
      () => showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (BuildContext ctx) => Dialog(
          backgroundColor: t.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(4),
            side: BorderSide(color: t.line),
          ),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 400),
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      CellPortrait(
                        id: 'offline',
                        visual: widget.content.generators.isNotEmpty
                            ? widget.content.generators.first.visual
                            : PortraitVisual.fallback,
                        size: 56,
                        time: _time,
                      ),
                      const SizedBox(width: 12),
                      Text(
                        tr('离线结算'),
                        style: t.styles['headline']!.copyWith(
                          color: t.textPrimary,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  _kv(tr('离开时长'), formatDuration(off.elapsed.inSeconds)),
                  _kv(
                    tr('计入上限'),
                    '${formatDuration(off.cap.inSeconds)}'
                        '${off.capped ? tr('（已封顶）') : ''}',
                  ),
                  const Divider(height: 24),
                  Text(
                    '+${formatNumber(off.protoplasm)}${tr(' 原生质')}',
                    style: t
                        .numeric(t.styles['title']!)
                        .copyWith(
                          color: t.currency(isSymbol: false, colorblind: _cb),
                        ),
                  ),
                  if (off.symbol > 0)
                    Text(
                      '+${formatNumber(off.symbol)}${tr(' 符号')}',
                      style: t
                          .numeric(t.styles['title']!)
                          .copyWith(
                            color: t.currency(isSymbol: true, colorblind: _cb),
                          ),
                    ),
                  const SizedBox(height: 20),
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton(
                      onPressed: () => Navigator.of(ctx).pop(),
                      child: Text(
                        tr('继续观测'),
                        style: t.styles['title']!.copyWith(color: t.protoplasm),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _openLogs() async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (BuildContext _) => LogsScreen(
          tokens: t,
          engine: _engine,
          book: _book,
          eras: widget.content.eras,
        ),
      ),
    );
    if (mounted) setState(() {});
  }

  Future<void> _openAchievements() async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (BuildContext _) => AchievementsScreen(
          content: widget.content,
          tokens: t,
          engine: _engine,
        ),
      ),
    );
    if (mounted) {
      _saveNow();
      setState(() {});
    }
  }

  Future<void> _openTree() async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (BuildContext _) =>
            TreeScreen(content: widget.content, tokens: t, engine: _engine),
      ),
    );
    if (mounted) {
      _spawnCritters();
      _saveNow();
      setState(() {});
    }
  }

  // ------------------------------------------------------------------ S5 奇点

  Future<void> _openPrestige() async {
    if (!_engine.canPrestige) {
      _toast('${tr('原生质不足 ')}${formatNumber(kCoreThreshold)}${tr('，暂时无法重置')}', t.warning);
      return;
    }
    bool armed = false;
    Timer? disarm;

    await _showOverlay<void>(
      () => showDialog<void>(
        context: context,
        builder: (BuildContext ctx) => StatefulBuilder(
          builder: (BuildContext ctx, StateSetter setLocal) {
            final double gain = _engine.pendingCore;
            final double before = _engine.prestigeMultiplier;
            final double after = Curves.prestigeMultiplier(
              (_engine.save.core + gain).floor(),
            );

            return Dialog(
              backgroundColor: t.surface,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(4),
                side: BorderSide(color: t.line),
              ),
              child: Stack(
                children: <Widget>[
                  // S5 粒子场背景：只做表现，不参与命中测试。
                  Positioned.fill(
                    child: IgnorePointer(
                      child: CustomPaint(
                        painter: ParticleFieldPainter(
                          time: _time,
                          accent: t.symbol,
                          animate: !_reduced,
                        ),
                      ),
                    ),
                  ),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 420),
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Row(
                            children: <Widget>[
                              CellPortrait(
                                id: 'core',
                                visual: PortraitVisual.fallback,
                                size: 56,
                                time: _time,
                              ),
                              const SizedBox(width: 12),
                              Text(
                                tr('奇点重置'),
                                style: t.styles['headline']!.copyWith(
                                  color: t.textPrimary,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 18),
                          Text(
                            tr('可结出晶核'),
                            style: t.styles['label']!.copyWith(
                              color: t.textSecondary,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '◇ ${formatNumber(gain)}',
                            style: t
                                .numeric(t.styles['display']!)
                                .copyWith(color: t.symbol),
                          ),
                          const SizedBox(height: 14),
                          _kv(tr('倍率公式'), tr('1 + 0.05 × √晶核')),
                          _kv(tr('当前倍率'), '×${before.toStringAsFixed(2)}'),
                          _kv(tr('重置后倍率'), '×${after.toStringAsFixed(2)}'),
                          const Divider(height: 24),
                          Text(
                            '${tr('本局的原生质、符号、生成器与已解锁节点都会清空；')}'
                            '${tr('晶核与设置保留。')}',
                            style: t.styles['body']!.copyWith(
                              color: t.textSecondary,
                              height: 1.5,
                            ),
                          ),
                          const SizedBox(height: 20),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.end,
                            children: <Widget>[
                              TextButton(
                                onPressed: () => Navigator.of(ctx).pop(),
                                child: Text(
                                  tr('取消'),
                                  style: t.styles['label']!.copyWith(
                                    color: t.textSecondary,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              SizedBox(
                                height: 38,
                                child: TextButton(
                                  style: TextButton.styleFrom(
                                    backgroundColor:
                                        (armed ? t.danger : t.symbol)
                                            .withValues(
                                              alpha: armed ? 0.28 : 0.18,
                                            ),
                                    side: BorderSide(
                                      color: (armed ? t.danger : t.symbol)
                                          .withValues(alpha: 0.6),
                                    ),
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(3),
                                    ),
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 14,
                                    ),
                                  ),
                                  onPressed: () {
                                    if (!armed) {
                                      setLocal(() => armed = true);
                                      disarm?.cancel();
                                      // 3 秒对双击确认太短：Android uiautomator dump
                                      // 加截图取证会吃掉大半窗口，实测截到时已退回。
                                      // 8 秒仍足够防止误触，且能与取证时序共存。
                                      disarm = Timer(
                                        const Duration(seconds: 8),
                                        () {
                                          if (ctx.mounted) {
                                            setLocal(() => armed = false);
                                          }
                                        },
                                      );
                                      return;
                                    }
                                    disarm?.cancel();
                                    final SaveV1? now = _engine.prestige();
                                    Navigator.of(ctx).pop();
                                    if (now != null) {
                                      _spawnCritters();
                                      _saveNow();
                                      _toast(
                                        '${tr('已重置：获得 ◇')}${formatNumber(gain)}'
                                        '${tr('，倍率 ×')}${after.toStringAsFixed(2)}',
                                        t.symbol,
                                      );
                                    }
                                  },
                                  child: Text(
                                    armed ? tr('再点一次确认') : tr('重置并结核'),
                                    style: t.styles['title']!.copyWith(
                                      color: armed ? t.danger : t.symbol,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
    disarm?.cancel();
  }

  // ------------------------------------------------------------------ 设置

  Future<void> _openSettings() async {
    await _showOverlay<void>(
      () => showModalBottomSheet<void>(
        context: context,
        backgroundColor: t.surface,
        // 桌面断点下默认的 9/16 屏高只有 405dp，装不下「3 开关 + 快捷键 + 6 个动作
        // + 存档路径」（实测溢出 272px），底部动作会被裁掉——玩家只看到开关，
        // 以为没有存档功能。改成可滚动 + 最高 86% 屏高，桌面限制宽度不拉满。
        isScrollControlled: true,
        constraints: const BoxConstraints(maxWidth: 560),
        builder: (BuildContext ctx) => StatefulBuilder(
          builder: (BuildContext ctx, StateSetter setSheet) {
            Widget sw(String label, bool value, ValueChanged<bool> onChanged) {
              return Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: <Widget>[
                  Text(
                    label,
                    style: t.styles['body']!.copyWith(color: t.textPrimary),
                  ),
                  Switch(
                    value: value,
                    activeThumbColor: t.protoplasm,
                    onChanged: (bool v) {
                      onChanged(v);
                      setSheet(() {});
                      setState(() {});
                      _saveNow();
                    },
                  ),
                ],
              );
            }

            return SafeArea(
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: MediaQuery.of(ctx).size.height * 0.86,
                ),
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(20, 6, 20, 0),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        tr('设置'),
                        style: t.styles['headline']!.copyWith(
                          color: t.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Row(
                        children: <Widget>[
                          Text(
                            tr('语言'),
                            style: t.styles['body']!
                                .copyWith(color: t.textPrimary),
                          ),
                          const SizedBox(width: 12),
                          DropdownButton<String>(
                            value: LanguagePack.current.locale,
                            dropdownColor: t.surface,
                            items: <DropdownMenuItem<String>>[
                              DropdownMenuItem<String>(
                                value: 'zh',
                                child: Text(tr('简体中文')),
                              ),
                              DropdownMenuItem<String>(
                                value: 'en',
                                child: Text(tr('英文')),
                              ),
                            ],
                            onChanged: (String? v) {
                              if (v == null ||
                                  v == LanguagePack.current.locale) {
                                return;
                              }
                              _engine.save.locale = v;
                              _saveNow();
                              widget.onLocaleChanged?.call(v);
                            },
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      sw(tr('减弱动效'), _engine.save.reducedMotion, (bool v) {
                        _engine.save.reducedMotion = v;
                      }),
                      sw(tr('色盲模式'), _engine.save.colorBlindMode, (bool v) {
                        _engine.save.colorBlindMode = v;
                      }),
                      sw(tr('音效与背景音乐'), _engine.save.soundEnabled, (bool v) {
                        _engine.save.soundEnabled = v;
                        if (v) {
                          Sfx.warmUp();
                          Bgm.syncToEra(
                            _engine.save.eraIndex,
                            enabled: true,
                          );
                        } else {
                          Bgm.setEnabled(false);
                        }
                        _saveNow();
                      }),
                      const Divider(height: 12),
                      // F10：帮助页列出快捷键
                      Text(
                        tr('键盘快捷键'),
                        style: t.styles['body']!.copyWith(color: t.textPrimary),
                      ),
                      const SizedBox(height: 2),
                      for (final String line in <String>[
                        tr('空格 = 收割视口'),
                        tr('1 / 2 / 3 = 观测 / 谱系 / 成就'),
                        tr('Esc = 关闭浮层'),
                      ])
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 0),
                          child: Text(
                            line,
                            style: t.styles['label']!.copyWith(
                              color: t.textSecondary,
                            ),
                          ),
                        ),
                      const Divider(height: 12),
                      _sheetAction(tr('导出存档（复制到剪贴板）'), () async {
                        final SaveStore? s = widget.store;
                        final String text = s != null
                            ? s.exportText(_engine.save)
                            : '${_engine.save.toJson()}';
                        await Clipboard.setData(ClipboardData(text: text));
                        if (ctx.mounted) Navigator.of(ctx).pop();
                        _toast(tr('存档已复制到剪贴板'), t.positive);
                      }),
                      _sheetAction(tr('从剪贴板导入'), () async {
                        final ClipboardData? data = await Clipboard.getData(
                          Clipboard.kTextPlain,
                        );
                        final String? text = data?.text;
                        if (text == null || text.isEmpty) {
                          _toast(tr('剪贴板为空'), t.warning);
                          return;
                        }
                        final SaveStore? s = widget.store;
                        if (s == null) {
                          _toast(tr('本次会话没有可用的存档通道'), t.warning);
                          return;
                        }
                        try {
                          final SaveV1 imported = s.importText(text);
                          _engine.save = imported;
                          _spawnCritters();
                          _saveNow();
                          if (ctx.mounted) Navigator.of(ctx).pop();
                          _toast(tr('已导入存档'), t.positive);
                        } on ContentException catch (e) {
                          _toast('${tr('导入失败：')}${e.message}', t.dangerFor(_cb));
                        }
                      }),
                      _sheetAction(
                        '${tr('清空培养皿（')}${_engine.save.placed.length}${tr(' 个物种）')}',
                        () {
                          _engine.clearDish();
                          _saveNow();
                          setState(() {});
                          Navigator.of(ctx).pop();
                          _toast(tr('培养皿已清空'), t.warning);
                        },
                      ),
                      _sheetAction(tr('存档管理（新建 / 切换 / 删除）'), () {
                        Navigator.of(ctx).pop();
                        _showSlotManager(context);
                      }),
                      // v1.13：开场动画原先只在"从未落盘过"的新档播一次，
                      // 老玩家永远看不到，误以为游戏没有开场。这里给一个回放入口。
                      _sheetAction(tr('重看开场档案'), () {
                        Navigator.of(ctx).pop();
                        Navigator.of(context).push(
                          PageRouteBuilder<void>(
                            opaque: true,
                            pageBuilder:
                                (
                                  BuildContext _,
                                  Animation<double> _,
                                  Animation<double> _,
                                ) => IntroOverlay(
                                  tokens: t,
                                  reducedMotion: _reduced,
                                  onDone: () =>
                                      Navigator.of(context).maybePop(),
                                ),
                          ),
                        );
                      }),
                      _sheetAction(tr('重置进度'), () async {
                        final bool? ok = await _confirmReset(ctx);
                        if (ok != true) return;
                        final SaveV1 fresh = SaveV1(
                          reducedMotion: _engine.save.reducedMotion,
                          colorBlindMode: _engine.save.colorBlindMode,
                          onboardingDone: true,
                        );
                        _engine.save = fresh;
                        widget.store?.clear();
                        _spawnCritters();
                        _saveNow();
                        if (ctx.mounted) Navigator.of(ctx).pop();
                        _toast(tr('进度已重置'), t.warning);
                      }),
                      const SizedBox(height: 8),
                      Text(
                        widget.store == null
                            ? (widget.autoOpenSettings
                                  ? tr('存档：取证模式（不读盘、不落盘）')
                                  : tr('存档：本次会话不落盘（找不到可写目录）'))
                            : '${tr('存档路径：')}${widget.store!.path}',
                        style: t.styles['label']!.copyWith(
                          color: t.textDisabled,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _sheetAction(String label, VoidCallback onTap) {
    return Align(
      alignment: Alignment.centerLeft,
      child: TextButton(
        onPressed: onTap,
        style: TextButton.styleFrom(
          padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 0),
          alignment: Alignment.centerLeft,
        ),
        child: Text(
          label,
          style: t.styles['body']!.copyWith(color: t.textPrimary),
        ),
      ),
    );
  }

  Future<bool?> _confirmReset(BuildContext ctx) {
    return _showOverlay<bool?>(
      () => showDialog<bool>(
        context: ctx,
        builder: (BuildContext dctx) => AlertDialog(
          backgroundColor: t.surface,
          title: Text(
            tr('重置进度？'),
            style: t.styles['title']!.copyWith(color: t.textPrimary),
          ),
          content: Text(
            tr('当前原生质与已解锁内容将清空，不可撤销。'),
            style: t.styles['body']!.copyWith(color: t.textSecondary),
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(dctx).pop(false),
              child: Text(
                tr('取消'),
                style: t.styles['label']!.copyWith(color: t.textSecondary),
              ),
            ),
            TextButton(
              onPressed: () => Navigator.of(dctx).pop(true),
              child: Text(
                tr('确定重置'),
                style: t.styles['label']!.copyWith(color: t.dangerFor(_cb)),
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _toast(String message, Color color) {
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(
        content: Text(message, style: t.styles['body']!.copyWith(color: color)),
        backgroundColor: t.surfaceAlt,
        duration: const Duration(seconds: 3),
        // 浮起式，底部留白避开底栏与手势条。
        behavior: SnackBarBehavior.floating,
        // v1.13：底栏高 58，再加安卓手势条的安全区。原来写死 92，
        // 在带手势条的机型上刚好压在底栏上沿；现在按实际安全区算。
        margin: EdgeInsets.only(
          left: 16,
          right: 16,
          bottom: Platform.isAndroid
              ? 58 + MediaQuery.viewPaddingOf(context).bottom + 10
              : 24,
        ),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
      ),
    );
  }
}

/// 视口三层：背景（格栅 + 时代色晕）→ 生物层（按 y 排序做景深）→ 前景（涟漪 + 浮字）。
/// 视口与生成器列表之间的分割条。
///
/// 用户反馈「下方这块不能伸缩」：原先列表高度写死 220dp，长屏浪费、短屏挤压。
/// 这里给一条 10dp 的可拖动横条（视觉只有 3dp，热区按 §UI 规格 §7 放大到 ≥44dp 太厚，
/// 所以横向拉满、纵向 10dp 已经是折中：桌面鼠标好点，触摸也够得着）。
class _ListSplitter extends StatelessWidget {
  const _ListSplitter({
    required this.onDelta,
    required this.color,
    this.axis = Axis.vertical,
  });

  final void Function(double delta) onDelta;

  /// 分割条颜色，由调用方从 theme.json 读到的 t.line 传入（代码里不写死色值）。
  final Color color;

  /// **拖拽轴**：`Axis.horizontal` = 竖条、左右拖（改宽度）；
  /// `Axis.vertical` = 横条、上下拖（改高度）。
  final Axis axis;

  @override
  Widget build(BuildContext context) {
    final bool horizontalDrag = axis == Axis.horizontal;
    return MouseRegion(
      cursor: horizontalDrag
          ? SystemMouseCursors.resizeLeftRight
          : SystemMouseCursors.resizeUpDown,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onHorizontalDragUpdate: horizontalDrag
            ? (DragUpdateDetails d) => onDelta(d.delta.dx)
            : null,
        onVerticalDragUpdate: horizontalDrag
            ? null
            : (DragUpdateDetails d) => onDelta(d.delta.dy),
        child: SizedBox(
          width: horizontalDrag ? 10 : null,
          height: horizontalDrag ? null : 10,
          child: Center(
            child: Container(
              width: horizontalDrag ? 3 : null,
              height: horizontalDrag ? null : 3,
              margin: horizontalDrag
                  ? const EdgeInsets.symmetric(vertical: 24)
                  : const EdgeInsets.symmetric(horizontal: 24),
              decoration: BoxDecoration(
                color: color,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 微观观测层级：仅作用于「被聚焦的那一个物种」。
/// 2.0–3.5 看膜与核；3.5–5.5 再看线粒体；≥5.5 全细胞器（液泡/核糖体）。
int _microTier(double scale) {
  if (scale >= 5.5) return 3;
  if (scale >= 3.5) return 2;
  return 1;
}

PortraitVisual _visualForTier(PortraitVisual v, int tier) {
  if (v.organs.isEmpty || tier >= 3) return v;
  final Set<OrganKind> allowed = tier == 1
      ? <OrganKind>{OrganKind.nucleus}
      : <OrganKind>{OrganKind.nucleus, OrganKind.mito};
  final List<OrganKind> organs = v.organs
      .where((OrganKind o) => allowed.contains(o))
      .toList(growable: true);
  if (organs.isEmpty) organs.add(v.organs.first);
  return PortraitVisual(
    form: v.form,
    palette: v.palette,
    organs: organs,
    ornament: v.ornament,
    size: v.size,
    motion: v.motion,
  );
}

class _ViewportPainter extends CustomPainter {
  _ViewportPainter({
    required this.critters,
    required this.ripples,
    required this.floats,
    required this.accent,
    required this.gridStep,
    this.dish = _DishLayout.fallback,
    required this.bg,
    required this.line,
    required this.textStyle,
    required this.time,
    required this.animate,
    required this.useShader,
    required this.placed,
    required this.content,
    this.hoveredId,
    this.draggedId,
    this.selectedId,
    this.viewScale = 1.0,
    this.viewPan = Offset.zero,
    this.signals = const <_Signal>[],
  });

  final List<_Critter> critters;
  final List<_Ripple> ripples;
  final List<_FloatText> floats;
  final Color accent;
  final double gridStep;

  /// v1.11 培养皿布局（列×行 + 单格尺寸 + 原点），与物种锚点对齐。
  final _DishLayout dish;
  final Color bg;
  final Color line;
  final TextStyle textStyle;
  final double time;

  /// 减弱动效开启时为 false：不呼吸、不漂移，浮字不做上浮动画。
  final bool animate;

  /// P5：expanded 且未减弱动效且 shader 可用时，用 cytoplasm 画背景。
  final bool useShader;

  /// 培养皿：生成器 id → 归一化坐标。
  final Map<String, List<double>> placed;
  final ContentBundle content;

  /// 当前悬停的图元 id（`g.seep#0` 形式）。F4：悬停高亮 + 名称浮签。
  final String? hoveredId;

  /// v1.10 正在被拖动的图元 id：画虚线牵引圈，让「可拖」可感知。
  final String? draggedId;

  /// 主界面点选中的图元 id（收割时设置）。放大后优先聚焦它。
  final String? selectedId;

  /// 相机：缩放与平移。背景与网格不参与变换（网格是「目镜刻度」，
  /// 跟着移动会像画面在漂），生物层与培养皿层跟着变。
  final double viewScale;
  final Offset viewPan;

  /// 正在飞行的细胞间信号。绘制在生物层**之下**，避免遮住细胞本体。
  final List<_Signal> signals;

  /// 构成视图：点选中的物种 id + 当前展开层级的直接子节点。
  /// 两者都为空时不绘制任何子节点 —— 未点选时看不到内部结构。

  /// 放大到微观尺度时唯一进入「剖面模式」的图元。
  /// 优先级：悬停 > 点选 > 离视口中心最近；其他物种始终保持宏观原貌。
  _Critter? _focusOf(Size size) {
    if (viewScale < 2.0 || critters.isEmpty) return null;
    if (hoveredId != null) {
      for (final _Critter c in critters) {
        if (c.id == hoveredId) return c;
      }
    }
    if (selectedId != null) {
      for (final _Critter c in critters) {
        if (c.id == selectedId) return c;
      }
    }
    final Offset centerWorld =
        (Offset(size.width / 2, size.height / 2) - viewPan) / viewScale;
    _Critter best = critters.first;
    double bestD = double.infinity;
    for (final _Critter c in critters) {
      final double d =
          (Offset(c.x * size.width, c.y * size.height) - centerWorld).distance;
      if (d < bestD) {
        bestD = d;
        best = c;
      }
    }
    return best;
  }

  /// 透明领地：读出「这一小片剖面属于这条鱼」，边界不遮住旁边的物种。
  void _paintTerritory(Canvas canvas, Size size, _Critter c) {
    final Rect box = _critterBoxOf(c, size);
    final Rect territory = Rect.fromCenter(
      center: box.center,
      width: box.width * 3.0,
      height: box.height * 3.0,
    );
    canvas.drawOval(
      territory,
      Paint()..color = accent.withValues(alpha: 0.045),
    );
    canvas.drawOval(
      territory,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6 / viewScale
        ..color = accent.withValues(alpha: 0.38),
    );
    canvas.drawOval(
      territory.inflate(box.width * 0.28),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.9 / viewScale
        ..color = accent.withValues(alpha: 0.16),
    );
  }

  @override
  void paint(Canvas canvas, Size size) {
    final Rect full = Offset.zero & size;

    canvas.drawRect(full, Paint()..color = bg);
    // P5：shader 路径优先；失败或未启用时退回原静态径向渐变，画面不空。
    final ui.FragmentShader? bgShader = useShader
        ? EffectShaders.cytoplasm(
            size: size,
            time: animate ? time : 0,
            accent: accent,
          )
        : null;
    if (bgShader != null) {
      canvas.drawRect(full, Paint()..shader = bgShader);
    } else {
      canvas.drawRect(
        full,
        Paint()
          ..shader = RadialGradient(
            center: const Alignment(0, -0.25),
            radius: 1.05,
            colors: <Color>[
              accent.withValues(alpha: 0.10),
              bg.withValues(alpha: 0.0),
            ],
          ).createShader(full),
      );
    }
    final Paint grid = Paint()
      ..color = line.withValues(alpha: 0.55)
      ..strokeWidth = 0.7;
    for (double x = 0; x <= size.width; x += gridStep) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), grid);
    }
    for (double y = 0; y <= size.height; y += gridStep) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), grid);
    }

    // ---- 相机：以下生物层/培养皿层按 scale+pan 绘制
    canvas.save();
    canvas.translate(viewPan.dx, viewPan.dy);
    canvas.scale(viewScale);

    // v1.13 培养皿格子：直接按每个图元自带的 home/cell 画它自己的格子。
    // 之前是另算一遍 cols×rows 网格，一旦图元列表与「已购物种数」不同步
    // （重建时机、时代过滤），格线就会和产物错位甚至只剩一个外框。
    // 现在格线来自同一份数据，天然对齐；同格去重避免透明度叠加。
    if (critters.isNotEmpty) {
      // v1.13.4：格子改成**细描边 + 极淡填充**。之前只设了 color 没设 style，
      // drawRect 默认 fill，于是每个格子都成了半透明贴纸，整块培养皿像贴了
      // 一堆玻璃片（用户截图里那一格格方块就是这么来的）。
      final Paint cell = Paint()
        ..style = PaintingStyle.stroke
        ..color = line.withValues(alpha: 0.55)
        ..strokeWidth = 0.9 / viewScale; // 屏幕上线宽恒定，缩放不糊
      final Paint cellFill = Paint()
        ..style = PaintingStyle.fill
        ..color = line.withValues(alpha: 0.06);
      final Paint ghostFill = Paint()
        ..style = PaintingStyle.fill
        ..color = line.withValues(alpha: 0.025);
      final Paint ghostLine = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.9 / viewScale
        ..color = line.withValues(alpha: 0.28);
      final Paint frame = Paint()
        ..style = PaintingStyle.stroke
        ..color = accent.withValues(alpha: 0.32)
        ..strokeWidth = 1.6 / viewScale;
      final Set<String> drawn = <String>{};
      Rect? bounds;
      for (final _Critter c in critters) {
        final String key =
            '${c.home.dx.toStringAsFixed(4)}:${c.home.dy.toStringAsFixed(4)}';
        if (!drawn.add(key)) continue;
        final Rect cellRect = Rect.fromCenter(
          center: Offset(c.home.dx * size.width, c.home.dy * size.height),
          width: c.cellW * size.width,
          height: c.cellH * size.height,
        );
        bounds = bounds == null ? cellRect : bounds.expandToInclude(cellRect);
        final RRect rr = RRect.fromRectAndRadius(
          cellRect.deflate(2),
          Radius.circular(math.min(18, cellRect.shortestSide * 0.10)),
        );
        // v1.13.8：空位（本时代还没拥有的物种）用更淡的底和虚线感的细边，
        // 与「已拥有」的实格子区分开，一眼看得出还有多少没养。
        canvas.drawRRect(rr, c.owned ? cellFill : ghostFill);
        canvas.drawRRect(rr, c.owned ? cell : ghostLine);
      }
      if (bounds != null) canvas.drawRect(bounds, frame);
    } else if (dish.cols > 0 && dish.rows > 0) {
      final Paint cell = Paint()
        ..color = line.withValues(alpha: 0.75)
        ..strokeWidth = 0.9 / viewScale; // 屏幕上线宽恒定，缩放不糊
      final Paint frame = Paint()
        ..color = accent.withValues(alpha: 0.28)
        ..strokeWidth = 1.6 / viewScale;
      final double x0 = size.width * dish.x0;
      final double xw = size.width * dish.cellW * dish.cols;
      final double y0 = size.height * dish.y0;
      final double yh = size.height * dish.cellH * dish.rows;
      final double cw = size.width * dish.cellW;
      final double ch = size.height * dish.cellH;
      for (int i = 0; i <= dish.cols; i++) {
        canvas.drawLine(
          Offset(x0 + i * cw, y0),
          Offset(x0 + i * cw, y0 + yh),
          i == 0 || i == dish.cols ? frame : cell,
        );
      }
      for (int j = 0; j <= dish.rows; j++) {
        canvas.drawLine(
          Offset(x0, y0 + j * ch),
          Offset(x0 + xw, y0 + j * ch),
          j == 0 || j == dish.rows ? frame : cell,
        );
      }
    }

    // 细胞间信号画在生物层之下：连线不该盖住细胞本体
    _paintSignals(canvas, size);

    // v1.6：只有被聚焦的那一个物种进入微观剖面；其他物种照常显示。
    final _Critter? focus = _focusOf(size);
    Rect? territoryRect;
    if (focus != null) {
      _paintTerritory(canvas, size, focus);
      final Rect fb = _critterBoxOf(focus, size);
      territoryRect = Rect.fromCenter(
        center: fb.center,
        width: fb.width * 3.0,
        height: fb.height * 3.0,
      );
    }

    final List<_Critter> sorted = List<_Critter>.of(critters)
      ..sort((_Critter a, _Critter b) => a.y.compareTo(b.y));

    // §3 P3：按同屏图元数统一降 LOD。探针与视口共用 lodForCount 口径。
    final int visibleCount = critters.length + placed.length;

    for (final _Critter c in sorted) {
      final double depth = c.y.clamp(0.0, 1.0);
      // v1.12：图元尺寸由所属培养皿格子决定（≤ 格子 72%），保证格子罩得住、
      // 产物宽松不挤；生成/绘制/命中三处共用 _critterBase，绝不失真。
      final double base = _critterBase(c, size);
      // v1.13.5 性能：后期 60+ 物种、缩到 10%–20% 看全时，每个图元在屏幕上
      // 只有十几像素，却仍要画遮罩模糊（MaskFilter.blur）和出芽粒子 ——
      // 光栅化开销和整屏太大时会让帧时间飙到 100ms 以上，读作「画面一直抖」
      // （用户 2026-12-03 第 1 条）。屏幕边长 < 46px 时改走廉价路径：不画模糊
      // 光晕、不画出芽、强制低 LOD。像素上本来就看不出区别。
      final bool tiny = base * viewScale < 46;
      // 中心钳制在自己格子内，绝不越界占用邻格。
      final double minX = (c.home.dx - c.cellW / 2) * size.width + base / 2 + 2;
      final double maxX = (c.home.dx + c.cellW / 2) * size.width - base / 2 - 2;
      final double minY =
          (c.home.dy - c.cellH / 2) * size.height + base / 2 + 2;
      final double maxY =
          (c.home.dy + c.cellH / 2) * size.height - base / 2 - 2;
      final Offset center = Offset(
        (c.x * size.width).clamp(minX, maxX > minX ? maxX : minX),
        (c.y * size.height).clamp(minY, maxY > minY ? maxY : minY),
      );
      final Rect box = Rect.fromCenter(
        center: center,
        width: base,
        height: base,
      );
      // F4：悬停图元 → 外发光环（§UI 规格 §7「桌面悬停 → 外发光 + 名称浮签」）
      final bool isHovered = hoveredId != null && c.id == hoveredId;
      if (isHovered) {
        canvas.drawCircle(
          center,
          base * 0.62,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.6
            ..color = accent.withValues(alpha: 0.85),
        );
        canvas.drawCircle(
          center,
          base * 0.62,
          Paint()
            ..color = accent.withValues(alpha: 0.10)
            ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 6.0),
        );
      }
      // v1.10 拖动反馈：被抓住的图元画虚线牵引圈 + 柔光，明确"我正在拖它"
      if (draggedId != null && c.id == draggedId) {
        final Paint tether = Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.8
          ..color = accent.withValues(alpha: 0.9);
        const double dash = 6;
        final Path ring = Path()
          ..addOval(Rect.fromCircle(center: center, radius: base * 0.72));
        for (final ui.PathMetric m in ring.computeMetrics()) {
          double at = 0;
          while (at < m.length) {
            canvas.drawPath(
              m.extractPath(at, math.min(at + dash, m.length)),
              tether,
            );
            at += dash * 2;
          }
        }
        canvas.drawCircle(
          center,
          base * 0.72,
          Paint()
            ..color = accent.withValues(alpha: 0.12)
            ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 10),
        );
      }
      // v1.1 细胞间行为（1）：收到信号的余辉 —— 实心柔光 + 一圈细边
      // （早先只画一圈细线，在密集图元里读不出来，像随手描的圈）
      if (c.glow > 0.03) {
        if (!tiny) {
          canvas.drawCircle(
            center,
            base * 0.70,
            Paint()
              ..color = accent.withValues(alpha: 0.30 * c.glow)
              ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 9),
          );
        }
        canvas.drawCircle(
          center,
          base * 0.66,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.6
            ..color = accent.withValues(alpha: 0.75 * c.glow),
        );
      }
      // v1.3 细胞结构（宏观+微观双尺度）：放大到一定程度时，把宏观形态
      // （鱼/珊瑚/三叶虫）「细胞化」成单细胞，并强制高 LOD 让细胞器
      // （细胞核/线粒体/液泡）完整绘制。否则放大后看到的还是「鱼」，看不出
      // 「膜包细胞质、内有细胞器」的构造逻辑。
      final bool microscopic = focus != null && c.id == focus.id;
      final int tier = microscopic ? _microTier(viewScale) : 0;
      final PortraitLod cellLod = microscopic
          ? PortraitLod.high
          : (tiny
                ? PortraitLod.low
                : lodForCount(visibleCount, depth));
      final PortraitVisual drawVisual = microscopic
          ? _visualForTier(c.visual.cellified(), tier)
          : c.visual;
      // v1.13.8：空位（还没拥有的物种）画完再盖一层背景色，做出「淡出」效果。
      // 不用 saveLayer —— 每个图元一次离屏渲染正是后期掉帧的元凶，这里只用
      // 一次带 alpha 的椭圆填充，代价可忽略。
      PortraitPainter.paint(
        canvas,
        box,
        drawVisual,
        id: c.id,
        time: animate ? time : 0,
        lod: cellLod,
      );
      if (!c.owned) {
        canvas.drawOval(
          box.inflate(6),
          Paint()..color = bg.withValues(alpha: 0.34),
        );
      }
      // 原先这里每图元套一次 saveLayer(白色 alpha)，在 51 图元时单就
      // 这一项就要 42.8ms。它只是把近景图元提亮，改成一次直接绘制即可。
      canvas.drawOval(
        box,
        Paint()..color = Colors.white.withValues(alpha: 0.03 + 0.05 * depth),
      );
      // v1.1 细胞间行为（2）：出芽 —— 身侧鼓出一个小圆再缩回。
      // 纯表现，不改持有量，也不参与数值，所以不会动摇任何余额/速率断言。
      if (animate && !tiny) {
        final double budIn = (time + c.budPhase) % 6.0;
        if (budIn < 0.9) {
          final double g = math.sin(math.pi * budIn / 0.9); // 0→1→0
          final Offset dir = Offset(math.cos(c.phase), math.sin(c.phase));
          final Offset at = center + dir * (base * (0.50 + 0.30 * g));
          canvas.drawCircle(
            at,
            base * 0.20 * g,
            Paint()..color = accent.withValues(alpha: 0.55 * g),
          );
          canvas.drawCircle(
            at,
            base * 0.20 * g,
            Paint()
              ..style = PaintingStyle.stroke
              ..strokeWidth = 1.0
              ..color = accent.withValues(alpha: 0.30 * g),
          );
        }
      }
    }

    // ---- F4：悬停名称浮签
    // 浮签改到 restore 之后画：它要贴在屏幕坐标上，跟着缩放会变成大字块。
    // （这里先记下要画的对象，绘制放在培养皿层之后）
    _Critter? hoveredCritter;
    Generator? hoveredGenerator;
    if (hoveredId != null) {
      final String contentId = hoveredId!.split('#').first;
      hoveredGenerator = content.generator(contentId);
      for (final _Critter c in critters) {
        if (c.id == hoveredId) {
          hoveredCritter = c;
          break;
        }
      }
    }

    // ---- 培养皿层（L6 标志性设计 A）：摆进视野的物种与其协同连线
    if (placed.isNotEmpty) {
      final List<String> ids = placed.keys.toList();
      final Paint bond = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6
        ..color = content.eras.isEmpty
            ? accent
            : accent.withValues(alpha: 0.55);
      for (int i = 0; i < ids.length; i++) {
        for (int j = i + 1; j < ids.length; j++) {
          final List<double> a = placed[ids[i]]!;
          final List<double> b = placed[ids[j]]!;
          final double dx = a[0] - b[0];
          final double dy = a[1] - b[1];
          if (math.sqrt(dx * dx + dy * dy) <= 0.22) {
            canvas.drawLine(
              Offset(a[0] * size.width, a[1] * size.height),
              Offset(b[0] * size.width, b[1] * size.height),
              bond,
            );
          }
        }
      }

      for (final String id in ids) {
        final Generator? g = content.generator(id);
        if (g == null) continue;
        final List<double> p = placed[id]!;
        final double s = 104;
        final Rect box = Rect.fromCenter(
          center: Offset(p[0] * size.width, p[1] * size.height),
          width: s,
          height: s,
        );
        canvas.drawCircle(
          box.center,
          s * 0.52,
          Paint()..color = accent.withValues(alpha: 0.07),
        );
        canvas.drawCircle(
          box.center,
          s * 0.52,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.2
            ..color = accent.withValues(alpha: 0.45),
        );
        PortraitPainter.paint(
          canvas,
          box,
          g.visual,
          id: id,
          time: animate ? time : 0,
          lod: lodForCount(visibleCount, 1.0),
        );
      }
    }

    // ---- 相机结束：涟漪、浮字、悬停浮签都在屏幕空间
    canvas.restore();

    // 微观剖面的标签贴在领地上沿（屏幕空间，不跟着缩放变字号）
    if (focus != null && territoryRect != null) {
      final Generator? g = content.generator(focus.id.split('#').first);
      final String label = g == null
          ? tr('微观剖面')
          : '${tr('微观剖面')} · ${g.name}${tr(' · 第 ')}${_microTier(viewScale)}${tr(' 层')}';
      final TextPainter tp = TextPainter(
        text: TextSpan(text: label, style: textStyle),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(
        canvas,
        territoryRect.topLeft * viewScale + viewPan - Offset(0, tp.height + 4),
      );
    }

    if (hoveredCritter != null && hoveredGenerator != null) {
      final Rect hbox = _critterBoxOf(hoveredCritter, size);
      // 世界坐标 → 屏幕坐标：浮签要贴在缩放后的位置上
      final Offset screenCenter = hbox.center * viewScale + viewPan;
      final double screenHalf = hbox.width / 2 * viewScale;
      final TextPainter tp = TextPainter(
        text: TextSpan(text: hoveredGenerator.name, style: textStyle),
        textDirection: TextDirection.ltr,
      )..layout();
      final Offset tip = Offset(
        (screenCenter.dx - tp.width / 2).clamp(2.0, size.width - tp.width - 2),
        (screenCenter.dy - screenHalf - tp.height - 6).clamp(
          2.0,
          size.height - tp.height - 2,
        ),
      );
      final Rect tipBox = Rect.fromLTWH(
        tip.dx - 6,
        tip.dy - 3,
        tp.width + 12,
        tp.height + 6,
      );
      canvas.drawRect(tipBox, Paint()..color = bg.withValues(alpha: 0.86));
      canvas.drawRect(
        tipBox,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.0
          ..color = accent.withValues(alpha: 0.55),
      );
      tp.paint(canvas, tip);
    }

    for (final _Ripple r in ripples) {
      final double p = ((time - r.start) / 0.4).clamp(0.0, 1.0);
      canvas.drawCircle(
        r.at,
        8 + 46 * _easeOut(p),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.6 * (1 - p) + 0.4
          ..color = accent.withValues(alpha: 0.55 * (1 - p)),
      );
    }

    for (final _FloatText f in floats) {
      final double p = ((time - f.start) / 0.6).clamp(0.0, 1.0);
      final TextPainter tp = TextPainter(
        text: TextSpan(
          text: f.text,
          style: textStyle.copyWith(
            color: f.color.withValues(alpha: 1 - p * p),
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(
        canvas,
        Offset(f.at.dx - tp.width / 2, f.at.dy - 26 - (animate ? 30 * p : 0)),
      );
    }
  }

  /// 信号脉冲：沿一条轻微弯曲的路径飞过去，尾部拖一段亮痕。
  ///
  /// 弧线而不是直线：直线在密集图元里会被读成"网格线"，弧线才像"传给隔壁"。
  void _paintSignals(Canvas canvas, Size size) {
    for (final _Signal s in signals) {
      final double p = ((time - s.start) / _kSignalLife).clamp(0.0, 1.0);
      final Offset a = _critterBoxOf(s.from, size).center;
      final Offset b = _critterBoxOf(s.to, size).center;
      final Offset d = b - a;
      final double len = d.distance;
      if (len < 2) continue;
      // 垂直方向的弯曲，长度相关
      final Offset bow = Offset(-d.dy / len, d.dx / len) * (len * 0.12);
      final Offset ctrl = Offset(
        (a.dx + b.dx) / 2 + bow.dx,
        (a.dy + b.dy) / 2 + bow.dy,
      );
      final Path path = Path()
        ..moveTo(a.dx, a.dy)
        ..quadraticBezierTo(ctrl.dx, ctrl.dy, b.dx, b.dy);
      final Color tint = s.crossLine
          ? Color.lerp(accent, const Color(0xFFFFFFFF), 0.45)!
          : accent;

      // 底层淡痕：整条路径先打底，让"路"存在但不喧宾夺主
      canvas.drawPath(
        path,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.2
          ..color = tint.withValues(alpha: 0.16),
      );

      // 已飞过的部分用亮线 + 亮点表示"信号在跑"
      for (final ui.PathMetric m in path.computeMetrics()) {
        final double head = m.length * p;
        final double tail = (head - m.length * 0.45).clamp(0.0, head);
        if (head - tail > 0.5) {
          canvas.drawPath(
            m.extractPath(tail, head),
            Paint()
              ..style = PaintingStyle.stroke
              ..strokeWidth = 2.4
              ..strokeCap = StrokeCap.round
              ..color = tint.withValues(alpha: 0.80),
          );
        }
        final ui.Tangent? t = m.getTangentForOffset(head);
        if (t != null && p < 0.99) {
          canvas.drawCircle(
            t.position,
            10.0,
            Paint()
              ..color = tint.withValues(alpha: 0.30)
              ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 6),
          );
          canvas.drawCircle(
            t.position,
            3.4,
            Paint()..color = tint.withValues(alpha: 0.98),
          );
        }
      }
      // 发射端：起飞瞬间一圈扩散，读作"发出了什么"
      if (p < 0.28) {
        final double e = p / 0.28;
        canvas.drawCircle(
          a,
          10 + 26 * e,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.6 * (1 - e) + 0.3
            ..color = tint.withValues(alpha: 0.5 * (1 - e)),
        );
      }
    }
  }

  @override
  bool shouldRepaint(covariant _ViewportPainter old) => true;
}

/// easeOut 三次方，与 §8「浮字 600ms / 涟漪 400ms」配套使用。
double _easeOut(double t) => 1 - math.pow(1 - t, 3).toDouble();
