// 文件路径: test/constellation_shot_test.dart
// 用途: 取证 —— 星座式进化谱系「点灯」效果。
//
// v1.4 需求：谱系改成星座散布布局，点节点像电灯点亮（节点发光 + 相邻线亮起），
// 点亮后原地聚焦放大。本测试模拟点击一个节点后截图。
//
// 用法：CONSTELLATION_SHOT=1 flutter test test/constellation_shot_test.dart

import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data' show ByteData;
import 'dart:ui' as ui;

import 'package:cellsim/theme/tokens.dart';
import 'package:cellsim/ui/tree_screen.dart';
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
  testWidgets('取证截图：星座谱系点灯', (WidgetTester tester) async {
    if (Platform.environment['CONSTELLATION_SHOT'] != '1') return;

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
    // 解锁时代 1 的全部 27 个节点，让星座有足够的星星
    final Set<String> era1 = <String>{
      for (final Node n in content.nodes)
        if (n.era == 1) n.id,
    };
    final GameEngine engine = GameEngine(
      content: content,
      save: SaveV1(
        eraIndex: 1,
        protoplasm: 9.9e7,
        unlockedNodeIds: era1,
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
            child: TreeScreen(
              content: content,
              tokens: Tokens.fallback,
              engine: engine,
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    // 点击画面中央附近的一个节点（星座布局下节点散布，中央大概率有节点）
    await tester.tapAt(const Offset(632, 340));
    await tester.pump(const Duration(milliseconds: 600));

    final RenderRepaintBoundary boundary = tester
        .renderObject<RenderRepaintBoundary>(find.byKey(const Key('shot')));
    final ByteData? bytes = await tester.runAsync<ByteData?>(() async {
      final ui.Image image = await boundary.toImage(pixelRatio: 1.0);
      return image.toByteData(format: ui.ImageByteFormat.png);
    });
    expect(bytes, isNotNull);
    final File out = File('docs/shots/14-constellation-lit.png');
    out.writeAsBytesSync(bytes!.buffer.asUint8List());
    // ignore: avoid_print
    print('SHOT_WRITTEN ${out.path}');

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 50));
  });
}
