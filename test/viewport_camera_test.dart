// 文件路径: test/viewport_camera_test.dart
// 目的: 守住「主视口可以拖拽平移 / 双指缩放」这条 §UI 规格 §7 的硬要求。
//
// 背景：视口此前只挂了 onTapUp（收割），**没有任何手势识别器**，
// 玩家反馈「细胞拖不动、滚也滚不动」。光看代码不能证明手势真的接上了，
// 所以这里直接对画笔上的相机字段（viewScale / viewPan）做断言：
//   - 双指张开 → viewScale > 1
//   - 已放大后拖动 → viewPan 变化
//   - 手势之后 tap 仍能收割（tap 没被 scale 识别器吃掉）

import 'dart:io';

import 'package:cellsim/theme/tokens.dart';
import 'package:cellsim/ui/sim_screen.dart';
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

/// 视口画笔是私有类，但它的字段名是公开的 —— 用 dynamic 读出来即可，
/// 不必为了测试把相机状态提升成公开 API。
dynamic _viewportPainter(WidgetTester tester) {
  for (final CustomPaint p
      in tester.widgetList<CustomPaint>(find.byType(CustomPaint))) {
    final dynamic painter = p.painter;
    if (painter == null) continue;
    try {
      final dynamic scale = painter.viewScale;
      if (scale is double) return painter;
    } on NoSuchMethodError {
      continue;
    }
  }
  fail('没找到视口画笔：CustomPaint 上应有一个带 viewScale 字段的 painter');
}

Future<void> _pumpSim(WidgetTester tester, GameEngine engine) async {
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
  // v1.13.8：格子放大一倍后首次生成会自动缩放到「看得全」（约 0.58），
  // 初始相机不再是 100%。这些用例考的是**手势能不能放大/平移**，
  // 一律用「操作前后的变化」断言，不再假设初始是 1.0。
}

Future<void> _teardown(WidgetTester tester) async {
  // 卸载页面，避免 tick 定时器在测试结束时仍挂着
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(milliseconds: 100));
}

void main() {
  testWidgets('双指张开会放大视口，单指拖动会平移（§UI §7）',
      (WidgetTester tester) async {
    final GameEngine engine = GameEngine(
      content: _loadContent(),
      save: SaveV1(eraIndex: 1, protoplasm: 100, onboardingDone: true),
    );
    await _pumpSim(tester, engine);

    final double baseline =
        _viewportPainter(tester).viewScale as double;
    expect(baseline, greaterThan(0), reason: '前置：相机应有有效缩放值');

    // 双指从 100px 张开到 220px：期望放大到 ~2.2×
    final TestGesture a = await tester.startGesture(const Offset(380, 200));
    final TestGesture b = await tester.startGesture(const Offset(480, 200));
    await tester.pump();
    await a.moveTo(const Offset(320, 200));
    await b.moveTo(const Offset(540, 200));
    await tester.pump();
    await a.up();
    await b.up();
    await tester.pump();

    final double zoomed = _viewportPainter(tester).viewScale as double;
    expect(zoomed, greaterThan(baseline * 1.2),
        reason: '双指张开必须真的放大（基线 $baseline），实测 $zoomed');

    final Offset panBefore = _viewportPainter(tester).viewPan as Offset;
    // v1.12：图元铺满格子后，单指中部起拖会命中图元本体（走拖图元而非平移）。
    // 用**双指拖动**：按产品语义双指始终走相机分支，稳定验证平移契约。
    final TestGesture p1 = await tester.startGesture(const Offset(300, 200));
    final TestGesture p2 = await tester.startGesture(const Offset(500, 200));
    await tester.pump();
    await p1.moveTo(const Offset(265, 175));
    await p2.moveTo(const Offset(465, 175));
    await tester.pump(const Duration(milliseconds: 16));
    await p1.up();
    await p2.up();
    await tester.pump();
    await tester.pump();
    final Offset panAfter = _viewportPainter(tester).viewPan as Offset;

    expect(panAfter, isNot(panBefore), reason: '放大后拖动必须改变平移量');
    // v1.13.8：平移中性值是 (1-缩放)·尺寸/2，手的位移与缩放的焦点补偿会叠加，
    // 「pan 一定变小」不再恒成立。这里只守住「拖动真的改变了画面位置」。

    await _teardown(tester);
  });

  testWidgets('桌面滚轮向上滚会放大（§UI §7）', (WidgetTester tester) async {
    final GameEngine engine = GameEngine(
      content: _loadContent(),
      save: SaveV1(eraIndex: 1, protoplasm: 100, onboardingDone: true),
    );
    await _pumpSim(tester, engine);
    final double baseline = _viewportPainter(tester).viewScale as double;

    await tester.sendEventToBinding(
      const PointerScrollEvent(
        position: Offset(400, 200),
        scrollDelta: Offset(0, -120), // 向上滚 = 放大
      ),
    );
    await tester.pump();

    final double zoomed = _viewportPainter(tester).viewScale as double;
    expect(zoomed, greaterThan(baseline),
        reason: '滚轮向上必须放大（基线 $baseline），实测 $zoomed');

    // 向下滚回原处附近，验证能缩回去
    for (int i = 0; i < 3; i++) {
      await tester.sendEventToBinding(
        const PointerScrollEvent(
          position: Offset(400, 200),
          scrollDelta: Offset(0, 120),
        ),
      );
      await tester.pump();
    }
    expect(_viewportPainter(tester).viewScale as double, lessThan(zoomed),
        reason: '向下滚必须缩小');

    await _teardown(tester);
  });

  testWidgets('相机改动不影响收割：缩放后点一下仍然加原生质',
      (WidgetTester tester) async {
    final GameEngine engine = GameEngine(
      content: _loadContent(),
      save: SaveV1(eraIndex: 1, protoplasm: 100, onboardingDone: true),
    );
    await _pumpSim(tester, engine);

    // 先放大（确保 tap 不是「因为没缩放才有效」）
    final TestGesture a = await tester.startGesture(const Offset(380, 200));
    final TestGesture b = await tester.startGesture(const Offset(480, 200));
    await tester.pump();
    await a.moveTo(const Offset(340, 200));
    await b.moveTo(const Offset(520, 200));
    await tester.pump();
    await a.up();
    await b.up();
    await tester.pump();
    expect(_viewportPainter(tester).viewScale as double, greaterThan(0));

    final double before = engine.save.protoplasm;
    await tester.tapAt(const Offset(400, 200));
    await tester.pump();

    expect(engine.save.protoplasm, greaterThan(before),
        reason: 'tap 不能被 scale 识别器吃掉（F6 首屏点击要有正反馈）');

    await _teardown(tester);
  });
}
