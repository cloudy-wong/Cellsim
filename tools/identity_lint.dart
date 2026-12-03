/// A6 词表闭环检查（`docs/PROMPT-IDENTITY-2D.md` §7）。
///
/// 四项全过才算 PASS，任一项不达标即 FAIL（退出码 1）：
///   ① `kIdentity` 里引用的 kernel / part 名都在注册表里；
///   ② 注册表里没有孤儿：每个 kernel 与 part 至少被一个 id 用到；
///   ③ 同 (kernel, parts) tuple 复用的 id 数 ≤2（§3.4 的硬闸门）；
///   ④ fallback 数量：内容里有多少 id 没进 `kIdentity`（应 0，或列出具体 id）。
///
/// 运行方式（本文件依赖 Flutter 的 Canvas/Paint，不能用 `dart run`，
/// 故由 `flutter test test/identity_lint_test.dart` 驱动，也可被 CI 直接调用）：
///   flutter test test/identity_lint_test.dart
library;

import 'dart:io';

import 'package:cellsim/painting/identity_binding.dart';
import 'package:cellsim/painting/identity_kernels.dart';
import 'package:cellsim/painting/identity_parts.dart';
import 'package:sim_core/sim_core.dart';

/// 返回失败项数量（0 = PASS）。
int runIdentityLint({String dir = 'assets/content'}) {
  final ContentBundle content = ContentBundle.parse(
    erasSource: File('$dir/eras.json').readAsStringSync(),
    generatorsSource: File('$dir/generators.json').readAsStringSync(),
    nodesSource: File('$dir/nodes.json').readAsStringSync(),
    achievementsSource: File('$dir/achievements.json').readAsStringSync(),
  );
  final List<String> ids = <String>[
    for (final Node n in content.nodes) n.id,
    for (final Generator g in content.generators) g.id,
  ];

  int fail = 0;

  // ① 名字都注册过
  final List<String> unknown = <String>[];
  for (final MapEntry<String, SlotTuple> e in kIdentity.entries) {
    if (!kKernels.containsKey(e.value.kernel)) {
      unknown.add('${e.key}: kernel `${e.value.kernel}` 未注册');
    }
    for (final String p in e.value.parts) {
      if (!kParts.containsKey(p)) unknown.add('${e.key}: part `$p` 未注册');
    }
  }
  stdout.writeln('① 未注册名字: ${unknown.length}');
  for (final String u in unknown.take(10)) {
    stdout.writeln('   - $u');
  }
  if (unknown.isNotEmpty) fail++;

  // ② 孤儿
  final Set<String> usedKernels = <String>{
    for (final SlotTuple t in kIdentity.values) t.kernel,
  };
  final Set<String> usedParts = <String>{
    for (final SlotTuple t in kIdentity.values) ...t.parts,
  };
  final List<String> orphanKernels = <String>[
    for (final String k in kKernels.keys)
      if (!usedKernels.contains(k)) k,
  ];
  final List<String> orphanParts = <String>[
    for (final String p in kParts.keys)
      if (!usedParts.contains(p)) p,
  ];
  stdout.writeln('② 孤儿 kernel: ${orphanKernels.length} '
      '${orphanKernels.isEmpty ? '' : orphanKernels}');
  stdout.writeln('   孤儿 part: ${orphanParts.length} '
      '${orphanParts.isEmpty ? '' : orphanParts}');
  if (orphanKernels.isNotEmpty || orphanParts.isNotEmpty) fail++;

  // ③ tuple 复用
  final Map<String, int> reuse = <String, int>{};
  for (final SlotTuple t in kIdentity.values) {
    final String key = '${t.kernel}|${t.parts.join("+")}';
    reuse[key] = (reuse[key] ?? 0) + 1;
  }
  final int worst = reuse.isEmpty ? 0 : reuse.values.reduce((int a, int b) => a > b ? a : b);
  final List<String> over = <String>[
    for (final MapEntry<String, int> e in reuse.entries)
      if (e.value > 2) '${e.key} ×${e.value}',
  ];
  stdout.writeln('③ 不同 tuple: ${reuse.length} / 最大复用: $worst / 超 2 的: ${over.length}');
  for (final String o in over.take(10)) {
    stdout.writeln('   - $o');
  }
  if (over.isNotEmpty) fail++;

  // ④ 覆盖率
  final List<String> missing = <String>[
    for (final String id in ids)
      if (!kIdentity.containsKey(id)) id,
  ];
  final int covered = ids.length - missing.length;
  stdout.writeln('④ 覆盖: $covered / ${ids.length}'
      '（${(covered * 100 / ids.length).toStringAsFixed(1)}%）'
      ' fallback: ${missing.length}');
  for (final String m in missing.take(10)) {
    stdout.writeln('   - $m');
  }
  // building / cluster 要求 100%，其余 ≥95%
  for (final String f in <String>['building', 'cluster']) {
    final List<String> fam = <String>[
      for (final Node n in content.nodes)
        if (n.visual.form.name == f) n.id,
      for (final Generator g in content.generators)
        if (g.visual.form.name == f) g.id,
    ];
    final int miss = fam.where((String id) => !kIdentity.containsKey(id)).length;
    stdout.writeln('   $f 覆盖 ${fam.length - miss}/${fam.length}');
    if (miss != 0) fail++;
  }
  final double ratio = covered / ids.length;
  if (ratio < 0.95) fail++;

  stdout.writeln('');
  stdout.writeln(fail == 0 ? 'A6 结果: PASS' : 'A6 结果: FAIL（$fail 项）');
  return fail;
}

void main() => exit(runIdentityLint() == 0 ? 0 : 1);
