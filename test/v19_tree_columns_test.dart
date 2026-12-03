// 文件路径: test/v19_tree_columns_test.dart
// 用途: v1.9 谱系「时代分列 + 列内竖排 + 常驻标签 + 隐藏未解锁」的可核对断言与截图。
// 用法: V19_SHOT=1 flutter test test/v19_tree_columns_test.dart
// 产物: docs/shots/26-tree-columns.png

import 'dart:io';
import 'dart:typed_data' show ByteData;
import 'dart:ui' as ui;

import 'package:cellsim/theme/tokens.dart';
import 'package:cellsim/ui/tree_screen.dart';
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

GameEngine _engine(ContentBundle content, {required int nodeCount}) => GameEngine(
  content: content,
  save: SaveV1(
    // v1.12 分页：默认页 = 当前存档时代。解锁的也是该页时代的节点，
    // 这样截图/断言都落在同一个时代页内。
    eraIndex: 1,
    protoplasm: 1e12,
    unlockedNodeIds: <String>{
      for (final Node n in content.nodes
          .where((Node n) => n.era == 1)
          .take(nodeCount)) n.id,
    },
    onboardingDone: true,
  ),
);

Future<void> _loadFont(WidgetTester tester) async {
  final File cjk = File('C:/Windows/Fonts/Deng.ttf');
  if (!cjk.existsSync()) return;
  final ByteData bytes = ByteData.view(cjk.readAsBytesSync().buffer);
  for (final String family in <String>['Roboto', 'Ahem']) {
    final FontLoader loader = FontLoader(family)
      ..addFont(Future<ByteData>.value(bytes));
    await tester.runAsync(() => loader.load());
  }
}

void main() {
  testWidgets('v1.12 时代分页：只显示当前页节点，螺旋布置宽松不挤', (
    WidgetTester tester,
  ) async {
    final ContentBundle content = _loadContent();
    Map<String, Offset>? pos;
    await tester.pumpWidget(
      MaterialApp(
        home: TreeScreen(
          content: content,
          tokens: Tokens.fallback,
          engine: _engine(content, nodeCount: 20),
          onPhysicsSample: (Map<String, Offset> m, _, _, _) => pos = m,
        ),
      ),
    );
    await tester.pump();

    // 只解锁时代 1 的 20 个 → 物理系统恰好 20 个节点，锁定节点不进系统。
    expect(pos!.length, 20, reason: '分页：物理系统应只有当前页已解锁的 20 个节点');

    // 螺旋布局：节点两两间距宽松（>40 世界单位），不叠成一团。
    final List<Offset> all = pos!.values.toList();
    double min = double.infinity;
    for (int i = 0; i < all.length; i++) {
      for (int j = i + 1; j < all.length; j++) {
        final double d = (all[i] - all[j]).distance;
        if (d < min) min = d;
      }
    }
    expect(min, greaterThan(40), reason: '螺旋布置应宽松，实测最近间距 $min');
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('v1.9 谱系截图（时代分列 + 竖排 + 螺旋连线）', (
    WidgetTester tester,
  ) async {
    if (Platform.environment['V19_SHOT'] != '1') return;
    await _loadFont(tester);
    tester.view.physicalSize = const Size(1400, 760);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final ContentBundle content = _loadContent();
    await tester.pumpWidget(
      MaterialApp(
        home: RepaintBoundary(
          key: const Key('shot'),
          child: DefaultTextStyle(
            style: const TextStyle(fontFamily: 'Roboto'),
            child: TreeScreen(
              content: content,
              tokens: Tokens.fallback,
              engine: _engine(content, nodeCount: 27),
              initialScale: 1.0,
            ),
          ),
        ),
      ),
    );
    for (int i = 0; i < 40; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    await tester.pump();
    final RenderRepaintBoundary boundary = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(const Key('shot')),
    );
    final ByteData? bytes = await tester.runAsync<ByteData?>(() async {
      final ui.Image image = await boundary.toImage(pixelRatio: 1.0);
      return image.toByteData(format: ui.ImageByteFormat.png);
    });
    if (bytes == null) return;
    const String path = 'docs/shots/26-tree-columns.png';
    File(path).writeAsBytesSync(bytes.buffer.asUint8List());
    // ignore: avoid_print
    print('SHOT_WRITTEN $path');
  });
}
