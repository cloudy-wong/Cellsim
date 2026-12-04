/// 轻量本地化层：中文字符串是源语言键，英文包是「中文原文 → 英文」映射。
///
/// 这样新增语言只需增加一份 `assets/i18n/<locale>.json`，不改 UI 代码。
library;

import 'dart:convert';

import 'package:flutter/services.dart' show rootBundle;

class LanguagePack {
  LanguagePack(this.locale, this._dict);

  /// 当前生效的语言包。默认中文（无映射，原文直出）。
  static LanguagePack current = LanguagePack('zh', <String, String>{});

  /// 已加载的语言包缓存，避免切换语言时重复读盘。
  static final Map<String, Map<String, String>> _cache =
      <String, Map<String, String>>{};

  final String locale;
  final Map<String, String> _dict;

  String translate(String source) => _dict[source] ?? source;

  /// 加载并激活语言。`zh` 直接回到源语言。
  static Future<void> load(String locale) async {
    if (locale == 'zh') {
      current = LanguagePack('zh', <String, String>{});
      return;
    }
    final Map<String, String>? cached = _cache[locale];
    if (cached != null) {
      current = LanguagePack(locale, cached);
      return;
    }
    try {
      final String source =
          await rootBundle.loadString('assets/i18n/$locale.json');
      final Map<String, dynamic> raw =
          jsonDecode(source) as Map<String, dynamic>;
      final Map<String, String> dict = <String, String>{
        for (final MapEntry<String, dynamic> e in raw.entries)
          e.key: e.value.toString(),
      };
      _cache[locale] = dict;
      current = LanguagePack(locale, dict);
    } catch (_) {
      // 缺语言包时退回中文，不让界面空白。
      current = LanguagePack('zh', <String, String>{});
    }
  }
}

/// UI 文案快捷入口：`tr('观测')`。
String tr(String source) => LanguagePack.current.translate(source);
