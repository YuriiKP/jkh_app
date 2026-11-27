import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'package:jkh_app/models.dart';
import 'package:jkh_app/parser.dart';
import 'package:jkh_app/server_link.dart';

/// Сервер -> ссылка-URI. Круговой тест: ссылка из парсера, потом обратно в
/// парсер — конфиг сервера должен получиться тем же.
void main() {
  Server single(String link) {
    final servers = parseSubscription(link);
    expect(servers, hasLength(1), reason: 'ссылка должна парситься: $link');
    return servers.single;
  }

  void expectRoundTrip(String link, {String? expectPrefix}) {
    final server = single(link);
    final generated = serverLink(server);
    expect(generated, isNotNull, reason: 'ссылка не сгенерирована для $link');
    if (expectPrefix != null) {
      expect(generated, startsWith(expectPrefix));
    }
    final again = single(generated!);
    expect(again.host, server.host);
    expect(again.port, server.port);
    expect(
      jsonEncode(again.outbound),
      jsonEncode(server.outbound),
      reason: 'конфиг после круга должен совпасть:\n$generated',
    );
  }

  test('vless + reality + grpc', () {
    expectRoundTrip(
      'vless://11111111-1111-1111-1111-111111111111@de.example.com:443'
      '?encryption=none&security=reality&sni=www.microsoft.com&fp=chrome'
      '&pbk=abcdefghijklmnopqrstuvwxyz0123456789ABCDEF&sid=0a1b&spx=%2F'
      '&type=grpc&serviceName=jkh&mode=multi#🇩🇪 Германия',
      expectPrefix: 'vless://',
    );
  });

  test('vless + tls + ws + flow', () {
    expectRoundTrip(
      'vless://22222222-2222-2222-2222-222222222222@nl.example.com:8443'
      '?encryption=none&security=tls&sni=nl.example.com&fp=chrome'
      '&alpn=h2%2Chttp%2F1.1&type=ws&path=%2Fws&host=cdn.example.com'
      '&flow=xtls-rprx-vision#🇳🇱 Нидерланды',
      expectPrefix: 'vless://',
    );
  });

  test('trojan + tls', () {
    expectRoundTrip(
      'trojan://secret-pass@tr.example.com:443'
      '?security=tls&sni=tr.example.com&fp=firefox&type=tcp&headerType=http'
      '&path=%2Fapp&host=tr.example.com#🇹🇷 Турция',
      expectPrefix: 'trojan://',
    );
  });

  test('hysteria2 с обфускацией', () {
    expectRoundTrip(
      'hysteria2://AuthPass123@fi.example.com:5443'
      '?obfs=salamander&obfs-password=ObfsPass456&sni=fi.example.com'
      '&alpn=h3#🇫🇮 Финляндия',
      expectPrefix: 'hysteria2://',
    );
  });

  test('vmess + ws', () {
    final payload = base64.encode(
      utf8.encode(
        jsonEncode({
          'v': '2',
          'ps': 'Швеция',
          'add': 'se.example.com',
          'port': '443',
          'id': '33333333-3333-3333-3333-333333333333',
          'aid': '0',
          'scy': 'auto',
          'net': 'ws',
          'type': 'none',
          'host': 'se.example.com',
          'path': '/vm',
          'tls': 'tls',
          'sni': 'se.example.com',
        }),
      ),
    );
    expectRoundTrip('vmess://$payload#🇸🇪 Швеция', expectPrefix: 'vmess://');
  });

  test('shadowsocks', () {
    expectRoundTrip(
      'ss://${base64.encode(utf8.encode('aes-256-gcm:Password1'))}'
      '@us.example.com:8388#🇺🇸 США',
      expectPrefix: 'ss://',
    );
  });

  test('сервер из Xray-JSON (профиль) тоже даёт ссылку', () {
    const profile = '''
    {
      "remarks": "🇩🇪 Германия | VLESS",
      "routing": {"rules": []},
      "outbounds": [
        {"protocol": "vless", "tag": "proxy", "settings": {"vnext": [
          {"address": "de.example.com", "port": 443, "users": [{"id": "uuid-9", "encryption": "none"}]}
        ]}, "streamSettings": {"network": "ws", "security": "tls",
          "wsSettings": {"path": "/ws", "host": "de.example.com"},
          "tlsSettings": {"serverName": "de.example.com", "fingerprint": "chrome", "alpn": []}}},
        {"protocol": "freedom", "tag": "direct"}
      ]
    }''';
    final server = single(profile);
    final link = serverLink(server);
    expect(link, isNotNull, reason: 'из профиля ссылка тоже собирается');
    expect(link, startsWith('vless://'));
    expect(link, contains('type=ws'));
    expect(link, contains('security=tls'));
    expect(link, contains('path=%2Fws'));
    expect(link, contains('sni=de.example.com'));
    final again = single(link!);
    expect(again.host, 'de.example.com');
    expect(again.port, 443);
  });

  test('у профиля-балансера ссылки нет', () {
    const profile = '''
    {
      "remarks": "🇪🇺 Автовыбор",
      "routing": {"rules": [], "balancers": [{"tag": "AutoSelect"}]},
      "outbounds": [
        {"protocol": "vless", "tag": "proxy", "settings": {"vnext": [
          {"address": "de.example.com", "port": 443, "users": [{"id": "uuid-1"}]}
        ]}},
        {"protocol": "freedom", "tag": "direct"}
      ]
    }''';
    expect(serverLink(single(profile)), isNull);
  });
}
