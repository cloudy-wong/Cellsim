/// 成就条件求值器。
///
/// 语法（与 assets/content/achievements.json 的 `condition` 字段对应）：
///   `gen.<generatorId> >= <num>`   该生成器已购数量达到 N
///   `gen.<generatorId>`            同上，等价于 >= 1
///   `node.<nodeId>`                该节点已解锁
///   `currency.protoplasm >= <num>` 原生质达到 N
///   `currency.symbol >= <num>`     符号达到 N
///   `era >= <num>`                 推进到第 N 时代
///
/// 解析失败一律返回 false，并且**不抛异常**：成就条件写错不该让游戏崩溃，
/// 由 `tools/validate_content.dart` 在构建期拦住（它会逐条试跑求值器）。
library;

import 'engine.dart';
import 'number_format.dart';

final RegExp _genCmp = RegExp(r'^gen\.([A-Za-z0-9_.]+)\s*>=\s*([0-9.eE+]+)$');
final RegExp _genBare = RegExp(r'^gen\.([A-Za-z0-9_.]+)$');
final RegExp _node = RegExp(r'^node\.([A-Za-z0-9_.]+)$');
final RegExp _currency =
    RegExp(r'^currency\.(protoplasm|symbol)\s*>=\s*([0-9.eE+]+)$');
final RegExp _era = RegExp(r'^era\s*>=\s*([0-9]+)$');

/// 求值一条条件。
bool evaluateCondition(String condition, GameEngine engine) {
  final String expr = condition.trim();

  final RegExpMatch? gen = _genCmp.firstMatch(expr);
  if (gen != null) {
    final double need = double.tryParse(gen.group(2)!) ?? 1;
    return engine.save.countOf(gen.group(1)!) >= need;
  }

  final RegExpMatch? genBare = _genBare.firstMatch(expr);
  if (genBare != null) return engine.save.countOf(genBare.group(1)!) >= 1;

  final RegExpMatch? node = _node.firstMatch(expr);
  if (node != null) return engine.save.unlockedNodeIds.contains(node.group(1));

  final RegExpMatch? cur = _currency.firstMatch(expr);
  if (cur != null) {
    final double need = double.tryParse(cur.group(2)!) ?? 0;
    final double have = cur.group(1) == 'symbol'
        ? engine.save.symbol
        : engine.save.protoplasm;
    return have >= need;
  }

  final RegExpMatch? era = _era.firstMatch(expr);
  if (era != null) {
    final int need = int.tryParse(era.group(1)!) ?? 999;
    return engine.save.eraIndex >= need;
  }

  return false;
}

/// 把条件表达式翻成人话（S4 卡片正文用它，避免直接抛 `node.n.template` 给玩家）。
///
/// 只在 UI 层做「可读化」，不参与判定；无法识别时原样返回表达式。
String describeCondition(String condition, GameEngine engine) {
  final String expr = condition.trim();

  final RegExpMatch? gen = _genCmp.firstMatch(expr);
  if (gen != null) {
    final String id = gen.group(1)!;
    final String name = engine.content.generator(id)?.name ?? id;
    final double need = double.tryParse(gen.group(2)!) ?? 1;
    return '拥有「$name」× ${formatNumber(need)}';
  }

  final RegExpMatch? genBare = _genBare.firstMatch(expr);
  if (genBare != null) {
    final String id = genBare.group(1)!;
    return '拥有「${engine.content.generator(id)?.name ?? id}」';
  }

  final RegExpMatch? node = _node.firstMatch(expr);
  if (node != null) {
    final String id = node.group(1)!;
    return '解锁「${engine.content.node(id)?.name ?? id}」';
  }

  final RegExpMatch? cur = _currency.firstMatch(expr);
  if (cur != null) {
    final String label = cur.group(1) == 'symbol' ? '符号' : '原生质';
    final double need = double.tryParse(cur.group(2)!) ?? 0;
    return '$label ≥ ${formatNumber(need)}';
  }

  final RegExpMatch? era = _era.firstMatch(expr);
  if (era != null) {
    final int need = int.tryParse(era.group(1)!) ?? 999;
    return '推进到第 $need 时代';
  }

  return expr;
}

/// 条件语法是否可被本求值器识别（供校验器使用，不做数值判断）。
bool isConditionSyntaxValid(String condition) {
  final String expr = condition.trim();
  return _genCmp.hasMatch(expr) ||
      _genBare.hasMatch(expr) ||
      _node.hasMatch(expr) ||
      _currency.hasMatch(expr) ||
      _era.hasMatch(expr);
}

/// 一条条件的当前进度（S4 每张成就卡下方的进度条用它）。
///
/// 只做「读数 + 相除」，不做判定：达成与否仍由 [evaluateCondition] 决定，
/// 两者在同一个正则上解析，不会出现「进度条满了但没解锁」的错位。
class ConditionProgress {
  const ConditionProgress({
    required this.current,
    required this.target,
    required this.binary,
  });

  /// 当前值（生成器数量 / 货币余额 / 时代号）。
  final double current;

  /// 目标值。布尔型条件被规整为 1。
  final double target;

  /// 布尔型（`node.x`）：没有中间量，只有 0 或 1。
  final bool binary;

  /// 0–1，已夹取。布尔型返回 0 或 1。
  double get ratio {
    if (binary) return current >= 1 ? 1 : 0;
    if (target <= 0) return 0;
    final double r = current / target;
    if (r.isNaN) return 0;
    return r.clamp(0.0, 1.0);
  }

  /// 还差多少（布尔型返回 0 或 -1 无意义，故用 [remainingLabel] 呈现）。
  double get remaining {
    if (binary) return current >= 1 ? 0 : 1;
    final double r = target - current;
    return r > 0 ? r : 0;
  }

  bool get met => ratio >= 1;
}

/// 解析一条条件的进度；语法无法识别时返回 null（UI 应隐藏进度条而不是画 0%）。
ConditionProgress? conditionProgress(String condition, GameEngine engine) {
  final String expr = condition.trim();

  final RegExpMatch? gen = _genCmp.firstMatch(expr);
  if (gen != null) {
    final double need = double.tryParse(gen.group(2)!) ?? 1;
    return ConditionProgress(
      current: engine.save.countOf(gen.group(1)!).toDouble(),
      target: need <= 0 ? 1 : need,
      binary: false,
    );
  }

  final RegExpMatch? genBare = _genBare.firstMatch(expr);
  if (genBare != null) {
    return ConditionProgress(
      current: engine.save.countOf(genBare.group(1)!).toDouble(),
      target: 1,
      binary: false,
    );
  }

  final RegExpMatch? node = _node.firstMatch(expr);
  if (node != null) {
    final bool has = engine.save.unlockedNodeIds.contains(node.group(1));
    return ConditionProgress(current: has ? 1 : 0, target: 1, binary: true);
  }

  final RegExpMatch? cur = _currency.firstMatch(expr);
  if (cur != null) {
    final double need = double.tryParse(cur.group(2)!) ?? 0;
    final double have = cur.group(1) == 'symbol'
        ? engine.save.symbol
        : engine.save.protoplasm;
    return ConditionProgress(
      current: have,
      target: need <= 0 ? 1 : need,
      binary: false,
    );
  }

  final RegExpMatch? era = _era.firstMatch(expr);
  if (era != null) {
    final int need = int.tryParse(era.group(1)!) ?? 999;
    return ConditionProgress(
      current: engine.save.eraIndex.toDouble(),
      target: need.toDouble(),
      binary: false,
    );
  }

  return null;
}
