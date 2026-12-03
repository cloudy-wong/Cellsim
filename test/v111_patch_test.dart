// 文件路径: test/v111_patch_test.dart
// 用途: v1.11 九项修补的可核对断言：
//   存档槽迁移/新建/切换/删除、谱系树形 requires 边、平台方向、倍速档位。

import 'dart:io';
import 'dart:math' as math;

import 'package:cellsim/persistence/save_store.dart';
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

void main() {
  group('存档槽位（v1.11）', () {
    test('迁移旧单档为 slot_1，新建/切换/删除', () {
      final Directory dir = Directory.systemTemp.createTempSync('cellsim_slots_');
      final SaveStore root = SaveStore(dir);
      // 造一个老单档
      root.save(SaveV1(protoplasm: 42, eraIndex: 2));
      expect(SaveStore.migrateLegacy(root), isTrue);
      expect(SaveStore.listSlots(root), <int>[1]);

      final SaveStore s1 = SaveStore.forSlot(root, 1);
      expect(s1.load().save!.protoplasm, 42, reason: '迁移后进度不丢');

      final int s2 = SaveStore.createSlot(root);
      expect(s2, 2);
      expect(SaveStore.listSlots(root), <int>[1, 2]);
      SaveStore.setActiveSlot(root, s2);
      expect(SaveStore.activeSlot(root), 2);

      expect(SaveStore.deleteSlot(root, 2), isTrue);
      expect(SaveStore.listSlots(root), <int>[1]);
      // 只剩一个时不允许删除
      expect(SaveStore.deleteSlot(root, 1), isFalse);
      dir.deleteSync(recursive: true);
    });
  });

  testWidgets('谱系树形边：requires 边 + 绘制层侧枝（数据不改解锁语义）', (
    WidgetTester tester,
  ) async {
    final ContentBundle content = _loadContent();
    await tester.pumpWidget(
      MaterialApp(
        home: TreeScreen(
          content: content,
          tokens: Tokens.fallback,
          forceVertical: false,
          engine: GameEngine(
            content: content,
            save: SaveV1(
              eraIndex: 3,
              protoplasm: 1e9,
              unlockedNodeIds: <String>{
                for (final Node n in content.nodes.take(40)) n.id,
              },
              onboardingDone: true,
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    // 内容表 requires 保持单链（M7 不动解锁语义），树形分叉由绘制层的
    // 「同 era 首节点侧枝」提供。这里确认数据未被注入 2-requires。
    final bool allSingle = content.nodes.every((Node n) => n.requires.length <= 1);
    expect(allSingle, isTrue, reason: '解锁语义必须保持单链，侧枝只在绘制层');
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('v1.12 时代分页 + 螺旋：两端同一套布局，页内节点宽松', (
    WidgetTester tester,
  ) async {
    final ContentBundle content = _loadContent();
    Map<String, Offset>? pos;
    await tester.pumpWidget(
      MaterialApp(
        home: TreeScreen(
          content: content,
          tokens: Tokens.fallback,
          forceVertical: false,
          engine: GameEngine(
            content: content,
            save: SaveV1(
              eraIndex: 1,
              protoplasm: 1e9,
              unlockedNodeIds: <String>{
                for (final Node n in content.nodes.where((Node n) => n.era == 1))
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
    // 分页：只有时代 1 的节点在物理系统里。
    final int era1Count =
        content.nodes.where((Node n) => n.era == 1).length;
    expect(pos!.length, era1Count, reason: '分页只显示当前时代节点');
    // v1.13 树形：时代 1 同时有生命线/符号线，横向布局下应分出多条枝
    // （至少两组不同的 y），且同枝节点沿演化方向（x）推进。
    final List<Node> era1 =
        content.nodes.where((Node n) => n.era == 1).toList();
    final Set<int> rows = <int>{
      for (final Node n in era1) pos![n.id]!.dy.round(),
    };
    expect(rows.length, greaterThanOrEqualTo(2),
        reason: '应按 line/form 分出多条树枝，实测 y 组数 ${rows.length}');
    double minX = double.infinity, maxX = -double.infinity;
    final Map<String, Offset> pm = pos!;
    for (final Node n in era1) {
      minX = math.min(minX, pm[n.id]!.dx);
      maxX = math.max(maxX, pm[n.id]!.dx);
    }
    expect(maxX - minX, greaterThan(240),
        reason: '横向布局枝应沿 x 展开，实测 x 跨度 ${maxX - minX}');
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('谱系竖向（Android）：枝向下展开，同枝沿 y 推进', (
    WidgetTester tester,
  ) async {
    final ContentBundle content = _loadContent();
    Map<String, Offset>? pos;
    await tester.pumpWidget(
      MaterialApp(
        home: TreeScreen(
          content: content,
          tokens: Tokens.fallback,
          forceVertical: true,
          engine: GameEngine(
            content: content,
            save: SaveV1(
              eraIndex: 1,
              protoplasm: 1e9,
              unlockedNodeIds: <String>{
                for (final Node n in content.nodes.where((Node n) => n.era == 1))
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
    final List<Node> era1 =
        content.nodes.where((Node n) => n.era == 1).toList();
    // 竖向：分叉在水平方向（多条枝 = 多组不同 x），枝沿 y 向下延伸。
    // 这里不假设「前两个节点同枝」（首节点分属不同 form 族），改为看整体跨度：
    // x 跨度说明有多条枝，y 跨度说明每条枝确实向下排开。
    final Set<int> cols = <int>{
      for (final Node n in era1) pos![n.id]!.dx.round(),
    };
    expect(cols.length, greaterThanOrEqualTo(2),
        reason: '竖向布局应沿 x 分出多条枝，实测 x 组数 ${cols.length}');
    double minY = double.infinity, maxY = -double.infinity;
    final Map<String, Offset> pmv = pos!;
    for (final Node n in era1) {
      minY = math.min(minY, pmv[n.id]!.dy);
      maxY = math.max(maxY, pmv[n.id]!.dy);
    }
    expect(maxY - minY, greaterThan(240),
        reason: '竖向布局枝应沿 y 展开，实测 y 跨度 ${maxY - minY}');
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('倍速档位存在 0.5× 到 10×', (WidgetTester tester) async {
    expect(SimScreen.kTimeScales.first, 0.5);
    expect(SimScreen.kTimeScales.last, 10.0);
    expect(SimScreen.kTimeScales, contains(1.0));
  });
}
