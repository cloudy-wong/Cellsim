/// 主题令牌：一切颜色与字号都从 `assets/content/theme.json` 读，Dart 里不写死色值。
///
/// 唯一例外是 [Tokens.fallback]：资源加载失败时的兜底，避免白屏，
/// 且它的值必须与 theme.json 保持一致（有单测守着）。
library;

import 'dart:convert';

import 'package:material_ui/material_ui.dart';

class Tokens {
  const Tokens({
    required this.bg,
    required this.surface,
    required this.surfaceAlt,
    required this.line,
    required this.textPrimary,
    required this.textSecondary,
    required this.textDisabled,
    required this.protoplasm,
    required this.symbol,
    required this.positive,
    required this.warning,
    required this.danger,
    required this.eraAccent,
    required this.colorblind,
    required this.styles,
    required this.railWidth,
    required this.detailWidth,
    required this.thumbSize,
    required this.gridStep,
  });

  final Color bg;
  final Color surface;
  final Color surfaceAlt;
  final Color line;
  final Color textPrimary;
  final Color textSecondary;
  final Color textDisabled;
  final Color protoplasm;
  final Color symbol;
  final Color positive;
  final Color warning;
  final Color danger;

  /// 时代号 → 强调色。
  final Map<int, Color> eraAccent;

  /// 色盲模式的语义色覆盖（键名同 color 段）。
  final Map<String, Color> colorblind;

  /// 货币颜色。色盲模式下换成蓝-黄对，且调用处必须同时给出 φ/σ 字形（不靠色相单独区分）。
  Color currency({required bool isSymbol, required bool colorblind}) {
    if (colorblind) {
      return this.colorblind[isSymbol ? 'symbol' : 'protoplasm'] ??
          (isSymbol ? symbol : protoplasm);
    }
    return isSymbol ? symbol : protoplasm;
  }

  Color dangerFor(bool colorblind) =>
      colorblind ? (this.colorblind['danger'] ?? danger) : danger;

  /// display / headline / title / body / label 五档。
  final Map<String, TextStyle> styles;

  final double railWidth;
  final double detailWidth;
  final double thumbSize;
  final double gridStep;

  Color accentOf(int era) => eraAccent[era] ?? protoplasm;

  /// 等宽数字样式：所有数值文本必须走它（UI 规格 §4）。
  TextStyle numeric(TextStyle base) => base.copyWith(
    fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
  );

  static Tokens parse(String source) {
    final Map<String, dynamic> json =
        jsonDecode(source) as Map<String, dynamic>;
    final Map<String, dynamic> c = json['color'] as Map<String, dynamic>;
    final Map<String, dynamic> t = json['type'] as Map<String, dynamic>;
    final Map<String, dynamic> l = json['layout'] as Map<String, dynamic>;

    Color col(String key) => _hex(c[key] as String);

    final Map<String, Color> cb = <String, Color>{};
    final Object? cbRaw = json['colorblind'];
    if (cbRaw is Map<String, dynamic>) {
      cbRaw.forEach((String k, Object? v) {
        if (k.startsWith('_') || v is! String) return;
        cb[k] = _hex(v);
      });
    }

    final Map<int, Color> accents = <int, Color>{};
    (json['eraAccent'] as Map<String, dynamic>).forEach((String k, Object? v) {
      final int index = int.tryParse(k) ?? 0;
      if (index > 0 && v is String) accents[index] = _hex(v);
    });

    final Map<String, TextStyle> styles = <String, TextStyle>{};
    t.forEach((String key, Object? v) {
      final Map<String, dynamic> m = v as Map<String, dynamic>;
      styles[key] = TextStyle(
        fontSize: (m['size'] as num).toDouble(),
        fontWeight: _weight((m['weight'] as num).toInt()),
      );
    });

    return Tokens(
      bg: col('bg'),
      surface: col('surface'),
      surfaceAlt: col('surfaceAlt'),
      line: col('line'),
      textPrimary: col('textPrimary'),
      textSecondary: col('textSecondary'),
      textDisabled: col('textDisabled'),
      protoplasm: col('protoplasm'),
      symbol: col('symbol'),
      positive: col('positive'),
      warning: col('warning'),
      danger: col('danger'),
      eraAccent: accents,
      colorblind: cb,
      styles: styles,
      railWidth: (l['railWidth'] as num).toDouble(),
      detailWidth: (l['detailWidth'] as num).toDouble(),
      thumbSize: (l['thumbSize'] as num).toDouble(),
      gridStep: (l['gridStep'] as num).toDouble(),
    );
  }

  static Color _hex(String v) {
    final String s = v.replaceFirst('#', '');
    final int value = int.parse(s, radix: 16);
    return Color(s.length == 6 ? 0xFF000000 | value : value);
  }

  static FontWeight _weight(int w) => switch (w) {
    >= 700 => FontWeight.w700,
    >= 600 => FontWeight.w600,
    >= 500 => FontWeight.w500,
    _ => FontWeight.w400,
  };

  /// 资源缺失时的兜底，值与 theme.json 一致。
  static const Tokens fallback = Tokens(
    bg: Color(0xFF0B0F14),
    surface: Color(0xFF131A21),
    surfaceAlt: Color(0xFF1B242D),
    line: Color(0xFF2A3742),
    textPrimary: Color(0xFFE6EDF3),
    textSecondary: Color(0xFF93A1AE),
    textDisabled: Color(0xFF5A6672),
    protoplasm: Color(0xFF46C2B0),
    symbol: Color(0xFF9B8BD6),
    positive: Color(0xFF4CAF7D),
    warning: Color(0xFFD9A441),
    danger: Color(0xFFD9534F),
    colorblind: <String, Color>{
      'protoplasm': Color(0xFF56B4E9),
      'symbol': Color(0xFFF0E442),
      'positive': Color(0xFF009E73),
      'danger': Color(0xFFCC79A7),
    },
    eraAccent: <int, Color>{
      1: Color(0xFF3FBFA0),
      2: Color(0xFF46C2B0),
      3: Color(0xFF62C79A),
      4: Color(0xFF3E9BD6),
      5: Color(0xFF7FBF5A),
      6: Color(0xFFC9A24A),
      7: Color(0xFFC77FA0),
      8: Color(0xFF9B8BD6),
      9: Color(0xFFE0A458),
      10: Color(0xFFE8E4FF),
    },
    styles: <String, TextStyle>{
      'display': TextStyle(fontSize: 32, fontWeight: FontWeight.w700),
      'headline': TextStyle(fontSize: 24, fontWeight: FontWeight.w600),
      'title': TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
      'body': TextStyle(fontSize: 15, fontWeight: FontWeight.w400),
      'label': TextStyle(fontSize: 12, fontWeight: FontWeight.w500),
    },
    railWidth: 72,
    detailWidth: 320,
    thumbSize: 64,
    gridStep: 28,
  );
}
