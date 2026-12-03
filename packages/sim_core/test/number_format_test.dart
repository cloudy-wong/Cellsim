import 'package:sim_core/sim_core.dart';
import 'package:test/test.dart';

void main() {
  group('F1 formatNumber', () {
    test('<1000 显示整数', () {
      expect(formatNumber(0), '0');
      expect(formatNumber(1), '1');
      expect(formatNumber(999), '999');
      expect(formatNumber(999.4), '999');
      expect(formatNumber(999.6), '1000');
    });

    test('K/M/B/T/Qa/Qi 后缀', () {
      expect(formatNumber(1000), '1.0K');
      expect(formatNumber(1234), '1.23K');
      expect(formatNumber(1500000), '1.5M');
      expect(formatNumber(2.5e9), '2.5B');
      expect(formatNumber(3e12), '3.0T');
      expect(formatNumber(4e15), '4.0Qa');
      expect(formatNumber(5e18), '5.0Qi');
    });

    test('≥1e33 用科学计数', () {
      expect(formatNumber(1e33), '1.00e33');
      expect(formatNumber(1.23e40), '1.23e40');
    });

    test('绝不出现长小数串', () {
      final String s = formatNumber(123456789.123456789);
      expect(s, isNot(contains('123456789.1')));
      expect(s.length, lessThan(10));
      expect(s, '123.46M');
    });

    test('负数与特殊值', () {
      expect(formatNumber(-1234), '-1.23K');
      expect(formatNumber(double.nan), '—');
      expect(formatNumber(double.infinity), '∞');
      expect(formatNumber(double.negativeInfinity), '-∞');
    });

    test('进位边界不出现 1000.0K', () {
      // 999999.9 四舍五入到两位小数会变成 1000.00K，必须提级
      expect(formatNumber(999999.9), '1.0M');
      // 但 999990 显示 999.99K 是准确的，不应为了整齐而抬成 1.0M
      expect(formatNumber(999990), '999.99K');
      for (double v = 999990; v < 1000000; v += 1111) {
        expect(formatNumber(v), isNot(contains('1000')));
      }
    });

    test('formatRate 带 /s', () {
      expect(formatRate(0.5), '0.5/s');
      expect(formatRate(1200), '1.2K/s');
    });

    test('formatDuration', () {
      expect(formatDuration(0), '0s');
      expect(formatDuration(45), '45s');
      expect(formatDuration(90), '1m 30s');
      expect(formatDuration(120), '2m');
      expect(formatDuration(3700), '1h 1m');
    });
  });
}
