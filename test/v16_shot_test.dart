// 文件路径: test/v16_shot_test.dart
// 用途: v1.6「铺开 + 微观聚焦 + 连线点亮」视觉取证。
// 用法: V16_SHOT=1 flutter test test/v16_shot_test.dart
// 产物: docs/shots/17-main-spread.png / 17-main-micro.png
//       docs/shots/17-tree-spread.png / 17-tree-lit.png

import 'dart:io';
import 'dart:typed_data' show ByteData;
import 'dart:ui' as ui;

import 'package:cellsim/theme/tokens.dart';
import 'package:cellsim/ui/sim_screen.dart';
import 'package:cellsim/ui/tree_screen.dart';
import 'package:flutter/gestures.dart' show PointerScrollEvent;
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter/services.dart' show FontLoader;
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

Future<void> _save(WidgetTester tester, String path) async {
  final RenderRepaintBoundary boundary =
      tester.renderObject<RenderRepaintBoundary>(find.byKey(const Key('shot')));
  final ByteData? bytes = await tester.runAsync<ByteData?>(() async {
    final ui.Image image = await boundary.toImage(pixelRatio: 1.0);
    return image.toByteData(format: ui.ImageByteFormat.png);
  });
  if (bytes == null) return;
  File(path).writeAsBytesSync(bytes.buffer.asUint8List());
  // ignore: avoid_print
  print('SHOT_WRITTEN $path');
}

void main() {
  testWidgets('v1.6 取证', (WidgetTester tester) async {
    if (Platform.environment['V16_SHOT'] != '1') return;
    final ContentBundle content = _loadContent();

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

    final GameEngine engine = GameEngine(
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
        unlockedNodeIds: <String>{
          'n.membrane',
          'n.nucleus',
          'n.adhesion',
          'n.gill',
        },
        onboardingDone: true,
      ),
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
    await tester.pump(const Duration(milliseconds: 300));
    await _save(tester, 'docs/shots/17-main-spread.png');

    // 滚轮放大到 ~2.7×，只聚焦一个物种并显示微观剖面
    for (int i = 0; i < 11; i++) {
      await tester.sendEventToBinding(
        const PointerScrollEvent(
          position: Offset(420, 300),
          scrollDelta: Offset(0, -120),
        ),
      );
      await tester.pump(const Duration(milliseconds: 30));
    }
    await tester.pump(const Duration(milliseconds: 200));
    await _save(tester, 'docs/shots/17-main-micro.png');

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();

    // 谱系：115 个已观测节点，先拍散布，再点击点亮连线
    final Set<String> nodes = <String>{
      for (final Node n in content.nodes.take(115)) n.id,
    };
    final GameEngine treeEngine = GameEngine(
      content: content,
      save: SaveV1(
        eraIndex: 10,
        protoplasm: 1e9,
        unlockedNodeIds: nodes,
        onboardingDone: true,
      ),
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
              engine: treeEngine,
            ),
          ),
        ),
      ),
    );
    for (int i = 0; i < 40; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    await _save(tester, 'docs/shots/17-tree-spread.png');

    // 点顶部那颗独立绿色细胞（截图坐标换算后），确保命中节点而不是空白
    await tester.tapAt(const Offset(585, 468));
    for (int i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    await _save(tester, 'docs/shots/17-tree-lit.png');
  });
}
