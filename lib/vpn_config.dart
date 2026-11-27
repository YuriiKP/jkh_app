import 'dart:convert';

import 'models.dart';
import 'parser.dart';

/// Генерация Xray-конфигурации с TUN-инбаундом (для системного VPN)
/// из одного сервера или пула «Автовыбор».
const String kDns = '1.1.1.1';
const int kMaxBalancerNodes = 24;

const String _poolPrefix = 'jkh-pool-';
const String _bestTag = 'jkh-best';
const String _directTag = 'jkh-ru-direct';

bool isBalancer(Server server) => server.profile != null;

Map<String, dynamic> baseTunnelConfig({required bool windows}) {
  final settings = <String, dynamic>{'name': 'Jkh', 'mtu': 1500};
  if (windows) {
    settings.addAll({
      'desc': 'Jkh VPN',
      'gateway': ['172.28.57.1/30', 'fd56:5348:4152::1/64'],
      'dns': [kDns],
      'autoSystemRoutingTable': ['0.0.0.0/0', '::/0'],
      'autoSystemWfpBlockLeak': ['dns', 'misconfigtun'],
    });
  }
  return {
    'log': {'loglevel': 'warning'},
    'inbounds': [
      {'tag': 'jkh-vpn', 'protocol': 'tun', 'settings': settings},
    ],
  };
}

/// Полный конфиг для одного сервера.
Map<String, dynamic> tunnelConfig(Server server, {required bool windows}) {
  final tunnel = baseTunnelConfig(windows: windows);
  if (server.profile == null) {
    return {
      ...tunnel,
      'outbounds': [
        {...server.outbound, 'tag': 'node'},
      ],
    };
  }

  final config = Map<String, dynamic>.from(server.profile!);
  final inbound = (tunnel['inbounds'] as List).first as Map<String, dynamic>;
  // Без sniffing TUN-инбаунд не видит домены, и доменная маршрутизация
  // (например RU-домены → direct) не срабатывает.
  if (server.sniffing != null) {
    inbound['sniffing'] = server.sniffing;
  }
  final routing = config['routing'];
  final dnsTag = config['dns'] is Map ? (config['dns'] as Map)['tag'] : null;

  final rules = <dynamic>[];
  for (final rule
      in (routing is Map && routing['rules'] is List
          ? routing['rules'] as List
          : const <dynamic>[])) {
    if (rule is! Map) continue;
    if (rule['inboundTag'] == null) {
      rules.add(rule);
      continue;
    }
    final raw = rule['inboundTag'];
    final tags = (raw is List ? raw : '$raw'.split(','))
        .map((t) => '$t'.trim())
        .toList();
    final mapped = <String>{};
    for (final tag in tags) {
      if (dnsTag != null && tag == dnsTag) {
        mapped.add(dnsTag);
      } else {
        // Клиентский инбаунд (http/socks/tun) → наш единый TUN-инбаунд.
        mapped.add(inbound['tag'] as String);
      }
    }
    if (mapped.isNotEmpty) {
      rules.add({...rule, 'inboundTag': mapped.toList()});
    }
  }

  final result = <String, dynamic>{...config, ...tunnel};
  if (routing is Map) {
    // Сохраняем routing провайдера целиком (domainMatcher, domainStrategy,
    // balancers, …), меняя только правила под наш TUN-инбаунд.
    result['routing'] = {...routing, 'rules': rules};
  }
  return _sanitizeGeo(result);
}

/// Категории geosite, которых нет в актуальном `geosite.dat`.
/// Xray падает при старте, если конфиг ссылается на отсутствующую категорию
/// (например `geosite:win-spy`), поэтому такие ссылки вычищаем.
const Set<String> _missingGeosite = {'win-spy'};

bool _isMissingGeosite(String value) {
  final match = RegExp(r'^geosite:([A-Za-z0-9!_-]+)$').firstMatch(value);
  return match != null &&
      _missingGeosite.contains(match.group(1)!.toLowerCase());
}

Map<String, dynamic> _sanitizeGeo(Map<String, dynamic> config) {
  final dns = config['dns'];
  if (dns is Map && dns['hosts'] is Map) {
    final hosts = Map<String, dynamic>.from(dns['hosts'] as Map)
      ..removeWhere((key, _) => _isMissingGeosite(key));
    config['dns'] = Map<String, dynamic>.from(dns)..['hosts'] = hosts;
  }
  final routing = config['routing'];
  if (routing is Map && routing['rules'] is List) {
    final cleaned = <dynamic>[];
    for (final rule in routing['rules'] as List) {
      if (rule is! Map) {
        cleaned.add(rule);
        continue;
      }
      final copy = Map<String, dynamic>.from(rule);
      final domains = copy['domain'];
      if (domains is List) {
        copy['domain'] = domains
            .where((d) => !_isMissingGeosite('$d'))
            .toList();
      }
      cleaned.add(copy);
    }
    config['routing'] = Map<String, dynamic>.from(routing)..['rules'] = cleaned;
  }
  return config;
}

