/// S2 进化谱系：**星座式散布布局**（v1.4）。
///
/// 早先是「单链伪 3D」：一条竖直链靠上下滑动推进，玩家反馈「安卓端要向上
/// 滑动才能变换，滑动位置不对就看不了后面的谱系，操作不方便」。于是改成
/// **星座**读法：
///
///   - X 轴 = 进化推进（时代 1 最左 → 时代 10 最右），时代内节点横向散布；
///   - Y 轴 = 时代内的稳定错落（伪随机 + 黄金角），读作「星空里的星座」；
///   - 节点间一根**暗淡透明的细线**相连，默认几乎不影响视觉；
///   - 点节点 → 像电灯点亮：节点发光变亮 + 与相邻节点的两段线也亮起；
///   - 点亮后整图平滑缩放+平移到把该节点放中央，旁边浮出名称/介绍/解锁。
///
/// 未解锁的节点**完全不画**（玩家明确要求），只在顶栏用一行文字给出"下一目标"。
/// 想看未解锁的全貌走 S4 的「未观测档案」。
library;

import 'dart:io' show Platform;
import 'dart:math' as math;
import 'dart:ui' show PathMetric, PathMetrics, Tangent;

import 'package:flutter/gestures.dart'
    show PointerScrollEvent, PointerSignalEvent;
import 'package:flutter/scheduler.dart' show Ticker;
import 'package:material_ui/material_ui.dart' hide Curves;
import 'package:sim_core/sim_core.dart';

import '../audio/sfx.dart';
import '../l10n/l10n.dart';
import '../painting/cell_portrait.dart';
import '../theme/tokens.dart';
import 'archive_screen.dart';


/// 缩放平滑时间常数（秒）：指数趋近的 tau。越大越"重"，越小越"跳"。
/// 0.16s 下滚轮一格约 0.4s 收敛，捏合松手后约 0.5s 停稳。
const double _kZoomTau = 0.16;

/// 放大时弹簧自然长度的增长系数：zoom 2.2 → 约 1.54 倍间距。
/// 这是"放大散开"的物理来源——不是把图元坐标乘个常数，而是让力本身改变。
const double _kSpreadPerZoom = 0.45;

/// 拖拽节点时，与它直连的弹簧刚度倍率与额外松弛（间距被适当拉大）。
const double _kDragSpringBoost = 2.4;
const double _kDragSlack = 1.18;

/// 相机：平移（世界单位）+ 全局缩放 + 动画时间。
///
/// 星座布局下相机是 2D 的，像看地图/星空：拖动平移、捏合缩放，
/// 不再有「沿链推进」的 focus 概念。
class _ChainCamera {
  const _ChainCamera({
    required this.pan,
    required this.zoom,
    required this.time,
  });

  /// 视口中心对应的世界坐标（缩放前）。
  final Offset pan;

  /// 全局缩放。
  final double zoom;

  /// 秒，驱动呼吸浮动。
  final double time;
}

/// 单个节点投影后的结果。
class _Projected {
  const _Projected(this.pos, this.scale, this.depth);

  final Offset pos;

  /// 该节点的绘制缩放（已含 zoom）。
  final double scale;

  /// 深度系数，用来算透明度与线宽。
  final double depth;
}

/// 节点的「世界坐标」（缩放/平移前，独立于相机）。
///
/// 同一节点每次算出的坐标必须**稳定**（否则呼吸浮动会让点跳来跳去）。
/// v1.13：布局改为「按时代分页的扇形树」，见下方 [_EraTree]。
/// v1.13.5（用户第 7 条）：**PC 也用竖向布局** —— 横向时一条枝横向拉很长、
/// 屏幕宽的 1440 里只能看到两三条枝；竖向是枝从根往下散开，和手机上一致，
/// 也更像一棵树。`forceVertical` 仍可覆盖（测试用）。
bool treeVertical = true;

/// 谱系页的两种呈现方式（用户第 7 条要的「思维导图发散模式」）。
///
/// - [branches]：扇形的分叉树（默认，节点沿枝链推进）；
/// - [radial]：以时代根部为圆心的**发散式思维导图**，每条枝占一个扇区，
///   节点沿半径往外排 —— 同一个时代的所有枝都能一眼看全，不被画布宽度截断。
enum TreeMode { branches, radial }

TreeMode treeMode = TreeMode.branches;

/// v1.13 一个时代的树形布局。
///
/// 数据层的 `requires` 是**单链**（437 个节点里没有一个节点有两个孩子），
/// 所以"树枝"不可能从依赖关系里长出来。这里改用节点自带的两个字段派生分支：
///   `line`（生命线 / 符号线）→ 一级枝
///   `visual.form`（球菌/菌落/鱼/四足…）→ 二级枝
/// 每条枝再按链序切成不超过 5 个节点的小段，从根部扇形展开。
/// 这是**表现层**分组，不改任何内容行（M7/M8）。
class _EraTree {
  _EraTree(this.pos, this.branches, this.knot);

  /// 节点 id → 世界坐标。
  final Map<String, Offset> pos;

  /// 每条枝上的节点 id（按链序），用于画树枝。
  final List<List<String>> branches;

  /// 根部（该时代的分叉点）。
  final Offset knot;
}

final Map<String, _EraTree> _eraTreeCache = <String, _EraTree>{};

/// 每个时代的树：扇出的枝数 = 该时代不同 (line, form) 组合数（长组切片）。
_EraTree _eraTreeOf(
  int era,
  List<Node> allNodes,
  bool vertical, [
  TreeMode mode = TreeMode.branches,
]) {
  final String key = '$era:${vertical ? 'v' : 'h'}:${mode.name}';
  final _EraTree? cached = _eraTreeCache[key];
  if (cached != null) return cached;

  final List<Node> eraNodes = <Node>[
    for (final Node n in allNodes)
      if (n.era == era) n,
  ];
  if (eraNodes.isEmpty) {
    final _EraTree empty = _EraTree(<String, Offset>{}, <List<String>>[], Offset.zero);
    _eraTreeCache[key] = empty;
    return empty;
  }

  // 1. 按 (line, form) 分组，保持出现顺序。
  final Map<String, List<Node>> groups = <String, List<Node>>{};
  for (final Node n in eraNodes) {
    groups.putIfAbsent('${n.line.name}|${n.visual.form.name}', () => <Node>[]).add(n);
  }

  // 2. 长组切片：一条枝最多 5 个节点，否则第 10 时代 50 个 building
  //    会连成一条看不到头的长线。
  final List<List<Node>> branches = <List<Node>>[];
  for (final List<Node> g in groups.values) {
    for (int i = 0; i < g.length; i += 5) {
      branches.add(g.sublist(i, math.min(i + 5, g.length)));
    }
  }

  // 3. 排布：树状 = 枝沿垂直方向等距排开、节点沿延伸方向推进；
  //    发散 = 每条枝占一个扇区，节点沿半径往外排（思维导图）。
  const double spread = 150; // 枝间距（v1.13.5：118 时竖向布局标签会互相压住）
  const double step = 96; // 节点间距
  const double start = 168; // 第一条节点离根部的距离
  final Map<String, Offset> pos = <String, Offset>{};
  final List<List<String>> ids = <List<String>>[];
  final int n = branches.length;
  for (int bi = 0; bi < n; bi++) {
    final List<String> chainIds = <String>[];
    if (mode == TreeMode.radial) {
      // 从正上方开始顺时针铺满一整圈；单枝时代也给一个固定角度。
      final double angle = n == 1
          ? -math.pi / 2
          : -math.pi / 2 + bi * (2 * math.pi / n);
      final double cosA = math.cos(angle);
      final double sinA = math.sin(angle);
      for (int k = 0; k < branches[bi].length; k++) {
        final Node node = branches[bi][k];
        final double d = start + k * step;
        pos[node.id] = Offset(cosA * d, sinA * d);
        chainIds.add(node.id);
      }
    } else {
      final double off = (bi - (n - 1) / 2) * spread;
      for (int k = 0; k < branches[bi].length; k++) {
        final Node node = branches[bi][k];
        final double d = start + k * step;
        pos[node.id] = vertical ? Offset(off, d) : Offset(d, off);
        chainIds.add(node.id);
      }
    }
    ids.add(chainIds);
  }
  final _EraTree tree = _EraTree(pos, ids, Offset.zero);
  _eraTreeCache[key] = tree;
  return tree;
}

Offset _nodeWorld(Node n, int eraOrdinal, List<Node> allNodes) {
  final _EraTree tree = _eraTreeOf(n.era, allNodes, treeVertical, treeMode);
  return tree.pos[n.id] ?? Offset(eraOrdinal * 88.0, 0);
}

