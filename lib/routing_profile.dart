/// Профиль маршрутизации, который провайдер присылает вместе с подпиской.
///
/// Формат придуман в Happ и повторён в Incy: JSON с настройками DNS, геофайлов и
/// списков правил, завёрнутый в base64 и переданный ссылкой `://routing/onadd/…`.
/// Приложение обязано понимать любой вариант:
///
/// * `happ://routing/onadd/<base64>`, `incy://routing/add/<base64>`;
/// * `://routing/onadd/<base64>` — любая схема до `://`;
/// * просто base64 без ссылки;
/// * `off` — провайдер отключает маршрутизацию;
/// * строку в теле текстовой подписки.
library;

import 'dart:convert';

class RoutingProfile {
  /// Имя профиля из JSON (`Name`).
  final String name;

  /// `false`, если провайдер прислал `off`.
  final bool enabled;

  final String geoipUrl;
  final String geositeUrl;

  /// `LastUpdated` из JSON — unix-время последнего изменения профиля/геофайлов.
  final int? lastUpdated;

  /// Периодичность проверки геофайлов в часах (0 — не обновлять).
  final int geoUpdateHours;

  /// Исходный JSON целиком: DNS, списки правил, стратегия — на будущее.
  final Map<String, dynamic> raw;

  const RoutingProfile({
    this.name = '',
    this.enabled = true,
    this.geoipUrl = '',
    this.geositeUrl = '',
    this.lastUpdated,
    this.geoUpdateHours = 0,
    this.raw = const {},
  });

  bool get hasGeos => geoipUrl.isNotEmpty || geositeUrl.isNotEmpty;

  /// Есть ли URL для каждого файла — иначе скачивать нечего.
  bool get hasBothGeos => geoipUrl.isNotEmpty && geositeUrl.isNotEmpty;

  Map<String, dynamic> toJson() => {
    'name': name,
    'enabled': enabled,
    'geoip': geoipUrl,
    'geosite': geositeUrl,
    'lastUpdated': lastUpdated,
    'geoUpdateHours': geoUpdateHours,
    'raw': raw,
  };

  static RoutingProfile? fromJson(Object? data) {
    if (data is! Map) return null;
    return RoutingProfile(
      name: '${data['name'] ?? ''}',
      enabled: data['enabled'] != false,
      geoipUrl: '${data['geoip'] ?? ''}',
      geositeUrl: '${data['geosite'] ?? ''}',
      lastUpdated: data['lastUpdated'] is int
          ? data['lastUpdated'] as int
          : int.tryParse('${data['lastUpdated'] ?? ''}'),
      geoUpdateHours: data['geoUpdateHours'] is int
          ? data['geoUpdateHours'] as int
          : int.tryParse('${data['geoUpdateHours'] ?? ''}') ?? 0,
      raw: data['raw'] is Map
          ? Map<String, dynamic>.from(data['raw'] as Map)
          : const {},
    );
  }
}

const _routingMarker = '://routing/';

/// Разбирает значение заголовка `routing` (или строку из тела подписки).
RoutingProfile? parseRoutingProfile(
  String? value, {
  int geoUpdateHours = 0,
}) {
  final text = (value ?? '').trim();
  if (text.isEmpty) return null;
  if (text.toLowerCase() == 'off') {
    return RoutingProfile(enabled: false, geoUpdateHours: geoUpdateHours);
  }

  var payload = text;
  var enabled = true;
  final marker = text.indexOf(_routingMarker);
  if (marker >= 0) {
    final tail = text.substring(marker + _routingMarker.length);
    final slash = tail.indexOf('/');
    final verb = (slash < 0 ? tail : tail.substring(0, slash)).toLowerCase();
    if (verb == 'off') {
      return RoutingProfile(enabled: false, geoUpdateHours: geoUpdateHours);
    }
    if (slash < 0 || (verb != 'add' && verb != 'onadd')) return null;
    payload = tail.substring(slash + 1);
  }

  final json = _decodePayload(payload);
  if (json == null) return null;
  return _fromJson(json, enabled: enabled, geoUpdateHours: geoUpdateHours);
}

/// Ищет строку маршрутизации среди строк тела текстовой подписки.
RoutingProfile? parseRoutingBody(String body, {int geoUpdateHours = 0}) {
  for (final line in const LineSplitter().convert(body)) {
    final text = line.trim();
    if (text.isEmpty) continue;
    if (!text.contains(_routingMarker)) continue;
    final profile = parseRoutingProfile(text, geoUpdateHours: geoUpdateHours);
    if (profile != null) return profile;
  }
  return null;
}

