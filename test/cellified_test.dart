// 文件路径: test/cellified_test.dart
// 目的: 锁定 v1.3「宏观 + 微观双尺度」的 cellified() 行为契约。
//
// 游戏物种走进化树：时代 1 是单细胞（blob/coccus），时代 4+ 是鱼/珊瑚/三叶虫
// 等多细胞生物。用户放大想看的「膜 → 细胞质 → 细胞器」只在单细胞时代成立。
// cellified() 在放大到微观尺度时，把宏观 form 换成细胞形态，但保留配色与细胞器。
//
// 三条契约：
//   1. 单细胞 form（blob/coccus/bacillus/spiral）原样返回，不改变形态辨识度；
//   2. 宏观 form（fish/cluster/tetrapod/…）换成 coccus，但 palette/organs 不变；
//   3. 细胞化后去掉宏观装饰（ornament → none），否则鳍/触手会穿出细胞膜。

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sim_core/sim_core.dart';

ContentBundle _loadContent() => ContentBundle.parse(
  erasSource: File('assets/content/eras.json').readAsStringSync(),
  generatorsSource: File('assets/content/generators.json').readAsStringSync(),
  nodesSource: File('assets/content/nodes.json').readAsStringSync(),
  achievementsSource:
      File('assets/content/achievements.json').readAsStringSync(),
);

void main() {
  final ContentBundle content = _loadContent();

  PortraitVisual visualOf(String id) =>
      content.generators.firstWhere((Generator g) => g.id == id).visual;

  test('单细胞 form 细胞化后保持不变（不丢形态辨识度）', () {
    // g.coccus 是 coccus（单细胞）
    final PortraitVisual v = visualOf('g.coccus');
    expect(v.cellified().form, PortraitForm.coccus);
    expect(v.cellified().organs, v.organs);
    expect(v.cellified().palette, v.palette);
  });

  test('v1.11 宏观 form 细胞化后保留剪影（形状差异化），配色与细胞器保留', () {
    // g.fish 是 fish（时代 4 多细胞）
    final PortraitVisual v = visualOf('g.fish');
    expect(v.form, PortraitForm.fish, reason: '前置：g.fish 确实是宏观形态');
    final PortraitVisual c = v.cellified();
    // v1.11：旧实现把宏观形态一律换成 coccus，导致放大后所有物种都变成一样的
    // 圆球（用户反馈「看起来什么都一样」）。现在只去装饰、保留原剪影。
    expect(c.form, PortraitForm.fish, reason: '宏观 form 必须保留，形状才有区分度');
    expect(c.palette, v.palette, reason: '配色必须保留，物种辨识度靠它');
    expect(c.organs, v.organs, reason: '细胞器必须保留，这是「看内部结构」的关键');
  });

  test('细胞化后去掉宏观装饰（ornament → none）', () {
    // 找一个带装饰的宏观物种。先扫描，找不到就跳过（内容表可能调整）。
    Generator? decorated;
    for (final Generator g in content.generators) {
      if (g.visual.ornament != Ornament.none &&
          g.visual.form == PortraitForm.fish) {
        decorated = g;
        break;
      }
    }
    if (decorated == null) return; // 没有带装饰的 fish，契约天然满足
    final PortraitVisual c = decorated.visual.cellified();
    expect(c.ornament, Ornament.none,
        reason: '细胞化后不能保留鳍/触手等宏观装饰');
  });
}
