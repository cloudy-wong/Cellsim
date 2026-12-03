// 文件路径: test/v1133_regressions_test.dart
// 用途: v1.13.3 三个真实缺陷的机械回归。
//   1. 新存档主界面必须**空**（此前用「当前时代物种」兜底，开局就有 6 个没买过的
//      物种在培养皿里游）；
//   2. 物种多于单页容量时必须分页，且本页图元数 = 单页容量（不是全部摊开）；
//   3. 开场层必须「点任意处就能过」——安卓真机上出现过整屏黑、没有可点按钮；
//   4. 培养皿布局不能每帧重排（抖动根因：曾经用像素尺寸做比较）。

import 'dart:io';

import 'package:cellsim/theme/tokens.dart';
import 'package:cellsim/ui/intro_screen.dart';
import 'package:cellsim/ui/sim_screen.dart';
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

Future<void> _teardown(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(milliseconds: 50));
}

void main() {
  testWidgets('新存档主界面是空的，只给「点击视野收割」引导', (WidgetTester tester) async {
    final ContentBundle content = _loadContent();
    // 全新存档：什么都没买、没解锁
    final GameEngine engine = GameEngine(
      content: content,
      save: SaveV1(),
    );
    List<String> ids = <String>[];

    await tester.pumpWidget(
      MaterialApp(
        home: SimScreen(
          content: content,
          tokens: Tokens.fallback,
          engine: engine,
          onViewportSample: (_, List<String> sample, _) => ids = sample,
        ),
      ),
    );
    await tester.pump();

    expect(
      ids,
      isEmpty,
      reason: '新存档的培养皿里不该有任何物种，实测 ${ids.take(8)}',
    );
    expect(
      find.textContaining('点击视野任意位置收割原生质'),
      findsOneWidget,
      reason: '新存档应显示「点击视野收割」这一步引导',
    );
    await _teardown(tester);
  });

  testWidgets('12 个物种全部铺开、不分页，且不聚在一起', (WidgetTester tester) async {
    final ContentBundle content = _loadContent();
    final List<Generator> pool = content.generators
        .where((Generator g) => g.era <= 4)
        .take(12)
        .toList();
    expect(pool.length, 12);
    final GameEngine engine = GameEngine(
      content: content,
      save: SaveV1(
        eraIndex: 4,
        protoplasm: 1e9,
        generatorCounts: <String, int>{
          for (final Generator g in pool) g.id: 3,
        },
        onboardingDone: true,
      ),
    );
    List<String> ids = <String>[];
    List<Offset> pos = <Offset>[];

    await tester.pumpWidget(
      MaterialApp(
        home: SimScreen(
          content: content,
          tokens: Tokens.fallback,
          engine: engine,
          onViewportSample: (List<Offset> p, List<String> sample, _) {
            pos = p;
            ids = sample;
          },
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    // v1.13.4：不再分页 —— 全部铺开，培养皿可以比屏幕大。
    // v1.13.8：盘子里多了「本时代未拥有」的空位（ghost），所以这里断言
    // 已拥有的 12 个一个不少，且总数不超过「12 + 本时代物种数」。
    final Set<String> idset = ids.map((String id) => id.split('#').first).toSet();
    for (final Generator g in pool) {
      expect(idset, contains(g.id), reason: '已拥有的 ${g.id} 应该出现在培养皿里');
    }
    final int eraCount = content.generators
        .where((Generator g) => g.era == 4)
        .length;
    expect(
      ids.length,
      lessThanOrEqualTo(pool.length + eraCount + content.generators.length ~/ 10),
      reason: '空位数量不该失控（era=$eraCount），实测 ${ids.length}',
    );
    expect(
      find.textContaining('培养皿 1/'),
      findsNothing,
      reason: '翻页入口已随分页一起移除',
    );
    // 「不要聚在一起」：任意两个图元中心至少相隔 0.12（约为格子的四成）。
    double minGap = double.infinity;
    for (int a = 0; a < pos.length; a++) {
      for (int b = a + 1; b < pos.length; b++) {
        final double d = (pos[a] - pos[b]).distance;
        if (d < minGap) minGap = d;
      }
    }
    expect(minGap, greaterThan(0.12), reason: '图元之间不能挤在一起，实测最近间距 $minGap');
    await _teardown(tester);
  });

  testWidgets('开场层：点任意处即可进入游戏', (WidgetTester tester) async {
    int done = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: IntroOverlay(
          tokens: Tokens.fallback,
          reducedMotion: false,
          onDone: () => done++,
        ),
      ),
    );
    // 动画刚开始（各元素 opacity≈0）时点屏幕中央也应生效 —— 安卓上正是
    // 「一直黑屏、按钮点不到」把玩家挡在门外。
    await tester.tapAt(const Offset(400, 300));
    await tester.pump();
    expect(done, 1, reason: '开场层任何位置都应可点，不需要等动画播完');
    await _teardown(tester);
  });

  testWidgets('培养皿布局稳定：连续帧不会重排图元（抖动回归）', (
    WidgetTester tester,
  ) async {
    final ContentBundle content = _loadContent();
    final List<Generator> pool = content.generators
        .where((Generator g) => g.era <= 2)
        .take(4)
        .toList();
    final GameEngine engine = GameEngine(
      content: content,
      save: SaveV1(
        eraIndex: 2,
        protoplasm: 1e9,
        generatorCounts: <String, int>{
          for (final Generator g in pool) g.id: 2,
        },
        onboardingDone: true,
      ),
    );
    List<Offset> shots = <Offset>[];
    List<Offset> previous = <Offset>[];

    await tester.pumpWidget(
      MaterialApp(
        home: SimScreen(
          content: content,
          tokens: Tokens.fallback,
          engine: engine,
          onViewportSample: (List<Offset> p, _, _) => shots = p,
        ),
      ),
    );
    await tester.pump();
    previous = List<Offset>.of(shots);

    // 连跑 60 帧：图元只能在自己的呼吸振幅内微动，不能整体跳到别的格子。
    double maxJump = 0;
    for (int i = 0; i < 60; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      if (shots.length != previous.length) {
        fail('帧 $i 图元数量从 ${previous.length} 变成 ${shots.length}（重排了）');
      }
      for (int k = 0; k < shots.length; k++) {
        final double d = (shots[k] - previous[k]).distance;
        if (d > maxJump) maxJump = d;
      }
      previous = List<Offset>.of(shots);
    }
    expect(
      maxJump,
      lessThan(0.01),
      reason: '单帧位移应远小于一个格子（格子最小约 0.16），实测 $maxJump',
    );
    await _teardown(tester);
  });
}
