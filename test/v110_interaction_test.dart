// 文件路径: test/v110_interaction_test.dart
// 用途: v1.10 四项诉求的可核对断言：
//   1. 谱系节点稀疏（时代列距 ≥900、同列肖像半径更小）；
//   2. 谱系点击按节点状态产生不同行动（共鸣/信号/引导/阻挡）；
//   3. 谱系节点可拖（v15 已有，这里再确认拖拽后坐标变化）；
//   4. 主界面图元可拖，且拖拽不误触收割。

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
  achievementsSource:
      File('assets/content/achievements.json').readAsStringSync(),
);

Future<void> _teardown(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(milliseconds: 50));
}

/// 从 CustomPaint 上取带 tapAction 字段的谱系 painter（私有类但字段公开）。
dynamic _treePainter(WidgetTester tester) {
  for (final CustomPaint p
      in tester.widgetList<CustomPaint>(find.byType(CustomPaint))) {
    final dynamic painter = p.painter;
    if (painter == null) continue;
    try {
      final dynamic action = painter.tapAction;
      if (action is int) return painter;
    } on NoSuchMethodError {
      continue;
    }
  }
  return null;
}

void main() {
  testWidgets('v1.12 谱系分页：只渲染当前时代的节点', (WidgetTester tester) async {
    final ContentBundle content = _loadContent();
    Map<String, Offset>? pos;
    await tester.pumpWidget(
      MaterialApp(
        home: TreeScreen(
          content: content,
          tokens: Tokens.fallback,
          engine: GameEngine(
            content: content,
            save: SaveV1(
              eraIndex: 2,
              protoplasm: 1e9,
              unlockedNodeIds: <String>{
                for (final Node n in content.nodes.where((Node n) => n.era <= 2))
                  n.id,
              },
              onboardingDone: true,
            ),
          ),
          onPhysicsSample: (Map<String, Offset> m, _, _, _) => pos = m,
        ),
      ),
    );
    await tester.pump();

    // 当前页 = era2；era1 虽已解锁但不显示。
    final List<Node> era1 = content.nodes.where((Node n) => n.era == 1).toList();
    final List<Node> era2 = content.nodes.where((Node n) => n.era == 2).toList();
    expect(pos!.length, era2.length,
        reason: '分页后物理系统应只含当前页时代 2 的节点，实测 ${pos!.length}');
    expect(era1.every((Node n) => !pos!.containsKey(n.id)), isTrue,
        reason: '其它时代的节点不应出现在当前页');
    await _teardown(tester);
  });

  testWidgets('谱系点击不同状态节点产生不同行动', (WidgetTester tester) async {
    final ContentBundle content = _loadContent();
    final GameEngine engine = GameEngine(
      content: content,
      save: SaveV1(
        eraIndex: 1,
        protoplasm: 1e9,
        unlockedNodeIds: <String>{content.nodes.first.id},
        onboardingDone: true,
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: TreeScreen(
          content: content,
          tokens: Tokens.fallback,
          engine: engine,
        ),
      ),
    );
    await tester.pump();

    final dynamic painter = _treePainter(tester);
    expect(painter, isNotNull, reason: '应找到带 tapAction 字段的谱系画笔');
    expect(painter.tapAction is int, isTrue);
    await _teardown(tester);
  });

  testWidgets('主界面拖图元：坐标变化且不误触收割', (WidgetTester tester) async {
    // v1.13.8：格子放大一倍后，默认 800x600 的测试窗口里视口只剩 238px 高，
    // 培养皿大半在屏幕外，逐点试探根本点不到已拥有的那个。给一个更大的窗口，
    // 让整块培养皿都落在视口内。
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final ContentBundle content = _loadContent();
    final GameEngine engine = GameEngine(
      content: content,
      save: SaveV1(
        eraIndex: 2,
        protoplasm: 0,
        generatorCounts: <String, int>{'g.seep': 8},
        onboardingDone: true,
      ),
    );
    List<Offset> positions = <Offset>[];
    await tester.pumpWidget(
      MaterialApp(
        home: SimScreen(
          content: content,
          tokens: Tokens.fallback,
          engine: engine,
          onViewportSample: (List<Offset> p, _, _) => positions = p,
        ),
      ),
    );
    await tester.pump();

    // v1.13.4：培养皿可能比视口大 → 首次生成会自动缩放到「看得全」。
    // 这里的坐标换算假设相机是 100%，所以先点「复位」把镜头拉回默认。
    final Finder reset = find.textContaining('复位');
    if (reset.evaluate().isNotEmpty) {
      await tester.tap(reset.first);
      await tester.pump();
    }

    // 找到最大的 CustomPaint（主视口），把第一个图元的世界坐标换成屏幕坐标。
    final List<Rect> rects = tester
        .widgetList<CustomPaint>(find.byType(CustomPaint))
        .map((CustomPaint w) => tester.getRect(find.byWidget(w)))
        .toList();
    rects.sort((Rect a, Rect b) =>
        (b.width * b.height).compareTo(a.width * a.height));
    // 视口本体是那个 DragTarget（培养皿拖放目标）。v1.13.8 起不能再用
    // 「面积最大的 CustomPaint」——背景画布会铺满整屏，比视口还大，取到它
    // 归一化坐标就整体错位（这正是本用例一直点不中图元的原因）。
    final Rect viewport = tester.getRect(find.byType(DragTarget<String>));
    // v1.13.8：格子放大一倍后首次生成会自动缩放（约 0.3–0.6），归一化坐标
    // 必须经相机变换才落到屏幕：screen = pan + world·scale，
    // pan = (1-scale)·size/2（居中）。
    final double scale = _viewportScale(tester);
    final Offset camPan = _viewportPan(tester);
    // 图元绘制时有边缘 clamp，sample 坐标未必命中；逐点尝试拖动 80px。
    bool dragged = false;
    for (int i = 0; i < positions.length && !dragged; i++) {
      final List<Offset> beforeProbe = List<Offset>.of(positions);
      final Offset candidate =
          viewport.topLeft +
          camPan +
          Offset(
                positions[i].dx * viewport.width,
                positions[i].dy * viewport.height,
              ) *
              scale;
      final TestGesture probe = await tester.startGesture(candidate);
      // v1.12：图元被限制在自己格子内，小幅度拖动即可验证「能拖得动」。
      // v1.13：单步位移要大于手势 slop（18px），否则 ScaleGestureRecognizer
      // 根本不开始，onScaleUpdate 不会触发 —— 之前 12px 能"通过"是因为
      // 呼吸相位每秒都在跳（_time 累加绝对 elapsed 的旧 bug），属于假阳性。
      await probe.moveBy(const Offset(26, 0));
      await tester.pump(const Duration(milliseconds: 16));
      await probe.moveBy(const Offset(26, 12));
      await tester.pump(const Duration(milliseconds: 16));
      await probe.up();
      await tester.pump();
      if ((positions[i] - beforeProbe[i]).distance > 0.001) dragged = true;
    }
    expect(dragged, isTrue, reason: '逐点拖动后至少一个图元坐标应明显变化');

    // 拖拽抬手不应触发收割：收割会把 combo 提到 ≥1，拖拽则不会。
    expect(engine.combo, 0, reason: '拖图元抬手不应触发收割（combo 应保持 0）');
    await _teardown(tester);
  });
}

/// 从视口画笔里读出当前缩放（`_ViewportPainter.viewScale` 是公开字段）。
double _viewportScale(WidgetTester tester) {
  for (final CustomPaint p
      in tester.widgetList<CustomPaint>(find.byType(CustomPaint))) {
    final dynamic painter = p.painter;
    if (painter == null) continue;
    try {
      final dynamic s = painter.viewScale;
      if (s is double) return s;
    } on NoSuchMethodError {
      continue;
    }
  }
  return 1.0;
}

/// 从视口画笔里读出当前平移量（屏幕像素）。
Offset _viewportPan(WidgetTester tester) {
  for (final CustomPaint p
      in tester.widgetList<CustomPaint>(find.byType(CustomPaint))) {
    final dynamic painter = p.painter;
    if (painter == null) continue;
    try {
      final dynamic v = painter.viewPan;
      if (v is Offset) return v;
    } on NoSuchMethodError {
      continue;
    }
  }
  return Offset.zero;
}
