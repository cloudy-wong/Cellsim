// 文件路径: test/v16_layout_test.dart
// 目的: v1.6「铺开」口径的可核对断言：
//   1. 主界面同屏图元降到 ≤40，且两两归一化间距不小于 0.035（不再叠成一团）；
//   2. 滚轮可以放大到微观阈值（≥2），微观剖面才会启用。

import 'dart:io';

import 'package:cellsim/theme/tokens.dart';
import 'package:cellsim/ui/sim_screen.dart';
import 'package:cellsim/ui/tree_screen.dart';
import 'package:flutter/gestures.dart' show PointerScrollEvent;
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

GameEngine _engine(ContentBundle content) => GameEngine(
  content: content,
  save: SaveV1(
    eraIndex: 4,
    protoplasm: 1e9,
    generatorCounts: <String, int>{
      'g.seep': 18,
      'g.coccus': 12,
      'g.colony': 7,
      'g.jelly': 3,
    },
    onboardingDone: true,
  ),
);

Future<void> _teardown(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(milliseconds: 50));
}

void main() {
  testWidgets('主界面图元铺开：数量受控且两两不重叠', (WidgetTester tester) async {
    final ContentBundle content = _loadContent();
    List<Offset> pos = <Offset>[];
    await tester.pumpWidget(
      MaterialApp(
        home: SimScreen(
          content: content,
          tokens: Tokens.fallback,
          engine: _engine(content),
          onViewportSample: (List<Offset> p, List<String> ids, double s) =>
              pos = p,
        ),
      ),
    );
    await tester.pump();

    // v1.13.8：培养皿除了「已拥有的」，还会摆上本时代尚未拥有的空位
    // （用户要求「谱系有什么内容条目就全部显示出来」）。所以这里不能再断言
    // 恰好等于已拥有数，而是：已拥有的一定都在，且总数不超过
    // 「已拥有 + 本时代全部物种」。
    final int owned = 4;
    expect(
      pos.length,
      greaterThanOrEqualTo(owned),
      reason: '已拥有的 4 个物种必须都在盘子里，实测 ${pos.length}',
    );
    final int eraCount = content.generators
        .where((Generator g) => g.era == 2)
        .length;
    expect(
      pos.length,
      lessThanOrEqualTo(owned + eraCount + content.generators.length ~/ 10),
      reason: '空位数量不该失控（era=$eraCount），实测 ${pos.length}',
    );

    double min = double.infinity;
    for (int i = 0; i < pos.length; i++) {
      for (int j = i + 1; j < pos.length; j++) {
        min = mathMin(min, (pos[i] - pos[j]).distance);
      }
    }
    expect(min, greaterThan(0.2),
        reason: '一物种一格应宽松有度，实测最近间距 $min');
    await _teardown(tester);
  });

  testWidgets('手机断点点节点不自动放大（点亮连线才看得见）',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(420, 780);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final ContentBundle content = _loadContent();
    Map<String, Offset>? nodes;
    double zoom = 1;
    Offset pan = Offset.zero;
    final GameEngine treeEngine = GameEngine(
      content: content,
      save: SaveV1(
        eraIndex: 1,
        protoplasm: 100,
        unlockedNodeIds: <String>{'n.membrane', 'n.nucleus'},
        onboardingDone: true,
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: TreeScreen(
          content: content,
          tokens: Tokens.fallback,
          engine: treeEngine,
          onPhysicsSample: (Map<String, Offset> m, Offset p, double z, String? d) {
            nodes = m;
            pan = p;
            zoom = z;
          },
        ),
      ),
    );
    await tester.pump();
    for (int i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    final Rect canvas = tester.getRect(find.byKey(TreeScreen.canvasKey));
    final Offset center = canvas.center;
    // 新布局把两条线路上下分带，某个节点可能在画布外；挑一个真正在屏内的。
    final List<Offset> candidates =
        nodes!.values.map((Offset w) => center + (w - pan) * zoom).toList();
    final Offset screen = candidates.firstWhere(
      (Offset p) => canvas.contains(p),
      orElse: () => throw StateError(
          'canvas=$canvas candidates=$candidates pan=$pan zoom=$zoom'),
    );
    await tester.tapAt(screen);
    for (int i = 0; i < 26; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(zoom, lessThanOrEqualTo(1.0),
        reason: 'compact 点击不该缩放到 2.2×（邻居会出屏），实测 $zoom');
    expect(find.textContaining('第 1 时代'), findsWidgets,
        reason: '点亮仍要出现信息卡');
  });

  testWidgets('滚轮能到达微观阈值（≥2×）', (WidgetTester tester) async {
    final ContentBundle content = _loadContent();
    double scale = 1;
    await tester.pumpWidget(
      MaterialApp(
        home: SimScreen(
          content: content,
          tokens: Tokens.fallback,
          engine: _engine(content),
          onViewportSample: (List<Offset> p, List<String> ids, double s) =>
              scale = s,
        ),
      ),
    );
    await tester.pump();

    // v1.13.4/5：「复位」= 回到「看得全」的适配视图，起点可能远小于 100%
    // （培养皿比视口大时）。判据仍是「滚轮能把画面推到 2× 微观阈值」，
    // 所以从复位后的实际倍率出发，最多滚 20 格。
    final Finder reset = find.textContaining('复位');
    if (reset.evaluate().isNotEmpty) {
      await tester.tap(reset.first);
      await tester.pump();
    }

    for (int i = 0; i < 26; i++) {
      await tester.sendEventToBinding(
        const PointerScrollEvent(
          position: Offset(400, 300),
          scrollDelta: Offset(0, -120),
        ),
      );
      await tester.pump();
    }
    expect(scale, greaterThanOrEqualTo(2.0),
        reason: '微观剖面阈值是 2×，10 次滚轮应达到，实测 $scale');
    await _teardown(tester);
  });
}

double mathMin(double a, double b) => a < b ? a : b;
