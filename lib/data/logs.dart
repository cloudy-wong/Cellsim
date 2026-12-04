/// 观测日志（S9）的数据装载。
///
/// 内容在 `assets/content/logs.json`（JSONL，一行一条），体例由
/// `tools/validate_content.dart` 守着：页 1–10、每页 3–5 条、单条 ≤60 字。
/// 这里只做「读 + 按页分组 + 按时代解锁」，不做文案判断。
library;

import 'package:flutter/services.dart' show rootBundle;
import 'package:sim_core/sim_core.dart';

class LogEntry {
  const LogEntry({
    required this.page,
    required this.era,
    required this.order,
    required this.title,
    required this.text,
  });

  final int page;
  final int era;
  final int order;
  final String title;
  final String text;

  LogEntry copyWith({String? title, String? text}) => LogEntry(
        page: page,
        era: era,
        order: order,
        title: title ?? this.title,
        text: text ?? this.text,
      );
}

class LogBook {
  const LogBook(this.entries);

  final List<LogEntry> entries;

  /// 页号 → 条目（按 order 升序）。
  Map<int, List<LogEntry>> get byPage {
    final Map<int, List<LogEntry>> map = <int, List<LogEntry>>{};
    for (final LogEntry e in entries) {
      (map[e.page] ??= <LogEntry>[]).add(e);
    }
    for (final List<LogEntry> list in map.values) {
      list.sort((LogEntry a, LogEntry b) => a.order.compareTo(b.order));
    }
    return map;
  }

  int get pageCount => byPage.length;

  /// 某页所属时代（取该页第一条的 era）。
  int eraOfPage(int page) {
    for (final LogEntry e in entries) {
      if (e.page == page) return e.era;
    }
    return 1;
  }

  static LogBook empty() => const LogBook(<LogEntry>[]);

  /// 从 asset 读取。任何解析错误都退化为空书并打印，不让 UI 白屏。
  static Future<LogBook> load() async {
    try {
      final String source = await rootBundle.loadString('assets/content/logs.json');
      final List<LocatedRow> rows = parseJsonl(source, 'assets/content/logs.json');
      final List<LogEntry> out = <LogEntry>[];
      for (final LocatedRow row in rows) {
        out.add(LogEntry(
          page: row.requireInt('page'),
          era: row.requireInt('era'),
          order: row.requireInt('order'),
          title: row.requireString('title'),
          text: row.requireString('text'),
        ));
      }
      return LogBook(out);
    } on ContentException catch (e) {
      // ignore: avoid_print
      print('logs.json 解析失败：$e');
      return LogBook.empty();
    }
  }
}
