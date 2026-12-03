/// A6 词表闭环（`docs/PROMPT-IDENTITY-2D.md` §7）：由 `tools/identity_lint.dart` 提供实现。
///
/// 为什么用测试驱动而不是 `dart run`：`identity_kernels.dart` / `identity_parts.dart`
/// 依赖 dart:ui 的 Path/Canvas，纯 Dart VM 跑不起来；`flutter test` 可以。
library;

import 'package:flutter_test/flutter_test.dart';

import '../tools/identity_lint.dart';

void main() {
  test('A6 词表闭环：名字注册、无孤儿、tuple 复用 ≤2、覆盖率达标', () {
    final int fail = runIdentityLint();
    expect(fail, 0, reason: 'A6 有 $fail 项不达标，见上表');
  });
}
