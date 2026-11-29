import 'package:flutter_test/flutter_test.dart';

import 'package:jkh_app/parser.dart';
import 'package:jkh_app/vpn_config.dart';

/// Правила подписки не переписываем: если Xray не может запустить конфиг,
/// приложение показывает его ошибку, а не подменяет правила.
void main() {
  Map<String, dynamic> configFor(String profile) {
    final server = parseSubscription(profile).single;
    return tunnelConfig(server, windows: true);
  }

  const profile = '''
  {
    "remarks": "Suno",
    "dns": {"hosts": {"geosite:win-spy": "127.0.0.1"},
            "servers": [{"port": 53, "address": "8.8.8.8", "domains": ["geosite:twitch-ads"]}]},
    "routing": {"rules": [
      {"type": "field", "domain": ["geosite:torrent"], "outboundTag": "direct"},
      {"type": "field", "ip": ["geoip:direct"], "outboundTag": "block"},
      {"type": "field", "balancerTag": "AutoSelect"}
    ]},
    "outbounds": [
      {"protocol": "vless", "tag": "proxy", "settings": {"vnext": [
        {"address": "de.example.com", "port": 443, "users": [{"id": "u"}]}
      ]}, "streamSettings": {"network": "tcp", "security": "tls"}},
      {"protocol": "freedom", "tag": "direct"}
    ]
  }''';

  test('правила, dns.hosts и dns.servers остаются как в подписке', () {
    final config = configFor(profile);

    final rules = ((config['routing'] as Map)['rules'] as List).cast<Map>();
    expect(rules, hasLength(3));
    expect(rules[0]['domain'], ['geosite:torrent']);
    expect(rules[1]['ip'], ['geoip:direct']);
    expect(rules[2]['balancerTag'], 'AutoSelect');

    final dns = config['dns'] as Map;
    expect((dns['hosts'] as Map)['geosite:win-spy'], '127.0.0.1');
    final servers = (dns['servers'] as List).cast<Map>();
    expect(servers.single['domains'], ['geosite:twitch-ads']);
  });

  test('geodata из подписки попадает в конфиг', () {
    const withGeo = '''
    {
      "remarks": "Provider geo",
      "geodata": {"cron": "0 4 1 * *", "assets": [
        {"url": "https://example.com/geosite.dat.gz", "file": "geosite.dat"}
      ]},
      "outbounds": [
        {"protocol": "vless", "tag": "proxy", "settings": {"vnext": [
          {"address": "de.example.com", "port": 443, "users": [{"id": "u"}]}
        ]}}
      ]
    }''';
    final config = configFor(withGeo);
    final geodata = config['geodata'] as Map;
    expect((geodata['assets'] as List).single['file'], 'geosite.dat');
  });
}
