/// 内容语言包：中文 JSONL 是源数据，英文包是 id → 文案映射。
/// id / 数值 / 效果 / 视觉字段全部保持源数据不变，只覆盖展示文案。
library;

import 'dart:convert';

import 'package:flutter/services.dart' show rootBundle;
import 'package:sim_core/sim_core.dart';

import 'logs.dart';

class LocalizedContent {
  const LocalizedContent(this.content, this.logs);

  final ContentBundle content;
  final LogBook logs;
}

class ContentI18n {
  static Future<Map<String, dynamic>> _load(String file) async {
    final String source = await rootBundle.loadString(file);
    return jsonDecode(source) as Map<String, dynamic>;
  }

  static String? _text(Map<String, dynamic> pack, String id, String field) {
    final Object? entry = pack[id];
    if (entry is! Map<String, dynamic>) return null;
    final Object? value = entry[field];
    return value is String && value.trim().isNotEmpty ? value : null;
  }

  /// 用英文语言包覆盖中文展示文案；缺项自动回退中文。
  static Future<LocalizedContent> english(
    ContentBundle content,
    LogBook logs,
  ) async {
    final Map<String, dynamic> eras =
        await _load('assets/content/en/eras.json');
    final Map<String, dynamic> generators =
        await _load('assets/content/en/generators.json');
    final Map<String, dynamic> nodes =
        await _load('assets/content/en/nodes.json');
    final Map<String, dynamic> achievements =
        await _load('assets/content/en/achievements.json');
    final Map<String, dynamic> logPack =
        await _load('assets/content/en/logs.json');

    return LocalizedContent(
      content.copyWith(
        eras: content.eras
            .map((Era e) => e.copyWith(name: _text(eras, e.id, 'name')))
            .toList(),
        generators: content.generators
            .map(
              (Generator g) => g.copyWith(
                name: _text(generators, g.id, 'name'),
                desc: _text(generators, g.id, 'desc'),
              ),
            )
            .toList(),
        nodes: content.nodes
            .map(
              (Node n) => n.copyWith(
                name: _text(nodes, n.id, 'name'),
                desc: _text(nodes, n.id, 'desc'),
              ),
            )
            .toList(),
        achievements: content.achievements
            .map(
              (Achievement a) => a.copyWith(
                name: _text(achievements, a.id, 'name'),
                desc: _text(achievements, a.id, 'desc'),
              ),
            )
            .toList(),
      ),
      LogBook(
        logs.entries
            .map(
              (LogEntry e) => e.copyWith(
                title: _text(logPack, 'p${e.page}_${e.order}', 'title'),
                text: _text(logPack, 'p${e.page}_${e.order}', 'text'),
              ),
            )
            .toList(),
      ),
    );
  }
}
