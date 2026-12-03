/// 无头模拟引擎：不持有任何 Timer、不引用任何 UI，逻辑 tick 固定 20 次/秒。
///
/// 与渲染解耦的方式：
/// - UI 每帧调用 [tick] 传入真实经过的秒数，引擎内部把它切成 ≤1/20 秒的等长步长；
/// - 离线性由 [advance] 一次积分，步长同样固定，保证「离线 1 分钟」与「在线 1 分钟」数值一致；
/// - 所有购买都走同一套 [Curves]，不存在第二份数值实现。
library;

import 'dart:math' as math;

import 'conditions.dart';
import 'curves.dart';
import 'content.dart';
import 'save.dart';

/// 第 8 时代（灵长）解锁第二货币「符号」。
const int kSymbolUnlockEra = 8;

/// 奇点重置的最低门槛：原生质低于此值不可重置，避免误触把进度换成一枚空核。
const double kCoreThreshold = 1e9;

/// 培养皿：两个不同物种的中心距离小于该值（归一化）即视为相邻配对。
const double kSynergyRadius = 0.22;

/// 每一对相邻物种提供的协同加成。
const double kSynergyPerPair = 0.06;

/// 协同加成上限（对应 10 对）。
const double kSynergyMaxPairs = 10;

class GameEngine {
  GameEngine({required this.content, SaveV1? save, math.Random? rng})
      : save = save ?? SaveV1(),
        _rng = rng ?? math.Random();

  final ContentBundle content;

  /// 暴击用的随机源。测试可注入固定种子，避免偶发红灯。
  final math.Random _rng;

  // ------------------------------------------------------------ 点击（P0）

  /// 连击窗口（秒）：两次点击间隔超过它，连击归零。
  static const double kComboWindow = 1.2;

  /// 连击上限（次）。到顶后倍率不再增长，防止长时间连点无限放大。
  static const int kComboCap = 12;

  /// 每级连击带来的点击倍率增量。
  static const double kComboStep = 0.08;

  /// 暴击概率。
  static const double kCritChance = 0.06;

  /// 暴击倍率。
  static const double kCritMultiplier = 8.0;

  /// 点击收益占「每秒产出」的比例。1.5% ≈ 一次点击换 0.015 秒的产量。
  static const double kClickRateShare = 0.015;

  int _combo = 0;
  double _lastClickAt = -1;

  /// 当前状态。外部可读；整体替换请用 [replaceSave]，否则产出缓存会变陈旧。
  SaveV1 save;

  /// 整体替换存档（导入 / 重置 / 换局），并清空缓存。
  void replaceSave(SaveV1 next) {
    save = next;
    _invalidate();
    // 换局不该继承上一局的连击
    _combo = 0;
    _lastClickAt = -1;
  }

  /// 逻辑 tick 频率（Hz）。
  static const int ticksPerSecond = 20;

  static const double _fixedStep = 1 / ticksPerSecond;

  /// 累计未消耗的不足一步的时间。
  double _leftover = 0;

  // 产出与倍率缓存：只在「会改变它们」的动作后失效。
  // 每帧 tick 会走 4 个子步，若不缓存，120 个生成器要被扫 480 次/帧。
  double? _bioCache;
  double? _symbolCache;
  double? _multCache;

  void _invalidate() {
    _bioCache = null;
    _symbolCache = null;
    _multCache = null;
  }

  // ---------------------------------------------------------------- 倍率

  /// 奇点倍率，来自晶核。
  double get prestigeMultiplier =>
      Curves.prestigeMultiplier(save.core.floor());

  /// 已解锁节点的倍率乘积（如多个 `multiplier:1.15`）。
  double get nodeMultiplier {
    double m = 1;
    for (final String id in save.unlockedNodeIds) {
      final Node? n = content.node(id);
      if (n != null) m *= n.multiplierEffect;
    }
    return m;
  }

