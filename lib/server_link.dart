/// Обратное преобразование: сервер из подписки -> ссылка-URI
/// (`vless://`, `trojan://`, `hysteria2://`, `vmess://`, `ss://`).
///
/// Нужно для «Копировать ссылку» в окне конфига: так сервер можно перенести в
/// другое приложение. Возвращает `null`, если одной ссылкой сервер не выразить:
/// профиль-балансер («Автовыбор», «Торрент») или неизвестный протокол.
library;

import 'dart:convert';

import 'models.dart';
import 'parser.dart';

String? serverLink(Server server) {
  final outbound = _linkOutbound(server);
  if (outbound == null || outbound.isEmpty) return null;
  final protocol = '${outbound['protocol'] ?? ''}';
  final settings = outbound['settings'];
  if (settings is! Map) return null;
  final endpoint = outboundEndpoint(outbound);
  if (endpoint == null) return null;
  final stream = outbound['streamSettings'] is Map
      ? outbound['streamSettings'] as Map
      : const <dynamic, dynamic>{};
  final host = endpoint.key;
  final port = endpoint.value;

  switch (protocol) {
    case 'vless':
      final user = _firstUser(settings);
      if (user == null) return null;
      final id = '${user['id'] ?? ''}';
      if (id.isEmpty) return null;
      final query = _streamQuery(stream);
      _put(query, 'encryption', '${user['encryption'] ?? 'none'}');
      _put(query, 'flow', user['flow']);
      return _uri('vless', id, host, port, query, server.name);
    case 'trojan':
      final password = _firstPassword(settings);
      if (password == null || password.isEmpty) return null;
      final query = _streamQuery(stream, defaultSecurity: 'tls');
      return _uri('trojan', password, host, port, query, server.name);
    case 'hysteria':
      final hysteria = stream['hysteriaSettings'];
      final password = hysteria is Map ? '${hysteria['auth'] ?? ''}' : '';
      if (password.isEmpty) return null;
      final query = _streamQuery(stream);
      _put(query, 'obfs', null);
      final mask = stream['finalmask'];
      if (mask is Map && mask['udp'] is List) {
        for (final entry in mask['udp'] as List) {
          if (entry is! Map || entry['type'] != 'salamander') continue;
          final options = entry['settings'];
          _put(query, 'obfs', 'salamander');
          _put(
            query,
            'obfs-password',
            options is Map ? options['password'] : null,
          );
        }
      }
      return _uri('hysteria2', password, host, port, query, server.name);
    case 'vmess':
      final user = _firstUser(settings);
      if (user == null) return null;
      final id = '${user['id'] ?? ''}';
      if (id.isEmpty) return null;
      final data = <String, dynamic>{
        'v': '2',
        'ps': server.name,
        'add': host,
        'port': '$port',
        'id': id,
        'aid': '${user['alterId'] ?? 0}',
        'scy': '${user['security'] ?? 'auto'}',
        'net': '${stream['network'] ?? 'tcp'}',
        'type': _vmessHeaderType(stream),
        if (_sni(stream) != null) 'sni': _sni(stream),
        if (_host(stream) != null) 'host': _host(stream),
        if (_path(stream) != null) 'path': _path(stream),
        if (_security(stream) != 'none') 'tls': _security(stream),
        if (_fingerprint(stream) != null) 'fp': _fingerprint(stream),
        if (_alpn(stream) != null) 'alpn': _alpn(stream),
      };
      final encoded = base64.encode(utf8.encode(jsonEncode(data)));
      return 'vmess://$encoded#${Uri.encodeComponent(server.name)}';
    case 'shadowsocks':
      final servers = settings['servers'];
      if (servers is! List || servers.isEmpty) return null;
      final first = servers.first;
      if (first is! Map) return null;
      final method = '${first['method'] ?? ''}';
      final password = '${first['password'] ?? ''}';
      if (method.isEmpty || password.isEmpty) return null;
      final credentials = base64.encode(utf8.encode('$method:$password'));
      return 'ss://$credentials@${_authority(host, port)}'
          '#${Uri.encodeComponent(server.name)}';
  }
  return null;
}

/// Какой outbound описывает строку списка.
///
/// У серверов из Xray-JSON (профиль с маршрутизацией) сам `outbound` пуст, а
/// узлы лежат в `profile.outbounds` — берём первый с настоящим адресом. У
/// балансера («Автовыбор», «Торрент») одной ссылки нет.
Map<String, dynamic>? _linkOutbound(Server server) {
  if (server.profile == null) return server.outbound;
  if (server.isBalancer) return null;
  final outbounds = server.profile!['outbounds'];
  if (outbounds is! List) return null;
  for (final outbound in outbounds) {
    if (outbound is! Map) continue;
    if (outboundEndpoint(outbound) == null) continue;
    return Map<String, dynamic>.from(outbound);
  }
  return null;
}

String _uri(
  String scheme,
  String userInfo,
  String host,
  int port,
  Map<String, String> query,
  String label,
) {
  final uri = Uri(
    scheme: scheme,
    userInfo: userInfo,
    host: host,
    port: port > 0 ? port : null,
    queryParameters: query.isEmpty ? null : query,
    fragment: label.isEmpty ? null : label,
  );
  return uri.toString();
}

String _authority(String host, int port) {
  final rendered = host.contains(':') ? '[$host]' : host;
  return port > 0 ? '$rendered:$port' : rendered;
}

void _put(Map<String, String> query, String name, Object? value) {
  if (value == null) return;
  final text = '$value'.trim();
  if (text.isEmpty) return;
  query[name] = text;
}

