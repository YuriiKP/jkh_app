import 'package:flutter_test/flutter_test.dart';

import 'package:jkh_app/parser.dart';

/// Всё, что пришло в подписке, становится обычной строкой списка — без
/// отдельной категории служебных и без склейки одинаковых адресов.
void main() {
  const stub = '''
  {
    "remarks": "❗️ У вас закончилась подписка ❗️",
    "routing": {"rules": []},
    "outbounds": [
      {"protocol": "vless", "tag": "proxy", "settings": {"vnext": [
        {"address": "0.0.0.0", "port": 62862, "users": [{"id": "uuid-1"}]}
      ]}},
      {"protocol": "freedom", "tag": "direct"}
    ]
  }''';

  const real = '''
  {
    "remarks": "🇩🇪 Германия | VLESS",
    "routing": {"rules": []},
    "outbounds": [
      {"protocol": "vless", "tag": "proxy", "settings": {"vnext": [
        {"address": "de.example.com", "port": 443, "users": [{"id": "uuid-2"}]}
      ]}},
      {"protocol": "freedom", "tag": "direct"}
    ]
  }''';

  test('заглушка и настоящий сервер — две обычные строки', () {
    final servers = parseSubscription('[$stub, $real]');

    expect(servers, hasLength(2));
    expect(servers[0].name, contains('закончилась подписка'));
    expect(servers[0].host, isNull);
    expect(servers[1].host, 'de.example.com');
    expect(servers[1].port, 443);
  });

  test('профиль без адреса тоже строка списка', () {
    final servers = parseSubscription('''
    {
      "remarks": "❗️ Продлить можно в боте ❗️",
      "routing": {"rules": []},
      "outbounds": [{"protocol": "freedom", "tag": "direct"}]
    }''');

    expect(servers, hasLength(1));
    expect(servers.single.name, contains('Продлить'));
    expect(servers.single.host, isNull);
  });

  test('в профиле берётся первый настоящий адрес', () {
    final servers = parseSubscription('''
    {
      "remarks": "🇪🇺 Автовыбор",
      "routing": {"rules": [], "balancers": [{"tag": "AutoSelect"}]},
      "outbounds": [
        {"protocol": "vless", "tag": "proxy", "settings": {"vnext": [
          {"address": "0.0.0.0", "port": 62862, "users": [{"id": "uuid-3"}]},
          {"address": "de.example.com", "port": 443, "users": [{"id": "uuid-4"}]}
        ]}},
        {"protocol": "freedom", "tag": "direct"}
      ]
    }''');

    expect(servers, hasLength(1));
    expect(servers.single.host, 'de.example.com');
  });
}
