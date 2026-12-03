// 文件路径: tools/check_quota.dart
// 目的: 逐项比对 AGENT_PROMPT §目标 里的配额（不是只看总数）。
// 用法: dart run tools/check_quota.dart
//
// 为什么单独一个脚本：validate_content 只管「内容结构对不对」，
// 不管「数量够不够」。阶段 5 前的内容是 320 节点 / 120 生成器——
// 总数达标，但符号线只有 3 个节点、3 个生成器（应为 ≥120 / 50），
// 只看总数会漏过去。配额必须按线细分核对。

import 'dart:io';

import 'package:sim_core/sim_core.dart';

/// 目标（AGENT_PROMPT §目标，30 天终值）。
const int kNodesTotal = 320;
const int kNodesBio = 200;
const int kNodesSymbol = 120;
const int kGeneratorsTotal = 120;
const int kGeneratorsBio = 70;
const int kGeneratorsSymbol = 50;
const int kEras = 10;
const int kAchievements = 150;

void main(List<String> args) {
  final String dir = args.isNotEmpty ? args[0] : 'assets/content';
  final ContentBundle bundle = ContentBundle.parse(
    erasSource: File('$dir/eras.json').readAsStringSync(),
    generatorsSource: File('$dir/generators.json').readAsStringSync(),
    nodesSource: File('$dir/nodes.json').readAsStringSync(),
    achievementsSource: File('$dir/achievements.json').readAsStringSync(),
  );

  final int nodesBio =
      bundle.nodes.where((Node n) => n.line == ContentLine.bio).length;
  final int nodesSymbol = bundle.nodes.length - nodesBio;
  final int gensBio =
      bundle.generators.where((Generator g) => g.line == ContentLine.bio).length;
  final int gensSymbol = bundle.generators.length - gensBio;

  final List<_Row> rows = <_Row>[
    _Row('节点总数', bundle.nodes.length, kNodesTotal),
    _Row('  生物线节点', nodesBio, kNodesBio),
    _Row('  符号线节点', nodesSymbol, kNodesSymbol),
    _Row('生成器总数', bundle.generators.length, kGeneratorsTotal),
    _Row('  生物线生成器', gensBio, kGeneratorsBio),
    _Row('  符号线生成器', gensSymbol, kGeneratorsSymbol),
    _Row('时代', bundle.eras.length, kEras),
    _Row('成就', bundle.achievements.length, kAchievements),
  ];

  int failed = 0;
  stdout.writeln('=== 配额核对（细分到线）===');
  for (final _Row r in rows) {
    if (!r.pass) failed++;
    stdout.writeln('${r.pass ? '  OK ' : '  ✗  '}${r.label}: '
        '${r.actual} / ≥${r.target}');
  }
  // 符号线必须在「灵长」时代才出现（L4：符号在灵长解锁）
  final Iterable<Node> earlySymbol =
      bundle.nodes.where((Node n) => n.line == ContentLine.symbol && n.era < 8);
  if (earlySymbol.isNotEmpty) {
    failed++;
    stdout.writeln('  ✗  符号线节点出现在灵长之前：'
        '${earlySymbol.map((Node n) => n.id).join(", ")}');
  } else {
    stdout.writeln('  OK 符号线最早出现在第 8 时代');
  }

  if (failed > 0) {
    stdout.writeln('结果: FAIL（$failed 项未达配额）');
    exit(1);
  }
  stdout.writeln('结果: PASS（全部配额达标）');
}

class _Row {
  const _Row(this.label, this.actual, this.target);
  final String label;
  final int actual;
  final int target;
  bool get pass => actual >= target;
}