/// 把**已观测序列**里的第 [vi] 个节点投影到屏幕。
///
/// 注意下标是「可见序列」的位置，不是内容表里的全链序号。
/// 绘制与命中测试**共用这一个函数**，否则点得到的位置和看到的位置会错开。
_Projected _projectNode(
  int vi,
  _ChainCamera cam,
  Size size,
  Node n,
  int eraOrdinal, [
  Map<String, Offset>? positions,
  List<Node> allNodes = const <Node>[],
]) {
  // 力导向图启用后，画的是物理积分后的当前位置；缺失时回落到稳定锚点。
  final Offset world =
      positions?[n.id] ?? _nodeWorld(n, eraOrdinal, allNodes);
  // 世界 → 屏幕：以视口中心为锚，pan 是中心对应的世界坐标
  final Offset screen = Offset(
    size.width / 2 + (world.dx - cam.pan.dx) * cam.zoom,
    size.height / 2 + (world.dy - cam.pan.dy) * cam.zoom,
  );
  // 呼吸浮动：每个节点自己的相位，整片星空在缓慢浮动
  final double bob = math.sin(cam.time * 0.9 + seedFromId(n.id) * 0.0001) * 3.0;
  final Offset pos = screen + Offset(0, bob);
  // 缩放越远越小（用来算线宽/透明度/字号），但这里星座布局节点大小
  // 主要跟 zoom 走，不随"深度"变化太多。
  final double scale = cam.zoom;
  return _Projected(pos, scale, 1.0);
}

class TreeScreen extends StatefulWidget {
  /// 画布 key：命中测试/拖拽取证用，避免测试误抓到别的 CustomPaint。
  static final GlobalKey canvasKey = GlobalKey();

  const TreeScreen({
    super.key,
    required this.content,
    required this.tokens,
    required this.engine,
    this.initialScale = 1,
    this.perfDrive = false,
    this.forceVertical,
    this.onPhysicsSample,
    this.onNodeGrabbed,
  });

  final ContentBundle content;
  final Tokens tokens;
  final GameEngine engine;

  /// 仅帧时间采集用：全局缩放起点（0.35 = 同屏节点更小、更多）。
  final double initialScale;

  /// 仅帧时间采集用：开一个 Ticker 每帧触发 repaint，
  /// 否则静止的树不会产生 FrameTiming，采不到数字。
  final bool perfDrive;

  /// 取证用：强制谱系方向（桌面横 / Android 竖）。生产为 null → 按平台自动。
  final bool? forceVertical;

  /// 可选物理采样口（测试/取证用）：每帧回传当前节点世界坐标的只读快照。
  /// 生产路径为 null，不产生任何额外分配。
  final void Function(
    Map<String, Offset> positions,
    Offset pan,
    double zoom,
    String? draggedId,
  )? onPhysicsSample;

  /// 拖拽抓取回执：命中节点回传 id，未命中回传 null（取证用）。
  final ValueChanged<String?>? onNodeGrabbed;

  @override
  State<TreeScreen> createState() => _TreeScreenState();
}

class _TreeScreenState extends State<TreeScreen> {
  /// v1.12：时代分页 —— 每个时代一个独立界面，只显示当前页时代的已解锁节点。
  /// 顶部时代按钮切换；页内节点沿螺旋布置，宽松不挤。
  late int _pageEra;

  /// 链序：按 (时代, 文件内顺序) 排成一条。内容表本身就是链式依赖，
  /// 所以下标相邻 = 演化上相邻。
  late final List<Node> _chain;
  final Map<String, int> _indexOf = <String, int>{};

  /// 相机：2D 平移（世界坐标）+ 缩放。星座布局下不再有「沿链推进」。
  Offset _pan = Offset.zero;
  late double _zoom;

  /// 缩放目标值：手势/滚轮只改它，当前值每帧指数趋近，避免"一点就跳一大截"。
  late double _zoomTarget;

  /// 手势锚点：手指下的世界坐标 / 屏幕坐标。缩放时同步重算 pan，
  /// 保证捏合的手指位置和滚轮下的点在整个平滑过程中都不漂。
  Offset? _anchorWorld;
  Offset? _anchorScreen;

  /// 点亮节点后，把该节点放到中央放大的目标相机（平滑过渡）。
  Offset? _focusPanTarget;

  /// 手势开始时锁定的缩放值：捏合用 d.scale 乘它，避免每帧累乘导致越捏越跳。
  double _zoomAtGestureStart = 1;

  // ---- v1.5 力导向图物理状态 ----
  /// 每个已观测节点的**当前**世界坐标（会被物理积分更新）。
  final Map<String, Offset> _nodePos = <String, Offset>{};

  /// 每个已观测节点的速度（物理积分用）。
  final Map<String, Offset> _nodeVel = <String, Offset>{};

  /// 弹簧的自然长度（key = 两个节点 id 的稳定串接）。初始 = 世界坐标间距。
  final Map<String, double> _springRest = <String, double>{};

  /// 正在被拖拽的节点 id（null = 没有拖拽）。
  String? _draggedId;

  /// 拖拽起点：屏幕焦点 / 节点世界坐标。
  Offset _dragStartFocal = Offset.zero;
  Offset _dragStartWorld = Offset.zero;
  Offset? _dragLastFocal;
  int _dragLastUs = 0;

  /// 松手时交给节点的速度（世界单位/秒），让拖拽有惯性而不是瞬间静止。
  Offset _dragReleaseVelocity = Offset.zero;

  /// 本次手势是否真的移动过（区分「点一下点亮」与「拖着节点走」）。
  bool _didDrag = false;

  /// 上一次 tick 的时间戳（微秒），用于物理积分步长。
  int _lastTickUs = 0;

  double _time = 0;
  String? _selectedId;

  /// 点击响应动画的起点（秒）。每次点亮节点重置，painter 据此画一圈扩散环。
  /// 初值 -10 让开局不出现无来源的脉冲。
  double _tapAt = -10;
  String? _tapNodeId;

  /// v1.10 节点行动：点击时按节点状态触发不同反馈。
  /// 0 共鸣（已解锁生物线）/ 1 信号（已解锁符号线）/ 2 引导（可解锁）/ 3 阻挡（锁定）。
  int _tapAction = -1;
  bool _didFitInitialView = false;

  /// 按节点当前状态决定点击行动。纯判定，不改存档。
  int _actionFor(Node n) {
    final Set<String> unlocked = _engine.save.unlockedNodeIds;
    if (unlocked.contains(n.id)) {
      return n.line == ContentLine.symbol ? 1 : 0;
    }
    if (_engine.canUnlockNode(n) && _engine.canAffordNode(n)) return 2;
    return 3;
  }

  /// 行动的中文标签（详情条与取证共用）。
  String _actionLabel(int action) => switch (action) {
    0 => tr('共鸣'),
    1 => tr('信号'),
    2 => tr('可解锁'),
    3 => tr('待解锁'),
    _ => '',
  };
  final GlobalKey _canvasKey = TreeScreen.canvasKey;

  Ticker? _ticker;
  int _perfTick = 0;

  Tokens get t => widget.tokens;
  GameEngine get _engine => widget.engine;

  @override
  void initState() {
    super.initState();
    // v1.11：谱系方向按平台自动，取证可用 forceVertical 覆盖。
    treeVertical = widget.forceVertical ?? Platform.isAndroid;
    _chain = List<Node>.of(widget.content.nodes)
      ..sort((Node a, Node b) {
        final int e = a.era.compareTo(b.era);
        if (e != 0) return e;
        return widget.content.nodes
            .indexOf(a)
            .compareTo(widget.content.nodes.indexOf(b));
      });
    for (int i = 0; i < _chain.length; i++) {
      _indexOf[_chain[i].id] = i;
    }
    // v1.12：默认落在当前存档时代（取证截图可只解锁该时代节点）。
    _pageEra = _engine.save.eraIndex.clamp(1, widget.content.eras.length);
    _zoom = widget.initialScale;
    _zoomTarget = _zoom;
    // 初始相机：居中显示「已观测到的时代」——打开就看到自己走到哪了。
    // 星座布局 X 轴 = 时代，所以取已观测节点的平均世界坐标作为视口中心。
    _pan = _initialPan();
    // 初始化物理状态：节点初始位置 = 世界坐标；弹簧自然长度 = 相邻节点间距
    _initPhysics();

    _ticker = Ticker((Duration elapsed) {
      if (!mounted) return;
      final int nowUs = elapsed.inMicroseconds;
      setState(() {
        _time = nowUs / 1e6;
        if (widget.perfDrive) _perfTick++;
        final double dt = _lastTickUs == 0
            ? 1 / 60
            : ((nowUs - _lastTickUs) / 1e6).clamp(0.0, 1 / 30);
        // 先平滑缩放（并按锚点修正 pan），再跑物理，最后做点亮聚焦。
        _stepZoom(dt);
        _stepPhysics(nowUs, dt);
        _stepFocus(dt);
        widget.onPhysicsSample?.call(
          Map<String, Offset>.unmodifiable(_nodePos),
          _pan,
          _zoom,
          _draggedId,
        );
      });
    })..start();
  }

  /// 初始化力导向图物理：节点位置 = 世界坐标，弹簧自然长度 = 相邻节点间距。
  void _initPhysics() {
    _nodePos.clear();
    _nodeVel.clear();
    _springRest.clear();
    _syncPhysics();
    _lastTickUs = 0;
  }

  /// 每帧同步：新解锁的节点补进物理系统，新增的相邻边补弹簧。
  /// 不删旧节点——玩家可能回看早期观测，位置留着才不会跳。
  void _syncPhysics() {
    final List<int> vis = _visibleIndices;
    for (final int i in vis) {
      final Node n = _chain[i];
      _nodePos.putIfAbsent(
        n.id,
        () => _nodeWorld(n, _eraOrdinal(n), widget.content.nodes),
      );
      _nodeVel.putIfAbsent(n.id, () => Offset.zero);
    }
    for (int k = 0; k + 1 < vis.length; k++) {
      final String a = _chain[vis[k]].id;
      final String b = _chain[vis[k + 1]].id;
      _springRest.putIfAbsent(
        _springKey(a, b),
        () => (_nodePos[a]! - _nodePos[b]!).distance,
      );
    }
  }

