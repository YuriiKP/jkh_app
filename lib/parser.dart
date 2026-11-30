import 'dart:convert';

/// Парсер подписок: списки ссылок (обычные и Base64) и Xray JSON.
///
/// Поддерживает: список ссылок (обычный и Base64) и Xray JSON, схемы
/// `vless`, `vmess`, `trojan`, `ss`, `hysteria2`/`hy2`. Результат — список
/// [Server] с дедупликацией.
import 'config.dart';
import 'models.dart';

const int _maxText = 8 * 1024 * 1024;
const int _maxNodes = 20000;

final RegExp _schemePattern = RegExp(
  r'^(vless|vmess|trojan|ss|hysteria2|hy2)://',
  caseSensitive: false,
);
final RegExp _supported = RegExp(
  r'^(?:https?|vless|vmess|trojan|ss|hysteria2|hy2)://',
  caseSensitive: false,
);
final RegExp _appLink = RegExp(
  r'^(?:jkh|happ|v2raytun|v2rayn)://(?:import|add)(?=[/?#]|$)',
  caseSensitive: false,
);

const Set<String> _jsonProtocols = {
  'vless',
  'vmess',
  'trojan',
  'shadowsocks',
  'hysteria',
  'socks',
  'http',
};

String countryOf(String label) {
  final match = RegExp(
    r'[\u{1f1e6}-\u{1f1ff}]{2}',
    unicode: true,
  ).firstMatch(label);
  if (match == null) return '';
  final runes = match.group(0)!.runes.toList();
  return String.fromCharCodes(runes.map((r) => r - 0x1f1e6 + 65));
}

/// Извлекает настоящую ссылку подписки из диплинка (`jkh://import?url=...`)
/// или с веб-страницы импорта. Возвращает `null`, если это не импорт.
String? importPayload(String input) {
  if (input.length > 32768) return null;
  final uri = Uri.tryParse(input);
  if (uri == null || uri.userInfo.isNotEmpty) return null;
  final web =
      uri.scheme == 'https' && uri.host == kWebHost && uri.path == '/import';
  final app = _appLink.firstMatch(input);
  if (!web && app == null) return null;

  final fromQuery = uri.queryParameters['url'] ?? uri.queryParameters['data'];
  String value;
  if (app != null) {
    // Всё после `add/` — сама ссылка; параметры `?`/`#` принадлежат ей.
    var tail = input.substring(app.end);
    if (tail.startsWith('/')) tail = tail.substring(1);
    value = tail.startsWith('?') ? '' : tail.trim();
    if (value.isEmpty) value = (fromQuery ?? '').trim();
  } else {
    value = (fromQuery ?? '').trim();
  }
  if (value.isEmpty) return null;
  if (!_supported.hasMatch(value)) {
    try {
      final decoded = Uri.decodeComponent(value);
      if (_supported.hasMatch(decoded)) value = decoded;
    } catch (_) {}
  }
  if (!_supported.hasMatch(value)) return null;
  return value;
}

/// Текст подписки в развёрнутом виде.
///
/// Если провайдер отдаёт список ссылок в base64, профиль маршрутизации и
/// интервал геофайлов лежат внутри этой base64 — поэтому тело декодируется тем
/// же правилом, что и в [parseSubscription].
String subscriptionText(String input) {
  final text = input.trim();
  if (text.isEmpty) return text;
  final structured = RegExp(r'^[\[{]').hasMatch(text);
  if (structured || text.contains('://')) return text;
  try {
    return _base64(text).trim().replaceFirst('\uFEFF', '');
  } catch (_) {
    return text;
  }
}

