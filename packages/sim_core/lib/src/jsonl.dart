/// JSONL 读取器。
///
/// 本项目的内容文件（`assets/content/*.json`）采用**一行一条记录**的格式：
/// - 每个非空行是一个完整的 JSON 对象；
/// - 以 `//` 开头的行与空行被忽略；
/// - 不允许跨行对象（否则无法给出行号）。
///
/// 采用该格式的唯一理由是**可定位**：坏行能立刻报出 `文件名:行号`，
/// 而不是让 `jsonDecode` 在整文件级别抛一个没有位置的异常。
library;

import 'dart:convert';

import 'errors.dart';

/// 一条带物理行号的记录。
class LocatedRow {
  const LocatedRow(this.file, this.line, this.map);

  final String file;

  /// 物理行号，从 1 计。
  final int line;
  final Map<String, dynamic> map;

  /// 供错误信息复用的定位标签。
  String get where => '$file:$line';

  /// 读取字符串字段，缺失或类型错误时抛 [ContentException]。
  String requireString(String key) {
    final Object? v = map[key];
    if (v is String && v.isNotEmpty) return v;
    throw ContentException(file, '字段 "$key" 缺失或不是非空字符串', line: line);
  }

  String? optionalString(String key) {
    final Object? v = map[key];
    if (v == null) return null;
    if (v is String) return v;
    throw ContentException(file, '字段 "$key" 应为字符串', line: line);
  }

  double requireDouble(String key) {
    final Object? v = map[key];
    if (v is num) return v.toDouble();
    throw ContentException(file, '字段 "$key" 缺失或不是数值', line: line);
  }

  int requireInt(String key) {
    final Object? v = map[key];
    if (v is int) return v;
    if (v is double && v == v.roundToDouble()) return v.toInt();
    throw ContentException(file, '字段 "$key" 缺失或不是整数', line: line);
  }

  List<String> stringList(String key) {
    final Object? v = map[key];
    if (v == null) return const <String>[];
    if (v is! List) {
      throw ContentException(file, '字段 "$key" 应为字符串数组', line: line);
    }
    final List<String> out = <String>[];
    for (final Object? item in v) {
      if (item is! String) {
        throw ContentException(file, '字段 "$key" 含非字符串元素', line: line);
      }
      out.add(item);
    }
    return out;
  }

  Map<String, dynamic> requireMap(String key) {
    final Object? v = map[key];
    if (v is Map<String, dynamic>) return v;
    throw ContentException(file, '字段 "$key" 缺失或不是对象', line: line);
  }
}

/// 解析 JSONL 文本为带行号的记录列表。
List<LocatedRow> parseJsonl(String source, String file) {
  final List<LocatedRow> rows = <LocatedRow>[];
  final List<String> lines = const LineSplitter().convert(source);
  for (int i = 0; i < lines.length; i++) {
    final int lineNo = i + 1;
    final String raw = lines[i].trim();
    if (raw.isEmpty || raw.startsWith('//')) continue;
    Object? decoded;
    try {
      decoded = jsonDecode(raw);
    } on FormatException catch (e) {
      throw ContentException(
        file,
        'JSON 语法错误：${e.message}（该行必须是单行 JSON 对象）',
        line: lineNo,
      );
    }
    if (decoded is! Map<String, dynamic>) {
      throw ContentException(file, '该行不是 JSON 对象', line: lineNo);
    }
    rows.add(LocatedRow(file, lineNo, decoded));
  }
  return rows;
}