  String _springKey(String a, String b) => a.compareTo(b) <= 0 ? '$a|$b' : '$b|$a';

  /// 初始视口中心：已观测节点的世界坐标均值；没有已观测就落在时代 1。
  Offset _initialPan() {
    final List<int> vis = _visibleIndices;
    if (vis.isEmpty) return Offset(0, 0);
    double sx = 0, sy = 0;
    for (final int i in vis) {
      final Node n = _chain[i];
      final Offset w = _nodeWorld(n, _eraOrdinal(n), widget.content.nodes);
      sx += w.dx;
      sy += w.dy;
    }
    return Offset(sx / vis.length, sy / vis.length);
  }

  @override
  void dispose() {
    _ticker?.dispose();
    super.dispose();
  }

  /// 缩放平滑：当前值以帧率无关的指数趋近目标值；手势期间按锚点同步修正 pan，
  /// 让手指按住的那颗细胞在整个平滑过程里都停在指尖下。
  void _stepZoom(double dt) {
    if ((_zoomTarget - _zoom).abs() > 0.00001) {
      final double k = 1 - math.exp(-dt / _kZoomTau);
      _zoom += (_zoomTarget - _zoom) * k;
      if ((_zoomTarget - _zoom).abs() < 0.0005) _zoom = _zoomTarget;
    }
    final Offset? aw = _anchorWorld;
    final Offset? as = _anchorScreen;
    if (aw != null && as != null) {
      final Size size = _canvasSize;
      final Offset center = Offset(size.width / 2, size.height / 2);
      _pan = aw - (as - center) / _zoom;
    }
  }

  /// 力导向图物理积分（半隐式欧拉）。
  ///
  /// 四种力：弹簧（相邻节点）、斥力（近邻散开）、漂移（活体感）、阻尼（收敛）。
  /// 放大时弹簧自然长度随 zoom 增长 —— 这是「放大 → 散开」的物理来源。
  /// 被拖拽节点位置由手指给定，不参与积分；拖拽边的弹簧更硬、自然长度更大，
  /// 松手后自然长度回落，邻居被拉回并带着速度回弹。
  void _stepPhysics(int nowUs, double dt) {
    _lastTickUs = nowUs;
    _syncPhysics();
    final List<int> vis = _visibleIndices;
    if (vis.length < 2) return;

    // 弹簧刚度单位是 1/s²：0.12 的自然周期约 18 秒，肉眼就是"死物"。
    // 60 → 周期约 0.8s，放大散开在半秒内可见，又不至于数值爆炸。
    const double springK = 60;
    const double repulsion = 150000;
    const double damping = 0.82;
    const double maxSpeed = 300;

    // v1.10 稀疏竖排的锚点回归：强度 10（低于弹簧 60 的 1/5）。
    //   - 静止时节点停在竖排链附近，读起来仍是规整一列（截图 2）；
    //   - 漂移力 12 能推动物理坐标 >0.5（v15「不是死物」）；
    //   - 拖拽邻居被弹簧带走后不会被回归力立刻拉回（v15「拖拽传导」）；
    //   - 放大时 spread 放大弹簧自然长度，节点随 zoom 散开（v15）。
    const double anchorK = 10;

    // 放大散开：zoom 1 → 1.0，zoom 2.2 → 1.54，zoom 0.4 → 0.73
    final double spread =
        (1 + (_zoom - 1) * _kSpreadPerZoom).clamp(0.65, 1.9);
    final String? drag = _draggedId;

    final Map<String, Offset> force = <String, Offset>{};
    for (final int i in vis) {
      final Node n = _chain[i];
      final int seed = seedFromId(n.id);
      force[n.id] = Offset(
            math.sin(_time * 0.7 + seed * 0.0001),
            math.cos(_time * 0.53 + seed * 0.0002),
          ) *
          12.0; // 微弱漂移，让星空不是死物（v1.10 提到 12 以穿过锚点回归）
    }

    // 1. 弹簧力（链序相邻；拖拽边更硬且更松）
    for (int k = 0; k + 1 < vis.length; k++) {
      final String a = _chain[vis[k]].id;
      final String b = _chain[vis[k + 1]].id;
      final Offset pa = _nodePos[a]!;
      final Offset pb = _nodePos[b]!;
      final Offset d = pb - pa;
      final double dist = d.distance;
      if (dist < 0.001) continue;
      final bool touchingDrag = drag != null && (a == drag || b == drag);
      final double base = _springRest[_springKey(a, b)] ?? dist;
      final double rest = base * spread * (touchingDrag ? _kDragSlack : 1.0);
      final double stiffness =
          touchingDrag ? springK * _kDragSpringBoost : springK;
      final Offset dir = d / dist;
      final double f = stiffness * (dist - rest);
      force[a] = force[a]! + dir * f;
      force[b] = force[b]! - dir * f;
    }

    // 2. 斥力：按 X 分桶，只比同桶与右邻桶。满配 437 节点时避免 O(n²)。
    const double bucketW = 220;
    final Map<int, List<int>> buckets = <int, List<int>>{};
    for (final int i in vis) {
      final int bx = (_nodePos[_chain[i].id]!.dx / bucketW).floor();
      buckets.putIfAbsent(bx, () => <int>[]).add(i);
    }
    final List<int> keys = buckets.keys.toList()..sort();
    for (int bi = 0; bi < keys.length; bi++) {
      final List<int> here = buckets[keys[bi]]!;
      final List<List<int>> others = <List<int>>[here];
      if (bi + 1 < keys.length) others.add(buckets[keys[bi + 1]]!);
      for (final List<int> group in others) {
        final bool same = identical(group, here);
        for (final int i in here) {
          final String a = _chain[i].id;
          for (final int j in group) {
            if (same && j <= i) continue;
            final String b = _chain[j].id;
            final Offset d = _nodePos[b]! - _nodePos[a]!;
            final double dist = d.distance;
            if (dist < 0.001 || dist > 850) continue;
            final Offset dir = d / dist;
            final double f = repulsion / (dist * dist);
            force[a] = force[a]! - dir * f;
            force[b] = force[b]! + dir * f;
          }
        }
      }
    }

    // 2.5 锚点回归：v1.9 新增。让物理系统围绕竖排锚点做微扰，
    // 而不是像 v1.5 那样把整列推开成星座散布 —— 这是「换回截图 2 界面」的关键。
    for (final int i in vis) {
      final Node n = _chain[i];
      final Offset anchor =
          _nodeWorld(n, _eraOrdinal(n), widget.content.nodes);
      final Offset d = anchor - _nodePos[n.id]!;
      force[n.id] = force[n.id]! + d * anchorK;
    }

    // 3. 积分：被拖拽节点由手指控制位置，其余节点更新速度+位置。
    for (final int i in vis) {
      final String id = _chain[i].id;
      if (id == drag) continue;
      Offset v = _nodeVel[id]!;
      v = (v + force[id]! * dt) * damping;
      final double speed = v.distance;
      if (speed > maxSpeed) v = v / speed * maxSpeed;
      _nodeVel[id] = v;
      _nodePos[id] = _nodePos[id]! + v * dt;
    }
  }

  /// 点亮聚焦：pan 以 0.22s 时间常数平滑趋近，zoom 走 [_stepZoom] 同一条平滑链路。
  void _stepFocus(double dt) {
    final Offset? target = _focusPanTarget;
    if (target == null) return;
    final double k = 1 - math.exp(-dt / 0.22);
    final Offset d = target - _pan;
    if (d.distance < 0.5) {
      _pan = target;
      _focusPanTarget = null;
    } else {
      _pan += d * k;
    }
  }

  _ChainCamera get _camera => _ChainCamera(pan: _pan, zoom: _zoom, time: _time);

  RenderBox? get _canvasBox =>
      _canvasKey.currentContext?.findRenderObject() as RenderBox?;

  Size get _canvasSize => _canvasBox?.size ?? Size.zero;

  /// 首帧按已观测节点的包围盒自动取一个「能看全」的缩放。
  /// 时代间距加大后，只有 2 个节点时 zoom=1 会把它们放到屏幕两侧之外；
  /// 自动 fit 到 ≤1（只缩小，不放大）才不会出现打开谱系一片空。
  void _fitInitialView() {
    if (_didFitInitialView || widget.initialScale != 1) return;
    final Size size = _canvasSize;
    if (size.isEmpty) return;
    _didFitInitialView = true;
    final List<int> vis = _visibleIndices;
    if (vis.length < 2) return;
    double minX = double.infinity, maxX = -double.infinity;
    double minY = double.infinity, maxY = -double.infinity;
    for (final int i in vis) {
      final Offset p = _nodePos[_chain[i].id] ?? Offset.zero;
      minX = math.min(minX, p.dx);
      maxX = math.max(maxX, p.dx);
      minY = math.min(minY, p.dy);
      maxY = math.max(maxY, p.dy);
    }
    const double pad = 48;
    final double fit = math.min(
      size.width / (maxX - minX + pad * 2),
      size.height / (maxY - minY + pad * 2),
    ).clamp(0.45, 1.0);
    if (fit < _zoom - 0.01) {
      setState(() {
        _zoom = fit;
        _zoomTarget = fit;
      });
    }
  }

