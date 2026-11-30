/// Геофайлы провайдеров и их состояние: скачивание, кэш, ошибки.
///
/// Профиль маршрутизации из подписки содержит ссылки на `geosite.dat`/`geoip.dat`
/// конкретного провайдера. Файлы кладём в отдельный каталог на подписку и потом
/// передаём его ядру как `XRAY_LOCATION_ASSET` — так работают категории вроде
/// `geosite:torrent` или `geosite:win-spy`, которых нет в общих базах.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:pointycastle/digests/sha256.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'routing_profile.dart';

/// Чем качать файл (подменяется в тестах).
typedef GeoDownloader = Future<List<int>> Function(String url);

/// Состояние геофайлов одной подписки.
class GeoState {
  final RoutingProfile? profile;

  /// Когда файлы успешно скачаны.
  final DateTime? updatedAt;

  /// Последняя ошибка скачивания (показывается пользователю).
  final String? error;

  /// Каталог с `geosite.dat`/`geoip.dat`, если готов.
  final String? dir;

  /// Пользователь выключил гео этого провайдера.
  final bool enabled;

  const GeoState({
    this.profile,
    this.updatedAt,
    this.error,
    this.dir,
    this.enabled = true,
  });

  bool get ready => dir != null && enabled;

  String get status {
    if (profile == null) return 'Профиль не пришёл';
    if (!profile!.enabled) return 'Отключено провайдером';
    if (!profile!.hasBothGeos) return 'Нет ссылок на геофайлы';
    if (!enabled) return 'Выключено';
    if (error != null) return error!;
    if (updatedAt == null) return 'Не скачано';
    return 'Обновлено ${_date(updatedAt!)}';
  }
}

String _date(DateTime value) {
  final local = value.toLocal();
  String two(int n) => n.toString().padLeft(2, '0');
  return '${two(local.day)}.${two(local.month)}.${local.year} '
      '${two(local.hour)}:${two(local.minute)}';
}

class GeoStore {
  GeoStore._(this._root, this._download, this._now);

  static const _kKey = 'routingGeos';
  static const _kEnabled = 'routingEnabled';
  static const _timeout = Duration(minutes: 3);

  /// Профиль, добавленный диплинком: применяется ко всем подпискам без своего.
  static const globalKey = '#global';

  /// Выключатель маршрутизации (`jkh://routing/off`).
  bool routingEnabled = true;

  final Directory _root;
  final GeoDownloader _download;

  /// Часы (подменяются в тестах проверки `Routing-Geo-Update-Interval`).
  final DateTime Function() _now;

  final Map<String, _Entry> _entries = {};
  final Map<String, Future<GeoState>> _inflight = {};
  Future<void>? _loading;

  static GeoStore? _instance;

  /// Общий экземпляр приложения (каталог в данных приложения).
  static Future<GeoStore> instance() async {
    final existing = _instance;
    if (existing != null) return existing;
    final base = await getApplicationSupportDirectory();
    final store = GeoStore._(
      Directory('${base.path}${Platform.pathSeparator}geo'),
      _httpDownload,
      DateTime.now,
    );
    await store.load();
    _instance = store;
    return store;
  }

  /// Для тестов: свой каталог, свой загрузчик и свои часы.
  static Future<GeoStore> openForTest(
    Directory root, {
    GeoDownloader? download,
    DateTime Function()? now,
  }) async {
    final store = GeoStore._(root, download ?? _httpDownload, now ?? DateTime.now);
    await store.load();
    return store;
  }

  static Future<List<int>> _httpDownload(String url) async {
    final response = await http.get(Uri.parse(url)).timeout(_timeout);
    if (response.statusCode != 200) {
      throw Exception('HTTP ${response.statusCode}');
    }
    if (response.bodyBytes.isEmpty) {
      throw Exception('пустой ответ');
    }
    return response.bodyBytes;
  }

