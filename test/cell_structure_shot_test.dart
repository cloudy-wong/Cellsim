// 文件路径: test/cell_structure_shot_test.dart
// 用途: 取证 —— 放大视口后截图，验证「细胞膜 → 细胞质 → 细胞器」的层次结构。
//
// v1.3 需求：用户反馈「细胞图形缺乏逻辑结构，看不出膜/细胞质/线粒体」。
// 改动后需要一张放大到细胞内部的截图来验证：
//   ① 细胞膜是明显的双层（外亮边 + 内暗边）；
//   ② 放大后细胞器（细胞核/线粒体/液泡）完整绘制，不被 LOD 降级。
//
// 用法：CELLSIM_SHOT=1 flutter test test/cell_structure_shot_test.dart

import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data' show ByteData;
import 'dart:ui' as ui;

import 'package:cellsim/theme/tokens.dart';
import 'package:cellsim/ui/sim_screen.dart';
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter/services.dart' show FontLoader;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sim_core/sim_core.dart';

class _FixedRandom implements math.Random {
  @override
  double nextDouble() => 0.5;
  @override
  int nextInt(int max) => 0;
  @override
  bool nextBool() => false;
}

ContentBundle _loadContent() => ContentBundle.parse(
  erasSource: File('assets/content/eras.json').readAsStringSync(),
  generatorsSource: File('assets/content/generators.json').readAsStringSync(),
  nodesSource: File('assets/content/nodes.json').readAsStringSync(),
  achievementsSource:
      File('assets/content/achievements.json').readAsStringSync(),
);

void main() {
  testWidgets('取证截图：放大后细胞内部结构', (WidgetTester tester) async {
    if (Platform.environment['CELLSIM_SHOT'] != '1') return;

    // 测试环境默认 Ahem 字体，中文字会变方框。挂系统等线字体到 Roboto + Ahem。
    final File cjk = File('C:/Windows/Fonts/Deng.ttf');
    if (cjk.existsSync()) {
      final ByteData bytes = ByteData.view(cjk.readAsBytesSync().buffer);
      for (final String family in <String>['Roboto', 'Ahem']) {
        final FontLoader loader = FontLoader(family)
          ..addFont(Future<ByteData>.value(bytes));
        await tester.runAsync(() => loader.load());
      }
    }

    tester.view.physicalSize = const Size(1264, 681);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final ContentBundle content = _loadContent();
    final GameEngine engine = GameEngine(
      content: content,
      save: SaveV1(
        // 时代 2：用「杆菌 g.bacillus」（nucleus+mito）做主物种，细胞器最丰富
        eraIndex: 2,
        protoplasm: 9.9e7,
        generatorCounts: <String, int>{'g.bacillus': 18, 'g.coccus': 12},
        onboardingDone: true,
      ),
      rng: _FixedRandom(),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: RepaintBoundary(
          key: const Key('shot'),
          child: DefaultTextStyle(
            style: const TextStyle(fontFamily: 'Roboto'),
            child: SimScreen(
              content: content,
              tokens: Tokens.fallback,
              engine: engine,
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    // 双指张开放大：从视口中心，两指向外张，模拟放大到接近上限 8x。
    final Offset center = const Offset(520, 300);
    final TestGesture g1 = await tester.createGesture();
    final TestGesture g2 = await tester.createGesture();
    await g1.down(center - const Offset(10, 0));
    await g2.down(center + const Offset(10, 0));
    await tester.pump();
    // 分多步移动，逐步放大到 ~7.5x（20 → 150px 间距，scale = 150/20 = 7.5）
    for (int step = 0; step < 10; step++) {
      final double d = 10.0 + step * 14.0;
      await g1.moveTo(center - Offset(d, 0));
      await g2.moveTo(center + Offset(d, 0));
      await tester.pump(const Duration(milliseconds: 30));
    }
    await g1.up();
    await g2.up();
    await tester.pump(const Duration(milliseconds: 200));

    // 截图
    final RenderRepaintBoundary boundary = tester
        .renderObject<RenderRepaintBoundary>(find.byKey(const Key('shot')));
    final ByteData? bytes = await tester.runAsync<ByteData?>(() async {
      final ui.Image image = await boundary.toImage(pixelRatio: 1.0);
      return image.toByteData(format: ui.ImageByteFormat.png);
    });
    expect(bytes, isNotNull);
    final File out = File('docs/shots/13-cell-structure.png');
    out.writeAsBytesSync(bytes!.buffer.asUint8List());
    // ignore: avoid_print
    print('SHOT_WRITTEN ${out.path}');

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 50));
  });
}