  /// 手势的 focalPoint 是全局坐标，命中测试/投影用的是画布局部坐标。
  /// 不做这一步换算，手机上会「看得到却拖不动」（顶栏高度就是偏移量）。
  Offset _toLocal(Offset global) {
    final RenderBox? box = _canvasBox;
    return box == null ? global : box.globalToLocal(global);
  }

  /// v1.12：当前时代页内的已观测节点，按链序。其它时代的节点完全不显示。
  List<int> get _visibleIndices {
    final Set<String> unlocked = _engine.save.unlockedNodeIds;
    final List<int> out = <int>[];
    for (int i = 0; i < _chain.length; i++) {
      if (_chain[i].era == _pageEra && unlocked.contains(_chain[i].id)) {
        out.add(i);
      }
    }
    return out;
  }

  @override
  Widget build(BuildContext context) {
    WidgetsBinding.instance.addPostFrameCallback((_) => _fitInitialView());
    return Scaffold(
      backgroundColor: t.bg,
      body: SafeArea(
        child: Column(
          children: <Widget>[
            _topBar(),
            _eraButtons(),
            Expanded(
              child: Stack(
                children: <Widget>[
                  Positioned.fill(
                    child: GestureDetector(
                      onScaleStart: (ScaleStartDetails d) {
                        _didDrag = false;
                        final Offset local = _toLocal(d.focalPoint);
                        final String? hit = _nodeAt(local);
                        widget.onNodeGrabbed?.call(hit);
                        if (hit != null) {
                          // 指尖落在节点上 → 拖节点；否则走平移+缩放。
                          _draggedId = hit;
                          _dragStartFocal = local;
                          _dragStartWorld = _nodePos[hit]!;
                          _dragLastFocal = local;
                          _dragLastUs = DateTime.now().microsecondsSinceEpoch;
                          _dragReleaseVelocity = Offset.zero;
                        } else {
                          _beginAnchor(local);
                        }
                      },
                      onScaleUpdate: (ScaleUpdateDetails d) {
                        final Offset local = _toLocal(d.focalPoint);
                        setState(() {
                          _focusPanTarget = null;
                          if (_draggedId != null) {
                            final Offset delta = local - _dragStartFocal;
                            if (delta.distance > 6) _didDrag = true;
                            // 屏幕像素 → 世界坐标：除以当前缩放，放大后手感一致
                            _nodePos[_draggedId!] =
                                _dragStartWorld + delta / _zoom;
                            final int now = DateTime.now().microsecondsSinceEpoch;
                            final Offset? last = _dragLastFocal;
                            if (last != null && now > _dragLastUs) {
                              final double sec = (now - _dragLastUs) / 1e6;
                              // 只保留最后一段的速度，松手才有"甩出去"的惯性
                              _dragReleaseVelocity =
                                  ((local - last) / _zoom) / sec;
                            }
                            _dragLastFocal = local;
                            _dragLastUs = now;
                            return;
                          }
                          // 捏合：用起始值 × d.scale，绝不每帧累乘。
                          _zoomTarget =
                              (_zoomAtGestureStart * d.scale).clamp(0.4, 4.0);
                          _anchorScreen = local;
                        });
                      },
                      onScaleEnd: (_) {
                        if (_draggedId != null) {
                          // 松手：把手速交给节点，邻居的弹簧会把它拉回并回弹。
                          final Offset v = _dragReleaseVelocity;
                          _nodeVel[_draggedId!] = v.distance > 800
                              ? v / v.distance * 800
                              : v;
                          _draggedId = null;
                        }
                        _anchorWorld = null;
                        _anchorScreen = null;
                      },
                      onTapUp: (TapUpDetails d) {
                        if (_didDrag) {
                          _didDrag = false;
                          return;
                        }
                        _hitTest(d.localPosition);
                      },
                      child: Listener(
                        onPointerSignal: (PointerSignalEvent e) {
                          if (e is! PointerScrollEvent) return;
                          setState(() {
                            // 滚轮：一格只动 6%，并以指针位置为锚点平滑缩放。
                            final double factor = e.scrollDelta.dy > 0
                                ? 0.94
                                : 1.06;
                            final Size size = _canvasSize;
                            final Offset center =
                                Offset(size.width / 2, size.height / 2);
                            _anchorWorld =
                                _pan + (e.localPosition - center) / _zoom;
                            _anchorScreen = e.localPosition;
                            _zoomTarget =
                                (_zoomTarget * factor).clamp(0.4, 4.0);
                            _focusPanTarget = null;
                          });
                        },
                        child: ClipRect(
                          child: CustomPaint(
                            key: _canvasKey,
                            painter: _TreePainter(
                              content: widget.content,
                              chain: _chain,
                              visible: _visibleIndices,
                              camera: _camera,
                              selectedId: _selectedId,
                              tokens: t,
                              positions: _nodePos,
                              draggedId: _draggedId,
                              perfTick: _perfTick,
                              tapAt: _tapAt,
                              tapNodeId: _tapNodeId,
                              tapAction: _tapAction,
                              reducedMotion: _engine.save.reducedMotion,
                              eraTree: _eraTreeOf(
                                _pageEra,
                                widget.content.nodes,
                                treeVertical,
                                treeMode,
                              ),
                              eraIndex: _pageEra,
                              fontFamily:
                                  DefaultTextStyle.of(context).style.fontFamily,
                            ),
                            size: Size.infinite,
                          ),
                        ),
                      ),
                    ),
                  ),
                  if (_selectedId == null)
                    Positioned(left: 14, bottom: 12, child: _hintChip()),
                  if (_selectedId == null)
                    Positioned(right: 14, bottom: 12, child: _nextTargetChip()),
                  // 未观测节点不画，但得给一个去处的入口：点它进「未观测档案」
                  if (widget.content.nodes.length > _visibleIndices.length)
                    Positioned(
                      top: 6,
                      left: 0,
                      right: 0,
                      child: Center(child: _unknownChip()),
                    ),
                  // 点亮后的浮动信息卡：浮在星空底部中央
                  if (_selectedId != null)
                    Positioned(
                      left: 12,
                      right: 12,
                      bottom: 12,
                      child: Center(child: _detailBar(_selectedId!)),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _topBar() {
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      decoration: BoxDecoration(
        color: t.surface,
        border: Border(bottom: BorderSide(color: t.line)),
      ),
      child: Row(
        children: <Widget>[
          IconButton(
            onPressed: () => Navigator.of(context).maybePop(),
            icon: Icon(Icons.arrow_back, size: 20, color: t.textSecondary),
          ),
          Text(
            tr('进化谱系'),
            style: t.styles['title']!.copyWith(color: t.textPrimary),
          ),
          const SizedBox(width: 12),
          Text(
            '${_engine.save.unlockedNodeIds.length} / ${widget.content.nodes.length} ${tr('已观测')}',
            style: t
                .numeric(t.styles['label']!)
                .copyWith(color: t.textSecondary),
          ),
          const Spacer(),
          // v1.13.5（用户第 7 条）：布局切换 —— 树状 / 发散（思维导图）。
          _modeToggle(),
          const SizedBox(width: 8),
          // compact 下这行长提示会把顶栏撑爆（实测溢出 154px）；
          // 手机端底部已有同样的提示条，顶栏只留返回/标题/计数。
          if (MediaQuery.sizeOf(context).width >= 900)
            Flexible(
              child: Text(
                tr('点节点点亮 · 拖节点牵引 · 空白处平移缩放'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: t.styles['label']!.copyWith(color: t.textDisabled),
              ),
            ),
        ],
      ),
    );
  }

  /// 布局切换按钮：树状 ⇄ 发散（思维导图）。
  ///
  /// 用户第 7 条：PC 端要竖向布局，并且要一个「思维导图发散」的模式。竖向
  /// 已经是默认；这里给出两种排布的即时切换，切换后重新 fit 一次。
  Widget _modeToggle() {
    Widget seg(TreeMode mode, String label) {
      final bool on = treeMode == mode;
      return InkWell(
        onTap: () {
          if (treeMode == mode) return;
          setState(() {
            treeMode = mode;
            _pan = Offset.zero;
            _zoom = 1.0;
            _zoomTarget = 1.0;
          });
          WidgetsBinding.instance.addPostFrameCallback((_) => _fitInitialView());
        },
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          decoration: BoxDecoration(
            color: on ? t.protoplasm.withValues(alpha: 0.18) : Colors.transparent,
            borderRadius: BorderRadius.circular(3),
            border: Border.all(
              color: on ? t.protoplasm.withValues(alpha: 0.7) : t.line,
            ),
          ),
          child: Text(
            label,
            style: t.styles['label']!.copyWith(
              color: on ? t.protoplasm : t.textSecondary,
              fontWeight: on ? FontWeight.w700 : FontWeight.w500,
            ),
          ),
        ),
      );
    }

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        seg(TreeMode.branches, tr('树状')),
        const SizedBox(width: 6),
        seg(TreeMode.radial, tr('发散')),
      ],
    );
  }

  /// v1.12：切换到某个时代的独立界面（分页）。清空相机重新 fit，  /// 只显示该时代已解锁节点；该时代还没解锁任何节点时也给空页提示。
  void _focusEra(int era) {
    if (era < 1 || era > widget.content.eras.length || era == _pageEra) return;
    setState(() {
      _pageEra = era;
      _selectedId = null;
      _pan = Offset.zero;
      _zoom = 1.0;
      _zoomTarget = 1.0;
      _focusPanTarget = null;
      _anchorWorld = null;
      _anchorScreen = null;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => _fitInitialView());
  }

  /// v1.12：时代分页按钮条，点击切换到该时代的独立界面。
  Widget _eraButtons() {
    final int current = _pageEra;
    return Container(
      height: 40,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      decoration: BoxDecoration(
        color: t.surface,
        border: Border(bottom: BorderSide(color: t.line)),
      ),
      child: ListView.builder(
        scrollDirection: Axis.horizontal,
        itemCount: widget.content.eras.length,
        itemBuilder: (BuildContext ctx, int i) {
          final int era = i + 1;
          final bool active = era == current;
          final Color color = t.accentOf(era);
          return Padding(
            padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 5),
            child: InkWell(
              onTap: () => _focusEra(era),
              borderRadius: BorderRadius.circular(5),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 11),
                decoration: BoxDecoration(
                  color: active ? color.withValues(alpha: 0.22) : Colors.transparent,
                  border: Border.all(
                    color: active ? color : t.line,
                    width: active ? 1.6 : 1,
                  ),
                  borderRadius: BorderRadius.circular(5),
                ),
                alignment: Alignment.center,
                child: Text(
                  '${tr('时代')} $era',
                  style: t.styles['label']!.copyWith(
                    color: active ? color : t.textSecondary,
                    fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  /// 顶部「未观测 N · 查看档案」按钮：这块的唯一出口。
  Widget _unknownChip() {
    final int locked = widget.content.nodes.length - _visibleIndices.length;
    return InkWell(
      onTap: () {
        Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => ArchiveScreen(
              content: widget.content,
              tokens: t,
              engine: _engine,
            ),
          ),
        );
      },
      borderRadius: BorderRadius.circular(3),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: t.surfaceAlt.withValues(alpha: 0.92),
          border: Border.all(color: t.line),
          borderRadius: BorderRadius.circular(3),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Text(
              '↑ ${tr('未观测')} $locked',
              style: t
                  .numeric(t.styles['label']!)
                  .copyWith(color: t.textDisabled),
            ),
            const SizedBox(width: 8),
            Text(
              tr('查看档案'),
              style: t.styles['label']!.copyWith(
                color: t.textSecondary,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _hintChip() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: t.surfaceAlt,
        border: Border.all(color: t.line),
        borderRadius: BorderRadius.circular(3),
      ),
      child: Text(
        '${tr('已观测')} ${_visibleIndices.length} / ${_chain.length} · ${tr('拖节点 · 空白处平移 · 捏合缩放')}',
        style: t.numeric(t.styles['label']!).copyWith(color: t.textSecondary),
      ),
    );
  }

  /// 未解锁节点不画，但总得告诉玩家"往哪走"。这里只放一行文字。
  Widget _nextTargetChip() {
    final Node? next = _nextUnlockable();
    if (next == null) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: t.surfaceAlt,
          border: Border.all(color: t.line),
          borderRadius: BorderRadius.circular(3),
        ),
        child: Text(
          tr('本时代已观测完'),
          style: t.styles['label']!.copyWith(color: t.textDisabled),
        ),
      );
    }
    final double balance = _engine.balanceOf(next.line);
    final String gap = balance >= next.cost
        ? tr('可解锁')
        : '${tr('差')} ${formatNumber(next.cost - balance)}';
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: t.surfaceAlt,
        border: Border.all(color: t.accentOf(next.era).withValues(alpha: 0.7)),
        borderRadius: BorderRadius.circular(3),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Text(
            '${tr('下一目标')} ',
            style: t.styles['label']!.copyWith(color: t.textDisabled),
          ),
          Text(
            next.name,
            style: t.styles['label']!.copyWith(
              color: t.accentOf(next.era),
              fontWeight: FontWeight.w600,
            ),
          ),
          Text(
            ' · $gap',
            style: t
                .numeric(t.styles['label']!)
                .copyWith(color: t.textSecondary),
          ),
        ],
      ),
    );
  }

  /// 下一个能解锁的节点：时代已到、前置已全解锁、且自己还没解锁。
  Node? _nextUnlockable() {
    for (Node n in _chain) {
      if (n.era > _engine.save.eraIndex) continue;
      if (_engine.save.unlockedNodeIds.contains(n.id)) continue;
      if (!_engine.canUnlockNode(n)) continue;
      if (_engine.balanceOf(n.line) >= n.cost) return n;
    }
    // 没有买得起的，就退一步给「前置已满足但还差钱」的第一个
    for (Node n in _chain) {
      if (n.era > _engine.save.eraIndex) continue;
      if (_engine.save.unlockedNodeIds.contains(n.id)) continue;
      if (_engine.canUnlockNode(n)) return n;
    }
    return null;
  }

  /// 记录手势锚点：此刻手指下的世界坐标，之后缩放时它必须一直跟着手指。
  void _beginAnchor(Offset focal) {
    final Size size = _canvasSize;
    final Offset center = Offset(size.width / 2, size.height / 2);
    _zoomAtGestureStart = _zoom;
    _anchorWorld = _pan + (focal - center) / _zoom;
    _anchorScreen = focal;
  }

  /// 命中测试：绘制与拖拽共用同一套投影（含物理位移），不会点得到却拖不动。
  String? _nodeAt(Offset local) {
    final Size size = _canvasSize;
    if (size.isEmpty) return null;
    final _ChainCamera cam = _camera;
    final List<int> vis = _visibleIndices;
    String? best;
    double bestDist = double.infinity;
    for (int vi = 0; vi < vis.length; vi++) {
      final Node n = _chain[vis[vi]];
      final _Projected p = _projectNode(
        vi,
        cam,
        size,
        n,
        _eraOrdinal(n),
        _nodePos,
      );
      // 热区按缩放走，但不小于 22dp（§UI 规格 §7）
      final double r = math.max(22.0, 34 * p.scale);
      final double d = (p.pos - local).distance;
      if (d <= r && d < bestDist) {
        bestDist = d;
        best = n.id;
      }
    }
    return best;
  }

  void _hitTest(Offset local) {
    final String? best = _nodeAt(local);
    setState(() {
      _selectedId = best;
      if (best != null) {
        _tapAt = _time;
        _tapNodeId = best;
        _tapAction = _actionFor(widget.content.node(best)!);
      }
    });
    // 点亮后：expanded 把节点放到中央并放大；compact 不自动聚焦 ——
    // 真机实测手机上 2.2× 会让相邻节点立刻出屏，刚点亮的连线反而看不见。
    if (best != null) {
      final Node n = widget.content.node(best)!;
      final bool compact = MediaQuery.sizeOf(context).width < 600;
      _focusPanTarget = compact
          ? null
          : (_nodePos[best] ??
              _nodeWorld(n, _eraOrdinal(n), widget.content.nodes));
      _anchorWorld = null;
      _anchorScreen = null;
      if (!compact) _zoomTarget = 2.2;
    }
  }

  /// 节点在「其时代内」的序号（稳定：按链序里该时代内的位置）。
  int _eraOrdinal(Node n) {
    int ord = 0;
    for (final Node c in _chain) {
      if (c.era == n.era) {
        if (c.id == n.id) return ord;
        ord++;
      }
    }
    return 0;
  }

  Widget _detailBar(String id) {
    final Node? n = widget.content.node(id);
    if (n == null) return const SizedBox.shrink();
    final bool unlocked = _engine.save.unlockedNodeIds.contains(id);
    final bool can = _engine.canUnlockNode(n);
    final bool afford = _engine.canAffordNode(n);

    // 点亮后的浮动信息卡：不是整条底部栏，而是一张浮在星空上的卡。
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
      decoration: BoxDecoration(
        color: t.surfaceAlt.withValues(alpha: 0.94),
        border: Border.all(color: t.accentOf(n.era).withValues(alpha: 0.5)),
        borderRadius: BorderRadius.circular(8),
        boxShadow: <BoxShadow>[
          BoxShadow(
            color: t.accentOf(n.era).withValues(alpha: 0.15),
            blurRadius: 16,
          ),
        ],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          CellPortrait(id: n.id, visual: n.visual, size: 52, time: _time),
          const SizedBox(width: 12),
          Flexible(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 260),
              child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    Text(
                      n.name,
                      style: t.styles['title']!.copyWith(color: t.textPrimary),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      '${tr('第 ')}${n.era}${tr(' 时代')}',
                      style: t.styles['label']!.copyWith(
                        color: t.accentOf(n.era),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                // v1.10：行动标签 —— 点这个节点触发了哪种反馈，一眼可读。
                Text(
                  '${tr('点击行动')} · ${_actionLabel(_tapAction)}',
                  style: t.styles['label']!.copyWith(
                    color: _tapAction == 3 ? t.warning : t.accentOf(n.era),
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  n.desc,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: t.styles['body']!.copyWith(color: t.textSecondary),
                ),
              ],
              ),
            ),
          ),
          const SizedBox(width: 12),
          Text(
            formatNumber(n.cost),
            style: t.numeric(t.styles['title']!).copyWith(color: t.protoplasm),
          ),
          const SizedBox(width: 12),
          SizedBox(
            height: 34,
            child: TextButton(
              onPressed: (!unlocked && afford)
                  ? () {
                      if (_engine.unlockNode(n)) {
                        // v1.13.9：谱系页里解锁也要有确认音，与主界面一致。
                        Sfx.unlock(enabled: _engine.save.soundEnabled);
                      }
                      setState(() {});
                    }
                  : null,
              style: TextButton.styleFrom(
                backgroundColor: t.protoplasm.withValues(alpha: 0.16),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(6),
                ),
                padding: const EdgeInsets.symmetric(horizontal: 14),
              ),
              child: Text(
                unlocked ? tr('已解锁') : (can ? (afford ? tr('解锁') : tr('不足')) : tr('未达成前置')),
                style: t.styles['label']!.copyWith(
                  color: unlocked ? t.textDisabled : t.protoplasm,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _TreePainter extends CustomPainter {
  _TreePainter({
    required this.content,
    required this.chain,
    required this.visible,
    required this.camera,
    required this.selectedId,
    required this.tokens,
    required this.positions,
    this.draggedId,
    this.perfTick = 0,
    this.tapAt = -10,
    this.tapNodeId,
    this.tapAction = -1,
    this.reducedMotion = false,
    this.eraTree,
    this.eraIndex = 1,
    this.fontFamily,
  });

  final ContentBundle content;
  final List<Node> chain;

  /// 已解锁节点的链序号（升序）。未解锁的不进这个列表 → 不画。
  final List<int> visible;
  final _ChainCamera camera;
  final String? selectedId;
  final Tokens tokens;

  /// 力导向图的当前世界坐标；null 时回落到稳定锚点。
  final Map<String, Offset> positions;
  final String? draggedId;

  /// 帧时间采集时每帧递增，强制 CustomPaint 重绘。
  final int perfTick;

  /// 点击响应动画的起点与被点节点 id。
  final double tapAt;
  final String? tapNodeId;

  /// v1.10 节点行动类型：0 共鸣 / 1 信号 / 2 引导 / 3 阻挡。
  final int tapAction;

  /// 减弱动效开启时关掉自发互动与点击扩散（U9）。
  final bool reducedMotion;

  /// v1.13 当前时代的树形布局（分支与根部），画树枝用。
  final _EraTree? eraTree;

  /// 当前页对应的时代序号（1–10）。根部徽记按它画形状与文字。
  final int eraIndex;

  /// 画布内文字要跟随应用默认字体族：TextPainter 里 new 出来的 TextStyle
  /// 不带字体族时，测试环境会落到 Ahem（全方块），截图取证读不出节点名。
  final String? fontFamily;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = tokens.bg);
    _paintDepthFog(canvas, size);

    if (visible.isEmpty) {
      _paintEmpty(canvas, size);
      return;
    }

    // 先算一遍投影（键 = 已观测序列位置），画线与画节点都用它
    final Map<int, _Projected> proj = <int, _Projected>{};
    for (int vi = 0; vi < visible.length; vi++) {
      final Node n = chain[visible[vi]];
      proj[vi] = _projectNode(vi, camera, size, n, _eraOrdinalOf(n), positions);
    }

    _paintEraMarks(canvas, size, proj);
    _paintConnections(canvas, size, proj);
    // v1.13.2：根部徽记画在连线之后 —— 所有枝从它背后散出，
    // 之前那里只有一堆线条交汇，读作"没画完"。
    _paintEraKnot(canvas, size);
    _paintUnknownHint(canvas, size);
    _paintNodes(canvas, size, proj);
  }

  /// 节点在「其时代内」的序号（稳定）。与 State 里的 [_eraOrdinal] 同口径。
  int _eraOrdinalOf(Node n) {
    int ord = 0;
    for (final Node c in chain) {
      if (c.era == n.era) {
        if (c.id == n.id) return ord;
        ord++;
      }
    }
    return 0;
  }

  /// 右侧提示：星座布局向右延伸（时代 10 在最右），右侧渐隐虚线表示
  /// 还有未观测的节点在更右边（文字交给可点击的 chip 组件）。
  void _paintUnknownHint(Canvas canvas, Size size) {
    final int locked = content.nodes.length - visible.length;
    if (locked <= 0) return;
    final double cy = size.height / 2;
    final Paint dash = Paint()
      ..color = tokens.line.withValues(alpha: 0.55)
      ..strokeWidth = 1;
    for (double x = size.width - 66; x < size.width - 6; x += 8) {
      final double a = ((x - (size.width - 66)) / 60).clamp(0.0, 1.0);
      dash.color = tokens.line.withValues(alpha: 0.5 * a);
      canvas.drawLine(Offset(x, cy), Offset(x + 3, cy), dash);
    }
  }

  /// 背景暗角：四周轻微压暗，让中心（点亮/聚焦区）更突出，读作"星空深处"。
  void _paintDepthFog(Canvas canvas, Size size) {
    final Rect full = Offset.zero & size;
    canvas.drawRect(
      full,
      Paint()
        ..shader = RadialGradient(
          center: Alignment.center,
          radius: 1.3,
          colors: <Color>[
            tokens.bg.withValues(alpha: 0.0),
            tokens.bg.withValues(alpha: 0.0),
            tokens.bg.withValues(alpha: 0.5),
          ],
          stops: const <double>[0.0, 0.7, 1.0],
        ).createShader(full),
    );
  }

  void _paintEmpty(Canvas canvas, Size size) {
    final TextPainter tp = TextPainter(
      text: TextSpan(
        text: tr('还没有观测记录 —— 先在主界面解锁「膜」'),
        style: tokens.styles['body']!.copyWith(color: tokens.textDisabled),
      ),
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: size.width * 0.8);
    tp.paint(canvas, Offset((size.width - tp.width) / 2, size.height * 0.46));
  }

  /// 时代标签：星座布局下按 X 轴（时代推进方向）打标签，标在每段时代的起点。
  void _paintEraMarks(Canvas canvas, Size size, Map<int, _Projected> proj) {
    // 收集每个时代出现的节点，标签放在该时代最左节点的左上方
    final Map<int, Offset> eraAnchor = <int, Offset>{};
    for (int vi = 0; vi < visible.length; vi++) {
      final int era = chain[visible[vi]].era;
      final _Projected p = proj[vi]!;
      eraAnchor.putIfAbsent(era, () => p.pos);
    }
    for (final MapEntry<int, Offset> e in eraAnchor.entries) {
      final int era = e.key;
      final Offset p = e.value;
      // v1.11.1 分方向：
      //   横行树（PC）：时代沿 Y 分带 → 标题固定在画布左侧，跟着该行的 Y；
      //   竖列树（Android）：时代沿 X 分列 → 标题固定在画布顶部，跟着该列的 X。
      // 固定在边缘，即便首个节点被裁到屏外，标题仍常驻。
      if (treeVertical) {
        if (p.dx < -40 || p.dx > size.width + 40) continue;
      } else {
        if (p.dy < -40 || p.dy > size.height + 40) continue;
      }
      final TextPainter tp = TextPainter(
        text: TextSpan(
          text: '$era · ${content.eraByIndex[era]?.name ?? ''}',
          style: tokens.styles['label']!.copyWith(
            fontFamily: fontFamily,
            color: tokens.accentOf(era).withValues(alpha: 0.85),
            fontWeight: FontWeight.w700,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(
        canvas,
        treeVertical
            ? Offset(p.dx - tp.width / 2, 6) // 竖列：顶部
            : Offset(6, p.dy - tp.height / 2), // 横行：左侧
      );
    }
  }

  /// v1.13.2 根部徽记：每个时代在扇形的分叉点画一枚「时代形状」。
  ///
  /// 此前所有枝都从同一个世界原点散出，那个点上什么都没有，整页读作
  /// 「一堆线条交织、没画完」。这里按时代画不同的符号（原始汤=液面+气泡、
  /// 单细胞=膜+核、多细胞=三球、海洋=波、登陆=三趾足印、恐龙=长颈小尾、
  /// 哺乳=圆身带耳、灵长=头肩长臂、文明=山花三柱、奇点=吸积环+亮核），
  /// 用当前时代的 accent 着色，并在下方标出「第 N 纪 · 名称」。
  ///
  /// 全部为 program 化的 Path，零外部素材（L2/L4）。
  void _paintEraKnot(Canvas canvas, Size size) {
    final _EraTree? tree = eraTree;
    if (tree == null || tree.branches.isEmpty) return;
    final Offset knot = Offset(
      size.width / 2 + (tree.knot.dx - camera.pan.dx) * camera.zoom,
      size.height / 2 + (tree.knot.dy - camera.pan.dy) * camera.zoom,
    );
    // 半径下限 22：缩到 0.5× 时 27*zoom 只有 14px，形状读不出来，
    // 顶点就还是"一个点"。上限 46 避免放大后压住最近的枝。
    final double r = (27 * camera.zoom).clamp(22.0, 46.0);
    if (knot.dx < -r * 3 ||
        knot.dx > size.width + r * 3 ||
        knot.dy < -r * 3 ||
        knot.dy > size.height + r * 3) {
      return;
    }
    final Color accent = tokens.accentOf(eraIndex);
    final double pulse = reducedMotion
        ? 0.5
        : (math.sin(camera.time * 1.1) + 1) / 2;

    canvas.save();
    canvas.translate(knot.dx, knot.dy);

    // 外发光：把顶点从背景里托出来
    canvas.drawCircle(
      Offset.zero,
      r * 2.05,
      Paint()
        ..shader = RadialGradient(
          colors: <Color>[
            accent.withValues(alpha: 0.26 + 0.08 * pulse),
            accent.withValues(alpha: 0.0),
          ],
        ).createShader(Rect.fromCircle(center: Offset.zero, radius: r * 2.05)),
    );

    // 底座：暗盘 + 双环，让枝的起点有个"结"
    canvas.drawCircle(
      Offset.zero,
      r,
      Paint()..color = tokens.bg.withValues(alpha: 0.88),
    );
    canvas.drawCircle(
      Offset.zero,
      r,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6
        ..color = accent.withValues(alpha: 0.85),
    );
    canvas.drawCircle(
      Offset.zero,
      r * 1.22,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.8
        ..color = accent.withValues(alpha: 0.28 + 0.12 * pulse),
    );

    // 时代形状：在单位空间里画，再统一缩放到 r*0.62
    canvas.save();
    canvas.scale(r * 0.62);
    canvas.drawPath(
      _eraGlyph(eraIndex),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.13
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..color = accent.withValues(alpha: 0.95),
    );
    canvas.restore();
    canvas.restore();

    // 标签：标在顶点上方，两条轴的布局里都是空白区
    final String name = content.eraByIndex[eraIndex]?.name ?? '';
    final TextPainter tp = TextPainter(
      text: TextSpan(
        text: name.isEmpty
            ? '${tr('第 ')}$eraIndex${tr(' 纪')}'
            : '${tr('第 ')}$eraIndex${tr(' 纪')} · $name',
        style: tokens.styles['label']!.copyWith(
          fontFamily: fontFamily,
          color: accent.withValues(alpha: 0.9),
          fontWeight: FontWeight.w700,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(
      canvas,
      Offset(knot.dx - tp.width / 2, knot.dy - r * 1.5 - tp.height),
    );
  }

  /// 时代徽记的形状（单位空间：以原点为中心、半径约 1）。
  Path _eraGlyph(int era) {
    final Path p = Path();
    switch (era) {
      case 1: // 原始汤：液面 + 气泡
        p
          ..addOval(
            Rect.fromCenter(
              center: const Offset(0, 0.28),
              width: 1.5,
              height: 0.54,
            ),
          )
          ..addOval(Rect.fromCircle(center: const Offset(-0.24, -0.16), radius: 0.15))
          ..addOval(Rect.fromCircle(center: const Offset(0.16, -0.40), radius: 0.11))
          ..addOval(Rect.fromCircle(center: const Offset(0.38, 0.0), radius: 0.07));
      case 2: // 单细胞：膜 + 核
        p
          ..addOval(Rect.fromCircle(center: Offset.zero, radius: 0.72))
          ..addOval(Rect.fromCircle(center: const Offset(0.14, 0.08), radius: 0.26));
      case 3: // 多细胞：三个粘连的球
        p
          ..addOval(Rect.fromCircle(center: const Offset(-0.30, -0.20), radius: 0.36))
          ..addOval(Rect.fromCircle(center: const Offset(0.30, -0.14), radius: 0.32))
          ..addOval(Rect.fromCircle(center: const Offset(0.02, 0.34), radius: 0.30));
      case 4: // 海洋：两道波
        p
          ..moveTo(-0.80, 0.02)
          ..quadraticBezierTo(-0.53, -0.44, -0.26, 0.02)
          ..quadraticBezierTo(0.01, 0.48, 0.28, 0.02)
          ..quadraticBezierTo(0.55, -0.44, 0.82, 0.02)
          ..moveTo(-0.68, 0.50)
          ..quadraticBezierTo(-0.34, 0.22, 0.02, 0.50);
      case 5: // 登陆：三趾足印
        p
          ..addOval(Rect.fromCircle(center: const Offset(0, 0.28), radius: 0.30))
          ..addOval(Rect.fromCircle(center: const Offset(-0.36, -0.28), radius: 0.15))
          ..addOval(Rect.fromCircle(center: const Offset(0.0, -0.46), radius: 0.15))
          ..addOval(Rect.fromCircle(center: const Offset(0.36, -0.28), radius: 0.15));
      case 6: // 恐龙：粗身 + 长颈小头 + 长尾
        p
          ..addOval(
            Rect.fromCenter(
              center: const Offset(0.04, 0.14),
              width: 0.78,
              height: 0.52,
            ),
          )
          ..moveTo(-0.24, 0.06)
          ..quadraticBezierTo(-0.64, 0.14, -0.84, -0.18)
          ..moveTo(0.20, -0.04)
          ..quadraticBezierTo(0.26, -0.46, 0.54, -0.54);
      case 7: // 哺乳：圆身 + 双耳 + 短腿
        p
          ..addOval(Rect.fromCircle(center: const Offset(0.0, 0.10), radius: 0.44))
          ..addOval(Rect.fromCircle(center: const Offset(-0.32, -0.44), radius: 0.16))
          ..addOval(Rect.fromCircle(center: const Offset(0.28, -0.46), radius: 0.14))
          ..moveTo(-0.22, 0.48)
          ..lineTo(-0.22, 0.74)
          ..moveTo(0.22, 0.48)
          ..lineTo(0.22, 0.74);
      case 8: // 灵长：头 + 躯干 + 上举长臂
        p
          ..addOval(Rect.fromCircle(center: const Offset(0, -0.38), radius: 0.22))
          ..moveTo(-0.10, -0.12)
          ..lineTo(-0.32, 0.58)
          ..moveTo(0.10, -0.12)
          ..lineTo(0.32, 0.58)
          ..moveTo(-0.26, 0.02)
          ..lineTo(-0.68, -0.26)
          ..moveTo(0.26, 0.02)
          ..lineTo(0.68, -0.26);
      case 9: // 文明：山花 + 三柱 + 台基
        p
          ..moveTo(-0.64, -0.16)
          ..lineTo(0.0, -0.64)
          ..lineTo(0.64, -0.16)
          ..close()
          ..moveTo(-0.42, -0.04)
          ..lineTo(-0.42, 0.44)
          ..moveTo(0.0, -0.04)
          ..lineTo(0.0, 0.44)
          ..moveTo(0.42, -0.04)
          ..lineTo(0.42, 0.44)
          ..moveTo(-0.66, 0.50)
          ..lineTo(0.66, 0.50)
          ..moveTo(-0.74, 0.68)
          ..lineTo(0.74, 0.68);
      case 10: // 奇点：吸积盘 + 亮核
        p
          ..addOval(
            Rect.fromCenter(
              center: Offset.zero,
              width: 1.46,
              height: 0.62,
            ),
          )
          ..addOval(Rect.fromCircle(center: Offset.zero, radius: 0.20));
      default:
        p.addOval(Rect.fromCircle(center: Offset.zero, radius: 0.7));
    }
    return p;
  }

  /// 连线：相邻两个"已观测"节点之间画一条**暗淡透明的细线**（点灯式）。
  ///
  /// 默认几乎不影响视觉（alpha 很低）；当某个端点被点亮（selectedId 命中）
  /// 时，这条线也亮起来 —— 像电灯点亮后，连到它的电线跟着通电。
  void _paintConnections(Canvas canvas, Size size, Map<int, _Projected> proj) {
    // v1.13 树枝：按 _EraTree 的分支逐条画（根部 → 枝上第一个节点 → 顺链）。
    // 原先只把「链序相邻」的节点两两相连，在扇形布局下会横穿树枝、
    // 反而更像一团乱线。
    final _EraTree? tree = eraTree;
    if (tree != null && tree.branches.isNotEmpty) {
      final Map<String, _Projected> byId = <String, _Projected>{
        for (int vi = 0; vi < visible.length; vi++)
          chain[visible[vi]].id: proj[vi]!,
      };
      final Offset knot = Offset(
        size.width / 2 + (tree.knot.dx - camera.pan.dx) * camera.zoom,
        size.height / 2 + (tree.knot.dy - camera.pan.dy) * camera.zoom,
      );
      for (final List<String> branch in tree.branches) {
        Offset prev = knot;
        bool first = true;
        for (final String id in branch) {
          final _Projected? p = byId[id];
          if (p == null) continue;
          final Node? n = content.node(id);
          final Color color = tokens.accentOf(n?.era ?? 1);
          final bool lit = id == selectedId;
          final Path path = Path()..moveTo(prev.dx, prev.dy);
          if (first) {
            // 第一段用二次曲线：从根部平缓地甩向该枝，像树枝分叉。
            final Offset mid = Offset(
              prev.dx + (p.pos.dx - prev.dx) * 0.55,
              prev.dy + (p.pos.dy - prev.dy) * 0.12,
            );
            path.quadraticBezierTo(mid.dx, mid.dy, p.pos.dx, p.pos.dy);
          } else {
            path.lineTo(p.pos.dx, p.pos.dy);
          }
          if (lit) {
            canvas.drawPath(
              path,
              Paint()
                ..style = PaintingStyle.stroke
                ..strokeWidth = 9
                ..color = color.withValues(alpha: 0.26)
                ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 6),
            );
          }
          canvas.drawPath(
            path,
            Paint()
              ..style = PaintingStyle.stroke
              ..strokeWidth = lit ? 2.6 : (first ? 1.8 : 1.3)
              ..color = color.withValues(
                alpha: lit ? 0.95 : (first ? 0.55 : 0.40),
              ),
          );
          prev = p.pos;
          first = false;
        }
      }
      return;
    }

    const double slack = 24;
    for (int k = 1; k < visible.length; k++) {
      final _Projected a = proj[k - 1]!;
      final _Projected b = proj[k]!;
      if (a.pos.dy > size.height + slack || b.pos.dy > size.height + slack) {
        continue;
      }
      if (a.pos.dy < -slack || b.pos.dy < -slack) continue;
      if (a.pos.dx < -slack || b.pos.dx > size.width + slack) continue;

      final Node nodeA = chain[visible[k - 1]];
      final Node nodeB = chain[visible[k]];
      final bool lit = selectedId == nodeA.id || selectedId == nodeB.id;
      final Color lineColor = tokens.accentOf(nodeA.era);
      final Path path = Path()
        ..moveTo(a.pos.dx, a.pos.dy)
        ..lineTo(b.pos.dx, b.pos.dy);
      final double alpha = lit ? 1.0 : 0.42;
      final double width = lit ? 4.0 : 1.2;
      if (lit) {
        canvas.drawPath(
          path,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 10
            ..color = lineColor.withValues(alpha: 0.28)
            ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 6),
        );
      }
      canvas.drawPath(
        path,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = width
          ..color = lineColor.withValues(alpha: alpha),
      );
      // 沿链往返的光点：读起来像相邻节点在交换信号，而不是死线。
      if (!reducedMotion) {
        final PathMetrics pm = path.computeMetrics();
        for (final PathMetric m in pm) {
          final double t = (camera.time * (lit ? 0.9 : 0.35) + k * 0.37) % 2.0;
          final double phase = t <= 1 ? t : 2.0 - t;
          final Tangent? tan = m.getTangentForOffset(m.length * phase);
          if (tan == null) continue;
          canvas.drawCircle(
            tan.position,
            lit ? 4.0 : 2.0,
            Paint()
              ..color = lineColor.withValues(alpha: lit ? 0.95 : 0.40),
          );
        }
      }
    }
  }

  void _paintNodes(Canvas canvas, Size size, Map<int, _Projected> proj) {
    // 星座布局：按投影位置排序即可（没有真正的深度，就按 Y 排序让下方盖上方）
    final List<int> order = List<int>.generate(visible.length, (int i) => i)
      ..sort((int a, int b) => proj[a]!.pos.dy.compareTo(proj[b]!.pos.dy));

    for (final int vi in order) {
      final Node n = chain[visible[vi]];
      final _Projected p = proj[vi]!;
      if (p.pos.dy < -80 || p.pos.dy > size.height + 80) continue;
      if (p.pos.dx < -80 || p.pos.dx > size.width + 80) continue;

      final Color accent = tokens.accentOf(n.era);
      final bool lit = selectedId == n.id;
      final bool grabbed = draggedId == n.id;
      // v1.10 稀疏：肖像半径 30→22，节点间留白更明显；
      // 命中热区在 _nodeAt 里独立按 34*zoom 算，不随绘制半径缩小（F4 可点中）。
      final double r = 22 * camera.zoom;

      // 底光：点亮时大幅增强，像灯泡通电
      canvas.drawCircle(
        p.pos.translate(0, r * 0.55),
        r * 0.95,
        Paint()
          ..color = accent.withValues(alpha: lit ? 0.40 : 0.10)
          ..maskFilter = MaskFilter.blur(
            BlurStyle.normal,
            math.max(2.0, 8 * camera.zoom),
          ),
      );

      // 点击响应（v1.10 差异化行动）：四种节点状态四种反馈。
      if (!reducedMotion &&
          tapNodeId == n.id &&
          camera.time - tapAt >= 0 &&
          camera.time - tapAt < 0.72) {
        final double progress = (camera.time - tapAt) / 0.72;
        switch (tapAction) {
          // 0 共鸣：两圈扩散环 + 轨道共振，像水面被点了一下。
          case 0:
            for (final double delay in <double>[0.0, 0.18]) {
              final double q = progress - delay;
              if (q <= 0 || q >= 1) continue;
              canvas.drawCircle(
                p.pos,
                r * (1.2 + q * 2.4),
                Paint()
                  ..style = PaintingStyle.stroke
                  ..strokeWidth = 2.2 * (1 - q)
                  ..color = accent.withValues(alpha: (1 - q) * 0.85),
              );
            }
            // 共鸣脉冲：节点核心随进度收缩再放大
            canvas.drawCircle(
              p.pos,
              r * (0.7 + 0.5 * math.sin(progress * math.pi)),
              Paint()..color = accent.withValues(alpha: (1 - progress) * 0.35),
            );
          // 1 信号：符号线节点 → 双色旋转弧（电流绕轨道跑一圈）
          case 1:
            final double angle = progress * math.pi * 2;
            for (int i = 0; i < 2; i++) {
              canvas.drawArc(
                Rect.fromCenter(center: p.pos, width: r * 3.4, height: r * 3.4),
                angle + i * math.pi,
                math.pi * 0.7,
                false,
                Paint()
                  ..style = PaintingStyle.stroke
                  ..strokeWidth = 2.6 * (1 - progress * 0.5)
                  ..color = (i == 0 ? tokens.symbol : accent)
                      .withValues(alpha: 0.9 * (1 - progress)),
              );
            }
          // 2 可解锁：向上阶梯箭头 + 底部聚光，提示"下一步在这里"
          case 2:
            final double rise = progress * r * 2.2;
            final Paint guide = Paint()
              ..color = tokens.warning.withValues(alpha: 0.9 * (1 - progress))
              ..strokeWidth = 2.4;
            canvas.drawLine(
              p.pos + Offset(0, r * 1.5),
              p.pos + Offset(0, r * 1.5 - rise),
              guide,
            );
            canvas.drawCircle(
              p.pos + Offset(0, r * 1.5 - rise),
              3.2,
              guide..style = PaintingStyle.fill,
            );
          // 3 阻挡：红色震荡环（横向抖动），提示前置未满足
          case 3:
            final double shake = math.sin(progress * math.pi * 6) * r * 0.28;
            canvas.drawCircle(
              p.pos + Offset(shake, 0),
              r * 1.7,
              Paint()
                ..style = PaintingStyle.stroke
                ..strokeWidth = 2.0
                ..color = tokens.warning.withValues(alpha: 0.8 * (1 - progress)),
            );
        }
      }

      // 拖拽反馈：手指抓住的细胞给出虚线牵引环 + 更强底光（100ms 内可见）
      if (grabbed) {
        canvas.drawCircle(
          p.pos,
          r * 1.5,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.6
            ..color = accent.withValues(alpha: 0.85),
        );
        canvas.drawCircle(
          p.pos,
          r * 2.4,
          Paint()
            ..color = accent.withValues(alpha: 0.12)
            ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 12),
        );
      }

      // 点亮环 + 外发光：点灯的核心视觉
      if (lit) {
        // 外圈光晕（电灯点亮的光）
        canvas.drawCircle(
          p.pos,
          r * 1.9,
          Paint()
            ..color = accent.withValues(alpha: 0.18)
            ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 18),
        );
        // 亮环
        canvas.drawCircle(
          p.pos,
          r * 1.4,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2.2
            ..color = accent.withValues(alpha: 0.95),
        );
      }

      // v1.11：按用户反馈移除节点外的椭圆轨道圈（截图里像"套娃"），
      // 只保留节点肖像本体 + 点亮环，画面更干净。

      final Rect box = Rect.fromCenter(
        center: p.pos,
        width: r * 2,
        height: r * 2,
      );
      PortraitPainter.paint(
        canvas,
        box,
        n.visual,
        id: n.id,
        time: camera.time,
        // 点亮时高 LOD（看到内构），未点亮降档
        lod: lit
            ? PortraitLod.high
            : (camera.zoom < 0.55 ? PortraitLod.minimal : PortraitLod.medium),
      );

      // 名字：v1.9 竖排布局下每个节点都常驻标签（截图 2 的读法：节点下方一行名）。
      // 竖列间距 92 世界单位，标签放节点正下方不会与下一节点重叠。
      // 缩放很小（缩到一屏看全程）时压到最小 LOD 并跳过标签，避免糊成一片。
      final bool showLabel = camera.zoom > 0.30;
      if (showLabel) {
        final TextPainter tp = TextPainter(
          text: TextSpan(
            text: n.name,
            style: tokens
                .numeric(tokens.styles['label']!)
                .copyWith(
                  fontFamily: fontFamily,
                  color: tokens.textPrimary.withValues(alpha: lit ? 1.0 : 0.82),
                  fontWeight: lit ? FontWeight.w700 : FontWeight.w500,
                ),
          ),
          textDirection: TextDirection.ltr,
        )..layout();
        tp.paint(
          canvas,
          Offset(p.pos.dx - tp.width / 2, p.pos.dy + r * 0.75),
        );
      }
    }
  }

  @override
  bool shouldRepaint(covariant _TreePainter old) =>
      old.camera.pan != camera.pan ||
      old.camera.zoom != camera.zoom ||
      old.camera.time != camera.time ||
      old.selectedId != selectedId ||
      old.draggedId != draggedId ||
      old.visible.length != visible.length ||
      old.perfTick != perfTick ||
      old.tapNodeId != tapNodeId ||
      old.tapAt != tapAt ||
      old.tapAction != tapAction ||
      old.reducedMotion != reducedMotion;
}
