import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'package:jkh_app/parser.dart';
import 'package:jkh_app/routing_profile.dart';

/// Профиль маршрутизации понимаем в любом формате: Happ и Incy присылают его
/// по-разному, а конфиг провайдера без геофайлов не запускается.
void main() {
  const json =
      '{"Name":"Smart Routes","Geoipurl":"https://example.com/geoip.dat",'
      '"Geositeurl":"https://example.com/geosite.dat","LastUpdated":"1795983828"}';
  final payload = base64Encode(utf8.encode(json));

  test('happ://routing/onadd', () {
    final profile = parseRoutingProfile('happ://routing/onadd/$payload');
    expect(profile, isNotNull);
    expect(profile!.name, 'Smart Routes');
    expect(profile.enabled, isTrue);
    expect(profile.geoipUrl, 'https://example.com/geoip.dat');
    expect(profile.geositeUrl, 'https://example.com/geosite.dat');
    expect(profile.lastUpdated, 1795983828);
    expect(profile.hasBothGeos, isTrue);
  });

  test('incy://routing/add и любая схема', () {
    for (final value in [
      'incy://routing/add/$payload',
      '://routing/onadd/$payload',
      payload,
      '  happ://routing/onadd/$payload  ',
    ]) {
      final profile = parseRoutingProfile(value);
      expect(profile?.geositeUrl, 'https://example.com/geosite.dat',
          reason: value);
    }
  });

  test('base64 без выравнивания и url-safe вариант', () {
    final urlSafe = payload.replaceAll('+', '-').replaceAll('/', '_').replaceAll('=', '');
    expect(
      parseRoutingProfile('happ://routing/onadd/$urlSafe')?.name,
      'Smart Routes',
    );
  });

  test('off отключает маршрутизацию', () {
    final profile = parseRoutingProfile('off');
    expect(profile, isNotNull);
    expect(profile!.enabled, isFalse);

    final link = parseRoutingProfile('incy://routing/off');
    expect(link!.enabled, isFalse);
  });

  test('строку берём из тела текстовой подписки', () {
    const body = 'vless://uuid@server1:443?security=tls#Server1\n'
        'happ://routing/onadd/PAYLOAD\n'
        'vmess://eyJhZGQiOiAic2VydmVyMiJ9';
    final filled = body.replaceFirst('PAYLOAD', payload);
    final profile = parseRoutingBody(filled);
    expect(profile?.name, 'Smart Routes');
  });

  test('мусор не превращается в профиль', () {
    expect(parseRoutingProfile(null), isNull);
    expect(parseRoutingProfile(''), isNull);
    expect(parseRoutingProfile('happ://routing/onadd/not-base64!!'), isNull);
    expect(parseRoutingBody('vless://uuid@server1:443'), isNull);
  });

  test('периодичность обновления гео из заголовка', () {
    expect(parseGeoUpdateHours('24'), 24);
    expect(parseGeoUpdateHours('0'), 0);
    expect(parseGeoUpdateHours('-1'), 0);
    expect(parseGeoUpdateHours('99999'), 0);
    expect(parseGeoUpdateHours(null), 0);
    expect(parseGeoUpdateHours('abc'), 0);
  });

  test('числовой LastUpdated не теряется', () {
    const numeric =
        '{"Name":"Smart Routes","Geoipurl":"https://example.com/geoip.dat",'
        '"Geositeurl":"https://example.com/geosite.dat","LastUpdated":1795983828}';
    final profile = parseRoutingProfile(
      'happ://routing/onadd/${base64Encode(utf8.encode(numeric))}',
    );
    expect(profile?.lastUpdated, 1795983828);
  });

  test('периодичность обновления гео из тела подписки', () {
    expect(parseGeoIntervalBody('#routing-geo-update-interval: 12'), 12);
    expect(parseGeoIntervalBody('routing-geo-update-interval=3'), 3);
    expect(parseGeoIntervalBody('vless://uuid@server:443'), 0);
  });

  test('профиль находится в base64-теле подписки', () {
    final source = 'vless://uuid@server1:443?security=tls#Server1\n'
        'happ://routing/onadd/$payload\n';
    final body = base64Encode(utf8.encode(source));

    expect(parseRoutingBody(body), isNull, reason: 'без разворачивания не видно');
    final profile = parseRoutingBody(subscriptionText(body));
    expect(profile?.name, 'Smart Routes');
  });

  test('профиль переживает сохранение и чтение', () {
    final profile = parseRoutingProfile('happ://routing/onadd/$payload');
    final restored = RoutingProfile.fromJson(profile!.toJson());
    expect(restored?.name, 'Smart Routes');
    expect(restored?.lastUpdated, 1795983828);
    expect(restored?.geoipUrl, 'https://example.com/geoip.dat');
  });
}
