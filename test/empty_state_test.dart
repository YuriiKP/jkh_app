import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:jkh_app/add_subscription.dart';
import 'package:jkh_app/main.dart';

/// Без провайдеров пустой список должен сразу предлагать добавить подписку.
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

  testWidgets('пустой экран открывает меню добавления подписки', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(const JkhApp());
    await tester.pump();
    await tester.pump();

    expect(find.text('Пока нет серверов'), findsOneWidget);

    final button = find.widgetWithText(FilledButton, 'Добавить подписку');
    await tester.ensureVisible(button);
    await tester.pumpAndSettle();
    await tester.tap(button);
    await tester.pumpAndSettle();

    expect(find.byType(AddSubscriptionDialog), findsOneWidget);

    // На Windows при старте запускается `xray.exe version` — даём процессу
    // завершиться, иначе flutter_test поймает pending timer.
    await tester.runAsync(() => Future<void>.delayed(const Duration(seconds: 2)));
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 300));
    }
  });
}
