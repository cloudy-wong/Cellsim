import 'dart:math' as math;

import 'package:sim_core/sim_core.dart';
import 'package:test/test.dart';

void main() {
  group('Curves', () {
    test('unitCost 按 baseCost * growth^n 递增', () {
      expect(Curves.unitCost(10, 1.10, 0), closeTo(10, 1e-9));
      expect(Curves.unitCost(10, 1.10, 1), closeTo(11, 1e-9));
      expect(Curves.unitCost(10, 1.10, 2), closeTo(12.1, 1e-9));
    });

    test('bulkCost 等于逐项单价之和', () {
      const double base = 10;
      const double g = 1.12;
      int owned = 3;
      int count = 7;
      double manual = 0;
      for (int i = 0; i < count; i++) {
        manual += Curves.unitCost(base, g, owned + i);
      }
      expect(Curves.bulkCost(base, g, owned, count), closeTo(manual, 1e-9));
    });

    test('bulkCost(bulkCost(n)) 与 maxAffordable 自洽', () {
      const double base = 25;
      const double g = 1.09;
      const double money = 5000;
      final int k = Curves.maxAffordable(money, base, g, 0);
      expect(k, greaterThan(0));
      expect(Curves.bulkCost(base, g, 0, k), lessThanOrEqualTo(money + 1e-6));
      expect(
        Curves.bulkCost(base, g, 0, k + 1),
        greaterThan(money),
        reason: 'k 必须是最大可负担数量',
      );
    });

    test('maxAffordable 在钱不够一个时返回 0', () {
      expect(Curves.maxAffordable(9, 10, 1.1, 0), 0);
      expect(Curves.maxAffordable(0, 10, 1.1, 0), 0);
      expect(Curves.maxAffordable(-5, 10, 1.1, 0), 0);
    });

    test('maxAffordable 大数不因浮点误差多算一个', () {
      const double base = 1.5;
      const double g = 1.15;
      const double money = 1e12;
      final int k = Curves.maxAffordable(money, base, g, 40);
      expect(Curves.bulkCost(base, g, 40, k), lessThanOrEqualTo(money * (1 + 1e-9)));
    });

    test('outputPerSecond 线性于数量', () {
      expect(Curves.outputPerSecond(0, 0.5, 2), 0);
      expect(Curves.outputPerSecond(10, 0.5, 2), closeTo(10, 1e-9));
      expect(Curves.outputPerSecond(10, 0.5, 1.5), closeTo(7.5, 1e-9));
    });

    test('prestigeMultiplier = 1 + 0.05*sqrt(core)', () {
      expect(Curves.prestigeMultiplier(0), 1);
      expect(Curves.prestigeMultiplier(100), closeTo(1.5, 1e-9));
      expect(Curves.prestigeMultiplier(400), closeTo(2.0, 1e-9));
      // 单调性
      expect(
        Curves.prestigeMultiplier(900),
        greaterThan(Curves.prestigeMultiplier(400)),
      );
    });

    test('offlineGain 受 cap 限制', () {
      expect(
        Curves.offlineGain(10, const Duration(seconds: 60)),
        closeTo(600, 1e-9),
      );
      expect(
        Curves.offlineGain(1, const Duration(hours: 100), cap: const Duration(hours: 8)),
        closeTo(8 * 3600, 1e-9),
      );
      expect(Curves.offlineGain(10, const Duration(seconds: -5)), 0);
    });

    test('secondsUntilAffordable', () {
      expect(Curves.secondsUntilAffordable(100, 10, 100, 1.1, 0), 0);
      expect(
        Curves.secondsUntilAffordable(50, 10, 100, 1.1, 0),
        closeTo(5, 1e-9),
      );
      expect(Curves.secondsUntilAffordable(0, 0, 100, 1.1, 0), isNull);
    });

    test('costGrowth 合法区间常量为 1.07..1.15', () {
      expect(Curves.minCostGrowth, 1.07);
      expect(Curves.maxCostGrowth, 1.15);
      // 抽查：0.1 与 1.1 的累计差异应显著（说明区间选择有意义）
      double sum(double g) {
        double s = 0;
        for (int i = 0; i < 30; i++) {
          s += Curves.unitCost(1, g, i);
        }
        return s;
      }

      expect(sum(1.15) / sum(1.07), greaterThan(4));
      expect(math.log(sum(1.1)), isNotNull);
    });
  });
}
