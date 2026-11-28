import 'package:flutter_test/flutter_test.dart';

import 'package:jkh_app/models.dart';
import 'package:jkh_app/parser.dart';
import 'package:jkh_app/server_info.dart';

/// Подпись под сервером: протокол, транспорт и защита — как в Happ/Incy.
void main() {
  Server single(String link) => parseSubscription(link).single;

  test('vless + tcp + tls', () {
    final server = single(
      'vless://11111111-1111-1111-1111-111111111111@de.example.com:443'
      '?security=tls&sni=de.example.com&type=tcp#Германия',
    );
    expect(serverSubtitle(server), 'VLESS · TCP · TLS');
  });

  test('vless + reality', () {
    final server = single(
      'vless://11111111-1111-1111-1111-111111111111@de.example.com:443'
      '?security=reality&sni=www.microsoft.com&fp=chrome'
      '&pbk=abcdefghijklmnopqrstuvwxyz0123456789ABCDEF&sid=0a1b&type=tcp#Германия',
    );
    expect(serverSubtitle(server), 'VLESS · TCP · REALITY');
  });

  test('vless + ws', () {
    final server = single(
      'vless://11111111-1111-1111-1111-111111111111@nl.example.com:443'
      '?security=tls&type=ws&path=%2Fws&host=nl.example.com#Нидерланды',
    );
    expect(serverSubtitle(server), 'VLESS · WS · TLS');
  });

  test('trojan + reality', () {
    final server = single(
      'trojan://pass@tr.example.com:443'
      '?security=reality&sni=tr.example.com&fp=chrome'
      '&pbk=abcdefghijklmnopqrstuvwxyz0123456789ABCDEF#Турция',
    );
    expect(serverSubtitle(server), 'Trojan · TCP · REALITY');
  });

  test('hysteria2 — без транспорта и TLS в подписи', () {
    final server = single(
      'hysteria2://pass@fi.example.com:5443?sni=fi.example.com#Финляндия',
    );
    expect(serverSubtitle(server), 'Hysteria2');
  });

  test('shadowsocks', () {
    final server = single(
      'ss://YWVzLTI1Ni1nY206UGFzc3dvcmQx@us.example.com:8388#США',
    );
    expect(serverSubtitle(server), 'Shadowsocks');
  });

  test('балансер и заглушка без подписи не остаются', () {
    const balancer = '''
    {
      "remarks": "🇪🇺 Автовыбор",
      "routing": {"rules": [], "balancers": [{"tag": "AutoSelect"}]},
      "outbounds": [
        {"protocol": "vless", "tag": "proxy", "settings": {"vnext": [
          {"address": "de.example.com", "port": 443, "users": [{"id": "u"}]}
        ]}},
        {"protocol": "freedom", "tag": "direct"}
      ]
    }''';
    expect(serverSubtitle(single(balancer)), 'Балансер');

    const stub = '''
    {
      "remarks": "❗️ Сообщение",
      "routing": {"rules": []},
      "outbounds": [
        {"protocol": "freedom", "tag": "direct"}
      ]
    }''';
    expect(serverSubtitle(single(stub)), '');
  });

  test('сервер из Xray-JSON получает подпись из профиля', () {
    const profile = '''
    {
      "remarks": "🇲🇩 Молдова",
      "routing": {"rules": []},
      "outbounds": [
        {"protocol": "vless", "tag": "proxy", "settings": {"vnext": [
          {"address": "md.example.com", "port": 443, "users": [{"id": "u"}]}
        ]}, "streamSettings": {"network": "httpupgrade", "security": "tls",
          "httpupgradeSettings": {"path": "/", "host": "dl.google.com"},
          "tlsSettings": {"serverName": "md.example.com"}}},
        {"protocol": "freedom", "tag": "direct"}
      ]
    }''';
    expect(serverSubtitle(single(profile)), 'VLESS · HTTPUpgrade · TLS');
  });
}
