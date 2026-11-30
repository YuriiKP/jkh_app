import 'dart:convert';

import 'models.dart';
import 'parser.dart';
import 'store.dart';

/// Генерация Xray-конфигурации с TUN-инбаундом (для системного VPN)
/// из одного сервера или пула «Автовыбор».
const String kDns = '1.1.1.1';
const int kMaxBalancerNodes = 24;

/// Адреса TUN-интерфейса на Windows: Xray берёт первый, клиент — соседний.
const String kTunV4 = '172.28.57.1/30';
const String kTunV6 = 'fd56:5348:4152::1/64';

const String _poolPrefix = 'jkh-pool-';
const String _bestTag = 'jkh-best';
const String _directTag = 'jkh-ru-direct';
const String _appDirectTag = 'jkh-app-direct';

/// Правила маршрутизации по процессу (нужны на Windows).
///
/// Xray v26 умеет `"process": ["app.exe"]` — совпадение по имени exe, полному
/// пути или папке, и это работает для TUN-инбаунда: процесс определяется по
/// адресу сокета. Android фильтрует приложения нативно, через VpnService.
///
/// [proxyIsBalancer] — тег выхода в конфиге является балансером (у профилей
/// «Автовыбор»/«Торрент»): в правиле нужен `balancerTag`, а не `outboundTag`,
/// иначе ядро не находит выход и рвёт соединение.
List<Map<String, dynamic>> appRoutingRules(
  SplitMode mode,
  List<String> apps, {
  required String proxyTag,
  required String directTag,
  bool proxyIsBalancer = false,
}) {
  final process = _processNames(apps);
  if (mode == SplitMode.off || process.isEmpty) return const [];
  final select = <String, dynamic>{'type': 'field', 'process': process};
  switch (mode) {
    case SplitMode.except:
      // Отмеченные приложения ходят мимо туннеля, остальной трафик — по
      // обычным правилам подписки.
      return [
        {...select, 'outboundTag': directTag},
      ];
    case SplitMode.only:
      // Только отмеченные идут в туннель, всё остальное — напрямую. Правила
      // подписки ниже остаются, но до них дело не доходит.
      return [
        {...select, proxyIsBalancer ? 'balancerTag' : 'outboundTag': proxyTag},
        {'type': 'field', 'network': 'tcp,udp', 'outboundTag': directTag},
      ];
    case SplitMode.off:
      return const [];
  }
}

/// Имена exe для правила: путь `C:\...\app.exe` → `app.exe`.
List<String> _processNames(List<String> apps) {
  final names = <String>{};
  for (final app in apps) {
    final trimmed = app.trim();
    if (trimmed.isEmpty) continue;
    names.add(trimmed.split(RegExp(r'[\\/]')).last);
  }
  return names.toList()..sort();
}

/// Тег выхода, в который подписка по умолчанию отправляет трафик.
String _proxyTag(Map<String, dynamic> config) {
  final routing = config['routing'];
  if (routing is Map) {
    final balancers = routing['balancers'];
    if (balancers is List) {
      for (final balancer in balancers) {
        if (balancer is Map && balancer['tag'] != null) {
          return '${balancer['tag']}';
        }
      }
    }
    final rules = routing['rules'];
    if (rules is List) {
      final tags = _outboundTags(config);
      // Последнее правило обычно catch-all — оно и задаёт выход подписки.
      for (final rule in rules.reversed) {
        if (rule is! Map) continue;
        final balancer = rule['balancerTag'];
        if (balancer is String && balancer.isNotEmpty) return balancer;
        final outbound = rule['outboundTag'];
        if (outbound is String && tags.contains(outbound)) return outbound;
      }
    }
  }
  // Профиль без правил: первый настоящий выход, а не служебный direct/block.
  final outbounds = config['outbounds'];
  if (outbounds is List) {
    for (final outbound in outbounds) {
      if (outbound is! Map || outbound['tag'] == null) continue;
      final protocol = '${outbound['protocol']}';
      if (protocol == 'freedom' || protocol == 'blackhole') continue;
      return '${outbound['tag']}';
    }
    for (final outbound in outbounds) {
      if (outbound is Map && outbound['tag'] != null) {
        return '${outbound['tag']}';
      }
    }
  }
  return 'node';
}

/// Теги всех outbound'ов профиля: правило должно ссылаться на существующий.
Set<String> _outboundTags(Map<String, dynamic> config) {
  final outbounds = config['outbounds'];
  if (outbounds is! List) return const {};
  return {
    for (final outbound in outbounds)
      if (outbound is Map && outbound['tag'] != null) '${outbound['tag']}',
  };
}

bool isBalancer(Server server) => server.profile != null;

/// Тег в `routing.balancers` — правило должно ссылаться на него `balancerTag`.
bool _isBalancerTag(Map<String, dynamic> config, String tag) {
  final routing = config['routing'];
  if (routing is! Map) return false;
  final balancers = routing['balancers'];
  if (balancers is! List) return false;
  for (final balancer in balancers) {
    if (balancer is Map && '${balancer['tag']}' == tag) return true;
  }
  return false;
}

Map<String, dynamic> baseTunnelConfig({required bool windows}) {
  final settings = <String, dynamic>{'name': 'Jkh', 'mtu': 1500};
  if (windows) {
    settings.addAll({
      'desc': 'Jkh VPN',
      'gateway': [kTunV4, kTunV6],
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
Map<String, dynamic> tunnelConfig(
  Server server, {
  required bool windows,
  SplitMode splitMode = SplitMode.off,
  List<String> splitApps = const [],
}) {
  final tunnel = baseTunnelConfig(windows: windows);
  final split = windows && splitMode != SplitMode.off && splitApps.isNotEmpty;
  if (server.profile == null) {
    final outbounds = <Map<String, dynamic>>[
      {...server.outbound, 'tag': 'node'},
    ];
    final rules = <Map<String, dynamic>>[];
    if (split) {
      outbounds.add({'tag': _appDirectTag, 'protocol': 'freedom'});
      rules.addAll(
        appRoutingRules(
          splitMode,
          splitApps,
          proxyTag: 'node',
          directTag: _appDirectTag,
        ),
      );
    }
    return {
      ...tunnel,
      'outbounds': outbounds,
      if (rules.isNotEmpty) 'routing': {'rules': rules},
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
  if (split) _applySplitRouting(result, splitMode, splitApps);
  return result;
}

/// Вставляет правила для отдельных приложений в готовый конфиг подписки.
void _applySplitRouting(
  Map<String, dynamic> config,
  SplitMode mode,
  List<String> apps,
) {
  final outbounds = List<dynamic>.from(
    config['outbounds'] as List? ?? const <dynamic>[],
  )..add({'tag': _appDirectTag, 'protocol': 'freedom'});
  config['outbounds'] = outbounds;

  final routing = Map<String, dynamic>.from(
    config['routing'] as Map? ?? const <String, dynamic>{},
  );
  final existing = List<dynamic>.from(
    routing['rules'] as List? ?? const <dynamic>[],
  );
  final proxyTag = _proxyTag(config);
  routing['rules'] = [
    ...appRoutingRules(
      mode,
      apps,
      proxyTag: proxyTag,
      directTag: _appDirectTag,
      proxyIsBalancer: _isBalancerTag(config, proxyTag),
    ),
    ...existing,
  ];
  config['routing'] = routing;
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
