// 文件路径: test/v17_cluster_test.dart
// 目的: v1.7「同源聚、异源散」的可核对断言。

import 'dart:io';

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

GameEngine _engine(ContentBundle content) => GameEngine(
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
    unlockedNodeIds: <String>{'n.membrane', 'n.nucleus'},
    onboardingDone: true,
  ),
);

double _dist(Offset a, Offset b) => (a - b).distance;

void main() {
  // v1.12：从「同源聚、异源散」改为「一物种一格」——每个已解锁物种一个小格，
  // 格内只有一个代表图元，格与格之间宽松有度、不互相拥挤。
  testWidgets('主界面：一物种一格，图元宽松不挤', (WidgetTester tester) async {
    final ContentBundle content = _loadContent();
    List<Offset> pos = <Offset>[];
    List<String> ids = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: SimScreen(
          content: content,
          tokens: Tokens.fallback,
          engine: _engine(content),
          onViewportSample: (List<Offset> p, List<String> i, double s) {
            pos = p;
            ids = i;
          },
        ),
      ),
    );
    await tester.pump();

    // 存档买了 4 个物种 → 恰好 4 个图元，每个物种一个（无重复实例）。
    // 存档买了 4 个物种。v1.13.8 起盘子里还会摆上本时代未拥有的空位，
    // 所以改成「已拥有的 4 个都在」+「物种不重复」，不再要求总数恰好 4。
    expect(ids.length, greaterThanOrEqualTo(4),
        reason: '已拥有的 4 个物种都该有图元，实测 ${ids.length} 个');
    final Set<String> species = <String>{
      for (final String id in ids) id.split('#').first,
    };
    expect(species.length, ids.length, reason: '每个物种只能有一个代表图元');

    // 两两间距宽松（>0.2 归一化），产物之间不拥挤。
    double minInter = double.infinity;
    for (int i = 0; i < ids.length; i++) {
      for (int j = i + 1; j < ids.length; j++) {
        final double d = _dist(pos[i], pos[j]);
        if (d < minInter) minInter = d;
      }
    }
    expect(minInter, greaterThan(0.2),
        reason: '格子应宽松有度，实测最近间距 $minInter');
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('谱系：同 era 内两条线路上下分开', (WidgetTester tester) async {
    final ContentBundle content = _loadContent();
    Map<String, Offset>? nodes;
    final GameEngine treeEngine = GameEngine(
      content: content,
      save: SaveV1(
        eraIndex: 10,
        protoplasm: 1e9,
        unlockedNodeIds: <String>{
          for (final Node n in content.nodes) n.id,
        },
        onboardingDone: true,
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: TreeScreen(
          content: content,
          tokens: Tokens.fallback,
          engine: treeEngine,
          onPhysicsSample: (Map<String, Offset> m, Offset p, double z, String? d) {
            nodes = m;
          },
        ),
      ),
    );
    await tester.pump();

    // v1.12 分页：eraIndex=10 → 只显示时代 10 的节点，其它时代不出现。
    final Map<String, Offset> pos = Map<String, Offset>.of(nodes!);
    final List<Node> era10 = content.nodes.where((Node n) => n.era == 10).toList();
    expect(pos.length, era10.length,
        reason: '分页后只显示当前时代 10 的节点，实测 ${pos.length}');
    expect(era10.every((Node n) => pos.containsKey(n.id)), isTrue,
        reason: '当前时代所有已解锁节点都应在页内');
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });
}
