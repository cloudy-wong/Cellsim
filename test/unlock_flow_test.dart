// 文件路径: test/unlock_flow_test.dart
// 目的: 守住「钱够了就该能立刻点掉」这条 —— 玩家两次反馈卡在这里：
//   ① 主界面只显示"本时代节点 0 / 27"，不知道去哪花那 30 φ；
//   ② 未观测档案里点开「原始膜」，弹窗只有"知道了"，没有解锁按钮。
//
// 三个用例：
//   1. 主界面 HUD 出现「可解锁 原始膜 · 30φ [解锁]」，点解锁真的解锁；
//   2. 未观测档案的每一行，买得起时直接带「解锁」按钮；
//   3. 余额不足时**不许**出现解锁按钮（防止按钮点了没反应）。

import 'dart:io';

import 'package:cellsim/theme/tokens.dart';
import 'package:cellsim/ui/archive_screen.dart';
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

GameEngine _engine({double protoplasm = 100}) => GameEngine(
  content: _loadContent(),
  save: SaveV1(
    eraIndex: 1,
    protoplasm: protoplasm,
    onboardingDone: true,
  ),
);

Future<void> _teardown(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(milliseconds: 50));
}

void main() {
  testWidgets('主界面 HUD 能直接解锁原始膜', (WidgetTester tester) async {
    final GameEngine engine = _engine();
    await tester.pumpWidget(
      MaterialApp(
        home: SimScreen(
          content: engine.content,
          tokens: Tokens.fallback,
          engine: engine,
        ),
      ),
    );
    await tester.pump();

    // 原始膜：era 1 / 30 φ / 无前置 —— 100 φ 一定买得起
    expect(find.textContaining('原始膜'), findsWidgets,
        reason: 'HUD 提示条要写明下一个可解锁的节点名');
    final Finder unlock = find.text('解锁');
    expect(unlock, findsOneWidget, reason: '买得起时 HUD 必须有就地解锁按钮');

    await tester.tap(unlock);
    await tester.pump();

    expect(engine.save.unlockedNodeIds.contains('n.membrane'), isTrue,
        reason: '点「解锁」应当真的解锁，而不是只弹个提示');

    await _teardown(tester);
  });

  testWidgets('未观测档案行内也有解锁按钮', (WidgetTester tester) async {
    final GameEngine engine = _engine();
    await tester.pumpWidget(
      MaterialApp(
        home: ArchiveScreen(
          content: engine.content,
          tokens: Tokens.fallback,
          engine: engine,
        ),
      ),
    );
    await tester.pump();

    final Finder unlock = find.text('解锁').first;
    expect(unlock, findsOneWidget, reason: '第一行（原始膜）买得起，应带解锁按钮');

    await tester.tap(unlock);
    await tester.pump();

    expect(engine.save.unlockedNodeIds.contains('n.membrane'), isTrue,
        reason: '档案页行内按钮要真的解锁');
    // 解锁后该行离开列表
    expect(find.text('原始膜'), findsNothing,
        reason: '已观测的节点不该再出现在未观测档案里');

    await _teardown(tester);
  });

  testWidgets('余额不足时不显示解锁按钮', (WidgetTester tester) async {
    final GameEngine engine = _engine(protoplasm: 5); // 原始膜要 30
    await tester.pumpWidget(
      MaterialApp(
        home: ArchiveScreen(
          content: engine.content,
          tokens: Tokens.fallback,
          engine: engine,
        ),
      ),
    );
    await tester.pump();

    expect(find.text('解锁'), findsNothing,
        reason: '买不起就不该给按钮，否则点了没反应更像 bug');

    await _teardown(tester);
  });
}
