// 文件路径: test/click_combo_test.dart
// 目的: 守住 v1.2 P0「点击 + 连击 + 暴击」的三条行为契约。
//
// 为什么放在内核层测：这三件事全在 `GameEngine.harvest` 里，界面只负责演。
// 从 UI 断言"点了多少"需要截图或读画面，既慢又脆。
//
//   1. 点击收益跟随产出（不再是固定 +1），但前期必须有 1 的兜底；
//   2. 连击：窗口内续上、超窗归零、到顶（12 次）不再涨；
//   3. 暴击：命中时正好 ×8，未命中时不加（用固定种子确保确定性）。

import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:sim_core/sim_core.dart';

ContentBundle _loadContent() => ContentBundle.parse(
  erasSource: File('assets/content/eras.json').readAsStringSync(),
  generatorsSource: File('assets/content/generators.json').readAsStringSync(),
  nodesSource: File('assets/content/nodes.json').readAsStringSync(),
  achievementsSource:
      File('assets/content/achievements.json').readAsStringSync(),
);

/// 固定随机源：`alwaysCrit` 让 nextDouble 恒为 0（< 0.06 必暴击），
/// 反之恒为 0.99（永不暴击）。这样断言不依赖运气。
class _FixedRandom implements math.Random {
  _FixedRandom(this.value);
  final double value;

  @override
  double nextDouble() => value;

  @override
  int nextInt(int max) => (value * max).floor();

  @override
  bool nextBool() => value < 0.5;
}

GameEngine _engine({double value = 0.99, double protoplasm = 0}) => GameEngine(
  content: _loadContent(),
  save: SaveV1(eraIndex: 1, protoplasm: protoplasm, onboardingDone: true),
  rng: _FixedRandom(value),
);

void main() {
  group('点击收益', () {
    test('开局没有产出时点击至少给 1（否则永远开不了局）', () {
      final GameEngine e = _engine();
      expect(e.bioRatePerSecond, 0);
      final HarvestResult r = e.harvest(0);
      expect(r.amount, 1.0, reason: '0 产出时兜底必须是 1');
      expect(e.save.protoplasm, 1.0);
    });

    test('有产出后点击跟随产出（1.5% 秒产）', () {
      final GameEngine e = _engine(protoplasm: 1e9);
      // 100 个渗口：产出足以让 clickPower 远离 1 的兜底
      final int bought =
          e.buyGenerator(e.content.generators.first, 100);
      expect(bought, 100, reason: '前置：先造出 100 个生成器');
      final double rate = e.bioRatePerSecond;
      expect(rate, greaterThan(1.0));
      final HarvestResult r = e.harvest(0);
      expect(r.amount, closeTo(rate * GameEngine.kClickRateShare, 1e-6),
          reason: '首击无连击，应正好是 1.5% 秒产');
    });
  });

  group('连击', () {
    test('窗口内连点累加，超窗归零', () {
      final GameEngine e = _engine();
      expect(e.harvest(0).combo, 0, reason: '第一下不算连击');
      expect(e.harvest(0.5).combo, 1, reason: '0.5s 内续上');
      expect(e.harvest(1.0).combo, 2);
      // 跨过 1.2s 窗口
      final HarvestResult broke = e.harvest(1.0 + GameEngine.kComboWindow + 0.05);
      expect(broke.combo, 0, reason: '超窗必须断连');
    });

    test('倍率随连击上升，到 12 次封顶', () {
      final GameEngine e = _engine();
      for (int i = 0; i <= GameEngine.kComboCap; i++) {
        e.harvest(i * 0.1);
      }
      expect(e.combo, GameEngine.kComboCap);
      expect(e.comboMultiplier, closeTo(1 + 0.08 * GameEngine.kComboCap, 1e-9));
      // 再点两次，倍率不许继续涨
      e.harvest(GameEngine.kComboCap * 0.1 + 0.1);
      e.harvest(GameEngine.kComboCap * 0.1 + 0.2);
      expect(e.combo, greaterThan(GameEngine.kComboCap),
          reason: '连击数可以继续涨，但…');
      expect(e.comboMultiplier, closeTo(1 + 0.08 * GameEngine.kComboCap, 1e-9),
          reason: '…倍率必须封顶，否则长时间连点会失控');
    });
  });

  group('暴击', () {
    test('命中时正好 ×8', () {
      final GameEngine e = _engine(value: 0.0); // 必暴击
      final double base = e.clickPower;
      final HarvestResult r = e.harvest(0);
      expect(r.crit, isTrue);
      expect(r.amount, closeTo(base * GameEngine.kCritMultiplier, 1e-9));
    });

    test('未命中时不加成', () {
      final GameEngine e = _engine(value: 0.99); // 必不暴击
      final double base = e.clickPower;
      final HarvestResult r = e.harvest(0);
      expect(r.crit, isFalse);
      expect(r.amount, closeTo(base, 1e-9));
    });

    test('换局不会继承上一局的连击', () {
      final GameEngine e = _engine();
      for (int i = 0; i < 5; i++) {
        e.harvest(i * 0.1);
      }
      expect(e.combo, greaterThan(0));
      e.replaceSave(SaveV1(eraIndex: 1, onboardingDone: true));
      expect(e.combo, 0, reason: '奇点重置后连击必须是干净的');
    });
  });
}