Map<String, String> _streamQuery(
  Map<dynamic, dynamic> stream, {
  String defaultSecurity = 'none',
}) {
  final query = <String, String>{};
  final network = '${stream['network'] ?? 'tcp'}';
  final security = '${stream['security'] ?? defaultSecurity}';
  _put(query, 'type', network == 'raw' ? 'tcp' : network);
  _put(query, 'security', security);

  final raw = stream['rawSettings'];
  if (raw is Map) {
    final header = raw['header'];
    if (header is Map && header['type'] == 'http') {
      _put(query, 'headerType', 'http');
      final request = header['request'];
      if (request is Map) {
        final path = request['path'];
        if (path is List && path.isNotEmpty) _put(query, 'path', path.first);
        final headers = request['headers'];
        if (headers is Map) {
          final hostHeader = headers['Host'];
          if (hostHeader is List && hostHeader.isNotEmpty) {
            _put(query, 'host', hostHeader.first);
          } else if (hostHeader != null) {
            _put(query, 'host', hostHeader);
          }
        }
      }
    }
  }

  final ws = stream['wsSettings'];
  if (ws is Map) {
    _put(query, 'path', ws['path']);
    _put(query, 'host', ws['host']);
  }
  final grpc = stream['grpcSettings'];
  if (grpc is Map) {
    _put(query, 'serviceName', grpc['serviceName']);
    _put(query, 'authority', grpc['authority']);
    if (grpc['multiMode'] == true) _put(query, 'mode', 'multi');
  }
  final xhttp = stream['xhttpSettings'];
  if (xhttp is Map) {
    _put(query, 'path', xhttp['path']);
    _put(query, 'host', xhttp['host']);
    _put(query, 'mode', xhttp['mode']);
  }
  final httpupgrade = stream['httpupgradeSettings'];
  if (httpupgrade is Map) {
    _put(query, 'path', httpupgrade['path']);
    _put(query, 'host', httpupgrade['host']);
  }
  final kcp = stream['kcpSettings'];
  if (kcp is Map) {
    final header = kcp['header'];
    if (header is Map) _put(query, 'headerType', header['type']);
    _put(query, 'seed', kcp['seed']);
  }

  if (security == 'tls' || security == 'reality') {
    _put(query, 'sni', _sni(stream));
    _put(query, 'fp', _fingerprint(stream));
    _put(query, 'alpn', _alpn(stream));
  }
  final tls = stream['tlsSettings'];
  if (tls is Map) _put(query, 'pcs', tls['pinnedPeerCertSha256']);
  final reality = stream['realitySettings'];
  if (reality is Map) {
    _put(query, 'pbk', reality['password']);
    _put(query, 'sid', reality['shortId']);
    _put(query, 'spx', reality['spiderX']);
  }
  final mask = stream['finalmask'];
  if (mask != null && network != 'hysteria') {
    _put(query, 'fm', jsonEncode(mask));
  }
  return query;
}

String? _sni(Map<dynamic, dynamic> stream) {
  for (final key in ['tlsSettings', 'realitySettings']) {
    final section = stream[key];
    if (section is Map) {
      final value = section['serverName'];
      if (value != null && '$value'.isNotEmpty) return '$value';
    }
  }
  return null;
}

String? _fingerprint(Map<dynamic, dynamic> stream) {
  for (final key in ['tlsSettings', 'realitySettings']) {
    final section = stream[key];
    if (section is Map) {
      final value = section['fingerprint'];
      if (value != null && '$value'.isNotEmpty) return '$value';
    }
  }
  return null;
}

String? _alpn(Map<dynamic, dynamic> stream) {
  final tls = stream['tlsSettings'];
  if (tls is! Map) return null;
  final alpn = tls['alpn'];
  if (alpn is! List || alpn.isEmpty) return null;
  return alpn.map((e) => '$e').where((e) => e.isNotEmpty).join(',');
}

String? _host(Map<dynamic, dynamic> stream) {
  for (final key in [
    'wsSettings',
    'xhttpSettings',
    'httpupgradeSettings',
  ]) {
    final section = stream[key];
    if (section is Map) {
      final value = section['host'];
      if (value != null && '$value'.isNotEmpty) return '$value';
    }
  }
  return null;
}

String? _path(Map<dynamic, dynamic> stream) {
  for (final key in [
    'wsSettings',
    'xhttpSettings',
    'httpupgradeSettings',
  ]) {
    final section = stream[key];
    if (section is Map) {
      final value = section['path'];
      if (value != null && '$value'.isNotEmpty) return '$value';
    }
  }
  return null;
}

String _security(Map<dynamic, dynamic> stream) =>
    '${stream['security'] ?? 'none'}';

String _vmessHeaderType(Map<dynamic, dynamic> stream) {
  final raw = stream['rawSettings'];
  if (raw is Map) {
    final header = raw['header'];
    if (header is Map) return '${header['type'] ?? 'none'}';
  }
  return 'none';
}

Map? _firstUser(Map settings) {
  final vnext = settings['vnext'];
  if (vnext is! List || vnext.isEmpty) return null;
  final first = vnext.first;
  if (first is! Map) return null;
  final users = first['users'];
  if (users is! List || users.isEmpty) return null;
  final user = users.first;
  return user is Map ? user : null;
}

String? _firstPassword(Map settings) {
  final servers = settings['servers'];
  if (servers is! List || servers.isEmpty) return null;
  final first = servers.first;
  if (first is! Map) return null;
  final password = first['password'];
  return password == null ? null : '$password';
}
