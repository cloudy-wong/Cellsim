// 文件路径: test/settings_sheet_test.dart
// 目的: 复现「PC 端看不到存档功能」。
//
// 症状：设置面板是 `showModalBottomSheet`，默认最大高度是屏高的 9/16（720 → 405dp）。
// 面板内容（3 个开关 + 快捷键 3 行 + 导出/导入/清空/存档管理/重看开场/重置 6 个动作 + 存档路径）
// 在桌面上明显超过 405dp，于是底部动作被裁掉 —— 玩家只看到开关，看不到存档。
//
// 断言：
//   1. 打开设置不抛异常（溢出会作为 FlutterError 被 takeException 捕获）；
//   2. 「存档管理」「导出存档」「重置进度」三个入口都在可视区内（rect.bottom ≤ 屏高）。

import 'dart:io';

import 'package:cellsim/theme/tokens.dart';
import 'package:cellsim/ui/sim_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sim_core/sim_core.dart';

ContentBundle _loadContent() => ContentBundle.parse(
  erasSource: File('assets/content/eras.json').readAsStringSync(),
  generatorsSource: File('assets/content/generators.json').readAsStringSync(),
  nodesSource: File('assets/content/nodes.json').readAsStringSync(),
  achievementsSource: File('assets/content/achievements.json').readAsStringSync(),
);

void main() {
  testWidgets('桌面 1280x720：设置面板里存档入口必须可达', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final ContentBundle content = _loadContent();
    await tester.pumpWidget(
      MaterialApp(
        home: SimScreen(
          content: content,
          tokens: Tokens.fallback,
          engine: GameEngine(
            content: content,
            save: SaveV1(
              eraIndex: 2,
              protoplasm: 1e5,
              generatorCounts: <String, int>{'g.seep': 3},
              onboardingDone: true,
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    await tester.tap(find.byIcon(Icons.settings_outlined));
    // 主视口一直在呼吸动画，pumpAndSettle 永不收敛；只推进固定帧数
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(tester.takeException(), isNull,
        reason: '设置面板不应溢出（溢出即 FlutterError）');

    for (final String label in <String>['导出存档', '存档管理', '重置进度']) {
      final Finder f = find.textContaining(label);
      expect(f, findsOneWidget, reason: '应存在「$label」入口');
      final Rect r = tester.getRect(f);
      expect(r.bottom, lessThanOrEqualTo(720),
          reason: '「$label」被裁到屏外：rect.bottom=${r.bottom}');
      expect(r.top, greaterThanOrEqualTo(0),
          reason: '「$label」在屏上方之外：rect.top=${r.top}');
    }

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 50));
  });
}
