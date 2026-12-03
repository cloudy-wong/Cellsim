// 文件路径: tools/scan_banned.dart
// 目的: L3 禁用词扫描。合规零命中的硬证据，可进 CI。
// 用法: dart run tools/scan_banned.dart [--all]
//       默认只扫「会随产物发出去」的目录：assets/ 与 lib/
//       --all 连带扫 tools/ 与 test/ 与 packages/（docs/ 永不扫：规格书与决策记录里必须能引用这些词）
// 退出: 0 无命中 / 1 有命中
//
// 扫描范围含 packages/：内核包 packages/sim_core 会随产物一起编译，
// 它的字面量同样可能泄漏禁用词，不能因为「它不是 UI」就免检。
// 两处按设计必须含禁用词的文件走显式豁免（kBannedScanExemptions），
// 豁免项会在输出里逐条列出，不做静默跳过。

import 'dart:io';

import 'package:sim_core/sim_core.dart';

const List<String> _defaultRoots = <String>['assets', 'lib'];
const List<String> _extraRoots = <String>['tools', 'test', 'packages'];

void main(List<String> args) {
  final bool all = args.contains('--all');
  final List<String> roots = <String>[
    ..._defaultRoots,
    if (all) ..._extraRoots,
  ];

  int hits = 0;
  int files = 0;
  int exempt = 0;

  for (final String root in roots) {
    final Directory dir = Directory(root);
    if (!dir.existsSync()) continue;
    for (final FileSystemEntity entity in dir.listSync(recursive: true)) {
      if (entity is! File) continue;
      final String path = entity.path.replaceAll('\\', '/');
      if (!_isScannable(path)) continue;

      // 豁免判定：路径归一化后与豁免表比对（豁免表用正斜杠）。
      final String? reason = kBannedScanExemptions[path];
      if (reason != null) {
        exempt++;
        stdout.writeln('豁免 $path —— $reason');
        continue;
      }

      files++;

      final List<String> lines = entity.readAsLinesSync();
      for (int i = 0; i < lines.length; i++) {
        // 匹配语义与 validate_content 走同一个 firstBannedTerm，
        // 避免出现「校验器放过、扫描器报错」的口径漂移。
        final String? term = firstBannedTerm(lines[i]);
        if (term != null) {
          hits++;
          stderr.writeln('$path:${i + 1}: 命中 "$term"');
        }
      }
    }
  }

  stdout.writeln('扫描 $files 个文件（${roots.join(', ')}）');
  if (exempt > 0) {
    stdout.writeln('豁免 $exempt 个文件（理由见上方输出）');
  }
  if (hits == 0) {
    stdout.writeln('L3 禁用词命中: 0 → PASS');
    exit(0);
  }
  stderr.writeln('L3 禁用词命中: $hits → FAIL');
  exit(1);
}

bool _isScannable(String path) {
  const List<String> exts = <String>[
    '.dart',
    '.json',
    '.md',
    '.yaml',
    '.yml',
    '.kt',
    '.xml',
    '.cpp',
    '.h',
  ];
  return exts.any(path.endsWith);
}