/// Разбирает текст подписки в список серверов.
List<Server> parseSubscription(String input) {
  if (input.length > _maxText) {
    throw const FormatException('Подписка слишком большая.');
  }
  var text = input.trim();
  if (text.isEmpty) return const [];

  final structured = RegExp(r'^[\[{]').hasMatch(text);
  if (!structured && !text.contains('://')) {
    text = _base64(text).trim().replaceFirst('\uFEFF', '');
  }

  final result = <Server>[];

  // Без склейки: провайдер может отдавать разные строки с одинаковым адресом
  // (например несколько служебных сообщений с заглушкой 0.0.0.0).
  void add(Server s) {
    if (result.length < _maxNodes) result.add(s);
  }

  if (structured) {
    final value = jsonDecode(text);
    for (final s in _jsonNodes(value)) {
      add(s);
    }
  } else {
    for (final line in text.split(RegExp(r'\r?\n|\r'))) {
      final trimmed = line.trim();
      if (trimmed.isEmpty) continue;
      try {
        final s = _parseUri(trimmed);
        if (s != null) add(s);
      } catch (_) {
        // Одна невалидная ссылка не отменяет импорт остальных.
      }
    }
  }

  if (result.isEmpty) {
    throw const FormatException('В подписке нет поддерживаемых серверов.');
  }
  return result;
}

// ---------------------------------------------------------------------------
// Внутренние помощники
// ---------------------------------------------------------------------------

String _base64(String text) {
  final normalized = text
      .replaceAll(RegExp(r'\s'), '')
      .replaceAll('-', '+')
      .replaceAll('_', '/');
  final rem = normalized.length % 4;
  final padded = rem == 0 ? normalized : normalized + '=' * (4 - rem);
  return utf8.decode(base64Decode(padded));
}

String _cleanHost(String? v) =>
    (v ?? '').replaceFirst(RegExp(r'^\['), '').replaceFirst(RegExp(r'\]$'), '');

bool _validPort(int p) => p > 0 && p <= 65535;

String? _opt(String? v) => (v == null || v.isEmpty) ? null : v;

int _int(dynamic v) => v is int ? v : int.tryParse('${v ?? ''}') ?? 0;

String _cleanName(String? label, String host) {
  final cleaned = (label ?? '')
      .replaceAll(
        RegExp(r'[\u0000-\u001f\u007f\u202a-\u202e\u2066-\u2069]'),
        '',
      )
      .trim();
  final limited = cleaned.length > 240 ? cleaned.substring(0, 240) : cleaned;
  return limited.isNotEmpty ? limited : host;
}

Server _node(
  String? name,
  String host,
  int port,
  Map<String, dynamic> outbound,
  String key,
) {
  if (host.isEmpty || RegExp(r'[\s/@]').hasMatch(host) || !_validPort(port)) {
    throw const FormatException('Invalid address');
  }
  final label = _cleanName(name, host);
  return Server(
    name: label,
    country: countryOf(label),
    host: host,
    port: port,
    outbound: outbound,
    key: key,
  );
}

