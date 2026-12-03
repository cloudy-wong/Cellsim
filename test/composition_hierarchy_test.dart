// 文件路径: test/composition_hierarchy_test.dart
// 用途: v1.8 构成层级的可核对断言（不依赖截图，不需要设备）。
//   1. 四层父子链完整：个体 → 系统 → 组织 → 细胞 → 细胞器；
//   2. 单细胞根直接从细胞器起，不凭空多出系统层；
//   3. 形状键互不重复到「一个形状套所有层」的程度。

import 'dart:io';

import 'package:cellsim/data/composition.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sim_core/sim_core.dart';

ContentBundle _loadContent() => ContentBundle.parse(
  erasSource: File('assets/content/eras.json').readAsStringSync(),
  generatorsSource: File('assets/content/generators.json').readAsStringSync(),
  nodesSource: File('assets/content/nodes.json').readAsStringSync(),
  achievementsSource:
      File('assets/content/achievements.json').readAsStringSync(),
);

int _depth(CompositionPart p) {
  if (p.children.isEmpty) return 1;
  return 1 + p.children.map(_depth).reduce(mathMax);
}

int mathMax(int a, int b) => a > b ? a : b;

void main() {
  final ContentBundle content = _loadContent();

  test('个体根有四层：系统 → 组织 → 细胞 → 细胞器', () {
    final CompositionPart root = CompositionCatalog.organismRoot;
    expect(root.tier, CompositionTier.organism);
    expect(root.children.length, 4);
    for (final CompositionPart sys in root.children) {
      expect(sys.tier, CompositionTier.system, reason: '$sys.id 应是系统层');
      expect(sys.children, isNotEmpty, reason: '$sys.id 应有组织子节点');
      for (final CompositionPart tis in sys.children) {
        expect(tis.tier, CompositionTier.tissue);
        expect(tis.children.length, 1);
        final CompositionPart cell = tis.children.first;
        expect(cell.tier, CompositionTier.cell);
        expect(cell.children.length, greaterThanOrEqualTo(3),
            reason: '细胞至少要有膜/核/线粒体三种细胞器');
        for (final CompositionPart org in cell.children) {
          expect(org.tier, CompositionTier.organelle);
          expect(org.children, isEmpty);
        }
      }
    }
    expect(_depth(root), 5);
  });

  test('单细胞根直接展开细胞器，群体根从组织起', () {
    expect(CompositionCatalog.cellRoot.tier, CompositionTier.cell);
    expect(
      CompositionCatalog.cellRoot.children
          .every((CompositionPart p) => p.tier == CompositionTier.organelle),
      isTrue,
    );
    expect(
      CompositionCatalog.colonyRoot.children
          .every((CompositionPart p) => p.tier == CompositionTier.tissue),
      isTrue,
    );
  });

  test('按肖像 form 选根：鱼/哺乳类走系统层，球菌走细胞器层', () {
    final Generator fish = content.generators.firstWhere(
      (Generator g) => g.visual.form == PortraitForm.fish,
    );
    final Generator coccus = content.generators.firstWhere(
      (Generator g) => g.id == 'g.coccus',
    );
    expect(
      CompositionCatalog.rootFor(fish.visual).id,
      CompositionCatalog.organismRoot.id,
    );
    expect(
      CompositionCatalog.rootFor(coccus.visual).id,
      CompositionCatalog.cellRoot.id,
    );
  });

  test('find() 能定位每一层节点（叶节点按定义共享，按 id 查找稳定）', () {
    // 细胞器是公共定义（同一份「线粒体」挂在多个细胞下），跨树/跨细胞复用是预期行为。
    // 不变量是：同 id 解析出的节点必须同名、同层、同形状 —— 下钻路径才不会错位。
    final Map<String, CompositionPart> byId = <String, CompositionPart>{};
    void walk(CompositionPart p) {
      final CompositionPart? prev = byId[p.id];
      if (prev == null) {
        byId[p.id] = p;
      } else {
        expect(prev.name, p.name, reason: '${p.id} 名称不一致');
        expect(prev.tier, p.tier, reason: '${p.id} 层级不一致');
        expect(prev.shape, p.shape, reason: '${p.id} 形状不一致');
      }
      final CompositionPart? found = CompositionCatalog.find(p.id);
      expect(found, isNotNull, reason: '找不到 ${p.id}');
      expect(found!.name, p.name);
      expect(found.tier, p.tier);
      for (final CompositionPart c in p.children) {
        walk(c);
      }
    }

    for (final CompositionPart root in <CompositionPart>[
      CompositionCatalog.organismRoot,
      CompositionCatalog.colonyRoot,
      CompositionCatalog.cellRoot,
    ]) {
      walk(root);
    }
  });

  test('形状键按层级分工：细胞器各有独立几何', () {
    final Set<String> organelleShapes = CompositionCatalog.cellRoot.children
        .map((CompositionPart p) => p.shape)
        .toSet();
    expect(organelleShapes.length, CompositionCatalog.cellRoot.children.length,
        reason: '膜/核/线粒体/核糖体/液泡不能共用同一个形状键');
    expect(organelleShapes, contains('membrane'));
    expect(organelleShapes, contains('mitochondrion'));
    expect(organelleShapes, contains('nucleus'));
  });
}
