// 文件路径: tools/test_prestige.dart
// 目的: 阶段 4 验收 —— 无头证明「重置让下一局更快」。
// 用法: dart run tools/test_prestige.dart [内容目录，默认 assets/content]
// 判据:
//   A. 一局跑到底能攒出 ≥1 枚晶核（否则重置无意义）
//   B. 重置后前 60 秒获得的原生质 Y > 无晶核时前 60 秒的 X
//   C. 重置后倍率确实等于 1 + 0.05*sqrt(core)
// 退出: 0 全过 / 1 有判据不满足

import 'dart:io';
import 'dart:math' as math;

import 'package:sim_core/sim_core.dart';

import 'sim_strategy.dart';

const double kFirstMinute = 60;
const double kRunCap = 24 * 3600;

void main(List<String> args) {
  final String dir = args.isNotEmpty ? args[0] : 'assets/content';
  final ContentBundle content = ContentBundle.parse(
    erasSource: File('$dir/eras.json').readAsStringSync(),
    generatorsSource: File('$dir/generators.json').readAsStringSync(),
    nodesSource: File('$dir/nodes.json').readAsStringSync(),
    achievementsSource: File('$dir/achievements.json').readAsStringSync(),
  );
  final List<ContentException> errors = content.validate();
  if (errors.isNotEmpty) {
    stderr.writeln('内容未通过校验：${errors.first}');
    exit(2);
  }

  // ---- 1. 完整跑一局，取本局能换到的晶核
  final GameEngine runA = GameEngine(content: content);
  final SimResult a = simulate(runA, content, seconds: kRunCap);
  final double cores = runA.pendingCore;

  // ---- 2. 无晶核时的前 60 秒
  final GameEngine runB = GameEngine(content: content);
  simulate(runB, content, seconds: kFirstMinute);
  final double x = runB.save.protoplasm;

  // ---- 3. 带晶核重置后（同样的策略）的前 60 秒
  final GameEngine runC = GameEngine(
    content: content,
    save: SaveV1(core: cores, prestigeCount: 1, onboardingDone: true),
  );
  simulate(runC, content, seconds: kFirstMinute);
  final double y = runC.save.protoplasm;

  final double expectedMult = 1 + 0.05 * math.sqrt(cores);
  final bool a1 = cores >= 1;
  final bool a2 = y > x;
  // 只比奇点倍率：globalMultiplier 还乘上了这 60 秒里买到的节点倍率
  final bool a3 = (runC.prestigeMultiplier - expectedMult).abs() < 1e-9;

  stdout.writeln('=== TEST_PRESTIGE ===');
  stdout.writeln('一局耗时        : ${_h(a.elapsed)}（到达时代 ${runA.save.eraIndex}）');
  stdout.writeln('本局可换晶核    : ${cores.toStringAsFixed(2)}');
  stdout.writeln('无晶核首 60s    : X = ${formatNumber(x)}');
  stdout.writeln('带晶核首 60s    : Y = ${formatNumber(y)}');
  stdout.writeln('奇点倍率        : 实际 ${runC.prestigeMultiplier.toStringAsFixed(4)}'
      ' / 期望 ${expectedMult.toStringAsFixed(4)}');
  stdout.writeln('判据 A 晶核≥1   : ${a1 ? 'PASS' : 'FAIL'}');
  stdout.writeln('判据 B Y > X    : ${a2 ? 'PASS' : 'FAIL'}'
      '（提升 ${x <= 0 ? '—' : '${((y / x - 1) * 100).toStringAsFixed(0)}%'}）');
  stdout.writeln('判据 C 倍率公式 : ${a3 ? 'PASS' : 'FAIL'}');
  stdout.writeln('=== END ===');

  exit(a1 && a2 && a3 ? 0 : 1);
}

String _h(double seconds) {
  if (seconds < 3600) return '${(seconds / 60).toStringAsFixed(1)}m';
  return '${(seconds / 3600).toStringAsFixed(2)}h';
}