  /// 培养皿里相邻配对的物种对数。
  ///
  /// 规则：两个**不同**物种都已被摆进培养皿，且归一化距离 < [kSynergyRadius]，
  /// 记一对。同种不配对（否则堆一堆同一个物种就能刷满）。
  int get synergyPairs {
    final List<String> ids = save.placed.keys.toList();
    int pairs = 0;
    for (int i = 0; i < ids.length; i++) {
      for (int j = i + 1; j < ids.length; j++) {
        final List<double> a = save.placed[ids[i]]!;
        final List<double> b = save.placed[ids[j]]!;
        final double dx = a[0] - b[0];
        final double dy = a[1] - b[1];
        if (math.sqrt(dx * dx + dy * dy) <= kSynergyRadius) pairs++;
      }
    }
    return pairs;
  }

  /// 协同倍率：1 + 0.06 × 对数，最多 10 对（上限 ×1.6）。
  double get synergyMultiplier {
    final int pairs = math.min(synergyPairs, kSynergyMaxPairs.toInt());
    return 1 + kSynergyPerPair * pairs;
  }

  /// 全局倍率 = 晶核倍率 × 节点倍率 × 培养皿协同倍率。
  double get globalMultiplier =>
      _multCache ??= prestigeMultiplier * nodeMultiplier * synergyMultiplier;

  // ---------------------------------------------------------------- 培养皿

  /// 把某物种摆到归一化坐标 (x, y)。同 id 重复摆放视为移动。
  void placeInDish(String generatorId, double x, double y) {
    if (content.generator(generatorId) == null) return;
    save.placed[generatorId] =
        <double>[x.clamp(0.02, 0.98), y.clamp(0.02, 0.98)];
    _invalidate();
  }

  void removeFromDish(String generatorId) {
    save.placed.remove(generatorId);
    _invalidate();
  }

  void clearDish() {
    save.placed.clear();
    _invalidate();
  }

  /// 与 [generatorId] 相邻的其它物种 id（用于画连线与高亮）。
  List<String> neighboursOf(String generatorId) {
    final List<double>? a = save.placed[generatorId];
    if (a == null) return const <String>[];
    final List<String> out = <String>[];
    save.placed.forEach((String id, List<double> b) {
      if (id == generatorId) return;
      final double dx = a[0] - b[0];
      final double dy = a[1] - b[1];
      if (math.sqrt(dx * dx + dy * dy) <= kSynergyRadius) out.add(id);
    });
    return out;
  }

  // ---------------------------------------------------------------- 产出

  bool get symbolUnlocked => save.eraIndex >= kSymbolUnlockEra;

  /// 每秒原生质产出。
  double get bioRatePerSecond => _bioCache ??= _computeBioRate();

  double _computeBioRate() {
    double sum = 0;
    for (final Generator g in content.generators) {
      if (g.line != ContentLine.bio) continue;
      sum += Curves.outputPerSecond(
        save.countOf(g.id),
        g.baseOutput,
        globalMultiplier,
      );
    }
    return sum;
  }

  /// 每秒符号产出（未解锁时为 0）。
  ///
  /// 组成：符号生成器的产出 + 已解锁文明节点的 `symbolRate` 效果。
  /// 后者是必需的——否则「用符号买符号生成器」会形成 0 余额死锁（L4 规定符号由文明节点产出）。
  double get symbolRatePerSecond => _symbolCache ??= _computeSymbolRate();

  double _computeSymbolRate() {
    if (!symbolUnlocked) return 0;
    double sum = 0;
    for (final Generator g in content.generators) {
      if (g.line != ContentLine.symbol) continue;
      sum += Curves.outputPerSecond(
        save.countOf(g.id),
        g.baseOutput,
        globalMultiplier,
      );
    }
    for (final String id in save.unlockedNodeIds) {
      final Node? n = content.node(id);
      if (n != null) sum += n.symbolRateEffect * globalMultiplier;
    }
    return sum;
  }

