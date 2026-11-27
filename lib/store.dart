import 'dart:convert';
import 'dart:math';

import 'package:pointycastle/export.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Настройки приложения и их персистентность через shared_preferences.
class AppSettings {
  final List<String> sources;
  final bool grouped;
  final bool automatic;
  final int subscriptionRefreshMinutes;
  final bool darkTheme;
  final bool showMemory;
  final bool showBattery;
  final bool killSwitch;

  const AppSettings({
    this.sources = const [],
    this.grouped = false,
    this.automatic = true,
    this.subscriptionRefreshMinutes = 60,
    this.darkTheme = true,
    this.showMemory = true,
    this.showBattery = true,
    this.killSwitch = false,
  });

  AppSettings copyWith({
    List<String>? sources,
    bool? grouped,
    bool? automatic,
    int? subscriptionRefreshMinutes,
    bool? darkTheme,
    bool? showMemory,
    bool? showBattery,
    bool? killSwitch,
  }) {
    return AppSettings(
      sources: sources ?? this.sources,
      grouped: grouped ?? this.grouped,
      automatic: automatic ?? this.automatic,
      subscriptionRefreshMinutes:
          subscriptionRefreshMinutes ?? this.subscriptionRefreshMinutes,
      darkTheme: darkTheme ?? this.darkTheme,
      showMemory: showMemory ?? this.showMemory,
      showBattery: showBattery ?? this.showBattery,
      killSwitch: killSwitch ?? this.killSwitch,
    );
  }
}

class SettingsStore {
  static const _kSources = 'sources';
  static const _kGrouped = 'grouped';
  static const _kAutomatic = 'automatic';
  static const _kRefresh = 'subscriptionRefreshMinutes';
  static const _kTheme = 'darkTheme';
  static const _kMemory = 'showMemory';
  static const _kBattery = 'showBattery';
  static const _kKillSwitch = 'killSwitch';
  static const _kDeviceId = 'deviceId';

  Future<AppSettings> load() async {
    final prefs = await SharedPreferences.getInstance();
    return AppSettings(
      sources: prefs.getStringList(_kSources) ?? const [],
      grouped: prefs.getBool(_kGrouped) ?? false,
      automatic: prefs.getBool(_kAutomatic) ?? true,
      subscriptionRefreshMinutes: prefs.getInt(_kRefresh) ?? 60,
      darkTheme: prefs.getBool(_kTheme) ?? true,
      showMemory: prefs.getBool(_kMemory) ?? true,
      showBattery: prefs.getBool(_kBattery) ?? true,
      killSwitch: prefs.getBool(_kKillSwitch) ?? false,
    );
  }

  Future<void> save(AppSettings s) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_kSources, s.sources);
    await prefs.setBool(_kGrouped, s.grouped);
    await prefs.setBool(_kAutomatic, s.automatic);
    await prefs.setInt(_kRefresh, s.subscriptionRefreshMinutes);
    await prefs.setBool(_kTheme, s.darkTheme);
    await prefs.setBool(_kMemory, s.showMemory);
    await prefs.setBool(_kBattery, s.showBattery);
    await prefs.setBool(_kKillSwitch, s.killSwitch);
  }

  /// Постоянный HWID для конкретного HTTPS-провайдера (HMAC от установочного id).
  Future<String> providerId(String origin) async {
    final id = await _deviceId();
    return _hmacSha256Hex(id, origin);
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

  static String _hmacSha256Hex(String key, String message) {
    final hmac = HMac(SHA256Digest(), 64)..init(KeyParameter(utf8.encode(key)));
    final digest = hmac.process(utf8.encode(message));
    return digest.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  }
}
