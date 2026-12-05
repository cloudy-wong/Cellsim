/// 回归：中文界面下必须有 MaterialLocalizations。
///
/// v1.13.10 的 i18n 提交给 `MaterialApp` 设了 `locale: zh`，但没有注册
/// `GlobalMaterialLocalizations`，导致 `MaterialLocalizations.of` 返回 null，
/// 离线结算/设置等任何 `showDialog` 在桌面端启动时抛 null check。
/// 这条用应用同一份 delegates 常量把该类问题钉住。
library;

import 'package:cellsim/main.dart' show kAppLocalizationsDelegates;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('zh locale 能解析出 MaterialLocalizations', (WidgetTester tester) async {
    MaterialLocalizations? localizations;
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('zh'),
        supportedLocales: const <Locale>[Locale('zh'), Locale('en')],
        localizationsDelegates: kAppLocalizationsDelegates,
        home: Builder(
          builder: (BuildContext context) {
            localizations = MaterialLocalizations.of(context);
            return const SizedBox.shrink();
          },
        ),
      ),
    );
    expect(localizations, isNotNull);
  });
}
