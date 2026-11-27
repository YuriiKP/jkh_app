import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:jkh_app/home_screen.dart';
import 'package:jkh_app/main.dart';

/// Подписка, добавленная до обновления, должна продолжить ходить со своим
/// прежним HWID, чтобы провайдер не увидел новое устройство.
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

  testWidgets('существующая подписка сохраняет старый hex-HWID', (tester) async {
    // Закрытый порт: запрос падает сразу, сеть не нужна.
    const source = 'https://127.0.0.1:9/sub/existing';
    SharedPreferences.setMockInitialValues({
      'sources': [source],
      'darkTheme': true,
    });

    await tester.pumpWidget(const JkhApp());
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    final prefs = await SharedPreferences.getInstance();
    final hwid = prefs.getString('hwid:${sourceOrigin(source)}');
    expect(hwid, isNotNull, reason: 'HWID должен быть сохранён до обновления');
    expect(
      hwid,
      matches(RegExp(r'^[0-9a-f]{64}$')),
      reason: 'прежний формат сохраняется, устройство не «новое»',
    );

    await tester.runAsync(() => Future<void>.delayed(const Duration(seconds: 2)));
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 300));
    }
  });
}
