import 'package:flutter_test/flutter_test.dart';

import 'package:jkh_app/models.dart';
import 'package:jkh_app/parser.dart';
import 'package:jkh_app/store.dart';
import 'package:jkh_app/vpn_config.dart';

/// Правила Xray для маршрутизации отдельных приложений на Windows.
void main() {
  Server single(String link) => parseSubscription(link).single;

  const telegram = r'C:\Program Files\Telegram Desktop\Telegram.exe';
  const chrome = 'C:\\Program Files\\Google\\Chrome\\chrome.exe';

  test('имена exe вытаскиваются из путей', () {
    final rules = appRoutingRules(
      SplitMode.except,
      const [telegram, chrome, 'notepad.exe', ''],
      proxyTag: 'node',
      directTag: 'direct',
    );
    expect(rules, hasLength(1));
    expect(rules.first['process'], ['Telegram.exe', 'chrome.exe', 'notepad.exe']);
  });

  test('режим «кроме выбранных»: мимо VPN', () {
    final rules = appRoutingRules(
      SplitMode.except,
      const [telegram],
      proxyTag: 'node',
      directTag: 'app-direct',
    );
    expect(rules.single['outboundTag'], 'app-direct');
  });

  test('режим «только выбранные»: выбранные в туннель, остальное напрямую', () {
    final rules = appRoutingRules(
      SplitMode.only,
      const [telegram],
      proxyTag: 'node',
      directTag: 'app-direct',
    );
    expect(rules, hasLength(2));
    expect(rules.first['process'], ['Telegram.exe']);
    expect(rules.first['outboundTag'], 'node');
    expect(rules.last['network'], 'tcp,udp');
    expect(rules.last['outboundTag'], 'app-direct');
  });

  test('без режима или без приложений правил нет', () {
    expect(
      appRoutingRules(SplitMode.off, const [telegram],
          proxyTag: 'node', directTag: 'direct'),
      isEmpty,
    );
    expect(
      appRoutingRules(SplitMode.only, const [],
          proxyTag: 'node', directTag: 'direct'),
      isEmpty,
    );
  });

  Map<String, dynamic> configFor(
    Server server,
    SplitMode mode,
    List<String> apps,
  ) => tunnelConfig(
    server,
    windows: true,
    splitMode: mode,
    splitApps: apps,
  );

  test('одиночный сервер: direct-выход и правила добавляются', () {
    final server = single(
      'vless://11111111-1111-1111-1111-111111111111@de.example.com:443'
      '?security=tls&type=tcp#Германия',
    );
    final config = configFor(server, SplitMode.only, const [telegram]);
    final outbounds = config['outbounds'] as List;
    expect(outbounds.any((o) => o is Map && o['tag'] == 'jkh-app-direct'), isTrue);
    final rules = (config['routing'] as Map)['rules'] as List;
    expect(rules.first['process'], ['Telegram.exe']);
    expect(rules.first['outboundTag'], 'node');
  });

  test('профиль подписки: правила идут первыми, routing провайдера сохранён', () {
    const profile = '''
    {
      "remarks": "🇩🇪 Германия",
      "routing": {"domainStrategy": "IPOnDemand", "rules": [
        {"type": "field", "domain": ["geosite:geolocation-!cn"], "outboundTag": "proxy"}
      ]},
      "outbounds": [
        {"protocol": "vless", "tag": "proxy", "settings": {"vnext": [
          {"address": "de.example.com", "port": 443, "users": [{"id": "u"}]}
        ]}},
        {"protocol": "freedom", "tag": "direct"}
      ]
    }''';
    final server = single(profile);
    final config = configFor(server, SplitMode.except, const [chrome]);
    final routing = config['routing'] as Map;

    expect(routing['domainStrategy'], 'IPOnDemand');
    final rules = routing['rules'] as List;
    expect((rules.first as Map)['process'], ['chrome.exe']);
    expect((rules.first as Map)['outboundTag'], 'jkh-app-direct');
    // Правило провайдера осталось.
    expect(rules.length, 2);

    final outbounds = config['outbounds'] as List;
    expect(
      outbounds.any((o) => o is Map && o['tag'] == 'jkh-app-direct'),
      isTrue,
    );
  });

  test('на Android правила процессов в конфиг не попадают', () {
    final server = single(
      'vless://11111111-1111-1111-1111-111111111111@de.example.com:443'
      '?security=tls&type=tcp#Германия',
    );
    final config = tunnelConfig(
      server,
      windows: false,
      splitMode: SplitMode.only,
      splitApps: const [telegram],
    );
    expect(config.containsKey('routing'), isFalse);
  });
}
