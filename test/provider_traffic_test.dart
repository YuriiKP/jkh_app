import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:jkh_app/home_screen.dart';
import 'package:jkh_app/main.dart';
import 'package:jkh_app/provider_traffic.dart';

/// Статистика провайдера: разбор `Subscription-Userinfo`, полоска в шапке.
void main() {
  group('разбор заголовка', () {
    test('upload/download/total/expire', () {
      final traffic = TrafficInfo.parse(
        'upload=1024; download=2086688291593; total=0; expire=1797038263',
      );
      expect(traffic, isNotNull);
      expect(traffic!.upload, 1024);
      expect(traffic.download, 2086688291593);
      expect(traffic.used, 1024 + 2086688291593);
      expect(traffic.unlimited, isTrue);
      expect(traffic.fraction, isNull);
      expect(traffic.expire, 1797038263);
    });

    test('лимит есть — считается доля расхода', () {
      final traffic = TrafficInfo.parse(
        'upload=536870912; download=1073741824; total=3221225472',
      )!;
      expect(traffic.used, 1610612736);
      expect(traffic.unlimited, isFalse);
      expect(traffic.fraction, closeTo(0.5, 1e-9));
    });

    test('регистр, пробелы и мусор не мешают', () {
      final traffic = TrafficInfo.parse(
        ' Upload = 0 ; DOWNLOAD=100; total=200; foo=bar; ',
      )!;
      expect(traffic.used, 100);
      expect(traffic.fraction, closeTo(0.5, 1e-9));
    });

    test('пустое или непонятное значение — null', () {
      expect(TrafficInfo.parse(null), isNull);
      expect(TrafficInfo.parse('   '), isNull);
      expect(TrafficInfo.parse('garbage'), isNull);
      expect(TrafficInfo.parse('foo=1; bar=2'), isNull);
    });

    test('только срок подписки — тоже данные', () {
      final traffic = TrafficInfo.parse('expire=1797038263')!;
      expect(traffic.used, 0);
      expect(traffic.total, 0);
      expect(traffic.hasData, isTrue);
      expect(traffic.expired, isFalse);
    });

    test('истёкшая подписка', () {
      final past = DateTime.now().millisecondsSinceEpoch ~/ 1000 - 60;
      expect(TrafficInfo.parse('total=1; expire=$past')!.expired, isTrue);
    });
  });

  group('форматирование', () {
    test('байты в единицы', () {
      expect(formatTrafficBytes(0), '0 Б');
      expect(formatTrafficBytes(512 * 1024), '512 КБ');
      expect(formatTrafficBytes(3 * 1024 * 1024 * 1024), '3 ГБ');
      expect(formatTrafficBytes(1536 * 1024), '1,5 МБ');
      expect(formatTrafficBytes(2086688291593), '1,9 ТБ');
    });

    test('дата окончания', () {
      final date = DateTime.fromMillisecondsSinceEpoch(1797038263 * 1000);
      String two(int v) => v.toString().padLeft(2, '0');
      expect(
        formatTrafficExpire(1797038263),
        '${two(date.day)}.${two(date.month)}.${date.year}',
      );
      expect(formatTrafficExpire(0), '');
    });
  });

  testWidgets('полоска: израсходовано / ∞', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: ProviderTrafficBar(
            traffic: TrafficInfo(download: 2086688291593),
          ),
        ),
      ),
    );
    expect(find.text('1,9 ТБ / ∞'), findsOneWidget);
    expect(
      tester
          .widget<LinearProgressIndicator>(find.byType(LinearProgressIndicator))
          .value,
      1,
    );
  });

  testWidgets('полоска: лимит и срок подписки', (tester) async {
    final expire = DateTime.now()
        .add(const Duration(days: 30))
        .millisecondsSinceEpoch ~/ 1000;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ProviderTrafficBar(
            traffic: TrafficInfo(
              download: 1610612736,
              total: 3221225472,
              expire: expire,
            ),
          ),
        ),
      ),
    );
    expect(find.text('1,5 ГБ / 3 ГБ'), findsOneWidget);
    expect(find.textContaining('до '), findsOneWidget);
    expect(
      tester.widget<LinearProgressIndicator>(
        find.byType(LinearProgressIndicator),
      ).value,
      closeTo(0.5, 1e-9),
    );
  });

  group('в шапке провайдера', () {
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

    tearDown(() => debugSubscriptionClient = null);

    testWidgets('трафик из заголовка подписки виден в блоке', (tester) async {
      const source = 'https://provider.example/sub/1';
      const body = '''
vless://11111111-1111-1111-1111-111111111111@a1.example.com:443?security=tls&type=tcp#🇩🇪 Первый А
''';
      debugSubscriptionClient = MockClient((request) async {
        return http.Response.bytes(
          utf8.encode(body),
          200,
          headers: {
            'content-type': 'text/plain; charset=utf-8',
            'profile-title': 'base64:${base64.encode(utf8.encode('Провайдер'))}',
            'subscription-userinfo':
                'upload=0; download=2086688291593; total=0; expire=0',
          },
        );
      });
      SharedPreferences.setMockInitialValues({
        'sources': [source],
      });
      await tester.pumpWidget(const JkhApp());
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }

      expect(find.text('Провайдер'), findsOneWidget);
      expect(find.text('1,9 ТБ / ∞'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('provider:$source')),
          matching: find.byType(ProviderTrafficBar),
        ),
        findsOneWidget,
      );

      await tester.runAsync(
        () => Future<void>.delayed(const Duration(seconds: 2)),
      );
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 300));
      }
    });
  });
}