  /// 指定线索的每秒总产出。
  double rateOf(ContentLine line) =>
      line == ContentLine.bio ? bioRatePerSecond : symbolRatePerSecond;

  /// 指定线索当前持有的货币量。
  double balanceOf(ContentLine line) =>
      line == ContentLine.bio ? save.protoplasm : save.symbol;

  /// 单次手动收割（点击视口）获得的原生质（不含连击/暴击）。
  ///
  /// 必须存在：游戏开局余额为 0 且没有任何自动产出，没有点击就永远无法启动。
  ///
  /// v1.2 P0：从「固定 1 × 倍率」改成「跟随产出」——
  /// `max(1, 每秒产出 × kClickRateShare)`。
  /// 原公式在后期完全失效（自动 587M/s 时点一下 +1），
  /// 玩家体感就是"点了没反应"。现在点击始终等于"约 1.5% 秒产"，
  /// 前期仍有 1 的兜底保证开得起来。
  double get clickPower {
    final double base =
        math.max(1.0, bioRatePerSecond * kClickRateShare);
    return base * comboMultiplier;
  }

  /// 当前连击数（0 = 没有连击）。仅内存态，不进存档。
  int get combo => _combo;

  /// 连击带来的点击倍率：1 + 8% × min(连击, 12)，上限 ×1.96。
  double get comboMultiplier => 1 + kComboStep * math.min(_combo, kComboCap);

  /// 手动收割一次（旧接口，无连击/暴击判定）。
  ///
  /// 保留给"无时间信息"的调用方与既有测试；界面请用 [harvest]。
  void click() {
    save.protoplasm += clickPower;
  }

  /// 手动收割一次，带连击与暴击判定。
  ///
  /// [nowSeconds] 用调用方的单调时钟（界面传 `_time`），
  /// 与上次点击间隔 ≤ [kComboWindow] 就续连击，超时归零。
  HarvestResult harvest(double nowSeconds) {
    final bool chained =
        _lastClickAt >= 0 && nowSeconds - _lastClickAt <= kComboWindow;
    _combo = chained ? _combo + 1 : 0;
    _lastClickAt = nowSeconds;

    final bool crit = _rng.nextDouble() < kCritChance;
    final double amount = clickPower * (crit ? kCritMultiplier : 1.0);
    save.protoplasm += amount;
    return HarvestResult(amount: amount, crit: crit, combo: _combo);
  }

  // ---------------------------------------------------------------- 奇点

  /// 本次重置可获得的晶核数。公式：`sqrt(protoplasm / kCoreThreshold)`。
  ///
  /// 取平方根而非线性，是为了让「多攒一倍再重置」只多 41% 的收益，
  /// 逼玩家在「现在重置」与「再推一个时代」之间做真实取舍。
  double get pendingCore {
    if (save.protoplasm < kCoreThreshold) return 0;
    // 晶核是「枚」，必须是整数：否则倍率里 floor 与显示值会差一位，
    // 无头验收（test_prestige 判据 C）会因此对不上。
    return math.sqrt(save.protoplasm / kCoreThreshold).floorToDouble();
  }

  /// 现在能否重置。
  bool get canPrestige => pendingCore > 0;

  /// 执行重置：保留晶核与设置，清空本局进度。返回新的存档（即当前 save）。
  ///
  /// 允许返回 0 的场景不存在——调用方必须先检查 [canPrestige]；
  /// 若强行调用且余额不足，本方法不做任何改动并返回 null。
  SaveV1? prestige() {
    if (!canPrestige) return null;
    final double gained = pendingCore;
    save = SaveV1(
      core: save.core + gained,
      prestigeCount: save.prestigeCount + 1,
      reducedMotion: save.reducedMotion,
      colorBlindMode: save.colorBlindMode,
      onboardingDone: true,
    );
    _invalidate();
    return save;
  }

