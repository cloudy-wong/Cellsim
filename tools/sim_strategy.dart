// 文件路径: tools/sim_strategy.dart
// 目的: 无头模拟的**唯一策略实现**。sim_speed 与 test_prestige 共用，避免两份策略漂移。
// 策略: 贪心 —— 先买买得起的最便宜节点，再买「产出/价格」最高的生成器；
//       点击按 4 次/秒计入，当手速收益低于可见最便宜生成器价格的 0.2% 时停止点击。

import 'dart:math' as math;

import 'package:sim_core/sim_core.dart';

// 外层步长 200ms：引擎内部仍按 20 tick/s 积分，外层只需保证买卖决策够密。
// 320 个节点时 50ms 步长会把工具跑成分钟级，200ms 后降到秒级。
const double kStep = 0.2;
const double kClickPerSecond = 4;

class SimResult {
  SimResult({
    required this.reachedAt,
    required this.purchases,
    required this.elapsed,
    required this.engine,
  });

  /// 时代号 → 到达时刻（秒）。
  final Map<int, double> reachedAt;
  final int purchases;
  final double elapsed;
  final GameEngine engine;

  bool get reachedLastEra {
    final List<int> eras = engine.content.eras.map((Era e) => e.index).toList();
    return reachedAt.containsKey(eras.isEmpty ? 1 : eras.last);
  }
}

/// 跑 [seconds] 秒。到最后一个时代会提前结束（除非 [stopAtLastEra] 为 false）。
SimResult simulate(
  GameEngine engine,
  ContentBundle content, {
  required double seconds,
  bool stopAtLastEra = true,
}) {
  final Map<int, double> reachedAt = <int, double>{1: 0};
  double t = 0;
  int purchases = 0;
  final int lastEra = content.eras.isEmpty ? 1 : content.eras.last.index;

  // 按成本升序预排一次：每步只需从最便宜的往后看，遇到第一个买不起的就停，
  // 避免 320 行全表扫描 × 数十万步。
  // 生物线与符号线各自有序：两条线的余额不同，混在一起排序会在「符号余额为 0」
  // 时被最便宜的符号节点挡住，直接 break 掉整个循环（实测把模拟卡死在时代 1）。
  final List<Node> bioNodes = List<Node>.of(
      content.nodes.where((Node n) => n.line == ContentLine.bio))
    ..sort((Node a, Node b) => a.cost.compareTo(b.cost));
  final List<Node> symbolNodes = List<Node>.of(
      content.nodes.where((Node n) => n.line == ContentLine.symbol))
    ..sort((Node a, Node b) => a.cost.compareTo(b.cost));

  while (t < seconds) {
    engine.tick(kStep);
    t += kStep;

    // 手动收割：仅在手速仍有意义时计入
    final double cheapest = _cheapestVisiblePrice(engine, content);
    if (cheapest > 0 &&
        engine.clickPower * kClickPerSecond > cheapest * 0.002) {
      engine.save.protoplasm += engine.clickPower * kClickPerSecond * kStep;
    }

    final int? next = engine.tryAdvanceEra();
    if (next != null) {
      reachedAt.putIfAbsent(next, () => t);
      if (stopAtLastEra && next == lastEra) break;
    }

    // 先买最便宜的可用节点（倍率是长期收益最高的）
    bool boughtNode = false;
    for (final List<Node> pool in <List<Node>>[bioNodes, symbolNodes]) {
      for (final Node n in pool) {
        if (n.cost > engine.balanceOf(n.line)) break; // 升序，后面更贵
        if (engine.canAffordNode(n) && engine.unlockNode(n)) {
          purchases++;
          boughtNode = true;
          break;
        }
      }
      if (boughtNode) break;
    }
    if (boughtNode) continue;

    // 再买单位价格产出最高的生成器，一次最多 10 个
    Generator? best;
    double bestRatio = 0;
    for (final Generator g in content.generators) {
      if (!engine.isGeneratorUnlocked(g)) continue;
      final double price = engine.generatorPrice(g, 1);
      if (price <= 0 || price > engine.balanceOf(g.line)) continue;
      final double ratio = g.baseOutput / price;
      if (ratio > bestRatio) {
        bestRatio = ratio;
        best = g;
      }
    }
    if (best != null) {
      final int want = math.min(engine.maxAffordableGenerator(best), 10);
      if (want > 0 && engine.buyGenerator(best, want) > 0) purchases++;
    }
  }

  return SimResult(
    reachedAt: reachedAt,
    purchases: purchases,
    elapsed: t,
    engine: engine,
  );
}

/// 当前可见生成器里最便宜的一个的单价。
double _cheapestVisiblePrice(GameEngine engine, ContentBundle content) {
  double best = double.infinity;
  for (final Generator g in content.generators) {
    if (!engine.isGeneratorUnlocked(g)) continue;
    final double price = engine.generatorPrice(g, 1);
    if (price < best) best = price;
  }
  return best.isFinite ? best : 0;
}
