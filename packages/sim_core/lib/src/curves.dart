/// 数值曲线。全部公式自行推导，不读取任何外部数值表。
///
/// 成本：`cost(n) = baseCost * pow(costGrowth, n)`
/// 产出：`output(n) = baseOutput * n * multiplier`
/// 约束：`costGrowth` 必须落在 [1.07, 1.15]，由内容校验器强制。
library;

import 'dart:math' as math;

/// 生成器 / 节点的成本与产出计算。
///
/// 所有方法为纯函数，便于 `dart test` 无头验证与 `tools/sim_speed.dart` 反算。
abstract final class Curves {
  /// costGrowth 的合法下界。低于此值时购买数量会在几十次内爆炸。
  static const double minCostGrowth = 1.07;

  /// costGrowth 的合法上界。高于此值时单次涨价过陡，玩家会长时间卡死。
  static const double maxCostGrowth = 1.15;

  /// 单次购买第 [owned] 个（从 0 计）时的单价。
  static double unitCost(double baseCost, double costGrowth, int owned) {
    if (owned < 0) return double.infinity;
    return baseCost * math.pow(costGrowth, owned).toDouble();
  }

  /// 连续购买 [count] 个（起始已拥有 [owned] 个）的总成本，等比数列求和。
  static double bulkCost(
    double baseCost,
    double costGrowth,
    int owned,
    int count,
  ) {
    if (count <= 0) return 0;
    if (owned < 0) return double.infinity;
    if ((costGrowth - 1).abs() < 1e-9) return baseCost * count;
    final double start = math.pow(costGrowth, owned).toDouble();
    final double span = math.pow(costGrowth, count).toDouble() - 1;
    return baseCost * start * span / (costGrowth - 1);
  }

  /// 以现有货币 [money] 最多能买几个（起始拥有 [owned] 个）。
  ///
  /// 解析解：k = floor(log(1 + money*(g-1)/(baseCost*g^owned)) / log(g))
  static int maxAffordable(
    double money,
    double baseCost,
    double costGrowth,
    int owned, {
    int hardCap = 1000000,
  }) {
    if (money <= 0 || baseCost <= 0) return 0;
    if (owned < 0) return 0;
    if ((costGrowth - 1).abs() < 1e-9) {
      return (money / baseCost).floor().clamp(0, hardCap);
    }
    final double start = baseCost * math.pow(costGrowth, owned).toDouble();
    if (money < start) return 0;
    final double inner = 1 + money * (costGrowth - 1) / start;
    final double k = math.log(inner) / math.log(costGrowth);
    // 浮点误差可能多算 1 个，用实际总价回退校验
    int n = k.floor().clamp(0, hardCap);
    while (n > 0 && bulkCost(baseCost, costGrowth, owned, n) > money) {
      n--;
    }
    return n;
  }

  /// 持有 [count] 个生成器时的每秒产出。
  static double outputPerSecond(
    int count,
    double baseOutput,
    double multiplier,
  ) {
    if (count <= 0) return 0;
    return baseOutput * count * multiplier;
  }

  /// 奇点重置的永久倍率：`1 + 0.05 * sqrt(core)`。
  static double prestigeMultiplier(int core) {
    if (core <= 0) return 1;
    return 1 + 0.05 * math.sqrt(core);
  }

  /// 离线收益：按 [ratePerSecond] 积分，,最长计入 [cap]。
  static double offlineGain(
    double ratePerSecond,
    Duration elapsed, {
    Duration cap = const Duration(hours: 8),
  }) {
    if (ratePerSecond <= 0 || elapsed.isNegative) return 0;
    final int seconds = elapsed.inSeconds.clamp(0, cap.inSeconds);
    return ratePerSecond * seconds;
  }

  /// 距离买得起下一个还需要的秒数；已买得起返回 0，永远买不起返回 null。
  static double? secondsUntilAffordable(
    double money,
    double ratePerSecond,
    double baseCost,
    double costGrowth,
    int owned,
  ) {
    final double price = unitCost(baseCost, costGrowth, owned);
    final double gap = price - money;
    if (gap <= 0) return 0;
    if (ratePerSecond <= 0) return null;
    return gap / ratePerSecond;
  }
}
