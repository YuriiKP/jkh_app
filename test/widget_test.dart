import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:jkh_app/main.dart';

void main() {
  setUp(() {
    // В тестовом движке у app_links нет нативной части — глушим каналы.
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    for (final name in [
      'com.llfbandit.app_links/messages',
      'com.llfbandit.app_links/events',
    ]) {
      messenger.setMockMethodCallHandler(MethodChannel(name), (call) async => null);
    }
  });

  testWidgets('Jkh renders home screen', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(const JkhApp());
    await tester.pump();
    await tester.pump();

    expect(find.text('Jkh'), findsWidgets);
    expect(find.text('Серверы'), findsOneWidget);

    // На Windows экран при старте запускает `xray.exe version`; даём реальному
    // процессу завершиться, иначе flutter_test ловит pending timer.
    await tester.runAsync(() => Future<void>.delayed(const Duration(seconds: 2)));
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 300));
    }
  });
}
