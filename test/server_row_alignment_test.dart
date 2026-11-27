import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:jkh_app/main.dart';

/// Записи без флага (служебные сообщения, названия без эмодзи) должны
/// начинаться там же, где названия с флагом, — иначе список «прыгает».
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

  testWidgets('названия с флагом и без флага выровнены', (tester) async {
    const links = '''
vless://11111111-1111-1111-1111-111111111111@de.example.com:443?security=tls#🇩🇪 Германия
vless://22222222-2222-2222-2222-222222222222@nl.example.com:443?security=tls#Техническое сообщение''';
    SharedPreferences.setMockInitialValues({
      'sources': [links],
      'grouped': false,
    });

    await tester.pumpWidget(const JkhApp());
    await tester.pump();
    await tester.pump();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 300)),
    );
    await tester.pump();

    final flagged = tester.getTopLeft(
      find.descendant(
        of: find.byType(ListTile),
        matching: find.text('Германия'),
      ),
    );
    final plain = tester.getTopLeft(find.text('Техническое сообщение'));

    expect(
      flagged.dx,
      closeTo(plain.dx, 0.5),
      reason: 'запись без флага не должна съезжать влево',
    );

    // Дать реальному процессу версии ядра завершиться до конца теста.
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(seconds: 2)),
    );
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 300));
    }
  });
}
