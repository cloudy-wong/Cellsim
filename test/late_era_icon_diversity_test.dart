// 文件路径: test/late_era_icon_diversity_test.dart
// 目的: P0 后期图标多样化。era 9/10 的生成器不能只有一两种可见身份。

import 'dart:io';

import 'package:cellsim/painting/identity_variant.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sim_core/sim_core.dart';

ContentBundle _loadContent() => ContentBundle.parse(
  erasSource: File('assets/content/eras.json').readAsStringSync(),
  generatorsSource: File('assets/content/generators.json').readAsStringSync(),
  nodesSource: File('assets/content/nodes.json').readAsStringSync(),
  achievementsSource: File('assets/content/achievements.json').readAsStringSync(),
);

void main() {
  test('era 9/10 可见身份去重 ≥6 且任一组合 ≤25%', () {
    final ContentBundle content = _loadContent();
    final List<Generator> late =
        content.generators.where((Generator g) => g.era >= 9).toList();
    expect(late.length, greaterThan(20));

    final Map<String, int> counts = <String, int>{};
    for (final Generator g in late) {
      final String key = effectiveVisualKey(g.id, g.visual);
      counts[key] = (counts[key] ?? 0) + 1;
    }

    expect(counts.length, greaterThanOrEqualTo(6),
        reason: '可见身份组合: ${counts.keys.join(" / ")}');
    final int worst = counts.values.reduce((a, b) => a > b ? a : b);
    expect(worst / late.length, lessThanOrEqualTo(0.25),
        reason: '最大组合 $worst/${late.length}');
  });

  test('变体由 id 确定性派生，早期时代不参与', () {
    final ContentBundle content = _loadContent();
    final Generator late = content.generators.firstWhere((Generator g) => g.era >= 9);
    expect(effectiveVisualKey(late.id, late.visual),
           effectiveVisualKey(late.id, late.visual));

    final Generator early = content.generators.firstWhere((Generator g) => g.era <= 3);
    expect(identityVariant(early.id, early.visual.form), 0);
  });
}
