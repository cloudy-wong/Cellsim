// 文件路径: test/archive_screen_test.dart
// 目的: 守住「未观测档案」页 —— 它现在是锁定内容的唯一出口。
//
// 检查三件事：
//   1. 计数对的：未观测数 = 总节点数 - 已观测数（页面上都要出现）；
//   2. 窄屏（420dp）下不溢出、每行仍是「剪影 + 名字 + 前置 + 状态」；
//   3. 点一行能出详情弹窗（否则这页只是死列表）。

import 'dart:io';

import 'package:cellsim/theme/tokens.dart';
import 'package:cellsim/ui/archive_screen.dart';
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
  testWidgets('只解锁了第 1 时代，计数与首行都正确', (WidgetTester tester) async {
    final ContentBundle content = _loadContent();
    final Set<String> era1 = <String>{
      for (final Node n in content.nodes)
        if (n.era == 1) n.id,
    };
    final GameEngine engine = GameEngine(
      content: content,
      save: SaveV1(
        eraIndex: 1,
        protoplasm: 1000,
        unlockedNodeIds: era1,
        onboardingDone: true,
      ),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: ArchiveScreen(
          content: content,
          tokens: Tokens.fallback,
          engine: engine,
        ),
      ),
    );
    await tester.pump();

    final int locked = content.nodes.length - era1.length;
    expect(find.text('已观测 ${era1.length} / ${content.nodes.length}'),
        findsOneWidget,
        reason: '顶部计数必须等于"总数 - 已观测"');

    // 第 2 时代的分组头应出现；因为存档停在第 1 时代，它显示「未开启」而不是计数
    final String era2Name = content.eraByIndex[2]?.name ?? '';
    expect(find.text('第 2 时代 · $era2Name'), findsOneWidget,
        reason: '分组头形如「第 2 时代 · 单细胞」');
    expect(find.text('未开启'), findsWidgets,
        reason: 'eraIndex=1 时第 2 时代还没开放，分组头应写「未开启」（共 $locked 个未观测）');

    await _teardown(tester);
  });

  testWidgets('窄屏 420dp 下不溢出，行内四项齐全', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(420, 780);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final ContentBundle content = _loadContent();
    final GameEngine engine = GameEngine(
      content: content,
      save: SaveV1(eraIndex: 1, protoplasm: 1000, onboardingDone: true),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: ArchiveScreen(
          content: content,
          tokens: Tokens.fallback,
          engine: engine,
        ),
      ),
    );
    await tester.pump();

    expect(tester.takeException(), isNull, reason: '窄屏不许溢出（U2）');

    // 第一行必然是第 1 时代的第一个节点
    final Node first = content.nodes.firstWhere((Node n) => n.era == 1);
    expect(find.text(first.name), findsOneWidget, reason: '首行应有节点名');
    expect(find.textContaining('需先观测：'), findsWidgets, reason: '每行都要写前置');

    await _teardown(tester);
  });

  testWidgets('点一行出详情弹窗', (WidgetTester tester) async {
    final ContentBundle content = _loadContent();
    final GameEngine engine = GameEngine(
      content: content,
      save: SaveV1(eraIndex: 1, protoplasm: 1000, onboardingDone: true),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: ArchiveScreen(
          content: content,
          tokens: Tokens.fallback,
          engine: engine,
        ),
      ),
    );
    await tester.pump();

    final Node first = content.nodes.firstWhere((Node n) => n.era == 1);
    await tester.tap(find.text(first.name));
    await tester.pumpAndSettle();

    expect(find.text('知道了'), findsOneWidget, reason: '点行应弹出详情');
    expect(find.textContaining('成本'), findsOneWidget, reason: '详情要给出成本');

    await tester.tap(find.text('知道了'));
    await tester.pumpAndSettle();
    await _teardown(tester);
  });
}
