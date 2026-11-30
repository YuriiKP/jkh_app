import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:jkh_app/app_theme.dart';
import 'package:jkh_app/main.dart';

/// Переключатели в настройках не должны дёргать тему: раньше интерфейс
/// мигал светлым, потому что палитра бумаги сравнивала цвета темы, а та
/// в этот момент была промежуточной после анимации [ThemeData.lerp].
void main() {
  setUp(() {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    for (final name in [
      'com.llfbandit.app_links/messages',
      'com.llfbandit.app_links/events',
    ]) {
      messenger.setMockMethodCallHandler(
        MethodChannel(name),
        (call) async => null,
      );
    }
  });

  Future<void> openSettings(WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({'darkTheme': true});
    await tester.pumpWidget(const JkhApp());
    await tester.pump();
    await tester.pump();
    await tester.tap(find.byTooltip('Настройки'));
    await tester.pumpAndSettle();
  }

  testWidgets('переключатель не меняет тёмную тему на светлую', (tester) async {
    await openSettings(tester);

    await tester.tap(find.byType(SwitchListTile).first);
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      expect(
        paperIsDark(tester.element(find.byType(Scaffold).first)),
        isTrue,
        reason: 'кадр $i после переключения стал светлым',
      );
    }
    await tester.runAsync(() => Future<void>.delayed(const Duration(seconds: 2)));
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 300));
    }
  });

  testWidgets('смена темы в списке переключает палитру', (tester) async {
    await openSettings(tester);

    final themeValue = find.text('Тёмная');
    await tester.ensureVisible(themeValue);
    await tester.pumpAndSettle();
    await tester.tap(themeValue);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Светлая').last);
    await tester.pumpAndSettle();

    expect(
      paperIsDark(tester.element(find.byType(Scaffold).first)),
      isFalse,
    );
    await tester.runAsync(() => Future<void>.delayed(const Duration(seconds: 2)));
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 300));
    }
  });
}
