// 文件路径: test/cell_behavior_test.dart
// 目的: 守住「细胞之间有行为」这条 v1.1 需求。
//
// 行为是表现层的（不改任何数值），所以只能从画笔上看：
//   - 运行 1.2 秒后，视口画笔上应该有正在飞行的信号（`signals` 非空）；
//   - 打开「减弱动效」后必须一条都没有（无障碍设置优先于表现）。

import 'dart:io';
import 'dart:typed_data' show ByteData;
import 'dart:ui' as ui;

import 'package:cellsim/theme/tokens.dart';
import 'package:cellsim/ui/sim_screen.dart';
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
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

/// 视口画笔是私有类，字段名公开，用 dynamic 读。
dynamic _viewportPainter(WidgetTester tester) {
  for (final CustomPaint p
      in tester.widgetList<CustomPaint>(find.byType(CustomPaint))) {
    final dynamic painter = p.painter;
    if (painter == null) continue;
    try {
      final dynamic s = painter.viewScale;
      if (s is double) return painter;
    } on NoSuchMethodError {
      continue;
    }
  }
  fail('没找到视口画笔');
}

GameEngine _engine({bool reducedMotion = false}) => GameEngine(
  content: _loadContent(),
  save: SaveV1(
    eraIndex: 1,
    protoplasm: 500,
    // 三个同一时代的物种 → 视口里至少 3 个图元，才可能互相发信号
    generatorCounts: <String, int>{'g.seep': 8, 'g.vesicle': 6, 'g.coccus': 4},
    reducedMotion: reducedMotion,
    onboardingDone: true,
  ),
);

Future<void> _pump(WidgetTester tester, GameEngine engine) async {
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
}

Future<void> _teardown(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(milliseconds: 100));
}

void main() {
  testWidgets('运行 1.2 秒后出现细胞间信号', (WidgetTester tester) async {
    final GameEngine engine = _engine();
    await _pump(tester, engine);

    // 首帧刚起，还没有信号（第一条在 0.55 秒时发出）
    expect((_viewportPainter(tester).signals as List<dynamic>).length, 0,
        reason: '前置：初始不应有信号');

    await tester.pump(const Duration(milliseconds: 1200));
    await tester.pump();

    final List<dynamic> alive = _viewportPainter(tester).signals as List<dynamic>;
    expect(alive, isNotEmpty, reason: '1.2 秒内至少应有一条信号在飞');
    // 信号存活 1.1 秒，1.2 秒时最多两条（0.55 / 1.10 各一条）
    expect(alive.length, lessThanOrEqualTo(3), reason: '信号不应堆积成满屏乱线');

    await _teardown(tester);
  });

  // 取证用：`CELLSIM_SHOT=1 flutter test test/cell_behavior_test.dart` 时
  // 把「跑了一段时间之后的视口」直接编码成 PNG。
  //
  // 为什么不用 SHOT_PATH 那套截图开关：那条通路在 2.6 秒里只渲染了头两帧
  // （`_time` 恒为 0），任何基于时间的效果都拍不到——信号、出芽、涟漪都拍不出来。
  // 测试里 pump 出来的时钟是真实推进的，才能把"有行为"这件事定格下来。
  testWidgets('取证截图：跑 1.2 秒后的视口', (WidgetTester tester) async {
    if (Platform.environment['CELLSIM_SHOT'] != '1') {
      return; // 默认不落盘，避免测试污染仓库
    }
    tester.view.physicalSize = const Size(1264, 681);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final GameEngine engine = _engine();
    await tester.pumpWidget(
      MaterialApp(
        home: RepaintBoundary(
          key: const Key('shot'),
          child: SimScreen(
            content: engine.content,
            tokens: Tokens.fallback,
            engine: engine,
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1200));
    await tester.pump(const Duration(milliseconds: 16));

    final RenderRepaintBoundary boundary = tester
        .renderObject<RenderRepaintBoundary>(find.byKey(const Key('shot')));
    // toImage 必须走 runAsync：它要真正跑一次光栅化，假时钟下会一直挂着
    final ByteData? bytes = await tester.runAsync<ByteData?>(() async {
      final ui.Image image = await boundary.toImage(pixelRatio: 1.0);
      return image.toByteData(format: ui.ImageByteFormat.png);
    });
    expect(bytes, isNotNull, reason: '截图编码失败');
    final File out = File('docs/shots/07-cell-signal.png');
    out.writeAsBytesSync(bytes!.buffer.asUint8List());
    // ignore: avoid_print
    print('SHOT_WRITTEN ${out.path}');

    await _teardown(tester);
  });

  testWidgets('减弱动效时不发信号（无障碍优先）', (WidgetTester tester) async {
    final GameEngine engine = _engine(reducedMotion: true);
    await _pump(tester, engine);
    await tester.pump(const Duration(milliseconds: 1600));
    await tester.pump();

    expect((_viewportPainter(tester).signals as List<dynamic>), isEmpty,
        reason: '减弱动效下必须关闭细胞间行为');

    await _teardown(tester);
  });

  testWidgets('信号不发钱：1.6 秒后余额只按产出增长', (WidgetTester tester) async {
    // 行为层不许偷偷改数值 —— 这条用例防止以后有人给"信号"加经济奖励
    // 却没走 DECISIONS + sim_speed 复算。
    final GameEngine engine = _engine();
    await _pump(tester, engine);
    final double before = engine.save.protoplasm;
    final double rate = engine.rateOf(ContentLine.bio);

    await tester.pump(const Duration(milliseconds: 1600));

    final double gained = engine.save.protoplasm - before;
    final double expected = rate * 1.6;
    // 引擎按帧 tick，允许 25% 误差（首帧 dt 会被 clamp）
    expect(gained, lessThanOrEqualTo(expected * 1.25 + 1),
        reason: '信号/出芽等行为不得额外产出原生质（实际 +$gained，产出上限 $expected）');

    await _teardown(tester);
  });
}