  // ---------------------------------------------------------------- 时间步

  /// 推进 [seconds] 秒。内部按固定步长积分，剩余不足一步的部分留到下次。
  ///
  /// 步数用「累计量除步长」求整，而不是 `leftover -= step` 循环，
  /// 否则 1.0 连减 20 次 0.05 会因浮点误差只跑 19 步（少结算一帧，长跑下来偏差可观）。
  void tick(double seconds) {
    if (seconds <= 0) return;
    _leftover += seconds;
    final int steps = (_leftover / _fixedStep + 1e-9).floor();
    for (int i = 0; i < steps; i++) {
      _stepOnce(_fixedStep);
    }
    _leftover -= steps * _fixedStep;
    if (_leftover < 0) _leftover = 0;
  }

  /// 一次积分到底（离线收益、脚本快进）。受 [cap] 限制。
  void advance(Duration elapsed, {Duration cap = const Duration(hours: 8)}) {
    final int capped = elapsed.inMilliseconds.clamp(0, cap.inMilliseconds);
    tick(capped / 1000);
  }

  void _stepOnce(double dt) {
    save.protoplasm += bioRatePerSecond * dt;
    if (symbolUnlocked) {
      save.symbol += symbolRatePerSecond * dt;
    }
    _ticks++;
    if (_ticks % ticksPerSecond == 0) checkAchievements();
  }

  /// 成就检查计数（每 20 tick 一次，即每秒一次；150 条条件求值可忽略）。
  int _ticks = 0;

  /// 条件是否已满足。
  bool isAchievementMet(Achievement a) => evaluateCondition(a.condition, this);

  /// 检查并记录新达成的成就，返回本次新增数量。
  int checkAchievements() {
    int newly = 0;
    for (final Achievement a in content.achievements) {
      if (save.achievementIds.contains(a.id)) continue;
      if (evaluateCondition(a.condition, this)) {
        save.achievementIds.add(a.id);
        newly++;
      }
    }
    return newly;
  }

  int get achievementCount => save.achievementIds.length;

  /// 当前时间戳写入存档，作为下次离线结算的基准。
  void stampNow(int epochMs) => save.lastSeenEpochMs = epochMs;

  // ---------------------------------------------------------------- 生成器

  /// 该生成器是否已随时代开放（前置未满足也算未开放，由 [isGeneratorUnlocked] 区分）。
  bool isGeneratorVisible(Generator g) => g.era <= save.eraIndex;

  /// 是否可购买：时代已到 + requires 全部已满足（生成器 requires 视为「需先拥有 ≥1 个」）。
  bool isGeneratorUnlocked(Generator g) {
    if (!isGeneratorVisible(g)) return false;
    for (final String r in g.requires) {
      if (save.countOf(r) < 1) return false;
    }
    return true;
  }

  double generatorPrice(Generator g, int count) =>
      g.bulkCost(save.countOf(g.id), count);

  bool canAffordGenerator(Generator g, [int count = 1]) {
    if (!isGeneratorUnlocked(g) || count <= 0) return false;
    return balanceOf(g.line) >= generatorPrice(g, count);
  }

  /// 买 [count] 个；成功返回实际购买数，失败返回 0。
  int buyGenerator(Generator g, int count) {
    if (count <= 0 || !isGeneratorUnlocked(g)) return 0;
    final double price = generatorPrice(g, count);
    if (balanceOf(g.line) < price) return 0;
    switch (g.line) {
      case ContentLine.bio:
        save.protoplasm -= price;
      case ContentLine.symbol:
        save.symbol -= price;
    }
    save.generatorCounts[g.id] = save.countOf(g.id) + count;
    _invalidate();
    return count;
  }

