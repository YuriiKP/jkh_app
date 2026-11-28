/// Что показать под именем сервера в списке: протокол, транспорт и защиту
/// (`VLESS · TCP · REALITY`, `Hysteria2`, `Балансер`).
library;

import 'models.dart';
import 'parser.dart';

/// Краткая подпись под именем сервера. Пустая строка — подпись не нужна.
String serverSubtitle(Server server) {
  if (!server.hasEndpoint) return '';
  if (server.isBalancer) return 'Балансер';
  final outbound = serverOutbound(server);
  if (outbound == null) return '';
  final protocol = '${outbound['protocol'] ?? ''}';
  final name = _protocolName(protocol);
  if (name.isEmpty) return '';
  // У Hysteria свой транспорт внутри, отдельные пометки не нужны.
  if (protocol == 'hysteria') return name;

  final stream = outbound['streamSettings'];
  final parts = <String>[name];
  if (stream is Map) {
    final network = _transportName('${stream['network'] ?? 'tcp'}');
    if (network.isNotEmpty) parts.add(network);
    final security = '${stream['security'] ?? 'none'}';
    if (security == 'tls') parts.add('TLS');
    if (security == 'reality') parts.add('REALITY');
  }
  return parts.join(' · ');
}

/// Какой outbound описывает строку списка.
///
/// У серверов из Xray-JSON сам `outbound` пуст, а узлы лежат в
/// `profile.outbounds` — берём первый с настоящим адресом.
Map<String, dynamic>? serverOutbound(Server server) {
  final profile = server.profile;
  if (profile == null) {
    return server.outbound.isEmpty ? null : server.outbound;
  }
  if (server.isBalancer) return null;
  final outbounds = profile['outbounds'];
  if (outbounds is! List) return null;
  for (final outbound in outbounds) {
    if (outbound is! Map) continue;
    if (outboundEndpoint(outbound) == null) continue;
    return Map<String, dynamic>.from(outbound);
  }
  return null;
}

String _protocolName(String protocol) {
  switch (protocol) {
    case 'vless':
      return 'VLESS';
    case 'vmess':
      return 'VMess';
    case 'trojan':
      return 'Trojan';
    case 'shadowsocks':
      return 'Shadowsocks';
    case 'hysteria':
      return 'Hysteria2';
    case 'wireguard':
      return 'WireGuard';
  }
  return protocol.isEmpty ? '' : protocol.toUpperCase();
}

String _transportName(String network) {
  switch (network) {
    case 'tcp':
    case 'raw':
      return 'TCP';
    case 'ws':
      return 'WS';
    case 'grpc':
      return 'gRPC';
    case 'xhttp':
    case 'splithttp':
      return 'XHTTP';
    case 'httpupgrade':
      return 'HTTPUpgrade';
    case 'kcp':
      return 'mKCP';
    case 'hysteria':
      return 'Hysteria2';
  }
  return network.toUpperCase();
}
