// 文件路径: tools/sim_speed.dart
// 目的: 无头跑通「从 0 到各时代」的耗时，给数值平衡提供机械锚点，不靠手感。
// 用法: dart run tools/sim_speed.dart [内容目录，默认 assets/content] [最大模拟秒数，默认 43200]
// 策略: 见 sim_strategy.dart（与 test_prestige 共用一份实现）

import 'dart:io';
import 'dart:math' as math;

import 'package:sim_core/sim_core.dart';

import 'sim_strategy.dart';

void main(List<String> args) {
  final String dir = args.isNotEmpty ? args[0] : 'assets/content';
  final double maxSeconds =
      args.length > 1 ? double.parse(args[1]) : 12 * 3600;

  final ContentBundle content = ContentBundle.parse(
    erasSource: File('$dir/eras.json').readAsStringSync(),
    generatorsSource: File('$dir/generators.json').readAsStringSync(),
    nodesSource: File('$dir/nodes.json').readAsStringSync(),
    achievementsSource: File('$dir/achievements.json').readAsStringSync(),
  );
  final List<ContentException> errors = content.validate();
  if (errors.isNotEmpty) {
    stderr.writeln('内容未通过校验，先修内容再谈平衡：${errors.first}');
    exit(1);
  }

  final GameEngine engine = GameEngine(content: content);
  final SimResult result =
      simulate(engine, content, seconds: maxSeconds, stopAtLastEra: true);

  stdout.writeln('=== SIM_SPEED ===');
  stdout.writeln('步长: ${(kStep * 1000).round()}ms · 模拟上限: ${_fmt(maxSeconds)}');
  for (final Era e in content.eras) {
    final double? at = result.reachedAt[e.index];
    stdout.writeln('  第 ${e.index.toString().padLeft(2)} 时代 '
        '${_pad(e.name, 8)} ${at == null ? '未达成' : _fmt(at)}');
  }
  stdout.writeln('购买次数: ${result.purchases}');
  stdout.writeln(
      '结束状态: 原生质 ${formatNumber(engine.save.protoplasm)}'
      ' (${formatRate(engine.bioRatePerSecond)})'
      ' · 符号 ${formatNumber(engine.save.symbol)}'
      ' (${formatRate(engine.symbolRatePerSecond)})'
      ' · 时代 ${engine.save.eraIndex}');

  final double? era5 = result.reachedAt[5];
  bool failed = false;
  if (era5 != null) {
    final double minutes = era5 / 60;
    final bool inRange = minutes >= 75 && minutes <= 110;
    stdout.writeln('到第 5 时代: ${minutes.toStringAsFixed(1)} 分钟'
        ' → 目标 75–110 分钟，${inRange ? 'PASS' : 'FAIL'}');
    if (!inRange) failed = true;
  } else {
    stdout.writeln('到第 5 时代: 未在 ${_fmt(maxSeconds)} 内达成 → FAIL');
    failed = true;
  }

  final double? last = result.reachedAt[content.eras.last.index];
  if (last != null) {
    final double hours = last / 3600;
    final bool inRange = hours >= 8 && hours <= 14;
    stdout.writeln('全通关: ${hours.toStringAsFixed(2)} 小时'
        ' → 目标 8–14 小时，${inRange ? 'PASS' : 'FAIL'}');
    if (!inRange) failed = true;
  } else {
    stdout.writeln('全通关: 未在 ${_fmt(maxSeconds)} 内达成 → FAIL');
    failed = true;
  }
  stdout.writeln('=== END ===');

  // 判定必须体现在退出码上：只打印 FAIL 而返回 0，会让 CI 静默跳过配速验收。
  // 阈值本身（75–110 分钟 / 8–14 小时）未改，只把已有的判定接到退出码。
  exit(failed ? 1 : 0);
}

String _fmt(double seconds) {
  if (seconds < 60) return '${seconds.toStringAsFixed(0)}s';
  if (seconds < 3600) return '${(seconds / 60).toStringAsFixed(1)}m';
  return '${(seconds / 3600).toStringAsFixed(2)}h';
}

String _pad(String s, int width) {
  final int visual = s.runes.length;
  return s + ' ' * math.max(0, width - visual);
}
