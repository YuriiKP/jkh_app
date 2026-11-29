import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:jkh_app/geo_store.dart';
import 'package:jkh_app/parser.dart';
import 'package:jkh_app/routing_profile.dart';

/// Диплинки приложения: добавление подписки и профиля маршрутизации.
void main() {
  const profileJson =
      '{"Name":"Smart Routes","Geoipurl":"https://example.com/geoip.dat",'
      '"Geositeurl":"https://example.com/geosite.dat","LastUpdated":"1795983828"}';
  final payload = base64Encode(utf8.encode(profileJson));

  group('маршрутизация', () {
    test('jkh://routing/onadd добавляет профиль', () {
      final link = parseRoutingDeepLink('jkh://routing/onadd/$payload');
      expect(link, isNotNull);
      expect(link!.off, isFalse);
      expect(link.profile?.name, 'Smart Routes');
      expect(link.profile?.geositeUrl, 'https://example.com/geosite.dat');
    });

    test('jkh://routing/add и чужая схема (Incy/Happ)', () {
      for (final value in [
        'jkh://routing/add/$payload',
        'incy://routing/onadd/$payload',
        'happ://routing/onadd/$payload',
        'Jkh://Routing/OnAdd/$payload',
      ]) {
        expect(parseRoutingDeepLink(value)?.profile?.name, 'Smart Routes',
            reason: value);
      }
    });

    test('jkh://routing/off выключает маршрутизацию', () {
      final link = parseRoutingDeepLink('jkh://routing/off');
      expect(link?.off, isTrue);
      expect(link?.profile, isNull);
    });

    test('чужие и битые ссылки не считаются маршрутизацией', () {
      expect(parseRoutingDeepLink('jkh://import?url=https://a.example/sub'),
          isNull);
      expect(parseRoutingDeepLink('jkh://routing/onadd/не-base64'), isNull);
      expect(parseRoutingDeepLink('jkh://routing'), isNull);
      expect(parseRoutingDeepLink(''), isNull);
      expect(parseRoutingDeepLink('https://example.com'), isNull);
    });
  });

  group('подписка', () {
    test('jkh://add/<url> и jkh://import?url=', () {
      expect(importPayload('jkh://add/https://example.com/sub'),
          'https://example.com/sub');
      expect(
        importPayload('jkh://import?url=https%3A%2F%2Fexample.com%2Fsub'),
        'https://example.com/sub',
      );
      expect(
        importPayload('jkh://import?data=https%3A%2F%2Fexample.com%2Fsub'),
        'https://example.com/sub',
      );
    });

    test('прямая ссылка на сервер тоже подходит', () {
      const server = 'vless://uuid@example.com:443?security=tls#Test';
      expect(importPayload('jkh://add/$server'), server);
    });

    test('чужие схемы импорта поддерживаются', () {
      expect(importPayload('happ://add/https://example.com/sub'),
          'https://example.com/sub');
      expect(importPayload('v2raytun://import?url=https://example.com/sub'),
          'https://example.com/sub');
    });

    test('мусор не превращается в подписку', () {
      expect(importPayload('https://example.com/other'), isNull);
      expect(importPayload('jkh://add/foo'), isNull);
    });
  });

  group('общий профиль из диплинка', () {
    late Directory root;

    setUp(() {
      SharedPreferences.setMockInitialValues({});
      root = Directory.systemTemp.createTempSync('jkh-geo-global-');
    });

    tearDown(() {
      try {
        root.deleteSync(recursive: true);
      } catch (_) {}
    });

    RoutingProfile profile(String name) => RoutingProfile(
      name: name,
      geoipUrl: 'https://example.com/geoip.dat',
      geositeUrl: 'https://example.com/geosite.dat',
      lastUpdated: 100,
    );

    Future<GeoStore> store() => GeoStore.openForTest(
      root,
      download: (url) async => [1, 2, 3],
    );

    test('применяется к подписке без своего профиля', () async {
      final geo = await store();
      await geo.applyProfile(GeoStore.globalKey, profile('Global'));

      expect(geo.assetDirFor('https://provider.example/sub'), isNotNull);
    });

    test('свой профиль подписки важнее общего', () async {
      final geo = await store();
      await geo.applyProfile(GeoStore.globalKey, profile('Global'));
      final own = await geo.applyProfile(
        'https://provider.example/sub',
        profile('Own'),
      );

      expect(geo.assetDirFor('https://provider.example/sub'), own.dir);
    });

    test('routing/off отключает использование геофайлов', () async {
      final geo = await store();
      await geo.applyProfile(GeoStore.globalKey, profile('Global'));
      expect(geo.assetDirFor('https://provider.example/sub'), isNotNull);

      await geo.setRoutingEnabled(false);
      expect(geo.assetDirFor('https://provider.example/sub'), isNull);

      await geo.setRoutingEnabled(true);
      expect(geo.assetDirFor('https://provider.example/sub'), isNotNull);
    });
  });
}