Map<String, dynamic> _streamSettings(
  Map<String, String> q,
  String host, {
  String defaultSecurity = 'none',
}) {
  final network = q['type'] ?? 'tcp';
  final security = q['security'] ?? defaultSecurity;
  if (!const ['none', 'tls', 'reality'].contains(security)) {
    throw const FormatException('Unsupported security');
  }
  final settings = <String, dynamic>{'network': network, 'security': security};
  final path = _opt(q['path']);
  final headerHost = _opt(q['host']);
  final mode = _opt(q['mode']);

  switch (network) {
    case 'tcp':
    case 'raw':
      if (q['headerType'] == 'http') {
        settings['rawSettings'] = {
          'header': {
            'type': 'http',
            'request': {
              'path': [path ?? '/'],
              'headers': headerHost == null
                  ? null
                  : {'Host': headerHost.split(',')},
            },
          },
        };
      }
      break;
    case 'ws':
      settings['wsSettings'] = {
        'path': path,
        'host': headerHost,
        'headers': headerHost == null ? null : {'Host': headerHost},
      };
      break;
    case 'grpc':
      settings['grpcSettings'] = {
        'serviceName': _opt(q['serviceName']) ?? path,
        'multiMode': mode == 'multi',
        'authority': _opt(q['authority']),
      };
      break;
    case 'xhttp':
    case 'splithttp':
      settings['xhttpSettings'] = {
        'path': path,
        'host': headerHost,
        'mode': mode,
      };
      break;
    case 'httpupgrade':
      settings['httpupgradeSettings'] = {'path': path, 'host': headerHost};
      break;
    case 'kcp':
      settings['kcpSettings'] = {
        'header': {'type': q['headerType'] ?? 'none'},
        'seed': _opt(q['seed']),
      };
      break;
    default:
      throw const FormatException('Unsupported transport');
  }

  if (security == 'tls') {
    settings['tlsSettings'] = {
      'serverName': q['sni'] ?? host,
      'fingerprint': _opt(q['fp']),
      'alpn': (q['alpn']?.split(',') ?? const [])
          .where((e) => e.isNotEmpty)
          .toList(),
      'pinnedPeerCertSha256': _opt(q['pcs']),
    };
  }
  if (security == 'reality') {
    final password = q['pbk'];
    if (password == null || password.isEmpty) {
      throw const FormatException('Missing REALITY key');
    }
    settings['realitySettings'] = {
      'serverName': q['sni'] ?? host,
      'fingerprint': q['fp'] ?? 'chrome',
      'password': password,
      'shortId': q['sid'] ?? '',
      'spiderX': q['spx'] ?? '',
    };
  }
  if (q.containsKey('fm')) {
    try {
      settings['finalmask'] = jsonDecode(q['fm']!);
    } catch (_) {}
  }
  return settings;
}

Server? _parseUri(String text) {
  final schemeMatch = _schemePattern.firstMatch(text);
  if (schemeMatch == null) return null;
  final scheme = schemeMatch.group(1)!.toLowerCase();

  final hash = text.indexOf('#');
  final key = hash < 0 ? text : text.substring(0, hash);
  var label = hash < 0 ? '' : text.substring(hash + 1);
  try {
    label = Uri.decodeComponent(label);
  } catch (_) {
    // Метки могут быть без percent-encoding.
  }

  final payload = key.substring(scheme.length + 3);

  if (scheme == 'vmess') return _parseVmess(payload, label, key);
  if (scheme == 'ss') return _parseShadowsocks(payload, label, key);

  final uri = Uri.parse(key);
  final address = _cleanHost(uri.host);
  final port = uri.hasPort ? uri.port : (scheme == 'vless' ? 0 : 443);
  final user = uri.userInfo;
  if (user.isEmpty) throw const FormatException('Missing credentials');
  final q = uri.queryParameters;

  if (scheme == 'vless') {
    return _node(label, address, port, {
      'protocol': 'vless',
      'settings': {
        'vnext': [
          {
            'address': address,
            'port': port,
            'users': [
              {
                'id': user,
                'encryption': q['encryption'] ?? 'none',
                'flow': _opt(q['flow']),
              },
            ],
          },
        ],
      },
      'streamSettings': _streamSettings(q, address),
    }, key);
  }

  final colon = user.indexOf(':');
  final password = colon >= 0
      ? '$user:${Uri.decodeComponent(user.substring(colon + 1))}'
      : user;
  if (scheme == 'trojan') {
    return _node(label, address, port, {
      'protocol': 'trojan',
      'settings': {
        'servers': [
          {'address': address, 'port': port, 'password': password},
        ],
      },
      'streamSettings': _streamSettings(q, address, defaultSecurity: 'tls'),
    }, key);
  }

  // hysteria2 / hy2
  if (q.containsKey('insecure') &&
          RegExp(
            r'^(1|true)$',
            caseSensitive: false,
          ).hasMatch(q['insecure'] ?? '') ||
      q.containsKey('allowInsecure') &&
          RegExp(
            r'^(1|true)$',
            caseSensitive: false,
          ).hasMatch(q['allowInsecure'] ?? '') ||
      q.containsKey('pinSHA256') ||
      q.containsKey('mport') ||
      q.containsKey('ports')) {
    throw const FormatException('Unsupported Hysteria2 option');
  }
  final stream = _streamSettings(
    {'security': 'tls', 'sni': q['sni'] ?? address, 'alpn': q['alpn'] ?? 'h3'},
    address,
    defaultSecurity: 'tls',
  );
  stream['network'] = 'hysteria';
  stream['hysteriaSettings'] = {'version': 2, 'auth': password};
  if (q['obfs'] != null && q['obfs'] != 'none') {
    if (q['obfs'] != 'salamander' || (q['obfs-password']?.length ?? 0) < 4) {
      throw const FormatException('Unsupported Hysteria2 obfuscation');
    }
    stream['finalmask'] = {
      'udp': [
        {
          'type': 'salamander',
          'settings': {'password': q['obfs-password']},
        },
      ],
    };
  }
  return _node(label, address, port, {
    'protocol': 'hysteria',
    'settings': {'version': 2, 'address': address, 'port': port},
    'streamSettings': stream,
  }, key);
}

