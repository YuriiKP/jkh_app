import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:pointycastle/export.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Настройки приложения и их персистентность через shared_preferences.
class AppSettings {
  final List<String> sources;
  final bool grouped;
  final bool automatic;
  final int subscriptionRefreshMinutes;
  final bool darkTheme;

  /// Маршрутизация отдельных приложений (только Android):
  /// [SplitMode.off] — через VPN идут все, [only] — только выбранные,
  /// [except] — все, кроме выбранных.
  final SplitMode splitMode;
  final List<String> splitApps;

  /// Свёрнутые блоки провайдеров в списке серверов (значения — источники
  /// подписки). Держим только свёрнутые: новые подписки по умолчанию открыты.
  final List<String> collapsedProviders;

  /// Ключ последнего выбранного сервера — выбор и подсветка строки переживают
  /// перезапуск приложения.
  final String? selectedServerKey;

  const AppSettings({
    this.sources = const [],
    this.grouped = false,
    this.automatic = true,
    this.subscriptionRefreshMinutes = 60,
    this.darkTheme = true,
    this.splitMode = SplitMode.off,
    this.splitApps = const [],
    this.collapsedProviders = const [],
    this.selectedServerKey,
  });

  AppSettings copyWith({
    List<String>? sources,
    bool? grouped,
    bool? automatic,
    int? subscriptionRefreshMinutes,
    bool? darkTheme,
    SplitMode? splitMode,
    List<String>? splitApps,
    List<String>? collapsedProviders,
    String? selectedServerKey,
  }) {
    return AppSettings(
      sources: sources ?? this.sources,
      grouped: grouped ?? this.grouped,
      automatic: automatic ?? this.automatic,
      subscriptionRefreshMinutes:
          subscriptionRefreshMinutes ?? this.subscriptionRefreshMinutes,
      darkTheme: darkTheme ?? this.darkTheme,
      splitMode: splitMode ?? this.splitMode,
      splitApps: splitApps ?? this.splitApps,
      collapsedProviders: collapsedProviders ?? this.collapsedProviders,
      selectedServerKey: selectedServerKey ?? this.selectedServerKey,
    );
  }
}

/// Режим «какие приложения пускать через VPN».
enum SplitMode {
  off,
  only,
  except;

  static SplitMode fromName(String? name) {
    return SplitMode.values.firstWhere(
      (mode) => mode.name == name,
      orElse: () => SplitMode.off,
    );
  }
}

class SettingsStore {
  static const _kSources = 'sources';
  static const _kGrouped = 'grouped';
  static const _kAutomatic = 'automatic';
  static const _kRefresh = 'subscriptionRefreshMinutes';
  static const _kTheme = 'darkTheme';
  static const _kSplitMode = 'splitMode';
  static const _kSplitApps = 'splitApps';
  static const _kDeviceId = 'deviceId';
  static const _kCollapsedProviders = 'collapsedProviders';
  static const _kSelectedServer = 'selectedServerKey';

  /// Префикс ключа сохранённого HWID: `hwid:<origin>`.
  static const _kHwid = 'hwid';

  Future<AppSettings> load() async {
    final prefs = await SharedPreferences.getInstance();
    return AppSettings(
      sources: prefs.getStringList(_kSources) ?? const [],
      grouped: prefs.getBool(_kGrouped) ?? false,
      automatic: prefs.getBool(_kAutomatic) ?? true,
      subscriptionRefreshMinutes: prefs.getInt(_kRefresh) ?? 60,
      darkTheme: prefs.getBool(_kTheme) ?? true,
      splitMode: SplitMode.fromName(prefs.getString(_kSplitMode)),
      splitApps: prefs.getStringList(_kSplitApps) ?? const [],
      collapsedProviders: prefs.getStringList(_kCollapsedProviders) ?? const [],
      selectedServerKey: prefs.getString(_kSelectedServer),
    );
  }

  Future<void> save(AppSettings s) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_kSources, s.sources);
    await prefs.setBool(_kGrouped, s.grouped);
    await prefs.setBool(_kAutomatic, s.automatic);
    await prefs.setInt(_kRefresh, s.subscriptionRefreshMinutes);
    await prefs.setBool(_kTheme, s.darkTheme);
    await prefs.setString(_kSplitMode, s.splitMode.name);
    await prefs.setStringList(_kSplitApps, s.splitApps);
    await prefs.setStringList(_kCollapsedProviders, s.collapsedProviders);
    final selected = s.selectedServerKey;
    if (selected == null) {
      await prefs.remove(_kSelectedServer);
    } else {
      await prefs.setString(_kSelectedServer, selected);
    }
  }

  /// HWID для конкретного HTTPS-провайдера. Значение один раз сохраняется в
  /// настройках: иначе обновление приложения меняло бы формат и провайдер видел
  /// бы новое устройство (а у многих лимит устройств).
  ///
  /// Новым провайдерам достаётся UUID v4 — привычный панелям формат. Свой он у
  /// каждого провайдера (HMAC от установочного id), поэтому провайдеры не могут
  /// сопоставить устройство между собой.
  Future<String> providerId(String origin) async {
    final prefs = await SharedPreferences.getInstance();
    final key = '$_kHwid:$origin';
    final existing = prefs.getString(key);
    if (existing != null && existing.isNotEmpty) return existing;
    final value = await _uuidHwid(origin);
    await prefs.setString(key, value);
    return value;
  }

  /// Один раз сохраняет прежний (hex) HWID для уже добавленных подписок, чтобы
  /// после обновления провайдер не счёл устройство новым.
  Future<void> keepLegacyHwid(String origin) async {
    final prefs = await SharedPreferences.getInstance();
    final key = '$_kHwid:$origin';
    if (prefs.containsKey(key)) return;
    final digest = _hmacSha256(await _deviceId(), origin);
    final hex = digest.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    await prefs.setString(key, hex);
  }

  Future<String> _uuidHwid(String origin) async {
    final bytes = Uint8List.fromList(
      _hmacSha256(await _deviceId(), origin).sublist(0, 16),
    );
    bytes[6] = (bytes[6] & 0x0f) | 0x40; // версия 4
    bytes[8] = (bytes[8] & 0x3f) | 0x80; // вариант RFC 4122
    final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
        '${hex.substring(12, 16)}-${hex.substring(16, 20)}-'
        '${hex.substring(20, 32)}';
  }

  Future<String> _deviceId() async {
    final prefs = await SharedPreferences.getInstance();
    final existing = prefs.getString(_kDeviceId);
    if (existing != null && existing.isNotEmpty) return existing;
    final random = Random.secure();
    final id = List.generate(
      16,
      (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
    await prefs.setString(_kDeviceId, id);
    return id;
  }

  static Uint8List _hmacSha256(String key, String message) {
    final hmac = HMac(SHA256Digest(), 64)..init(KeyParameter(utf8.encode(key)));
    final digest = hmac.process(utf8.encode(message));
    return Uint8List.fromList(digest);
  }
}
