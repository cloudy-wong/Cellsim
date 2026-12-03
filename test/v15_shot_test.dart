// 文件路径: test/v15_shot_test.dart
// 用途: v1.5 玩家反馈的视觉取证（静态版式与拖拽后的节点位置）。
// 用法: V15_SHOT=1 flutter test test/v15_shot_test.dart
// 产物: docs/shots/15-intro.png / 15-tree-drag.png / 15-compact-entry.png

import 'dart:io';
import 'dart:typed_data' show ByteData;
import 'dart:ui' as ui;

import 'package:cellsim/theme/tokens.dart';
import 'package:cellsim/ui/intro_screen.dart';
import 'package:cellsim/ui/sim_screen.dart';
import 'package:cellsim/ui/tree_screen.dart';
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter/services.dart' show FontLoader;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sim_core/sim_core.dart' hide Curves;

ContentBundle _loadContent() => ContentBundle.parse(
  erasSource: File('assets/content/eras.json').readAsStringSync(),
  generatorsSource: File('assets/content/generators.json').readAsStringSync(),
  nodesSource: File('assets/content/nodes.json').readAsStringSync(),
  achievementsSource:
      File('assets/content/achievements.json').readAsStringSync(),
);

Future<void> _save(WidgetTester tester, Finder finder, String path) async {
  final RenderRepaintBoundary boundary =
      tester.renderObject<RenderRepaintBoundary>(finder);
  final ByteData? bytes = await tester.runAsync<ByteData?>(() async {
    final ui.Image image = await boundary.toImage(pixelRatio: 1.0);
    return image.toByteData(format: ui.ImageByteFormat.png);
  });
  if (bytes == null) return;
  final File out = File(path);
  out.writeAsBytesSync(bytes.buffer.asUint8List());
  // ignore: avoid_print
  print('SHOT_WRITTEN ${out.path}');
}

void main() {
  testWidgets('v1.5 取证三张', (WidgetTester tester) async {
    if (Platform.environment['V15_SHOT'] != '1') return;
    final ContentBundle content = _loadContent();

    // 中文字体：测试环境默认 Ahem 会画成方框
    final File cjk = File('C:/Windows/Fonts/Deng.ttf');
    if (cjk.existsSync()) {
      final ByteData bytes = ByteData.view(cjk.readAsBytesSync().buffer);
      for (final String family in <String>['Roboto', 'Ahem']) {
        final FontLoader loader = FontLoader(family)
          ..addFont(Future<ByteData>.value(bytes));
        await tester.runAsync(() => loader.load());
      }
    }

    // 1) 开场介绍
    tester.view.physicalSize = const Size(420, 780);
    tester.view.devicePixelRatio = 1.0;
    await tester.pumpWidget(
      MaterialApp(
        home: RepaintBoundary(
          key: const Key('shot'),
          child: DefaultTextStyle(
            style: const TextStyle(fontFamily: 'Roboto'),
            child: IntroOverlay(
              tokens: Tokens.fallback,
              reducedMotion: true,
              onDone: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await _save(tester, find.byKey(const Key('shot')),
        'docs/shots/15-intro.png');
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();

    // 2) 谱系拖拽后（先记录拖拽，再拍）
    tester.view.physicalSize = const Size(800, 600);
    await tester.pumpWidget(
      MaterialApp(
        home: RepaintBoundary(
          key: const Key('shot'),
          child: DefaultTextStyle(
            style: const TextStyle(fontFamily: 'Roboto'),
            child: TreeScreen(
              content: content,
              tokens: Tokens.fallback,
              engine: GameEngine(
                content: content,
                save: SaveV1(
                  eraIndex: 1,
                  protoplasm: 1e6,
                  unlockedNodeIds: <String>{
                    for (final Node n in content.nodes
                        .where((Node n) => n.era == 1)
                        .take(6))
                      n.id,
                  },
                  onboardingDone: true,
                ),
              ),
            ),
          ),
        ),
      ),
    );
    for (int i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    const Offset at = Offset(400, 340);
    final TestGesture gesture = await tester.startGesture(at);
    await gesture.moveBy(const Offset(20, 0));
    await tester.pump(const Duration(milliseconds: 16));
    await gesture.moveBy(const Offset(90, -40));
    for (int i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    await gesture.up();
    await tester.pump();
    await _save(tester, find.byKey(const Key('shot')),
        'docs/shots/15-tree-drag.png');
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();

    // 3) compact 断点：买得起时的谱系入口
    tester.view.physicalSize = const Size(420, 780);
    await tester.pumpWidget(
      MaterialApp(
        home: RepaintBoundary(
          key: const Key('shot'),
          child: DefaultTextStyle(
            style: const TextStyle(fontFamily: 'Roboto'),
            child: SimScreen(
              content: content,
              tokens: Tokens.fallback,
              engine: GameEngine(
                content: content,
                save: SaveV1(
                  eraIndex: 1,
                  protoplasm: 100,
                  onboardingDone: true,
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await _save(tester, find.byKey(const Key('shot')),
        'docs/shots/15-compact-entry.png');

    addTearDown(tester.view.reset);
  });
}