Server _parseVmess(String payload, String label, String key) {
  final data = jsonDecode(_base64(payload)) as Map<String, dynamic>;
  final address = _cleanHost(data['add'] as String?);
  final port = _int(data['port']);
  final id = data['id'] as String? ?? '';
  if (id.isEmpty) throw const FormatException('Missing VMess id');

  final q = <String, String>{};
  void setQ(String name, dynamic value) {
    if (value != null && '$value'.isNotEmpty) q[name] = '$value';
  }

  setQ('type', data['net']);
  setQ('headerType', data['type']);
  setQ('security', data['tls']);
  setQ('sni', data['sni']);
  setQ('host', data['host']);
  setQ('path', data['path']);
  setQ('fp', data['fp']);
  setQ('alpn', data['alpn']);

  return _node(label, address, port, {
    'protocol': 'vmess',
    'settings': {
      'vnext': [
        {
          'address': address,
          'port': port,
          'users': [
            {
              'id': id,
              'alterId': _int(data['aid']),
              'security': data['scy'] ?? 'auto',
            },
          ],
        },
      ],
    },
    'streamSettings': _streamSettings(q, address),
  }, key);
}

Server _parseShadowsocks(String payload, String label, String key) {
  final qIndex = payload.indexOf('?');
  final body = qIndex < 0 ? payload : payload.substring(0, qIndex);
  final query = qIndex < 0 ? '' : payload.substring(qIndex + 1);
  if (Uri(query: query).queryParameters.containsKey('plugin')) {
    throw const FormatException('Unsupported plugin');
  }

  final pair = body.contains('@') ? body : _base64(body);
  final split = pair.lastIndexOf('@');
  var user = Uri.decodeComponent(pair.substring(0, split));
  final credentials = user.contains(':') ? user : _base64(user);
  final colon = credentials.indexOf(':');
  if (split < 1 || colon < 1) {
    throw const FormatException('Invalid Shadowsocks link');
  }

  final addressPart = pair.substring(split + 1);
  final uri = Uri.parse('http://$addressPart');
  final address = _cleanHost(uri.host);
  final port = uri.hasPort ? uri.port : (addressPart.contains(':80') ? 80 : 0);
  final method = credentials.substring(0, colon);
  final password = credentials.substring(colon + 1);
  if (password.isEmpty) throw const FormatException('Missing password');

  return _node(label, address, port, {
    'protocol': 'shadowsocks',
    'settings': {
      'servers': [
        {
          'address': address,
          'port': port,
          'method': method,
          'password': password,
        },
      ],
    },
  }, key);
}

MapEntry<String, int>? outboundEndpoint(Map<Object?, Object?> outbound) {
  final protocol = outbound['protocol'] as String?;
  if (protocol == null || !_jsonProtocols.contains(protocol)) return null;
  final settings = outbound['settings'];
  if (settings is! Map) return null;
  final vnext = settings['vnext'];
  final servers = settings['servers'];
  final candidates = <dynamic>[
    if (vnext is List)
      ...vnext
    else if (servers is List)
      ...servers
    else
      settings,
  ];
  for (final endpoint in candidates) {
    if (endpoint is! Map) continue;
    final host = _cleanHost(endpoint['address'] as String?);
    final port = _int(endpoint['port']);
    if (host.isEmpty || RegExp(r'[\s/@]').hasMatch(host) || !_validPort(port)) {
      continue;
    }
    // 0.0.0.0/:: — заглушки технических сообщений провайдера, не адрес.
    if (host == '0.0.0.0' || host == '::') continue;
    return MapEntry(host, port);
  }
  return null;
}

