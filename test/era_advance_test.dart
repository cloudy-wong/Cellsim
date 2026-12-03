// 文件路径: test/era_advance_test.dart
// 目的: 守住「手玩能推进时代」这条链路。
//
// 背景：`tryAdvanceEra()` 长期只有无头模拟（sim_strategy）在调用，S1 界面里根本没有触发点，
// 于是 auto 模拟一路通关、真人手玩却永远停在第 1 时代。这个测试点一次真实按钮，
// 防止该入口以后被误删或再次变成「只有模拟能用」。

import 'dart:io';

import 'package:cellsim/theme/tokens.dart';
import 'package:cellsim/ui/sim_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sim_core/sim_core.dart';

ContentBundle _loadContent() => ContentBundle.parse(
  erasSource: File('assets/content/eras.json').readAsStringSync(),
  generatorsSource: File('assets/content/generators.json').readAsStringSync(),
  nodesSource: File('assets/content/nodes.json').readAsStringSync(),
  achievementsSource: File('assets/content/achievements.json').readAsStringSync(),
);

void main() {
  testWidgets('本时代节点全解锁时出现「推进 →」，点击后进入下一时代', (WidgetTester tester) async {
    final ContentBundle content = _loadContent();
    final Set<String> era1 = <String>{
      for (final Node n in content.nodes)
        if (n.era == 1) n.id,
    };
    final GameEngine engine = GameEngine(
      content: content,
      save: SaveV1(
        eraIndex: 1,
        protoplasm: 4.2e6,
        unlockedNodeIds: era1,
        generatorCounts: <String, int>{'g.seep': 24},
        onboardingDone: true,
      ),
    );
    expect(engine.eraComplete, isTrue, reason: '前置：第 1 时代应已完整');

    await tester.pumpWidget(
      MaterialApp(
        home: SimScreen(
          content: content,
          tokens: Tokens.fallback,
          engine: engine,
        ),
      ),
    );
    await tester.pump();

    final Finder button = find.text('推进 →');
    expect(button, findsOneWidget, reason: 'eraComplete 时必须出现推进入口');

    await tester.tap(button);
    await tester.pump();

    expect(engine.save.eraIndex, 2, reason: '点击后时代号应 +1');

    // 卸载页面，避免 tick 定时器在测试结束时仍挂着
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 100));
  });

  testWidgets('本时代未解锁完时不出现推进入口', (WidgetTester tester) async {
    final ContentBundle content = _loadContent();
    final GameEngine engine = GameEngine(
      content: content,
      save: SaveV1(eraIndex: 1, protoplasm: 10, onboardingDone: true),
    );
    expect(engine.eraComplete, isFalse);

    await tester.pumpWidget(
      MaterialApp(
        home: SimScreen(
          content: content,
          tokens: Tokens.fallback,
          engine: engine,
        ),
      ),
    );
    await tester.pump();

    expect(find.text('推进 →'), findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 100));
  });
}
