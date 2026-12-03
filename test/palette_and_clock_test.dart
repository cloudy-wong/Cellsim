// 文件路径: test/palette_and_clock_test.dart
// 目的: 守住 v1.1 的两件表现层改动 ——「配色去单调」与「成就页呼吸」。
//
// 配色：内容表里 167 个生成器只有 10 组 palette（每代一组），
// 所以必须在绘制层按物种做确定性微调。这里测三件事：
//   1. 同代不同物种的主色必须拉开差异（否则又是一片同色）；
//   2. 同一个 id 每次结果一致（确定性，否则截图与缓存都会抖）；
//   3. 暗色不能被改（`#131A21` 这类内阴影承担体积感，一改就发灰）。
//
// 呼吸：成就页此前 `time: 0` 是静止的。现在由 `_AchievementClock` 推进，
// 但「减弱动效」必须仍然定格。

import 'dart:io';

import 'package:cellsim/painting/cell_portrait.dart';
import 'package:cellsim/theme/tokens.dart';
import 'package:cellsim/ui/achievements_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sim_core/sim_core.dart';

ContentBundle _loadContent() => ContentBundle.parse(
  erasSource: File('assets/content/eras.json').readAsStringSync(),
  generatorsSource: File('assets/content/generators.json').readAsStringSync(),
  nodesSource: File('assets/content/nodes.json').readAsStringSync(),
  achievementsSource:
      File('assets/content/achievements.json').readAsStringSync(),
);

void main() {
  group('物种配色微调', () {
    const List<int> era1 = <int>[0xFF3FBFA0, 0xFF131A21];

    test('同代不同物种的主色要拉开差异', () {
      final Set<int> mains = <int>{};
      for (int seed = 0; seed < 24; seed++) {
        mains.add(tintedPalette(era1, seed).first.toARGB32());
      }
      expect(mains.length, greaterThanOrEqualTo(8),
          reason: '24 个物种至少该有 8 种不同主色（实测 ${mains.length}）');
    });

    test('同一个 seed 结果稳定', () {
      final Color a = tintedPalette(era1, 12345).first;
      final Color b = tintedPalette(era1, 12345).first;
      expect(a.toARGB32(), b.toARGB32());
    });

    test('暗色（内阴影）原样保留', () {
      // 第 2 个颜色是 #131A21，明度约 0.13，必须一点不动
      final List<Color> out = tintedPalette(era1, 7);
      expect(out[1].toARGB32(), 0xFF131A21,
          reason: '内阴影被染色的活，整张肖像会发灰');
    });

    test('色相偏移幅度有限，时代色系仍可辨认', () {
      // era1 主色 #3FBFA0 的色相约 165.6°，偏移 ±26° → 139.6°–191.6°。
      // 用 138–193 留一点取整余量；关键是别跳到红/紫（那里是别的时代）。
      for (int seed = 0; seed < 40; seed++) {
        final HSVColor hsv =
            HSVColor.fromColor(tintedPalette(era1, seed).first);
        expect(hsv.hue, greaterThanOrEqualTo(138.0),
            reason: 'seed=$seed 色相 ${hsv.hue} 偏出时代色系');
        expect(hsv.hue, lessThanOrEqualTo(193.0),
            reason: 'seed=$seed 色相 ${hsv.hue} 偏出时代色系');
      }
    });
  });

  group('成就页呼吸', () {
    Future<GameEngine> pumpAchievements(
      WidgetTester tester, {
      bool reducedMotion = false,
    }) async {
      final ContentBundle content = _loadContent();
      final GameEngine engine = GameEngine(
        content: content,
        save: SaveV1(
          eraIndex: 1,
          protoplasm: 1000,
          reducedMotion: reducedMotion,
          onboardingDone: true,
        ),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: AchievementsScreen(
            content: content,
            tokens: Tokens.fallback,
            engine: engine,
          ),
        ),
      );
      await tester.pump();
      return engine;
    }

    double portraitTime(WidgetTester tester) =>
        tester.widget<CellPortrait>(find.byType(CellPortrait).first).time;

    testWidgets('时间片会推进（肖像在呼吸）', (WidgetTester tester) async {
      await pumpAchievements(tester);
      final double t0 = portraitTime(tester);
      await tester.pump(const Duration(milliseconds: 400));
      final double t1 = portraitTime(tester);
      expect(t1, greaterThan(t0), reason: '成就页肖像必须随时间呼吸，实测 $t0 → $t1');

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 50));
    });

    testWidgets('减弱动效下时间片固定为 0', (WidgetTester tester) async {
      await pumpAchievements(tester, reducedMotion: true);
      expect(portraitTime(tester), 0.0);
      await tester.pump(const Duration(milliseconds: 400));
      expect(portraitTime(tester), 0.0,
          reason: '减弱动效下不许呼吸（U9 口径）');

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 50));
    });
  });
}
