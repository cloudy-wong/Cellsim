// 文件路径: test/composition_interaction_test.dart
// 用途: v1.8 主界面构成交互的可核对断言。
//   1. 视口优先显示「最近获得」的物种（按存档插入序倒序）；
//   2. 不点击时构成子节点为空（用户诉求 2「不点击看不到」）；
//   3. 点图元只收割、不弹界面（v1.13.4 移除构成视图后）；
//   4. 谱系节点点击后进入脉冲窗口且无异常。

import 'dart:io';

import 'package:cellsim/theme/tokens.dart';
import 'package:cellsim/ui/sim_screen.dart';
import 'package:cellsim/ui/tree_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sim_core/sim_core.dart';

ContentBundle _loadContent() => ContentBundle.parse(
  erasSource: File('assets/content/eras.json').readAsStringSync(),
  generatorsSource: File('assets/content/generators.json').readAsStringSync(),
  nodesSource: File('assets/content/nodes.json').readAsStringSync(),
  achievementsSource: File('assets/content/achievements.json')
      .readAsStringSync(),
);

GameEngine _engine(ContentBundle content) => GameEngine(
  content: content,
  save: SaveV1(
    eraIndex: 2,
    protoplasm: 1e12,
    // 故意按「旧 → 新」插入：最近的应排在最前
    generatorCounts: <String, int>{
      'g.seep': 40,
      'g.coccus': 24,
      'g.pore': 8,
      'g.replicase': 8,
    },
    onboardingDone: true,
  ),
);

Future<void> _teardown(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(milliseconds: 50));
}

/// 找到主视口的实际矩形。
///
/// v1.13.2 改用它：原先取「面积最大的 CustomPaint」，在 compact 断点下
/// 会命中铺满整屏的背景画布（HUD 与底部导航也在屏内），归一化坐标换算成
/// 全局坐标后会整体偏移，点不到图元。视口本体就是那个 `DragTarget<String>`
/// （培养皿拖放的目标），它的矩形才是归一化坐标的参照系。
Rect _viewportRect(WidgetTester tester) =>
    tester.getRect(find.byType(DragTarget<String>));

void main() {
  testWidgets('最近获得的物种排在最前', (WidgetTester tester) async {
    final ContentBundle content = _loadContent();
    List<String> ids = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: SimScreen(
          content: content,
          tokens: Tokens.fallback,
          engine: _engine(content),
          onViewportSample: (_, List<String> sampleIds, _) => ids = sampleIds,
        ),
      ),
    );
    await tester.pump();

    final List<String> species = ids
        .map((String id) => id.split('#').first)
        .toList();
    expect(
      species.first,
      'g.replicase',
      reason: '最后购买的物种应最先出现在视口，实测 ${species.take(4)}',
    );
    expect(species.indexOf('g.replicase'), lessThan(species.indexOf('g.seep')));
    await _teardown(tester);
  });

  testWidgets('点图元 = 收割 + 打开物种档案；点空白只收割（v1.13.7）', (
    WidgetTester tester,
  ) async {
    final ContentBundle content = _loadContent();
    List<Offset> pos = <Offset>[];
    double scale = 1;
    final GameEngine engine = _engine(content);

    await tester.pumpWidget(
      MaterialApp(
        home: SimScreen(
          content: content,
          tokens: Tokens.fallback,
          engine: engine,
          onViewportSample: (List<Offset> p, List<String> i, double s) {
            pos = p;
            scale = s;
          },
        ),
      ),
    );
    await tester.pump();

    final Rect viewport = _viewportRect(tester);
    // v1.13.7：点物种要打开「物种档案」。归一化坐标经相机变换后才落到屏幕：
    // screen = pan + world·scale（pan 为中性值 (1-scale)·size/2，居中）。
    Offset onScreen(int k) {
      final Offset world = Offset(
        pos[k].dx * viewport.width,
        pos[k].dy * viewport.height,
      );
      return viewport.topLeft +
          world * scale +
          Offset(viewport.width, viewport.height) * (1 - scale) / 2;
    }

    final double before = engine.save.protoplasm;
    await tester.tapAt(onScreen(0));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(engine.save.protoplasm, greaterThan(before), reason: '点物种也要收割');
    expect(
      find.text('物种档案'),
      findsOneWidget,
      reason: '点物种应打开物种档案页（视口 ${viewport.size}，缩放 $scale）',
    );

    // 返回后点空白处：只收割，不再弹页。
    // 档案页的返回键是自定义 IconButton（不是 Material BackButton），
    // 所以直接点图标，别用 tester.pageBack()。
    await tester.tap(find.byIcon(Icons.arrow_back));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    final double mid = engine.save.protoplasm;
    await tester.tapAt(viewport.topLeft + const Offset(6, 6));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(engine.save.protoplasm, greaterThan(mid), reason: '空白处轻点仍应收割');
    expect(find.text('物种档案'), findsNothing, reason: '空白处不该弹档案页');
    await _teardown(tester);
  });

  testWidgets('谱系点击节点不抛异常，且物理系统仍在跑', (WidgetTester tester) async {
    final ContentBundle content = _loadContent();
    final GameEngine treeEngine = GameEngine(
      content: content,
      save: SaveV1(
        eraIndex: 1,
        protoplasm: 1e6,
        unlockedNodeIds: <String>{
          for (final Node n
              in content.nodes.where((Node n) => n.era == 1).take(6))
            n.id,
        },
        onboardingDone: true,
      ),
    );
    int ticks = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: TreeScreen(
          content: content,
          tokens: Tokens.fallback,
          engine: treeEngine,
          onPhysicsSample: (_, _, _, _) => ticks++,
        ),
      ),
    );
    await tester.pump();
    final Rect canvas = tester.getRect(find.byKey(TreeScreen.canvasKey));
    await tester.tapAt(canvas.center);
    await tester.pump(const Duration(milliseconds: 16));
    expect(ticks, greaterThan(0), reason: 'Ticker 必须继续运行');
    await _teardown(tester);
  });
}
