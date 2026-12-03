/// 数字格式化（F1）。UI 层只允许通过本文件把 double 变成字符串。
///
/// 规则：<1000 显示整数；≥1000 用 K/M/B/T/Qa/Qi；≥1e33 用科学计数；
/// 所有显示值保留 1–2 位小数；绝不出现 123456789.123456789 这类原始值。
library;

/// F1 规定的中文单语环境下的数量级后缀。
const List<String> kMagnitudeSuffixes = <String>['', 'K', 'M', 'B', 'T', 'Qa', 'Qi'];

/// 后缀能表达的最大量级（Qi = 1e18 的 1000 倍 = 1e21 起改用科学计数）。
const double _kSuffixCeiling = 1e33;

/// 把资源数值格式化为可显示的短字符串。
///
/// - `0` → `0`
/// - `999.6` → `1000`
/// - `1234` → `1.23K`
/// - `1.5e6` → `1.5M`
/// - `1e33` → `1.00e33`
String formatNumber(double value) {
  if (value.isNaN) return '—';
  if (value.isInfinite) return value.isNegative ? '-∞' : '∞';

  final bool negative = value < 0;
  double v = value.abs();

  if (v < 1000) {
    final String body = v.round().toString();
    return negative ? '-$body' : body;
  }

  if (v >= _kSuffixCeiling) {
    final String body = _scientific(v);
    return negative ? '-$body' : body;
  }

  int tier = 0;
  while (v >= 1000 && tier < kMagnitudeSuffixes.length - 1) {
    v /= 1000;
    tier++;
  }
  // 保留两位小数后仍会进位（如 999.999K → 1000.00K），此时再提一级
  if (v >= 999.995 && tier < kMagnitudeSuffixes.length - 1) {
    v /= 1000;
    tier++;
  }

  final String body = '${_trim(v)}${kMagnitudeSuffixes[tier]}';
  return negative ? '-$body' : body;
}

/// 每秒产出，固定带 `/s`。
///
/// 速率不能用 [formatNumber] 的小数规则：产出常小于 1（如 0.5/s），
/// 取整会把它显示成 1/s，直接误导玩家。故小于 1000 时保留至多两位小数。
String formatRate(double perSecond) {
  if (perSecond.isNaN) return '—/s';
  if (perSecond.isInfinite) return perSecond.isNegative ? '-∞/s' : '∞/s';
  if (perSecond.abs() < 1000) {
    final String body = _trim(perSecond);
    return '$body/s';
  }
  return '${formatNumber(perSecond)}/s';
}

/// 时长（秒）转「Ns」「Nm Ss」「Nh Nm」，用于 F2 的「预计 Ns 后可购买」。
String formatDuration(num seconds) {
  if (seconds.isNaN || seconds < 0) return '—';
  final int s = seconds.round();
  if (s < 60) return '${s}s';
  if (s < 3600) return '${s ~/ 60}m${s % 60 == 0 ? '' : ' ${s % 60}s'}';
  final int h = s ~/ 3600;
  final int m = (s % 3600) ~/ 60;
  return '${h}h${m == 0 ? '' : ' ${m}m'}';
}

String _trim(double v) {
  final String fixed = v.toStringAsFixed(2);
  if (!fixed.contains('.')) return fixed;
  String out = fixed.replaceFirst(RegExp(r'0+$'), '');
  if (out.endsWith('.')) out = out.substring(0, out.length - 1);
  if (!out.contains('.')) out = '$out.0';
  return out;
}

String _scientific(double v) {
  int exponent = 0;
  double mantissa = v;
  while (mantissa >= 10) {
    mantissa /= 10;
    exponent++;
  }
  while (mantissa < 1) {
    mantissa *= 10;
    exponent--;
  }
  return '${mantissa.toStringAsFixed(2)}e$exponent';
}