/// Периодичность обновления геофайлов из заголовка/тела.
int parseGeoUpdateHours(String? value) {
  final hours = int.tryParse((value ?? '').trim());
  if (hours == null || hours < 0 || hours > 8760) return 0;
  return hours;
}

/// Периодичность из строки тела подписки: `#routing-geo-update-interval: 24`
/// (документация Happ/Incy допускает маркер и без заголовка).
int parseGeoIntervalBody(String body) {
  final match = RegExp(
    r'routing-geo-update-interval\s*[:=]\s*(\d{1,4})',
    caseSensitive: false,
  ).firstMatch(body);
  return parseGeoUpdateHours(match?.group(1));
}

Map<String, dynamic>? _decodePayload(String payload) {
  final cleaned = payload.replaceAll(RegExp(r'\s'), '');
  if (cleaned.isEmpty) return null;
  for (final candidate in [
    cleaned,
    cleaned.replaceAll('-', '+').replaceAll('_', '/'),
  ]) {
    try {
      final padded = candidate + '=' * (-candidate.length % 4);
      final decoded = utf8.decode(base64Decode(padded), allowMalformed: true);
      final data = jsonDecode(decoded);
      if (data is Map) return Map<String, dynamic>.from(data);
    } catch (_) {
      // Пробуем следующий вариант.
    }
  }
  return null;
}

RoutingProfile _fromJson(
  Map<String, dynamic> json, {
  required bool enabled,
  required int geoUpdateHours,
}) {
  String text(List<String> keys) {
    for (final key in keys) {
      for (final entry in json.entries) {
        if (entry.key.toLowerCase() != key.toLowerCase()) continue;
        final value = entry.value;
        if (value is String && value.trim().isNotEmpty) return value.trim();
      }
    }
    return '';
  }

  int? number(List<String> keys) {
    for (final key in keys) {
      for (final entry in json.entries) {
        if (entry.key.toLowerCase() != key.toLowerCase()) continue;
        final value = entry.value;
        // Панели кладут LastUpdated и строкой, и числом — принимаем оба.
        if (value is num) return value.toInt();
        if (value is String) return int.tryParse(value.trim());
        return null;
      }
    }
    return null;
  }

  return RoutingProfile(
    name: text(['Name', 'profileName']),
    enabled: enabled,
    geoipUrl: text(['Geoipurl', 'geoipUrl', 'GeoIPUrl', 'geoip']),
    geositeUrl: text(['Geositeurl', 'geositeUrl', 'GeoSiteUrl', 'geosite']),
    lastUpdated: number(['LastUpdated', 'lastUpdated', 'lastUpdatedDate']),
    geoUpdateHours: geoUpdateHours,
    raw: json,
  );
}

/// Ссылка маршрутизации из диплинка: добавить профиль или отключить.
class RoutingDeepLink {
  /// `true` для `…://routing/off`.
  final bool off;
  final RoutingProfile? profile;

  const RoutingDeepLink({this.off = false, this.profile});
}

/// Разбирает диплинк приложения: `jkh://routing/onadd/<base64>`,
/// `jkh://routing/add/<base64>`, `jkh://routing/off`.
///
/// Схему принимаем любую (как Incy): провайдер может прислать `incy://` или
/// `happ://`, а пользователь вставить её в приложение.
RoutingDeepLink? parseRoutingDeepLink(String input) {
  final text = input.trim();
  if (text.isEmpty || text.length > 65536) return null;
  final uri = Uri.tryParse(text);
  if (uri == null) return null;
  // `jkh://routing/onadd/…` — «routing» это хост, дальше путь.
  final segments = <String>[
    if (uri.host.isNotEmpty) uri.host,
    ...uri.pathSegments.where((part) => part.isNotEmpty),
  ];
  if (segments.isEmpty) return null;
  if (segments.first.toLowerCase() != 'routing') return null;
  final rest = segments.sublist(1);
  if (rest.isEmpty) return null;
  final verb = rest.first.toLowerCase();
  if (verb == 'off') return const RoutingDeepLink(off: true);
  if (verb != 'add' && verb != 'onadd') return null;
  if (rest.length < 2) return null;
  final payload = rest.sublist(1).join('/');
  final profile = parseRoutingProfile(
    'happ://routing/$verb/$payload',
  );
  if (profile == null) return null;
  return RoutingDeepLink(profile: profile);
}