List<Server> _jsonNodes(dynamic root) {
  final result = <Server>[];
  final profiles = root is List ? root : [root];
  for (final profile in profiles) {
    if (profile is! Map) continue;
    final outbounds = profile['outbounds'] ?? [profile];
    if (outbounds is! List) continue;

    final hasRouting =
        profile['outbounds'] != null &&
        (profile['routing'] != null ||
            profile['dns'] != null ||
            profile['observatory'] != null ||
            profile['fakedns'] != null ||
            profile['geodata'] != null);

    if (hasRouting) {
      // Полный профиль с маршрутизацией — одна строка списка, как её прислал
      // провайдер: «Автовыбор» и «Торрент» работают своим балансером.
      final first = outbounds
          .map((o) => o is Map ? outboundEndpoint(o) : null)
          .firstWhere((e) => e != null, orElse: () => null);
      final profileName = _cleanName(
        (profile['remarks'] ?? profile['name']) as String?,
        first?.key ?? '',
      );
      if (profileName.isEmpty) continue;
      final config = <String, dynamic>{
        'outbounds': outbounds,
        // Провайдер может приложить свои геофайлы: Xray скачает их по этим
        // URL в каталог assets и будет обновлять (см. tunnelConfig).
        if (profile['geodata'] != null) 'geodata': profile['geodata'],
        if (profile['routing'] != null) 'routing': profile['routing'],
        if (profile['dns'] != null) 'dns': profile['dns'],
        if (profile['policy'] != null) 'policy': profile['policy'],
        if (profile['observatory'] != null)
          'observatory': profile['observatory'],
        if (profile['burstObservatory'] != null)
          'burstObservatory': profile['burstObservatory'],
        if (profile['fakedns'] != null) 'fakedns': profile['fakedns'],
        if (profile['fakeDns'] != null) 'fakedns': profile['fakeDns'],
      };
      // Sniffing нужен TUN-инбаунду, иначе доменная маршрутизация не работает.
      Map<String, dynamic>? sniffing;
      final inbounds = profile['inbounds'];
      if (inbounds is List) {
        for (final inbound in inbounds) {
          if (inbound is! Map) continue;
          final sniff = inbound['sniffing'];
          if (sniff is Map && sniff['enabled'] == true) {
            sniffing = {
              'enabled': true,
              if (sniff['routeOnly'] != null) 'routeOnly': sniff['routeOnly'],
              if (sniff['destOverride'] != null)
                'destOverride': sniff['destOverride'],
              if (sniff['domainsExcluded'] != null)
                'domainsExcluded': sniff['domainsExcluded'],
            };
            break;
          }
        }
      }
      result.add(
        Server(
          name: profileName,
          country: countryOf(profileName),
          host: first?.key,
          port: first?.value,
          profile: config,
          sniffing: sniffing,
          outbound: const {},
          key: jsonEncode([profileName]),
        ),
      );
      continue;
    }

    for (final outbound in outbounds) {
      if (outbound is! Map) continue;
      final endpoint = outboundEndpoint(outbound);
      if (endpoint == null) continue;
      final config = <String, dynamic>{
        'protocol': outbound['protocol'],
        'settings': outbound['settings'],
        'streamSettings': outbound['streamSettings'],
        if (outbound['mux'] != null) 'mux': outbound['mux'],
      };
      final name = _cleanName(
        (profile['remarks'] ?? profile['name'] ?? outbound['tag']) as String?,
        endpoint.key,
      );
      result.add(
        _node(name, endpoint.key, endpoint.value, config, jsonEncode(config)),
      );
    }
  }
  return result;
}