/// Уникальные пары host:port для предварительного пинга.
List<MapEntry<String, int>> probeEndpoints(
  List<Server> servers, {
  int limit = 6,
}) {
  final endpoints = <String, MapEntry<String, int>>{};
  for (final server in servers) {
    final candidates = <MapEntry<String, int>>[];
    if (server.host != null && server.port != null) {
      candidates.add(MapEntry(server.host!, server.port!));
    } else {
      for (final outbound
          in (server.profile?['outbounds'] as List? ?? const <dynamic>[])) {
        if (outbound is! Map) continue;
        final endpoint = outboundEndpoint(outbound);
        if (endpoint != null) candidates.add(endpoint);
      }
    }
    for (final entry in candidates) {
      endpoints['${entry.key}:${entry.value}'] = entry;
    }
  }
  final values = endpoints.values.toList();
  if (values.length <= limit) return values;
  return [
    for (var i = 0; i < limit; i++) values[(i * values.length / limit).floor()],
  ];
}

List<Map<String, dynamic>> poolOutbounds(List<Server> servers) {
  final candidates = <Map<String, dynamic>>[];
  final seen = <String>{};
  for (final server in servers) {
    if (server.profile == null) {
      candidates.add({
        'host': server.host,
        'port': server.port,
        'key': server.key,
        'outbound': server.outbound,
      });
      continue;
    }
    for (final outbound
        in (server.profile!['outbounds'] as List? ?? const [])) {
      if (outbound is! Map) continue;
      final endpoint = outboundEndpoint(outbound);
      if (endpoint == null) continue;
      final settings = Map<String, dynamic>.from(outbound)..remove('tag');
      final key = jsonEncode(settings);
      if (!seen.add(key)) continue;
      candidates.add({
        'host': endpoint.key,
        'port': endpoint.value,
        'key': key,
        'outbound': settings,
      });
    }
  }
  return candidates;
}

int _pingScore(Map<String, int> probes, String key) {
  final score = probes[key];
  return score != null && score > 0 ? score : 1 << 30;
}

List<Map<String, dynamic>> balancerCandidates(
  List<Server> servers,
  Map<String, int> probes,
) {
  final pool = poolOutbounds(servers);
  if (pool.length <= kMaxBalancerNodes) {
    final sorted = [...pool]
      ..sort(
        (a, b) => _pingScore(
          probes,
          a['key'] as String,
        ).compareTo(_pingScore(probes, b['key'] as String)),
      );
    return sorted;
  }
  final prioritized = [...pool]
    ..sort(
      (a, b) => _pingScore(
        probes,
        a['key'] as String,
      ).compareTo(_pingScore(probes, b['key'] as String)),
    );
  final candidates = <Map<String, dynamic>>[];
  final seen = <String>{};
  final deferred = <Map<String, dynamic>>[];
  for (final server in prioritized) {
    final endpoint = '${server['host']}:${server['port']}';
    if (seen.contains(endpoint)) {
      deferred.add(server);
      continue;
    }
    seen.add(endpoint);
    candidates.add(server);
  }
  final ranked = candidates
      .where((s) => _pingScore(probes, s['key'] as String) != 1 << 30)
      .take(12)
      .toList();
  final picked = ranked.toSet();
  final unranked = candidates.where((s) => !picked.contains(s)).toList();
  final remaining = kMaxBalancerNodes - ranked.length;
  final sample = unranked.length <= remaining
      ? unranked
      : [
          for (var i = 0; i < remaining; i++)
            unranked[(i * unranked.length / remaining).floor()],
        ];
  final result = [...ranked, ...sample];
  return result.length < kMaxBalancerNodes
      ? [...result, ...deferred.take(kMaxBalancerNodes - result.length)]
      : result;
}

Map<String, dynamic> balancedTunnelConfig(
  List<Map<String, dynamic>> candidates, {
  required bool windows,
  bool ruDirect = false,
}) {
  if (candidates.isEmpty || candidates.length > kMaxBalancerNodes) {
    throw RangeError('Invalid balancer size');
  }
  final config = baseTunnelConfig(windows: windows);
  final inbound = (config['inbounds'] as List).first as Map<String, dynamic>;
  final outbounds = <Map<String, dynamic>>[
    for (var i = 0; i < candidates.length; i++)
      {...(candidates[i]['outbound'] as Map), 'tag': '$_poolPrefix$i'},
  ];
  final rules = <Map<String, dynamic>>[];
  if (ruDirect) {
    inbound['sniffing'] = {
      'enabled': true,
      'routeOnly': true,
      'destOverride': ['http', 'tls', 'quic'],
    };
    outbounds.add({'tag': _directTag, 'protocol': 'freedom'});
    rules.addAll([
      {
        'type': 'field',
        'inboundTag': [inbound['tag']],
        'domain': ['domain:ru', 'domain:xn--p1ai', 'domain:su'],
        'outboundTag': _directTag,
      },
      {
        'type': 'field',
        'inboundTag': [inbound['tag']],
        'ip': ['geoip:ru'],
        'outboundTag': _directTag,
      },
    ]);
  }
  rules.add({
    'type': 'field',
    'inboundTag': [inbound['tag']],
    'balancerTag': _bestTag,
  });
  return {
    ...config,
    'outbounds': outbounds,
    'observatory': {
      'subjectSelector': [_poolPrefix],
      'probeURL': 'https://www.gstatic.com/generate_204',
      'probeInterval': '60s',
      'enableConcurrency': true,
    },
    'routing': {
      if (ruDirect) 'domainStrategy': 'IPOnDemand',
      'rules': rules,
      'balancers': [
        {
          'tag': _bestTag,
          'selector': [_poolPrefix],
          'strategy': {'type': 'leastPing'},
          'fallbackTag': '${_poolPrefix}0',
        },
      ],
    },
  };
}
