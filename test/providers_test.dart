import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:jkh_app/home_screen.dart';
import 'package:jkh_app/main.dart';

/// Две подписки должны показываться двумя блоками, у каждого свои кнопки
/// пинга и обновления.
void main() {
  const first = '''
vless://11111111-1111-1111-1111-111111111111@a1.example.com:443?security=tls&type=tcp#🇩🇪 Первый А
vless://22222222-2222-2222-2222-222222222222@a2.example.com:443?security=tls&type=tcp#🇳🇱 Первый Б
''';
  const second = '''
vless://33333333-3333-3333-3333-333333333333@b1.example.com:443?security=tls&type=tcp#🇸🇪 Второй А
''';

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

  testWidgets('каждая подписка — свой блок со своими кнопками', (tester) async {
    SharedPreferences.setMockInitialValues({
      'sources': [first, second],
    });
    await tester.pumpWidget(const JkhApp());
    await tester.pump();
    await tester.pump();

    expect(find.byKey(const ValueKey('provider:$first')), findsOneWidget);
    expect(find.byKey(const ValueKey('provider:$second')), findsOneWidget);

    // Своя шапка с пингом и обновлением у каждого блока.
    expect(find.byTooltip('Пинг этой подписки'), findsNWidgets(2));
    expect(find.byTooltip('Обновить подписку'), findsNWidgets(2));

    Finder inBlock(String source, String text) => find.descendant(
      of: find.byKey(ValueKey('provider:$source')),
      matching: find.text(text),
    );

    // Серверы лежат каждый в своём блоке.
    expect(inBlock(first, 'Первый А'), findsOneWidget);
    expect(inBlock(first, 'Первый Б'), findsOneWidget);
    expect(inBlock(second, 'Второй А'), findsOneWidget);

    // Сворачивание блока скрывает только его серверы.
    final collapse = find.byTooltip('Свернуть подписку').first;
    await tester.ensureVisible(collapse);
    await tester.pumpAndSettle();
    await tester.tap(collapse);
    await tester.pump();
    expect(inBlock(first, 'Первый А'), findsNothing);
    expect(inBlock(second, 'Второй А'), findsOneWidget);

    // Поиск оставляет только блоки, где есть совпадения.
    await tester.enterText(find.byType(TextField), 'Второй');
    await tester.pump();
    expect(find.byKey(const ValueKey('provider:$first')), findsNothing);
    expect(find.byKey(const ValueKey('provider:$second')), findsOneWidget);

    // На Windows при старте запускается `xray.exe version`.
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(seconds: 2)),
    );
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 300));
    }
  });

  testWidgets('во время обновления блоки подписок уже видны', (tester) async {
    const source = 'https://p.example.com/sub/1';
    final gate = Completer<void>();
    debugSubscriptionClient = MockClient((request) async {
      await gate.future;
      return http.Response.bytes(utf8.encode(first), 200);
    });
    addTearDown(() => debugSubscriptionClient = null);
    SharedPreferences.setMockInitialValues({
      'sources': [source],
    });
    await tester.pumpWidget(const JkhApp());
    for (var i = 0; i < 3; i++) {
      await tester.pump();
    }

    // Пока подписка грузится — её блок уже на месте, с кружком обновления.
    final block = find.byKey(const ValueKey('provider:$source'));
    expect(block, findsOneWidget);
    expect(
      find.descendant(of: block, matching: find.text('p.example.com')),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: block,
        matching: find.byType(CircularProgressIndicator),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(of: block, matching: find.text('Первый А')),
      findsNothing,
    );

    // Загрузка закончилась — серверы появились, кружок сменился кнопкой.
    gate.complete();
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(
      find.descendant(
        of: block,
        matching: find.byType(CircularProgressIndicator),
      ),
      findsNothing,
    );
    expect(
      find.descendant(of: block, matching: find.text('Первый А')),
      findsOneWidget,
    );
    expect(find.byTooltip('Обновить подписку'), findsOneWidget);

    await tester.runAsync(
      () => Future<void>.delayed(const Duration(seconds: 2)),
    );
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 300));
    }
  });

  testWidgets('ошибка подписки в шапке — без курсива и без обрезки', (
    tester,
  ) async {
    // Валидный base64, но внутри не подписка — парсер вернёт понятную ошибку.
    const broken = 'aGVsbG8=';
    SharedPreferences.setMockInitialValues({
      'sources': [broken],
    });
    await tester.pumpWidget(const JkhApp());
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    final subtitle = tester.widget<Text>(
      find.textContaining('нет поддерживаемых серверов'),
    );
    expect(subtitle.style?.fontStyle, isNull, reason: 'без курсива');
    expect(subtitle.maxLines, isNull, reason: 'текст не обрезается');

    await tester.runAsync(
      () => Future<void>.delayed(const Duration(seconds: 2)),
    );
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 300));
    }
  });
}