  Future<void> load() {
    return _loading ??= _load();
  }

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      routingEnabled = prefs.getBool(_kEnabled) ?? true;
      final raw = prefs.getString(_kKey);
      if (raw == null || raw.isEmpty) return;
      final data = jsonDecode(raw);
      if (data is! Map) return;
      for (final entry in data.entries) {
        final value = entry.value;
        if (value is! Map) continue;
        _entries[entry.key] = _Entry.fromJson(value);
      }
    } catch (_) {
      // Битые настройки не должны ломать запуск.
    }
  }

  Future<void> _save() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_kEnabled, routingEnabled);
      final data = <String, dynamic>{
        for (final entry in _entries.entries) entry.key: entry.value.toJson(),
      };
      await prefs.setString(_kKey, jsonEncode(data));
    } catch (_) {
      // Скачивание важнее сохранения метаданных.
    }
  }

  GeoState stateFor(String source) {
    final entry = _entries[source];
    if (entry == null) return const GeoState();
    final profile = entry.profile;
    final dir = _dirFor(source);
    // Готовность — по факту успешной загрузки, а не по необязательному
    // `LastUpdated` (он служит только для проверки новой версии).
    final ready =
        entry.updatedAt != null &&
        entry.enabled &&
        profile != null &&
        profile.enabled &&
        profile.hasBothGeos &&
        _hasFiles(dir);
    return GeoState(
      profile: profile,
      updatedAt: entry.updatedAt,
      error: entry.error,
      dir: ready ? dir.path : null,
      enabled: entry.enabled,
    );
  }

  /// Каталог геофайлов для подключения (только если файлы готовы).
  ///
  /// Сначала свой профиль подписки, затем общий из диплинка. Чужой каталог не
  /// подставляем, если у подписки есть свой профиль (пусть и с ошибкой): его
  /// категории могут отсутствовать в чужом наборе, и ядро не запустится.
  String? assetDirFor(String source) {
    if (!routingEnabled) return null;
    final own = profileFor(source);
    // Провайдер прислал `routing: off` — своих геофайлов не даём вообще.
    if (own != null && !own.enabled) return null;
    final dir = stateFor(source).dir;
    if (dir != null) return dir;
    if (own != null) return null;
    return stateFor(globalKey).dir;
  }

  /// Включает или выключает маршрутизацию провайдеров целиком.
  Future<void> setRoutingEnabled(bool value) async {
    routingEnabled = value;
    await _save();
  }

  RoutingProfile? profileFor(String source) => _entries[source]?.profile;

  /// Применяет профиль из подписки: сохраняет его и при необходимости качает гео.
  Future<GeoState> applyProfile(
    String source,
    RoutingProfile? profile, {
    bool force = false,
  }) async {
    if (profile == null) {
      // Провайдер перестал присылать профиль — просто забываем его.
      if (_entries.remove(source) != null) await _save();
      return const GeoState();
    }
    final entry = _entries[source] ?? _Entry();
    entry.profile = profile;
    _entries[source] = entry;

    if (!profile.enabled) {
      entry.error = null;
      await _save();
      return stateFor(source);
    }
    if (!profile.hasBothGeos || !entry.enabled) {
      await _save();
      return stateFor(source);
    }

    final dir = _dirFor(source);
    final needDownload =
        force ||
        !_hasFiles(dir) ||
        // Прошлая попытка упала — пробуем снова при каждом применении.
        entry.error != null ||
        // Провайдер просит проверять геофайлы раз в N часов.
        _stale(profile, entry.updatedAt) ||
        (profile.lastUpdated != null &&
            profile.lastUpdated != entry.lastUpdated);
    if (!needDownload) {
      entry.error = null;
      await _save();
      return stateFor(source);
    }
    return _serialize(
      source,
      () => _downloadGeos(source, profile, entry, dir),
    );
  }

  /// Одна загрузка на подписку: повторный вызов ждёт уже начатую, иначе два
  /// параллельных скачивания подменяют файлы друг друга.
  Future<GeoState> _serialize(
    String source,
    Future<GeoState> Function() task,
  ) {
    final running = _inflight[source];
    if (running != null) return running;
    final future = task().whenComplete(() {
      _inflight.remove(source);
    });
    _inflight[source] = future;
    return future;
  }

  /// Докачивает то, чего нет: при старте приложения и перед подключением.
  Future<void> syncMissing() async {
    final tasks = <Future<void>>[];
    for (final entry in _entries.entries.toList()) {
      final profile = entry.value.profile;
      if (profile == null || !profile.enabled || !profile.hasBothGeos) {
        continue;
      }
      if (!entry.value.enabled) continue;
      final dir = _dirFor(entry.key);
      if (_hasFiles(dir) &&
          entry.value.error == null &&
          !_stale(profile, entry.value.updatedAt)) {
        continue;
      }
      tasks.add(
        _serialize(
          entry.key,
          () => _downloadGeos(entry.key, profile, entry.value, dir),
        ),
      );
    }
    if (tasks.isEmpty) return;
    await Future.wait(tasks);
  }

  /// Принудительно перекачать геофайлы по сохранённому профилю.
  Future<GeoState> refresh(String source) async {
    final entry = _entries[source];
    final profile = entry?.profile;
    if (entry == null || profile == null || !profile.hasBothGeos) {
      return stateFor(source);
    }
    return _serialize(
      source,
      () => _downloadGeos(source, profile, entry, _dirFor(source)),
    );
  }

  Future<void> setEnabled(String source, bool value) async {
    final entry = _entries[source] ?? _Entry();
    entry.enabled = value;
    _entries[source] = entry;
    await _save();
  }

  Future<void> forget(String source) async {
    if (_entries.remove(source) == null) return;
    try {
      final dir = _dirFor(source);
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    } catch (_) {}
    await _save();
  }

  /// Удаляет каталоги подписок, которых больше нет в настройках.
  Future<void> prune(Set<String> sources) async {
    final stale = _entries.keys.where((key) => !sources.contains(key)).toList();
    for (final source in stale) {
      await forget(source);
    }
  }

  /// Файлы пора перекачать: провайдер задал период проверки в часах.
  bool _stale(RoutingProfile profile, DateTime? updatedAt) {
    final hours = profile.geoUpdateHours;
    if (hours <= 0 || updatedAt == null) return false;
    return _now().difference(updatedAt).inHours >= hours;
  }

  Future<GeoState> _downloadGeos(
    String source,
    RoutingProfile profile,
    _Entry entry,
    Directory dir,
  ) async {
    final files = <String, String>{
      'geosite.dat': profile.geositeUrl,
      'geoip.dat': profile.geoipUrl,
    };
    final temp = <String, File>{};
    try {
      if (!dir.existsSync()) dir.createSync(recursive: true);
      for (final item in files.entries) {
        final bytes = await _download(item.value);
        if (bytes.isEmpty) throw Exception('пустой файл ${item.key}');
        final stamp = DateTime.now().microsecondsSinceEpoch;
        final tmp = File('${dir.path}${Platform.pathSeparator}${item.key}.$stamp.tmp');
        tmp.writeAsBytesSync(bytes, flush: true);
        temp[item.key] = tmp;
      }
      // Оба файла скачаны — подменяем рабочие.
      for (final item in temp.entries) {
        final target = File('${dir.path}${Platform.pathSeparator}${item.key}');
        if (target.existsSync()) target.deleteSync();
        item.value.renameSync(target.path);
      }
      entry.updatedAt = _now();
      entry.lastUpdated = profile.lastUpdated;
      entry.error = null;
    } catch (e) {
      for (final file in temp.values) {
        try {
          if (file.existsSync()) file.deleteSync();
        } catch (_) {}
      }
      entry.error = _message(e);
    }
    await _save();
    return stateFor(source);
  }

  static String _message(Object e) {
    final text = e.toString().replaceFirst('Exception: ', '').trim();
    if (text.contains('HTTP 404')) return 'файл не найден на сервере (404)';
    if (text.contains('HTTP 403')) return 'сервер запретил скачивание (403)';
    if (text.contains('TimeoutException')) return 'сервер не ответил за 3 минуты';
    if (text.contains('SocketException') || text.contains('Failed host')) {
      return 'нет связи с сервером геофайлов';
    }
    return text.isEmpty ? 'не удалось скачать геофайлы' : text;
  }

  Directory _dirFor(String source) {
    final digest = SHA256Digest().process(utf8.encode(source));
    final hex = digest
        .take(8)
        .map((b) => b.toRadixString(16).padLeft(2, '0'))
        .join();
    return Directory('${_root.path}${Platform.pathSeparator}$hex');
  }

  bool _hasFiles(Directory dir) {
    return File(
          '${dir.path}${Platform.pathSeparator}geosite.dat',
        ).existsSync() &&
        File('${dir.path}${Platform.pathSeparator}geoip.dat').existsSync();
  }
}

class _Entry {
  RoutingProfile? profile;
  DateTime? updatedAt;
  int? lastUpdated;
  String? error;
  bool enabled = true;

  _Entry();

  Map<String, dynamic> toJson() => {
    'profile': profile?.toJson(),
    'updatedAt': updatedAt?.toIso8601String(),
    'lastUpdated': lastUpdated,
    'error': error,
    'enabled': enabled,
  };

  static _Entry fromJson(Map data) {
    final entry = _Entry();
    entry.profile = RoutingProfile.fromJson(data['profile']);
    entry.updatedAt = DateTime.tryParse('${data['updatedAt'] ?? ''}');
    entry.lastUpdated = data['lastUpdated'] is int
        ? data['lastUpdated'] as int
        : int.tryParse('${data['lastUpdated'] ?? ''}');
    entry.error = data['error'] as String?;
    entry.enabled = data['enabled'] != false;
    return entry;
  }
}
