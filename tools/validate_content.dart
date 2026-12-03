// 文件路径: tools/validate_content.dart
// 目的: 内容校验器。合法返回 0；任何坏行返回非 0，并打印「文件名:行号: 原因」。
// 用法: dart run tools/validate_content.dart [内容目录，默认 assets/content]
// 依赖: 仅 package:sim_core（纯 Dart），不加载 Flutter。

import 'dart:io';

import 'package:sim_core/sim_core.dart';

void main(List<String> args) {
  final String dir = args.isNotEmpty ? args[0] : 'assets/content';

  try {
    final ContentBundle bundle = ContentBundle.parse(
      erasSource: _read('$dir/eras.json'),
      generatorsSource: _read('$dir/generators.json'),
      nodesSource: _read('$dir/nodes.json'),
      achievementsSource: _read('$dir/achievements.json'),
      erasFile: '$dir/eras.json',
      generatorsFile: '$dir/generators.json',
      nodesFile: '$dir/nodes.json',
      achievementsFile: '$dir/achievements.json',
    );

    final List<ContentException> errors = bundle.validate();
    final List<String> logLines = _validateLogs('$dir/logs.json', errors);

    // 成就条件必须能被求值器识别：写错的条件不会崩游戏，但会永远不达成
    for (final Achievement a in bundle.achievements) {
      if (!isConditionSyntaxValid(a.condition)) {
        errors.add(ContentException(
          'assets/content/achievements.json',
          '成就 "${a.id}" 的 condition 语法无法识别："${a.condition}"',
          line: a.lineNo > 0 ? a.lineNo : null,
        ));
      }
    }

    stdout.writeln('内容目录: $dir');
    stdout.writeln('  时代     : ${bundle.eras.length}');
    stdout.writeln('  生成器   : ${bundle.generators.length}'
        '（生物 ${_count(bundle, ContentLine.bio)} / '
        '符号 ${_count(bundle, ContentLine.symbol)}）');
    stdout.writeln('  节点     : ${bundle.nodes.length}');
    stdout.writeln('  成就     : ${bundle.achievements.length}');
    stdout.writeln('  观测日志 : ${logLines.length} 条');

    if (errors.isEmpty) {
      stdout.writeln('结果: PASS（七条校验全部通过）');
      exit(0);
    }

    stderr.writeln('结果: FAIL，共 ${errors.length} 个问题');
    for (final ContentException e in errors) {
      stderr.writeln('  ✗ $e');
    }
    exit(1);
  } on ContentException catch (e) {
    // 解析期错误（JSON 语法、枚举越界等）已带文件名与行号
    stderr.writeln('结果: FAIL（解析中断）');
    stderr.writeln('  ✗ $e');
    exit(1);
  } on FileSystemException catch (e) {
    stderr.writeln('结果: FAIL（读不到文件）');
    stderr.writeln('  ✗ ${e.path}: ${e.message}');
    exit(2);
  }
}

String _read(String path) => File(path).readAsStringSync();

/// S9 观测日志的体例校验：页 1–5 各 3–5 条、同页 order 不重复、单条 ≤60 字、无 L3 禁用词。
List<String> _validateLogs(String path, List<ContentException> errors) {
  final File f = File(path);
  if (!f.existsSync()) {
    errors.add(ContentException(path, '文件不存在（S9 观测日志是阶段 3 的交付项）'));
    return const <String>[];
  }
  final List<LocatedRow> rows = parseJsonl(f.readAsStringSync(), path);
  final Map<int, List<int>> orders = <int, List<int>>{};
  final List<String> texts = <String>[];

  for (final LocatedRow row in rows) {
    final int page = row.requireInt('page');
    final int order = row.requireInt('order');
    final String text = row.requireString('text');
    row.requireString('title');

    if (page < 1 || page > 10) {
      errors.add(ContentException(path, 'page=$page 超出 1–10', line: row.line));
    }
    if (text.runes.length > 60) {
      errors.add(ContentException(
        path,
        '单条 ${text.runes.length} 字，超过 60 字上限',
        line: row.line,
      ));
    }
    // 匹配语义与 scan_banned 一致（走同一个 firstBannedTerm）。
    final String? hit = firstBannedTerm(text);
    if (hit != null) {
      errors.add(ContentException(path, '命中 L3 禁用词 "$hit"', line: row.line));
    }
    (orders[page] ??= <int>[]).add(order);
    texts.add(text);
  }

  for (int page = 1; page <= 5; page++) {
    final List<int>? list = orders[page];
    if (list == null) {
      errors.add(ContentException(path, '缺少第 $page 页（阶段 3 要求前 5 页）'));
      continue;
    }
    if (list.length < 3 || list.length > 5) {
      errors.add(ContentException(
          path, '第 $page 页有 ${list.length} 条，要求 3–5 条'));
    }
    if (list.toSet().length != list.length) {
      errors.add(ContentException(path, '第 $page 页的 order 有重复'));
    }
  }
  return texts;
}

int _count(ContentBundle bundle, ContentLine line) =>
    bundle.generators.where((Generator g) => g.line == line).length;
