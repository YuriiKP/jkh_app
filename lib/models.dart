/// Данные приложения: серверы и состояние VPN.
library;

/// Состояние подключения VPN.
enum VpnState { idle, connecting, connected, disconnecting, error, unsupported }

/// Снимок состояния VPN, который возвращает нативная часть через канал.
class VpnStatus {
  final VpnState state;
  final String? serverName;
  final String? country;
  final String? error;

  const VpnStatus({
    this.state = VpnState.idle,
    this.serverName,
    this.country,
    this.error,
  });

  factory VpnStatus.fromMap(Map<Object?, Object?> map) {
    return VpnStatus(
      state: _stateFromName(map['state']),
      serverName: map['serverName'] as String?,
      country: map['country'] as String?,
      error: map['error'] as String?,
    );
  }

  static VpnState _stateFromName(Object? value) {
    return VpnState.values.firstWhere(
      (s) => s.name == value,
      orElse: () => VpnState.idle,
    );
  }
}

/// Один сервер (узел подписки).
class Server {
  final String name;

  /// ISO-код страны (напр. `DE`), извлечённый из флага-эмодзи в имени.
  final String country;

  /// Человекочитаемое имя страны (если известно); по умолчанию пусто.
  final String? region;

  final String? host;
  final int? port;

  /// Исходный outbound Xray (protocol, settings, streamSettings, ...).
  final Map<String, dynamic> outbound;

  /// Полный профиль Xray JSON для «балансерных» конфигураций (без host/port).
  final Map<String, dynamic>? profile;

  /// Настройки sniffing для TUN-инбаунда (берутся из инбаундов профиля).
  final Map<String, dynamic>? sniffing;

  /// Ключ дедупликации.
  final String key;

  /// Измеренная задержка в мс; `null` — ещё не измерялась.
  int? pingMs;

  Server({
    required this.name,
    required this.country,
    this.region,
    this.host,
    this.port,
    required this.outbound,
    this.profile,
    this.sniffing,
    required this.key,
    this.pingMs,
  });

  /// Есть настоящий адрес: на заглушках провайдера (`0.0.0.0`, `::`) не
  /// подключиться, поэтому такие строки не выбираются автоматически.
  bool get hasEndpoint =>
      host != null && host != '0.0.0.0' && host != '::';

  bool get isBalancer {
    final p = profile;
    if (p == null) return false;
    final routing = p['routing'];
    if (routing is Map) {
      final balancers = routing['balancers'];
      if (balancers is List && balancers.isNotEmpty) return true;
    }
    return false;
  }
}

/// Метрики во время VPN-сеанса: память Xray, разряд батареи и скорость.
class VpnMetrics {
  /// Используемая память ядра (байты), `null` — недоступно.
  final int? memory;

  /// Работает ли устройство от батареи.
  final bool onBattery;

  /// Расчётный разряд в %/час, `null` — ещё недостаточно данных.
  final double? batteryRate;

  /// Скорость загрузки (байт/с).
  final double? downloadBps;

  /// Скорость отдачи (байт/с).
  final double? uploadBps;

  const VpnMetrics({
    this.memory,
    this.onBattery = false,
    this.batteryRate,
    this.downloadBps,
    this.uploadBps,
  });

  factory VpnMetrics.fromMap(Map<Object?, Object?> map) {
    return VpnMetrics(
      memory: map['memory'] is num ? (map['memory'] as num).toInt() : null,
      onBattery: map['onBattery'] == true,
      batteryRate: map['batteryRate'] is num
          ? (map['batteryRate'] as num).toDouble()
          : null,
      downloadBps: map['downloadBps'] is num
          ? (map['downloadBps'] as num).toDouble()
          : null,
      uploadBps: map['uploadBps'] is num
          ? (map['uploadBps'] as num).toDouble()
          : null,
    );
  }
}
