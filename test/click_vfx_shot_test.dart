// 文件路径: test/click_vfx_shot_test.dart
// 用途: 取证 —— 连点 4 下（强制暴击）后把视口编码成 PNG，用来肉眼核对
//       「连击条」「暴击浮字」「涟漪」长什么样。
//
// 为什么不用 SHOT_PATH：那条截图通道在窗口里只渲染头两帧（`_time` 恒为 0），
// 任何基于时间的效果都拍不到（详见 docs/DECISIONS.md 同日条目）。
//
// 用法：CELLSIM_SHOT=1 flutter test test/click_vfx_shot_test.dart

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

/// 恒暴击的随机源，保证截图里一定有「暴击」字样。
class _AlwaysCrit implements math.Random {
  @override
  double nextDouble() => 0.0;
  @override
  int nextInt(int max) => 0;
  @override
  bool nextBool() => true;
}

ContentBundle _loadContent() => ContentBundle.parse(
  erasSource: File('assets/content/eras.json').readAsStringSync(),
  generatorsSource: File('assets/content/generators.json').readAsStringSync(),
  nodesSource: File('assets/content/nodes.json').readAsStringSync(),
  achievementsSource:
      File('assets/content/achievements.json').readAsStringSync(),
);

void main() {
  testWidgets('取证截图：连击 4 次 + 暴击', (WidgetTester tester) async {
    if (Platform.environment['CELLSIM_SHOT'] != '1') return;

    // 测试环境默认只有 Ahem（所有中文字都渲染成方框），取证图没法看。
    // 把系统里的等线（Deng.ttf，TTF 而非 TTC，Flutter 能直接加载）挂到默认族上。
    // 注意要挂两次：Widget 树的 Text 走 'Roboto'，而 CustomPainter 里
    // 直接 new 出来的 TextStyle 没有 family，会落到测试默认的 'Ahem'。
    final File cjk = File('C:/Windows/Fonts/Deng.ttf');
    if (cjk.existsSync()) {
      final ByteData bytes =
          ByteData.view(cjk.readAsBytesSync().buffer);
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
        eraIndex: 4,
        protoplasm: 9.9e7,
        generatorCounts: <String, int>{'g.seep': 18, 'g.coccus': 12},
        onboardingDone: true,
      ),
      rng: _AlwaysCrit(),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: RepaintBoundary(
          key: const Key('shot'),
          // DefaultTextStyle 里显式给族名：画笔（CustomPainter）从它取字体族，
          // 不显式给就会落到测试默认的 Ahem（画面里的文字全成方框）。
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

    // 视口中心连点 4 下，间隔 250ms（远小于 1.2s 连击窗口）
    for (int i = 0; i < 4; i++) {
      await tester.tapAt(const Offset(520, 300));
      await tester.pump(const Duration(milliseconds: 250));
    }
    await tester.pump(const Duration(milliseconds: 120));

    expect(engine.combo, greaterThanOrEqualTo(3),
        reason: '连续点击应当累计连击，实测 ${engine.combo}');

    final RenderRepaintBoundary boundary = tester
        .renderObject<RenderRepaintBoundary>(find.byKey(const Key('shot')));
    final ByteData? bytes = await tester.runAsync<ByteData?>(() async {
      final ui.Image image = await boundary.toImage(pixelRatio: 1.0);
      return image.toByteData(format: ui.ImageByteFormat.png);
    });
    expect(bytes, isNotNull);
    final File out = File('docs/shots/12-click-combo.png');
    out.writeAsBytesSync(bytes!.buffer.asUint8List());
    // ignore: avoid_print
    print('SHOT_WRITTEN ${out.path}');

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 50));
  });
}
