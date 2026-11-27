import 'package:flutter_test/flutter_test.dart';

import 'package:jkh_app/parser.dart';
import 'package:jkh_app/vpn_config.dart';

/// Профиль Xray JSON — одна строка списка. Балансер профиля («Автовыбор»,
/// «Торрент») остаётся в конфиге, поэтому одно подключение выбирает узел само.
void main() {
  const profile = '''
  {
    "remarks": "🇪🇺 Автовыбор",
    "routing": {
      "balancers": [{"tag": "AutoSelect", "selector": ["de", "nl"]}],
      "rules": [
        {"type": "field", "domain": ["domain:ru"], "outboundTag": "direct"},
        {"type": "field", "balancerTag": "AutoSelect"}
      ]
    },
    "outbounds": [
      {"protocol": "vless", "tag": "de", "settings": {"vnext": [
        {"address": "de.example.com", "port": 443, "users": [{"id": "u1"}]}
      ]}},
      {"protocol": "vless", "tag": "nl", "settings": {"vnext": [
        {"address": "nl.example.com", "port": 443, "users": [{"id": "u2"}]}
      ]}},
      {"protocol": "freedom", "tag": "direct"},
      {"protocol": "blackhole", "tag": "block"}
    ]
  }''';

  test('профиль с балансером — одна строка', () {
    final servers = parseSubscription('[$profile]');

    expect(servers, hasLength(1));
    expect(servers.single.name, '🇪🇺 Автовыбор');
    expect(servers.single.host, 'de.example.com');
    expect(servers.single.isBalancer, isTrue);
  });

  test('подключение сохраняет все узлы, балансер и правила профиля', () {
    final server = parseSubscription('[$profile]').single;
    final config = tunnelConfig(server, windows: false);

    final outbounds = (config['outbounds'] as List).cast<Map>();
    expect(outbounds.map((o) => o['tag']), ['de', 'nl', 'direct', 'block']);

    final routing = config['routing'] as Map;
    expect(routing['balancers'], isNotEmpty);
    final rules = (routing['rules'] as List).cast<Map>();
    expect(rules[1]['balancerTag'], 'AutoSelect');
  });

  test('строки с одинаковым адресом не склеиваются', () {
    const lines = '''
vless://uuid@0.0.0.0:62862?security=tls#❗️ первое
vless://uuid@0.0.0.0:62862?security=tls#❗️ второе''';

    final servers = parseSubscription(lines);
    expect(servers, hasLength(2));
    expect(servers.map((s) => s.name), ['❗️ первое', '❗️ второе']);
  });
}