  /// 以现有余额最多能买几个（受 [hardCap] 限制）。
  int maxAffordableGenerator(Generator g, {int hardCap = 1000}) {
    if (!isGeneratorUnlocked(g)) return 0;
    return Curves.maxAffordable(
      balanceOf(g.line),
      g.baseCost,
      g.costGrowth,
      save.countOf(g.id),
      hardCap: hardCap,
    );
  }

  // ---------------------------------------------------------------- 节点

  bool isNodeUnlocked(Node n) => save.unlockedNodeIds.contains(n.id);

  /// 是否可解锁：时代已到 + 前置全部解锁 + 未解锁过。
  bool canUnlockNode(Node n) {
    if (isNodeUnlocked(n) || n.era > save.eraIndex) return false;
    for (final String r in n.requires) {
      final bool okNode = save.unlockedNodeIds.contains(r);
      final bool okGen = save.countOf(r) >= 1;
      if (!okNode && !okGen) return false;
    }
    return true;
  }

  bool canAffordNode(Node n) =>
      canUnlockNode(n) && balanceOf(n.line) >= n.cost;

  /// 解锁节点的**返还奖励**（用户 2026-12-03 第 6 条：解锁谱系要有奖励，
  /// 且逐级增加）。
  ///
  /// 口径：节点成本的 25%，发在同一条线的货币上（生物线返原生质、符号线返
  /// 符号）。因为节点成本在同一线内跨时代单调递增（内容校验里有这条约束），
  /// 奖励自然逐级变多，不需要另建一张奖励表，也不会让经济曲线变形 ——
  /// 只是把一次解锁的净支出打到 75 折。
  double unlockReward(Node n) => n.cost * 0.25;

  /// 最近一次解锁的返还额与币种（UI 用来弹「+N 返还」浮字）。
  double lastUnlockReward = 0;
  ContentLine? lastUnlockLine;

  bool unlockNode(Node n) {
    if (!canAffordNode(n)) return false;
    switch (n.line) {
      case ContentLine.bio:
        save.protoplasm -= n.cost;
      case ContentLine.symbol:
        save.symbol -= n.cost;
    }
    save.unlockedNodeIds.add(n.id);
    // 解锁返还：同一线货币回 25%。
    final double reward = unlockReward(n);
    switch (n.line) {
      case ContentLine.bio:
        save.protoplasm += reward;
      case ContentLine.symbol:
        save.symbol += reward;
    }
    lastUnlockReward = reward;
    lastUnlockLine = n.line;
    _invalidate();
    return true;
  }

  // ---------------------------------------------------------------- 时代

  /// 当前时代下本时代节点是否已全部解锁（本项目的时代推进判据）。
  bool get eraComplete {
    final List<Node> eraNodes =
        content.nodes.where((Node n) => n.era == save.eraIndex).toList();
    if (eraNodes.isEmpty) return true;
    return eraNodes.every((Node n) => isNodeUnlocked(n));
  }

  /// 尝试推进到下一时代；成功返回新时代号，无法推进返回 null。
  int? tryAdvanceEra() {
    if (!eraComplete) return null;
    final int next = save.eraIndex + 1;
    if (!content.eraByIndex.containsKey(next)) return null;
    save.eraIndex = next;
    return next;
  }

  /// 距离买得起 [n] 还需要的秒数；不可达返回 null。
  double? secondsUntilNode(Node n) {
    if (!canUnlockNode(n)) return null;
    final double gap = n.cost - balanceOf(n.line);
    if (gap <= 0) return 0;
    final double rate = rateOf(n.line);
    if (rate <= 0) return null;
    return gap / rate;
  }
}

/// 一次手动收割的结果（供界面做浮字、连击条、暴击音效）。
class HarvestResult {
  const HarvestResult({
    required this.amount,
    required this.crit,
    required this.combo,
  });

  /// 本次实得原生质（已含连击与暴击倍率）。
  final double amount;

  /// 是否暴击。
  final bool crit;

  /// 本次累计连击数（0 = 刚断连）。
  final int combo;
}
